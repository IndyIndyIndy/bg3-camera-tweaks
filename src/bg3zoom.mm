#import "bg3zoom.h"
#import "config.h"
#import <Foundation/Foundation.h>
#import <GameController/GameController.h>
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <pthread.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <sys/mman.h>
#include <libkern/OSCacheControl.h>
#include <errno.h>
#include <unistd.h>
#include <vector>
#include <cmath>

namespace bg3zoom {

// --- Logging ---------------------------------------------------------------

static FILE* g_log = nullptr;
static pthread_mutex_t g_log_mtx = PTHREAD_MUTEX_INITIALIZER;

static const char* log_path() {
    static char path[1024];
    const char* home = getenv("HOME");
    snprintf(path, sizeof(path), "%s/Library/Logs/BG3MacCameraTweaks.log", home ? home : "/tmp");
    return path;
}

void log_line(const char* fmt, ...) {
    pthread_mutex_lock(&g_log_mtx);
    if (!g_log) g_log = fopen(log_path(), "a");
    if (g_log) {
        va_list ap; va_start(ap, fmt);
        vfprintf(g_log, fmt, ap);
        va_end(ap);
        fputc('\n', g_log);
        fflush(g_log);
    }
    pthread_mutex_unlock(&g_log_mtx);
}

// --- Image lookup ----------------------------------------------------------

ImageInfo find_main_executable() {
    uint32_t n = _dyld_image_count();
    for (uint32_t i = 0; i < n; i++) {
        const auto* h = reinterpret_cast<const mach_header_64*>(_dyld_get_image_header(i));
        if (h && h->filetype == MH_EXECUTE) {
            return { h, _dyld_get_image_vmaddr_slide(i), _dyld_get_image_name(i), true };
        }
    }
    return { nullptr, 0, nullptr, false };
}

// --- Camera config patching ------------------------------------------------
//
// BG3's camera settings live in one global config object. Reverse-engineered
// against BG3 4.1.1 (arm64); see tools/re_notes.md. Layout, per mode sub-block:
//   config_root = *(kConfigGlobalStatic + slide)
//   sub-block   = config_root + {0x7c4 exploration | 0x958 combat | 0xc80 special}
//     +0x28  max zoom distance   (vanilla 12 / 15 / 19)
//     +0x2c  min zoom distance   (vanilla 3.5 / 4 / 0.5)
//     +0x160..+0x16c  pitch angle (degrees); +0x178/+0x17c  lower pitch limit

static const uintptr_t kConfigGlobalStatic  = 0x108b25f40;  // &config_root, static file address
static const size_t    kSubblocks[]         = {0x7c4, 0x958, 0xc80};
static const size_t    kMaxZoomOff          = 0x28;
static const size_t    kMinZoomOff          = 0x2c;
static const size_t    kPitchCurveOff[]     = {0x160, 0x164, 0x168, 0x16c};
static const size_t    kPitchFlatLimitOff[] = {0x178, 0x17c};

// Read from our own process without faulting on an invalid address.
static bool safe_read(uintptr_t addr, void* out, size_t n) {
    mach_vm_size_t got = 0;
    kern_return_t kr = mach_vm_read_overwrite(mach_task_self(), (mach_vm_address_t)addr,
                                              n, (mach_vm_address_t)out, &got);
    return kr == KERN_SUCCESS && got == n;
}

static inline bool approx(float v, float target, float tol) {
    return v > target - tol && v < target + tol;
}

// Multi-point signature over fields we never write, so it stays valid after our
// patches and the memory scan can't match unrelated memory:
//   +0x50 ~= 0.30 in all three sub-blocks, +0x58 ~= 50, and a plausible min < max.
static bool looks_like_config(uintptr_t root) {
    if (root < 0x100000 || root > 0x7fffffffffffULL) return false;
    float a50 = 0, b50 = 0, c50 = 0, a58 = 0, b58 = 0, amax = 0, amin = 0;
    if (!safe_read(root + 0x7c4 + 0x50, &a50, 4)) return false;
    if (!safe_read(root + 0x958 + 0x50, &b50, 4)) return false;
    if (!safe_read(root + 0xc80 + 0x50, &c50, 4)) return false;
    if (!safe_read(root + 0x7c4 + 0x58, &a58, 4)) return false;
    if (!safe_read(root + 0x958 + 0x58, &b58, 4)) return false;
    if (!safe_read(root + 0x7c4 + kMaxZoomOff, &amax, 4)) return false;
    if (!safe_read(root + 0x7c4 + kMinZoomOff, &amin, 4)) return false;
    return approx(a50, 0.30f, 0.05f) && approx(b50, 0.30f, 0.05f) && approx(c50, 0.30f, 0.05f)
        && approx(a58, 50.0f, 5.0f) && approx(b58, 50.0f, 5.0f)
        && amax > 5.0f && amax < 60.0f && amin > 0.0f && amin < amax;
}

// Fallback for game builds where the fixed address no longer resolves: scan writable
// memory for the config object by its signature.
static uintptr_t scan_for_config() {
    mach_port_t task = mach_task_self();
    mach_vm_address_t addr = 0;
    while (true) {
        mach_vm_size_t size = 0;
        vm_region_basic_info_data_64_t info;
        mach_msg_type_number_t cnt = VM_REGION_BASIC_INFO_COUNT_64;
        mach_port_t obj;
        if (mach_vm_region(task, &addr, &size, VM_REGION_BASIC_INFO_64,
                           (vm_region_info_t)&info, &cnt, &obj) != KERN_SUCCESS) break;
        uintptr_t start = (uintptr_t)addr, end = start + (uintptr_t)size;
        addr += size;
        if (!(info.protection & VM_PROT_WRITE)) continue;
        if (size < 0xd00 || size > (512ull << 20)) continue;
        for (uintptr_t root = start; root + 0xd00 <= end; root += 4) {
            float av = *(const float*)(root + 0x7c4 + 0x50);
            if (av < 0.25f || av > 0.35f) continue;  // cheap pre-filter on +0x50 ~= 0.30
            if (looks_like_config(root)) return root;
        }
    }
    return 0;
}

// Resolve config_root: cache, then the fixed address (with a grace period, since the
// global pointer is set slightly after the object exists), then the signature scan.
static uintptr_t g_config_root = 0;
static int       g_fixed_fail_polls = 0;
static uintptr_t resolve_config_root(intptr_t slide) {
    if (g_config_root && looks_like_config(g_config_root)) return g_config_root;

    uintptr_t via_global = 0;
    if (safe_read(kConfigGlobalStatic + (uintptr_t)slide, &via_global, sizeof(via_global))
        && looks_like_config(via_global)) {
        log_line("Camera config via fixed address @ 0x%lx.", via_global);
        return g_config_root = via_global;
    }

    if (++g_fixed_fail_polls < 10) return 0;
    uintptr_t scanned = scan_for_config();
    if (scanned) {
        log_line("Camera config via signature scan @ 0x%lx (fixed address unavailable).", scanned);
        g_config_root = scanned;
    }
    return scanned;
}

// Vanilla values captured once, before we write anything, so disabling a feature at
// runtime restores the original instead of leaving our last value behind.
static constexpr size_t kNumSub = sizeof(kSubblocks) / sizeof(kSubblocks[0]);
static struct { float minz, pitch[4], plimit[2]; } g_orig[kNumSub];
static bool g_orig_captured = false;

// Writes value if the current field is a plausible config float and actually differs;
// logs and returns true when it does.
static bool set_field(uintptr_t addr, float value, const char* what, size_t sub_off) {
    float* f = (float*)addr;
    if (!(*f > -1000.0f && *f < 1000.0f)) return false;
    if (fabsf(*f - value) <= 0.01f) return false;
    log_line("subblock +0x%zx %s: %.2f -> %.2f", sub_off, what, *f, value);
    *f = value;
    return true;
}

// --- first-person pitch drive (controller) --------------------------------------------------
// The right stick's vertical axis drives camera PITCH instead of zooming. The zoom input event
// is only the trigger (0x68 = stick up, 0x69 = stick down); on each we nudge g_fp_pitch and write
// it into the exploration sub-block's pitch curve — the same field unlock_pitch proved steers the
// live camera — while the input hook suppresses the zoom itself. Combat/dialog use their own
// sub-blocks, so they stay vanilla automatically (no explicit gating needed).
static volatile bool  g_fp_active     = false;  // mirrors cfg.first_person (set by the patcher)
static volatile float g_fp_pitch      = 40.0f;  // current driven pitch, degrees
static volatile float g_fp_speed      = 1.0f;   // sensitivity (cfg.fp_pitch_speed)
static volatile bool  g_fp_invert     = false;  // cfg.fp_invert_pitch
static volatile bool  g_fp_hide_model = true;   // cfg.fp_hide_model (live-toggleable)
static bool           g_fp_pitch_init = false;  // seed g_fp_pitch from vanilla on first engage

static const float kFpPitchMin  = 10.0f;  // flat / looking toward the horizon (look up)
static const float kFpPitchMax  = 70.0f;  // steep / top-down (look down)

// Write a flat (distance-independent) pitch into the exploration camera's pitch curve. Raw,
// unlogged writes (runs per input event); guarded by a resolved config root.
static void fp_write_pitch(float pitch) {
    uintptr_t root = g_config_root;
    if (!root) return;
    uintptr_t sub = root + kSubblocks[0];  // exploration (controller free-roam camera)
    for (size_t j = 0; j < 4; j++) *(float*)(sub + kPitchCurveOff[j]) = pitch;
    for (size_t j = 0; j < 2; j++) { float* l = (float*)(sub + kPitchFlatLimitOff[j]); if (*l > pitch) *l = pitch; }
}

bool apply_value_tweaks(const Config& cfg) {
    ImageInfo bg3 = find_main_executable();
    if (!bg3.valid) return false;

    uintptr_t config_root = resolve_config_root(bg3.slide);
    if (!config_root) {
        static int misses = 0;
        if (++misses == 15) {  // config should have loaded by now
            log_line("Camera config not found. Possibly an unsupported BG3 build. No memory modified.");
        }
        return false;
    }

    if (!g_orig_captured) {
        for (size_t i = 0; i < kNumSub; i++) {
            uintptr_t sub = config_root + kSubblocks[i];
            g_orig[i].minz = *(float*)(sub + kMinZoomOff);
            for (size_t j = 0; j < 4; j++) g_orig[i].pitch[j] = *(float*)(sub + kPitchCurveOff[j]);
            for (size_t j = 0; j < 2; j++) g_orig[i].plimit[j] = *(float*)(sub + kPitchFlatLimitOff[j]);
        }
        g_orig_captured = true;
    }

    // First-person is a self-contained mode: it ignores the general zoom/pitch settings entirely.
    // Only the exploration sub-block is touched (fixed fp_* zoom distances; pitch is driven live by
    // the input hook + pitch loop). Combat/dialog use their own sub-blocks and stay vanilla.
    if (cfg.first_person) {
        g_fp_active = true;
        g_fp_speed  = fminf(10.0f, fmaxf(0.05f, cfg.fp_pitch_speed));
        g_fp_invert = cfg.fp_invert_pitch;
        g_fp_hide_model = cfg.fp_hide_model;
        if (!g_fp_pitch_init) {
            g_fp_pitch = fminf(kFpPitchMax, fmaxf(kFpPitchMin, g_orig[0].pitch[0]));
            g_fp_pitch_init = true;
        }
        float fpMax = fminf(50.0f, fmaxf(0.2f, cfg.fp_max_zoom));
        float fpMin = fminf(fpMax - 0.05f, fmaxf(0.02f, cfg.fp_min_zoom));  // keep min < max (no black)
        uintptr_t expl = config_root + kSubblocks[0];
        bool wrote = false;
        wrote |= set_field(expl + kMaxZoomOff, fpMax, "fp max zoom", kSubblocks[0]);
        wrote |= set_field(expl + kMinZoomOff, fpMin, "fp min zoom", kSubblocks[0]);
        return wrote;  // exploration pitch is owned by the pitch loop; other blocks untouched
    }

    g_fp_active = false;
    g_fp_pitch_init = false;

    float maxTarget   = fminf(200.0f, fmaxf(1.0f, cfg.max_zoom));
    float pitchTarget = fminf(89.0f, fmaxf(1.0f, cfg.pitch_deg));

    bool wrote = false;
    for (size_t i = 0; i < kNumSub; i++) {
        uintptr_t sub = config_root + kSubblocks[i];

        wrote |= set_field(sub + kMaxZoomOff, maxTarget, "max zoom", kSubblocks[i]);

        float minTarget = cfg.min_zoom_enable ? cfg.min_zoom : g_orig[i].minz;
        if (minTarget > 0.0f && minTarget < maxTarget)
            wrote |= set_field(sub + kMinZoomOff, minTarget, "min zoom", kSubblocks[i]);

        for (size_t j = 0; j < 4; j++) {
            float t = cfg.unlock_pitch ? pitchTarget : g_orig[i].pitch[j];
            wrote |= set_field(sub + kPitchCurveOff[j], t, "pitch", kSubblocks[i]);
        }
        for (size_t j = 0; j < 2; j++) {
            float t = cfg.unlock_pitch ? fminf(g_orig[i].plimit[j], pitchTarget) : g_orig[i].plimit[j];
            wrote |= set_field(sub + kPitchFlatLimitOff[j], t, "pitch limit", kSubblocks[i]);
        }
    }
    return wrote;
}

// --- minimal arm64 inline hook (ported from the BG3HueSync injector) -------------------------
// Hook target: ecl::CameraSystem::OnInputEvent(EntityRef const&, ls::InputEvent const&) — where
// input becomes camera actions (zoom/rotate). Member fn: x0=this, x1=&EntityRef, x2=&InputEvent.
// Static (preferred-base) address from the binary's symbol table.
static const uintptr_t kCameraOnInputStatic = 0x10332b12c;
extern "C" uint8_t* g_cam_gateway = nullptr;

// Second hook: ecl::PlayerManager::SetCameraOnPlayerRenderView(short, ecs::EntityRef const&, ...),
// which the engine calls whenever the controlled character's camera is (re)bound — i.e. on the
// initial control and on every party swap. We capture x0 (PlayerManager*) and w1 (local user id);
// GetLocalPlayer(pm, userId) then yields the currently-controlled ecl::Character* each frame
// (auto-tracking party swaps). (The EntityRef arg is the CAMERA entity, not the character — unused.)
static const uintptr_t kSetCameraTargetStatic = 0x1030f17f4;
extern "C" uint8_t* g_pmgr_gateway = nullptr;
static volatile void*  g_player_manager = nullptr;  // captured by the bind hook
static volatile int    g_user_id        = 0;        // local user id (short)

// Third hook: ecs::…SystemUpdate<ecl::CameraSystem> — a per-frame client camera update. We run the
// model-hide from here so the engine calls (GetLocalPlayer/GetVisual) happen ON THE GAME THREAD,
// in sync with the ECS, rather than racing it from our background pitch loop (which crashed on load).
static const uintptr_t kCameraUpdateStatic = 0x1010108a0;
extern "C" uint8_t* g_camupd_gateway = nullptr;
static intptr_t g_slide = 0;  // cached main-executable slide (set at init)

// Save caller-clobberable regs, call handler, restore, tail-jump to the gateway (original code).
#define CAM_TRAMPOLINE(handler, gwsym)                    \
        "sub sp, sp, #0x120\n"                            \
        "stp x0, x1, [sp, #0x00]\n"  "stp x2, x3, [sp, #0x10]\n"   \
        "stp x4, x5, [sp, #0x20]\n"  "stp x6, x7, [sp, #0x30]\n"   \
        "stp x8, x9, [sp, #0x40]\n"  "stp x10, x11, [sp, #0x50]\n" \
        "stp x12, x13, [sp, #0x60]\n""stp x14, x15, [sp, #0x70]\n" \
        "stp x16, x17, [sp, #0x80]\n""str x30, [sp, #0x90]\n"      \
        "stp q0, q1, [sp, #0xA0]\n"  "stp q2, q3, [sp, #0xC0]\n"   \
        "stp q4, q5, [sp, #0xE0]\n"  "stp q6, q7, [sp, #0x100]\n"  \
        "bl " handler "\n"                                \
        "ldp q6, q7, [sp, #0x100]\n" "ldp q4, q5, [sp, #0xE0]\n"   \
        "ldp q2, q3, [sp, #0xC0]\n"  "ldp q0, q1, [sp, #0xA0]\n"   \
        "ldr x30, [sp, #0x90]\n"     "ldp x16, x17, [sp, #0x80]\n" \
        "ldp x14, x15, [sp, #0x70]\n""ldp x12, x13, [sp, #0x60]\n" \
        "ldp x10, x11, [sp, #0x50]\n""ldp x8, x9, [sp, #0x40]\n"   \
        "ldp x6, x7, [sp, #0x30]\n"  "ldp x4, x5, [sp, #0x20]\n"   \
        "ldp x2, x3, [sp, #0x10]\n"  "ldp x0, x1, [sp, #0x00]\n"   \
        "add sp, sp, #0x120\n"                            \
        "adrp x16, " gwsym "@PAGE\n"                      \
        "ldr x16, [x16, " gwsym "@PAGEOFF]\n"             \
        "br x16\n"

// Input hook (first-person only). The right stick's vertical axis normally zooms; in first-person
// we repurpose it to camera pitch (driven continuously by run_pitch_loop), so here we suppress the
// zoom itself: on the zoom events (0x68 stick up / 0x69 stick down) we zero the stick magnitude in
// the event before the original handler runs. Yaw (0x6b/0x6c) and all other events pass through.
//   Event layout (reverse-engineered): +0x00 event id, +0x08/+0x0c and +0x14/+0x18 hold the stick
//   magnitude (each duplicated). See tools/re_notes.md.
extern "C" void on_camera_input(void* self, void* entref, void* evt) {
    (void)self; (void)entref;
    if (!evt || !g_fp_active) return;
    uint32_t id = 0;
    if (safe_read((uintptr_t)evt, &id, 4) && (id == 0x68 || id == 0x69)) {
        *(float*)((uint8_t*)evt + 0x08) = 0.0f;
        *(float*)((uint8_t*)evt + 0x0c) = 0.0f;
        *(float*)((uint8_t*)evt + 0x14) = 0.0f;
        *(float*)((uint8_t*)evt + 0x18) = 0.0f;
    }
}
__attribute__((naked)) static void cam_entry() {
    __asm__ volatile(CAM_TRAMPOLINE("_on_camera_input", "_g_cam_gateway"));
}

// Capture PlayerManager* (x0) and the local user id (w1) on every camera (re)bind.
extern "C" void on_set_camera_target(void* self, void* userId, void* entityref) {
    (void)entityref;
    int uid = (int)(short)(intptr_t)userId;
    if (self != g_player_manager || uid != g_user_id)
        log_line("BIND: player_manager=%p user_id=%d", self, uid);
    g_player_manager = self;
    g_user_id = uid;
}
__attribute__((naked)) static void pmgr_entry() {
    __asm__ volatile(CAM_TRAMPOLINE("_on_set_camera_target", "_g_pmgr_gateway"));
}

static bool cam_is_pcrel(uint32_t w) {
    if ((w & 0x1F000000u) == 0x10000000u) return true;   // ADR / ADRP
    if ((w & 0x7C000000u) == 0x14000000u) return true;   // B / BL
    if ((w & 0xFF000010u) == 0x54000000u) return true;   // B.cond
    if ((w & 0x7E000000u) == 0x34000000u) return true;   // CBZ / CBNZ
    if ((w & 0x7E000000u) == 0x36000000u) return true;   // TBZ / TBNZ
    if ((w & 0x3B000000u) == 0x18000000u) return true;   // literal load
    return false;
}

static bool cam_install_detour(uintptr_t static_addr, void (*entry)(), uint8_t** gw_out) {
    intptr_t slide = find_main_executable().slide;
    uint8_t* fn = (uint8_t*)(static_addr + (uintptr_t)slide);
    for (int i = 0; i < 4; i++) {
        uint32_t w; memcpy(&w, fn + i * 4, 4);
        if (cam_is_pcrel(w)) { log_line("CAMHOOK: non-relocatable prologue 0x%08x at +%d — aborting", w, i*4); return false; }
    }
    uint32_t ldr = 0x58000050, br = 0xD61F0200;
    uint8_t* gw = (uint8_t*)mmap(nullptr, 64, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    if (gw == MAP_FAILED) { log_line("CAMHOOK: mmap failed (errno %d)", errno); return false; }
    memcpy(gw, fn, 16); memcpy(gw + 16, &ldr, 4); memcpy(gw + 20, &br, 4);
    uint64_t back = (uint64_t)(fn + 16); memcpy(gw + 24, &back, 8);
    if (mprotect(gw, 64, PROT_READ | PROT_EXEC) != 0) { log_line("CAMHOOK: gw mprotect failed (errno %d)", errno); return false; }
    sys_icache_invalidate(gw, 64);
    *gw_out = gw;
    long ps = sysconf(_SC_PAGESIZE);
    vm_address_t page = (vm_address_t)fn & ~(vm_address_t)(ps - 1);
    kern_return_t kr = vm_protect(mach_task_self(), page, ps * 2, false, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    if (kr != KERN_SUCCESS) { log_line("CAMHOOK: vm_protect(rw) failed (kr %d)", kr); return false; }
    uint64_t dest = (uint64_t)entry;
    memcpy(fn + 0, &ldr, 4); memcpy(fn + 4, &br, 4); memcpy(fn + 8, &dest, 8);
    vm_protect(mach_task_self(), page, ps * 2, false, VM_PROT_READ | VM_PROT_EXECUTE);
    sys_icache_invalidate(fn, 16);
    log_line("CAMHOOK: installed at %p (slide 0x%lx), gateway %p", fn, (unsigned long)slide, gw);
    return true;
}

// --- controlled-character model hide --------------------------------------------------------
// Get the currently-controlled ecl::Character* from the PlayerManager, resolve its ls::Visual*,
// and toggle render visibility. Confirmed offsets/ABI against the arm64 build (see re_notes.md):
//   character = ecl::PlayerManager::GetLocalPlayer(pm, userId)    (x0=pm, w1=userId) -> ecl::Character*
//   visual    = ecl::Character::GetVisual(character)              (x0=char) -> ls::Visual* (entity-hop)
//   ls::Visual::SetVisibleForAllRenderViews(visual, false)        (x0=visual, w1=bool)
// GetLocalPlayer re-resolves every frame (auto-tracks party swaps, no dangling pointer). Visibility
// is a cull flag other systems recompute, so it must be re-applied every frame.
static const uintptr_t kGetLocalPlayerFn = 0x1030f371c;
static const uintptr_t kCharGetVisualFn  = 0x103354d70;
static const uintptr_t kSetVisibleAllFn  = 0x1062606f8;
typedef void* (*GetLocalPlayer_fn)(void* pm, short userId);
typedef void* (*GetVisual_fn)(void* character);
typedef void  (*SetVisibleAll_fn)(void* visual, bool visible);

static void set_visual_visible(intptr_t slide, void* visual, bool visible) {
    if (!visual) return;
    ((SetVisibleAll_fn)(kSetVisibleAllFn + (uintptr_t)slide))(visual, visible);
}

// The controlled character's ls::Visual*, or null if not resolvable yet.
static void* controlled_visual(intptr_t slide) {
    void* pm = (void*)g_player_manager;
    if (!pm) return nullptr;
    void* ch = ((GetLocalPlayer_fn)(kGetLocalPlayerFn + (uintptr_t)slide))(pm, (short)g_user_id);
    if (!ch) return nullptr;
    return ((GetVisual_fn)(kCharGetVisualFn + (uintptr_t)slide))(ch);
}

// Hide the controlled character each frame; when the player swaps, re-show the previously hidden
// visual first. Re-applied every frame (the visibility cull flag is recomputed by other systems).
// Honors g_fp_hide_model live: when it's turned off, the currently-hidden model is restored at once.
static void model_hide_tick(intptr_t slide) {
    static void* hiddenVisual = nullptr;
    if (!g_fp_hide_model) {
        if (hiddenVisual) { set_visual_visible(slide, hiddenVisual, true); hiddenVisual = nullptr; }
        return;
    }
    void* v = controlled_visual(slide);
    if (v != hiddenVisual) {
        if (hiddenVisual) set_visual_visible(slide, hiddenVisual, true);  // restore previous
        hiddenVisual = v;
    }
    if (v) set_visual_visible(slide, v, false);
}

// Per-frame camera-update hook — runs the model-hide on the game thread (in sync with the ECS).
extern "C" void on_camera_update(void* x0, void* x1, void* x2) {
    (void)x0; (void)x1; (void)x2;
    if (g_fp_active) model_hide_tick(g_slide);
}
__attribute__((naked)) static void camupd_entry() {
    __asm__ volatile(CAM_TRAMPOLINE("_on_camera_update", "_g_camupd_gateway"));
}

// Continuous first-person pitch driver. OnInputEvent only fires on discrete stick events, so it
// can't produce smooth motion while the stick is held. This ~60 fps loop reads the live right-stick
// Y directly from the connected controller (GameController framework) and drives the pitch curve
// continuously whenever first-person is engaged. The input hook still suppresses the zoom action.
static void run_pitch_loop() {
    [NSThread detachNewThreadWithBlock:^{
        const float kDeadzone = 0.15f;   // ignore tiny stick noise
        const float kRate     = 0.9f;    // degrees per unit stick per tick (~54°/s at full)
        while (true) {
            if (g_fp_active) {
                float y = 0.0f;  // strongest right-stick Y across connected controllers
                for (GCController* c in [GCController controllers]) {
                    GCExtendedGamepad* gp = c.extendedGamepad;
                    if (!gp) continue;
                    float v = gp.rightThumbstick.yAxis.value;
                    if (fabsf(v) > fabsf(y)) y = v;
                }
                if (fabsf(y) > kDeadzone) {
                    float dir = g_fp_invert ? +1.0f : -1.0f;  // stick up (y>0) => look up => flatter
                    g_fp_pitch = fminf(kFpPitchMax, fmaxf(kFpPitchMin,
                                       g_fp_pitch + dir * y * g_fp_speed * kRate));
                    fp_write_pitch(g_fp_pitch);
                }
            }
            [NSThread sleepForTimeInterval:1.0 / 60.0];
        }
    }];
}

void run_patcher() {
    [NSThread detachNewThreadWithBlock:^{
        bool applied = false;
        while (true) {
            // Re-read config.toml every tick so edits apply live, without restarting.
            Config cfg = load_config();
            if (apply_value_tweaks(cfg) && !applied) {
                applied = true;
                log_line("Camera tweaks applied.");
            }
            [NSThread sleepForTimeInterval:applied ? 2.0 : 1.0];
        }
    }];
}

} // namespace bg3zoom

// Runs when the dylib is loaded via DYLD_INSERT_LIBRARIES.
__attribute__((constructor))
static void bg3zoom_init() {
    using namespace bg3zoom;

    Config cfg = load_config();
    if (cfg.first_person)
        log_line("BG3MacCameraTweaks 0.5  first_person=on  fp_zoom=%.2f..%.2f pitch_speed=%.1f invert=%s",
                 cfg.fp_min_zoom, cfg.fp_max_zoom, cfg.fp_pitch_speed, cfg.fp_invert_pitch ? "yes" : "no");
    else
        log_line("BG3MacCameraTweaks 0.5  max_zoom=%.1f min_zoom=%s(%.1f) unlock_pitch=%s(%.1f)",
                 cfg.max_zoom,
                 cfg.min_zoom_enable ? "on" : "off", cfg.min_zoom,
                 cfg.unlock_pitch ? "on" : "off", cfg.pitch_deg);

    ImageInfo bg3 = find_main_executable();
    if (!bg3.valid) { log_line("ERROR: main executable not found."); return; }
    g_slide = bg3.slide;
    log_line("Host: %s (slide 0x%lx)", bg3.path ? bg3.path : "?", (unsigned long)bg3.slide);

    // First-person hooks (installed once at load — toggling first_person needs a game restart):
    //  - input hook suppresses the zoom so the right stick can drive pitch;
    //  - camera-bind hook captures the PlayerManager + user id (who is controlled);
    //  - per-frame camera-update hook hides the controlled model on the game thread.
    if (cfg.first_person) {
        cam_install_detour(kCameraOnInputStatic, cam_entry, &g_cam_gateway);
        cam_install_detour(kSetCameraTargetStatic, pmgr_entry, &g_pmgr_gateway);
        cam_install_detour(kCameraUpdateStatic, camupd_entry, &g_camupd_gateway);
    }

    run_pitch_loop();
    run_patcher();
}
