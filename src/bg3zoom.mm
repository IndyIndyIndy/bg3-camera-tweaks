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
#include <ctime>

namespace bg3zoom {

// --- Logging ---------------------------------------------------------------

static FILE* g_log = nullptr;
static pthread_mutex_t g_log_mtx = PTHREAD_MUTEX_INITIALIZER;

static const char* log_path() {
    static char path[1024];
    const char* home = getenv("HOME");
    snprintf(path, sizeof(path), "%s/Library/Logs/BG3MacZoom.log", home ? home : "/tmp");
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

// Whether first-person ZOOM-PINNING should run. Kept DISABLED on purpose: pinning max_zoom to a
// tiny value defeats BG3's camera-collision (camera can't push out of geometry) and the screen
// goes black. First-person instead keeps the normal zoom range and repurposes the vertical stick
// to drive pitch (see g_fp_active / on_camera_input); use a low min_zoom for a close view.
static bool first_person_should_engage(const Config& cfg) {
    (void)cfg;
    return false;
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

    // RE poke tool: write one arbitrary config field so we can locate camera fields in game.
    if (cfg.poke_offset >= 0 && cfg.poke_offset + 4 <= 0x1000) {
        float* f = (float*)(config_root + (size_t)cfg.poke_offset);
        static int lastOff = -1; static float lastVal = 0;
        if (cfg.poke_offset != lastOff || cfg.poke_value != lastVal) {
            log_line("POKE +0x%03x: %.4f -> %.4f", cfg.poke_offset, (double)*f, (double)cfg.poke_value);
            lastOff = cfg.poke_offset; lastVal = cfg.poke_value;
        }
        *f = cfg.poke_value;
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

    // Mirror first-person config into the shared state the input hook reads. Seed the driven pitch
    // from the vanilla exploration angle on first engage; reset the seed when the flag turns off.
    g_fp_active = cfg.first_person;
    g_fp_speed  = fminf(10.0f, fmaxf(0.05f, cfg.fp_pitch_speed));
    g_fp_invert = cfg.fp_invert_pitch;
    if (cfg.first_person) {
        if (!g_fp_pitch_init) {
            g_fp_pitch = fminf(kFpPitchMax, fmaxf(kFpPitchMin, g_orig[0].pitch[0]));
            g_fp_pitch_init = true;
        }
    } else {
        g_fp_pitch_init = false;
    }

    float maxTarget   = fminf(200.0f, fmaxf(1.0f, cfg.max_zoom));
    float pitchTarget = fminf(89.0f, fmaxf(1.0f, cfg.pitch_deg));

    // First-person: pin the camera at a fixed close distance (max == min) so it can't be zoomed
    // out. Clamp away from 0 to avoid degenerate camera behaviour. Pitch is left at vanilla here
    // (the controller/engine drives it; free vertical look is Task 3).
    bool fp = first_person_should_engage(cfg);
    float fpDist = fminf(20.0f, fmaxf(0.05f, cfg.fp_distance));

    bool wrote = false;
    for (size_t i = 0; i < kNumSub; i++) {
        uintptr_t sub = config_root + kSubblocks[i];

        wrote |= set_field(sub + kMaxZoomOff, fp ? fpDist : maxTarget, "max zoom", kSubblocks[i]);

        if (fp) {
            wrote |= set_field(sub + kMinZoomOff, fpDist, "fp min zoom", kSubblocks[i]);
        } else {
            float minTarget = cfg.min_zoom_enable ? cfg.min_zoom : g_orig[i].minz;
            if (minTarget > 0.0f && minTarget < maxTarget)
                wrote |= set_field(sub + kMinZoomOff, minTarget, "min zoom", kSubblocks[i]);
        }

        // In first-person the input hook drives the exploration pitch every frame; don't fight it
        // here (also avoids log spam). Other sub-blocks and the non-FP path stay as before.
        if (!(g_fp_active && i == 0)) {
            for (size_t j = 0; j < 4; j++) {
                float t = (cfg.unlock_pitch && !fp) ? pitchTarget : g_orig[i].pitch[j];
                wrote |= set_field(sub + kPitchCurveOff[j], t, "pitch", kSubblocks[i]);
            }
            for (size_t j = 0; j < 2; j++) {
                float t = (cfg.unlock_pitch && !fp) ? fminf(g_orig[i].plimit[j], pitchTarget) : g_orig[i].plimit[j];
                wrote |= set_field(sub + kPitchFlatLimitOff[j], t, "pitch limit", kSubblocks[i]);
            }
        }
    }
    return wrote;
}

// Diagnostic (env BG3ZOOM_DUMP=1): dump the camera config object as offset:value so we can
// locate the controller-camera fields (target-height, distances) and any collision/culling
// toggle. Dumps finite floats and 0/1 byte flags across a window; also snapshots the same
// window so a second run can be diffed (values that change identify live/current fields).
static void dump_camera_config(uintptr_t root) {
    const size_t kWindow = 0xE00;  // covers past the special sub-block (0xc80)
    log_line("=== CAMERA CONFIG DUMP @ 0x%lx (offset: value) ===", root);
    for (size_t off = 0; off + 4 <= kWindow; off += 4) {
        float v = 0; if (!safe_read(root + off, &v, 4)) continue;
        if (v == 0.0f) continue;
        if (!(v > -1e6f && v < 1e6f)) continue;   // finite, plausible
        // flag which known sub-block (if any) this offset falls in, for orientation
        const char* blk = "";
        if (off >= 0x7c4 && off < 0x958) blk = " [expl]";
        else if (off >= 0x958 && off < 0xc80) blk = " [combat]";
        else if (off >= 0xc80) blk = " [special]";
        log_line("  +0x%03zx = %.4f%s", off, (double)v, blk);
    }
    log_line("=== END DUMP ===");
}

// --- camera-value locator (diagnostic diff-scanner) -----------------------------------------
// Finds the live camera value(s) the player moves. Crash-proof: never dereferences a stored raw
// pointer (regions get freed between snapshots). Baseline copies each writable region's bytes;
// each diff re-reads regions via mach_vm_read_overwrite (returns an error instead of faulting on
// a freed region) and keeps the offsets that changed/stayed. After the first diff we hold a small
// candidate list; further diffs re-read only those (still via the safe region-bulk path).
struct Cand { uintptr_t addr; float val; };
struct Region { uintptr_t start; size_t size; std::vector<uint8_t> snap; };
static std::vector<Region> g_scan_regions;   // held only between baseline and the first diff
static std::vector<Cand>   g_scan_cands;

// Bulk-read [start,size) into buf (resized). False if the region is no longer fully readable.
static bool read_region(uintptr_t start, size_t size, std::vector<uint8_t>& buf) {
    buf.resize(size);
    mach_vm_size_t got = 0;
    kern_return_t kr = mach_vm_read_overwrite(mach_task_self(), start, size,
                                              (mach_vm_address_t)buf.data(), &got);
    if (kr != KERN_SUCCESS || got < size) return false;
    return true;
}

static void camera_scan(int cmd, float lo, float hi, float delta) {
    const mach_vm_size_t kMaxRegion = 64ull << 20;      // skip giant asset arenas
    const size_t kMaxTotal = 1200ull << 20;             // cap baseline snapshot memory (~1.2GB)

    if (cmd == 1) {
        g_scan_regions.clear(); g_scan_cands.clear();
        mach_vm_address_t addr = 0; size_t total = 0;
        while (total < kMaxTotal) {
            mach_vm_size_t size = 0; vm_region_basic_info_data_64_t info;
            mach_msg_type_number_t cnt = VM_REGION_BASIC_INFO_COUNT_64; mach_port_t obj;
            if (mach_vm_region(mach_task_self(), &addr, &size, VM_REGION_BASIC_INFO_64,
                               (vm_region_info_t)&info, &cnt, &obj) != KERN_SUCCESS) break;
            uintptr_t start = (uintptr_t)addr; addr += size;
            if (!(info.protection & VM_PROT_WRITE) || !(info.protection & VM_PROT_READ)) continue;
            if (size < 0x1000 || size > kMaxRegion) continue;
            Region r; r.start = start; r.size = (size_t)size;
            if (!read_region(start, r.size, r.snap)) continue;
            total += r.size;
            g_scan_regions.push_back(std::move(r));
        }
        log_line("SCAN baseline: %zu regions, %zu MB%s", g_scan_regions.size(), total >> 20,
                 total >= kMaxTotal ? " (CAP hit)" : "");
        return;
    }
    if (cmd != 2 && cmd != 3) return;

    std::vector<Cand> keep;
    std::vector<uint8_t> buf;
    if (!g_scan_regions.empty()) {
        // First diff: compare each region snapshot against a fresh bulk read.
        for (auto& r : g_scan_regions) {
            if (!read_region(r.start, r.size, buf)) continue;   // region gone — skip, no crash
            size_t n = r.size & ~size_t(3);
            for (size_t o = 0; o + 4 <= n; o += 4) {
                float cur, old; memcpy(&cur, buf.data() + o, 4); memcpy(&old, r.snap.data() + o, 4);
                if (!(cur >= lo && cur <= hi) || cur == 0.0f) continue;
                bool changed = fabsf(cur - old) >= delta;
                if ((cmd == 2) == changed) keep.push_back({ r.start + o, cur });
            }
        }
        // Anti-collapse: if nothing matched, keep the snapshot and let the user retry (they
        // likely hadn't moved yet, or delta is too high). Never destroy the baseline on 0.
        if (keep.empty()) { log_line("SCAN %s: 0 matched — baseline kept, retry (rotate more / lower scan_delta)",
                                     cmd == 2 ? "changed" : "unchanged"); return; }
        g_scan_regions.clear();   // free the big snapshot; from now on we track candidates
    } else {
        // Later diffs: re-read each candidate (safe, per-candidate).
        for (auto& c : g_scan_cands) {
            float cur; if (!safe_read(c.addr, &cur, 4)) continue;
            if (!(cur >= lo && cur <= hi)) continue;
            bool changed = fabsf(cur - c.val) >= delta;
            if ((cmd == 2) == changed) keep.push_back({ c.addr, cur });
        }
        // Anti-collapse: a mistimed step (no movement) would zero the set irreversibly — skip it.
        if (keep.empty()) { log_line("SCAN %s: 0 matched — set kept, retry (rotate more / lower scan_delta)",
                                     cmd == 2 ? "changed" : "unchanged"); return; }
    }
    g_scan_cands.swap(keep);
    log_line("SCAN %s: %zu candidates remain", cmd == 2 ? "changed" : "unchanged", g_scan_cands.size());
    if (g_scan_cands.size() <= 64)
        for (auto& c : g_scan_cands) log_line("   0x%lx = %.4f", (unsigned long)c.addr, (double)c.val);
}

// --- minimal arm64 inline hook (ported from the BG3HueSync injector) -------------------------
// Hook target: ecl::CameraSystem::OnInputEvent(EntityRef const&, ls::InputEvent const&) — where
// input becomes camera actions (zoom/rotate). Member fn: x0=this, x1=&EntityRef, x2=&InputEvent.
// Static (preferred-base) address from the binary's symbol table.
static const uintptr_t kCameraOnInputStatic = 0x10332b12c;
extern "C" uint8_t* g_cam_gateway = nullptr;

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

// Input hook. In first-person it redirects the right stick's vertical zoom (event 0x68 up /
// 0x69 down) to camera pitch and suppresses the zoom. Otherwise (or for other events) it just
// observes — a throttled dump used to identify events while reverse-engineering.
//   Event layout (reverse-engineered): +0x00 event id, +0x08/+0x0c stick magnitude (duplicated),
//   +0x14/+0x18 a second magnitude pair. Zoom in/out = 0x68/0x69, yaw left/right = 0x6c/0x6b.
extern "C" void on_camera_input(void* self, void* entref, void* evt) {
    (void)self; (void)entref;
    if (!evt) return;

    if (g_fp_active) {
        uint32_t id = 0;
        if (safe_read((uintptr_t)evt, &id, 4) && (id == 0x68 || id == 0x69)) {
            // Zoom is repurposed to pitch (driven continuously by run_pitch_loop). Suppress the
            // zoom action by zeroing both magnitude pairs in the event before the original runs.
            *(float*)((uint8_t*)evt + 0x08) = 0.0f;
            *(float*)((uint8_t*)evt + 0x0c) = 0.0f;
            *(float*)((uint8_t*)evt + 0x14) = 0.0f;
            *(float*)((uint8_t*)evt + 0x18) = 0.0f;
        }
        return;  // in first-person, don't spend cycles on observe logging
    }

    static int n = 0;
    if ((n++ % 8) != 0) return;
    uint32_t w[8];
    if (!safe_read((uintptr_t)evt, w, sizeof w)) return;
    float v08, v14; memcpy(&v08, &w[2], 4); memcpy(&v14, &w[5], 4);
    time_t t = time(nullptr); struct tm tm; localtime_r(&t, &tm);
    log_line("%02d:%02d:%02d CAMINPUT id=0x%02x val=%.3f (+14=%.3f)",
             tm.tm_hour, tm.tm_min, tm.tm_sec, w[0], (double)v08, (double)v14);
}
__attribute__((naked)) static void cam_entry() {
    __asm__ volatile(CAM_TRAMPOLINE("_on_camera_input", "_g_cam_gateway"));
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
                int nctl = 0;
                for (GCController* c in [GCController controllers]) {
                    nctl++;
                    GCExtendedGamepad* gp = c.extendedGamepad;
                    if (!gp) continue;
                    float v = gp.rightThumbstick.yAxis.value;
                    if (fabsf(v) > fabsf(y)) y = v;
                }
                static int diag = 0;
                if ((diag++ % 60) == 0)
                    log_line("PITCHLOOP: controllers=%d rightStickY=%.3f pitch=%.1f", nctl, (double)y, (double)g_fp_pitch);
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
        bool dumped = false;
        int lastScan = 0;
        const bool dump = getenv("BG3ZOOM_DUMP") != nullptr;
        while (true) {
            // Re-read config.toml every tick so edits apply live, without restarting.
            Config cfg = load_config();
            if (apply_value_tweaks(cfg) && !applied) {
                applied = true;
                log_line("Camera tweaks applied.");
            }
            if (dump && applied && !dumped) {
                ImageInfo bg3 = find_main_executable();
                uintptr_t root = bg3.valid ? resolve_config_root(bg3.slide) : 0;
                if (root) { dump_camera_config(root); dumped = true; }
            }
            // Camera-value locator: run a scan step whenever `scan` changes to a new command.
            // Simple stepping (each new value triggers once): 1 = baseline; a positive number
            // (2,3,4,...) = "changed" (use after MOVING the camera); a negative number (-2,-3,...)
            // = "unchanged" (use after HOLDING perfectly still). Pitch survives both.
            if (cfg.scan != lastScan) {
                lastScan = cfg.scan;
                if (cfg.scan == 1)      camera_scan(1, cfg.scan_lo, cfg.scan_hi, cfg.scan_delta);
                else if (cfg.scan >= 2) camera_scan(2, cfg.scan_lo, cfg.scan_hi, cfg.scan_delta);
                else if (cfg.scan <= -2) camera_scan(3, cfg.scan_lo, cfg.scan_hi, cfg.scan_delta);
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
    log_line("BG3MacZoom 0.3  max_zoom=%.1f min_zoom=%s(%.1f) unlock_pitch=%s(%.1f)",
             cfg.max_zoom,
             cfg.min_zoom_enable ? "on" : "off", cfg.min_zoom,
             cfg.unlock_pitch ? "on" : "off", cfg.pitch_deg);

    ImageInfo bg3 = find_main_executable();
    if (!bg3.valid) { log_line("ERROR: main executable not found."); return; }
    log_line("Host: %s (slide 0x%lx)", bg3.path ? bg3.path : "?", (unsigned long)bg3.slide);

    // Camera input hook: drives pitch from the right stick in first-person (or observes, env-gated,
    // during RE). Installed once at load — enabling first_person needs a game restart.
    if (cfg.first_person || getenv("BG3ZOOM_CAMHOOK"))
        cam_install_detour(kCameraOnInputStatic, cam_entry, &g_cam_gateway);

    run_pitch_loop();
    run_patcher();
}
