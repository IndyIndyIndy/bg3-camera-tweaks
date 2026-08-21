#import "bg3zoom.h"
#import "config.h"
#import <Foundation/Foundation.h>
#import <GameController/GameController.h>
#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/runtime.h>
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <strings.h>
#include <pthread.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <sys/mman.h>
#include <libkern/OSCacheControl.h>
#include <errno.h>
#include <unistd.h>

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
// Camera target-offset pairs {lateral @ +0x64/+0x70, vertical @ +0x68/+0x74}; the vertical (2nd)
// component is the eye-height raise. (+0x64/+0x70 shift sideways — not what we want.)
static const size_t    kHeightDefOff        = 0x68;   // default camera target vertical offset
static const size_t    kHeightCtrlOff       = 0x74;   // controller camera target vertical offset
static const size_t    kLatDefOff           = 0x64;   // default camera target lateral offset (over-the-shoulder)
static const size_t    kLatCtrlOff          = 0x70;   // controller camera target lateral offset
// FOV lives in the config sub-block as a zoom-interpolated pair per device: +0x84/+0x88 (mouse/kbd)
// and +0x8c/+0x90 (controller). Setting all four to the same value forces a constant FOV that the
// engine applies natively (consistent frustum — unlike writing the CameraComponent field directly).
static const size_t    kFovOff[4] = {0x84, 0x88, 0x8c, 0x90};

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
static inline float clampf(float v, float lo, float hi) { return v < lo ? lo : (v > hi ? hi : v); }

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

// Lighter "is this still our live config object" check using ONLY invariant fields we never write
// (+0x50 ~= 0.30, +0x58 ~= 50). Unlike looks_like_config it stays true after we patch the zoom
// fields (first-person sets max zoom < 5, which the full signature would reject). Used for the
// cache-validity check and the per-frame "world ready" gate.
static bool config_root_live(uintptr_t root) {
    if (root < 0x100000 || root > 0x7fffffffffffULL) return false;
    float a50 = 0, b50 = 0, a58 = 0;
    if (!safe_read(root + 0x7c4 + 0x50, &a50, 4)) return false;
    if (!safe_read(root + 0x958 + 0x50, &b50, 4)) return false;
    if (!safe_read(root + 0x7c4 + 0x58, &a58, 4)) return false;
    return approx(a50, 0.30f, 0.05f) && approx(b50, 0.30f, 0.05f) && approx(a58, 50.0f, 5.0f);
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
    if (g_config_root && config_root_live(g_config_root)) return g_config_root;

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
static struct { float maxz, minz, pitch[4], plimit[2], hdef, hctrl, latdef, latctrl, fov[4]; } g_orig[kNumSub];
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

// --- camera mode state ---------------------------------------------------------------------
// Each input device (controller / mouse+keyboard) cycles through a configurable list of camera modes
// (switchable_modes, e.g. normal,third_person,first_person). BG3 switches the active device live (read
// via kControllerActiveGlobal). A runtime toggle advances the active device to the NEXT mode in the
// cycle: R3 double-tap for the pad, a configurable key for KBM. Each device starts on its configured
// default (controller_default_mode / kbm_default_mode). third_person and first_person share the same
// look+WASD machinery; they differ in camera distance (tp_* vs fp_*) and model hiding (first_person).
static const int kMaxCycle = 3;
static volatile int g_cycle[kMaxCycle] = {CAM_NORMAL, CAM_THIRD_PERSON, CAM_FIRST_PERSON};  // the mode ring
static volatile int g_cycle_count = 3;
static volatile int g_mode_idx_controller = 0;   // controller's current index into g_cycle
static volatile int g_mode_idx_kbm        = 0;   // mouse/keyboard's current index into g_cycle
static volatile int g_key_normal = 0, g_key_third_person = 0, g_key_first_person = 0;  // direct-mode keys (0 = unbound)
static volatile int g_kbm_toggle_key      = 50;  // physical keyCode of the KBM cycle key (cfg.kbm_toggle_key)
// A UI panel opened by a menu hotkey (inventory/journal/…) frees the cursor. BG3 exposes no readable
// "panel open" flag, so we track it from the hotkeys the player presses: g_open_menu holds which
// menu key is currently open (0 = none). Same key again, or Esc, closes; a different menu key switches.
static volatile int g_open_menu = 0;
static volatile bool g_tactical_on = false;  // BG3 tactical camera toggled on → fall back to native cam
static int g_menu_keys[16] = {34, 35, 4, 38, 40, 37, 11, 45, 46, 48};  // keyCodes of the panel hotkeys
static volatile int g_menu_key_count = 10;
static bool is_menu_key(int kc) { for (int i = 0; i < g_menu_key_count; i++) if (g_menu_keys[i] == kc) return true; return false; }

// Map a BG3 input-config key name (as written in inputconfig_pN.json, e.g. "i", "6", "tab") to its
// macOS physical keyCode. Returns -1 if unrecognised (e.g. keypad "kp_6").
static int bg3_key_to_code(const char* s) {
    if (!s || !s[0]) return -1;
    if (!s[1]) {  // single character: letter or digit
        char c = s[0]; if (c >= 'A' && c <= 'Z') c += 32;
        static const int L[26] = {0,11,8,2,14,3,5,4,34,38,40,37,46,45,31,35,12,15,1,17,32,9,13,7,16,6};
        static const int D[10] = {29,18,19,20,21,23,22,26,28,25};
        if (c >= 'a' && c <= 'z') return L[c - 'a'];
        if (c >= '0' && c <= '9') return D[c - '0'];
        return -1;
    }
    if (!strcasecmp(s, "tab")) return 48;
    if (!strcasecmp(s, "space")) return 49;
    if (!strcasecmp(s, "escape") || !strcasecmp(s, "esc")) return 53;
    if ((s[0] == 'f' || s[0] == 'F') && s[1]) {
        int n = atoi(s + 1);
        static const int F[12] = {122,120,99,118,96,97,98,100,101,109,103,111};
        if (n >= 1 && n <= 12) return F[n - 1];
    }
    return -1;
}

// The keyCode currently bound to `action`, read from BG3's input config (`buf`); `def` if not rebound.
static int action_key(const char* buf, const char* action, int def) {
    char pat[64]; snprintf(pat, sizeof(pat), "\"%s\"", action);
    const char* p = strstr(buf, pat);
    if (!p) return def;                                // not rebound → stock default
    const char* end = strchr(p, ']');
    const char* k = strstr(p, "\"key:");               // first "key:NAME" binding in this action's array
    if (!k || (end && k >= end)) return def;
    k += 5; char tok[32]; int i = 0;
    while (k[i] && k[i] != '"' && i < 31) { tok[i] = k[i]; i++; }
    tok[i] = 0;
    int c = bg3_key_to_code(tok);
    return c >= 0 ? c : def;
}

static volatile int g_tactical_key = 31;   // keyCode that toggles BG3's tactical camera (default 'o')

// Populate the panel-hotkey set (and the tactical-camera key) from BG3's OWN keybindings, read live
// from inputconfig_p1.json (a small JSON of the player's REBOUND actions; absent entries keep the
// stock default). So the cursor-freeing hotkeys follow whatever the player set in-game, automatically.
static void read_input_config() {
    static const struct { const char* action; int def; } kMenuActions[] = {
        {"ToggleInventory", 34},           // i  (confirmed from inputconfig)
        {"ToggleInspiration", 35},         // p
        {"UIToggleAlchemy", 4},            // h
        {"ToggleJournal", 38},             // j
        {"ToggleSpells", 40},              // k  (spellbook)
        {"ToggleReactions", 37},           // l
        {"UIToggleTadpolePowers", 11},     // b  (illithid)
        {"ToggleCharacterOverview", 45},   // n  (character sheet)
        {"ToggleMap", 46},                 // m
        {"TogglePartyCharacterView", 48},  // tab (party)
    };
    char buf[8192]; buf[0] = 0;
    const char* home = getenv("HOME");
    if (home) {
        char path[1024];
        snprintf(path, sizeof(path),
                 "%s/Documents/Larian Studios/Baldur's Gate 3/PlayerProfiles/Public/inputconfig_p1.json", home);
        FILE* f = fopen(path, "r");
        if (f) { size_t n = fread(buf, 1, sizeof(buf) - 1, f); buf[n] = 0; fclose(f); }
    }
    int keys[16]; int nk = 0;
    auto add = [&](int kc) { if (kc < 0) return; for (int i = 0; i < nk; i++) if (keys[i] == kc) return; if (nk < 16) keys[nk++] = kc; };
    for (auto& a : kMenuActions) add(action_key(buf, a.action, a.def));
    for (int i = 0; i < nk; i++) g_menu_keys[i] = keys[i];
    g_menu_key_count = nk;
    g_tactical_key = action_key(buf, "ToggleTacticalCamera", 31);
    static char lastlog[160] = {0}; char cur[160]; int q = 0;
    for (int i = 0; i < nk && q < 130; i++) q += snprintf(cur + q, sizeof(cur) - q, "%d ", keys[i]);
    q += snprintf(cur + q, sizeof(cur) - q, "| tac=%d", g_tactical_key);
    if (strcmp(cur, lastlog)) { strncpy(lastlog, cur, sizeof(lastlog) - 1); log_line("menu keys (from BG3 bindings): %s", cur); }
}
static volatile bool  g_fp_look            = false;   // controller stick-look active this frame (input hook gate)
static volatile float g_fp_pitch      = 20.0f;  // current driven vertical angle, degrees
// Per-mode look sensitivity (config storage).
static volatile float g_fp_speed = 1.0f, g_fp_yaw_speed = 1.0f; static volatile bool g_fp_invert = false;
static volatile float g_tp_speed = 1.0f, g_tp_yaw_speed = 1.0f; static volatile bool g_tp_invert = false;
static volatile float g_tp_view_dist = 3.5f;    // third-person camera distance (≈ tp_max_zoom); pick-ray offset uses it
static volatile float g_expl_min = 3.5f;        // last applied exploration min zoom (for the normal-return pulse)
static volatile int   g_zoom_pulse = 0;         // frames left of the "zoom out on returning to normal" pulse
static volatile float g_nrm_return_zoom = 15.0f;  // distance to snap out to when cycling back to normal (0 = off)
static volatile bool  g_fp_hide_model = true;   // cfg.fp_hide_model (live-toggleable)
// Look pitch clamp per mode (degrees; negative = up), and the active pair set per frame.
static volatile float g_fp_pitch_min = -60.0f, g_fp_pitch_max = 75.0f;
static volatile float g_tp_pitch_min = -60.0f, g_tp_pitch_max = 75.0f;
static volatile float g_pitch_min = -60.0f, g_pitch_max = 75.0f;
// Active look sensitivity for the current mode (set per frame from the mode above).
static volatile float g_look_speed = 1.0f, g_look_yaw = 1.0f; static volatile bool g_look_invert = false;
static volatile bool  g_look_invert_yaw = false;   // active horizontal-invert for the current mode
// Input fine-tuning + toggle/pulse extras (from cfg; defaults = current behaviour).
static volatile float g_mouse_sens = 1.0f, g_ctrl_look = 1.0f, g_ctrl_deadzone = 0.15f;
static volatile float g_look_smoothing = 0.0f;      // 0 = instant; →1 = smoother/laggier
static volatile float g_yaw_target = 0.0f, g_yaw_applied = 0.0f, g_pitch_applied = 0.0f;  // eased look state
static volatile bool  g_ctrl_toggle_double = true;
static volatile int   g_zoom_out_hold = 45;
static volatile bool  g_fp_invert_yaw = false, g_tp_invert_yaw = false;
static volatile bool  g_fp_seed       = false;  // seed g_fp_pitch from the live angle on next drive
// Normal-mode manual vertical tilt (hold key + mouse drag). Runs only in normal mode when enabled.
static volatile bool  g_nrm_free_pitch = false; // cfg.nrm_free_pitch
static volatile int   g_nrm_pitch_key  = 17;    // cfg.nrm_pitch_key (keyCode held to drag-tilt; 't')
static volatile bool  g_nrm_pitch_hold = false; // the tilt key is currently held (set by the input monitor)
static volatile float g_nrm_pitch      = 30.0f; // current manual normal-mode pitch (degrees)
static volatile bool  g_nrm_pitch_seed = false; // seed g_nrm_pitch from the live angle on next drive
static volatile bool  g_nrm_tilted     = false; // user has tilted → keep holding the angle each frame
// Free-mouse hold (fp/tp): while held, release the aim lock so the OS cursor moves freely (click
// containers / hotbar) and the camera holds — same as the menu-open cursor-free state, but manual.
static volatile int   g_free_mouse_key = 58;    // cfg.free_mouse_key (keyCode held; 58 = left Option)
static volatile bool  g_free_mouse_toggle = false; // cfg.free_mouse_toggle (false = hold, true = toggle)
static volatile bool  g_free_mouse_wasd_exit = true; // cfg.free_mouse_wasd_exit (WASD re-locks the cursor)
static volatile bool  g_free_mouse     = false; // free-mouse active (held, or toggled on)
static volatile bool  g_free_mouse_allowed = false; // only settable in a KBM first/third-person mode

// Mouse/keyboard first-person (captured FPS look). Deltas are accumulated by an NSEvent monitor on
// the main thread and consumed each frame; when engaged we hide+decouple the cursor.
static volatile double g_mouse_dx = 0.0, g_mouse_dy = 0.0;  // accumulated mouse deltas since last consume
static volatile bool   g_mouse_capture_want = false;         // NSEvent monitor accumulates only when true (KBM)
static volatile bool   g_reticle_want       = false;         // show the crosshair reticle (KBM or controller)
static volatile bool   g_ctrl_ui_open       = false;         // controller radial/panel open (R2 → open, B → close)
static volatile bool   g_crosshair          = true;          // show the centre-locked cursor as an aim reticle
static volatile bool   g_app_active          = true;          // false when the game is not the focused app (alt-tabbed)
static const float kMouseYawScale   = 0.15f;  // degrees per mouse pixel (× the mode's yaw speed)
static const float kMousePitchScale = 0.15f;  // degrees per mouse pixel (× the mode's pitch speed)

static const uintptr_t kControllerActiveGlobal = 0x108b25d70;  // byte: nonzero = controller is active input

// WASD movement (KBM first-person). BG3's direct (left-stick) move is gated on controller mode; we
// NOP that one check and feed a scripted stick vector into the config object, which the engine
// rotates camera-relative and turns into real, steered, networked movement. See tools/re_notes.md.
static const uintptr_t kMoveGateNopStatic = 0x103444548;  // the cbz controller gate in MoveController::CanExecute
static const size_t kMoveRouteOff  = 0xe98;   // config u8: route CanExecute/Update through the scripted-input branch
static const size_t kMoveEnableOff = 0x139c;  // config u8: use scripted stick input instead of hardware
static const size_t kMoveAxisXOff  = 0x1394;  // config f32: scripted stick X
static const size_t kMoveAxisYOff  = 0x1398;  // config f32: scripted stick Y
static volatile int g_wasd = 0;               // bitmask: 1=W 2=A 4=S 8=D (physical keyCodes 13/0/1/2)

// Click-to-move: BG3 walks the character to a clicked world position. In fp/tp we usually move with
// WASD, so it's disabled by default (per mode). We conditionally skip ecl::CharacterTask_MoveTo's
// input handler so the move task never gets a target; interaction with objects (other tasks) stays.
static const uintptr_t kMoveToInputStatic = 0x103449124;  // ecl::CharacterTask_MoveTo::OnInputEvent
extern "C" uint8_t* g_moveto_gateway = nullptr;
static volatile bool g_fp_click_move = false, g_tp_click_move = false;  // from cfg
static volatile bool g_block_click_move = false;   // set per frame: in fp/tp with click-move disabled


// True when a controller is the active input device (BG3 flips this live when you use the mouse).
static bool controller_active(intptr_t slide) {
    uint8_t v = 0;
    if (!safe_read(kControllerActiveGlobal + (uintptr_t)slide, &v, 1)) return false;
    return v != 0;
}
// The effective camera mode for the given device = the mode at its current cycle index.
static int effective_mode(bool controllerMode) {
    int cnt = g_cycle_count;
    if (cnt < 1) return CAM_NORMAL;
    int idx = controllerMode ? g_mode_idx_controller : g_mode_idx_kbm;
    if (idx < 0 || idx >= cnt) idx = 0;
    return g_cycle[idx];
}
// Advance the given device to the next mode in the cycle (the runtime toggle).
static void cycle_advance(bool controllerMode) {
    if (g_tactical_on) return;   // while BG3's tactical camera is up, the mode-switch key does nothing
    int cnt = g_cycle_count;
    if (cnt < 1) return;
    if (controllerMode) g_mode_idx_controller = (g_mode_idx_controller + 1) % cnt;
    else                g_mode_idx_kbm        = (g_mode_idx_kbm + 1) % cnt;
}

// Jump the mouse/keyboard device straight to `mode` (a direct-mode key). No-op if the mode isn't in
// the switchable ring, or while the tactical camera is up (same guard as cycle_advance).
static void set_kbm_mode(int mode) {
    if (g_tactical_on) return;
    for (int i = 0; i < g_cycle_count; i++)
        if (g_cycle[i] == mode) { g_mode_idx_kbm = i; return; }
}

static void update_crosshair_from_cfg(const Config& cfg);   // defined with the crosshair code below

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
            g_orig[i].maxz = *(float*)(sub + kMaxZoomOff);
            g_orig[i].minz = *(float*)(sub + kMinZoomOff);
            for (size_t j = 0; j < 4; j++) g_orig[i].pitch[j] = *(float*)(sub + kPitchCurveOff[j]);
            for (size_t j = 0; j < 2; j++) g_orig[i].plimit[j] = *(float*)(sub + kPitchFlatLimitOff[j]);
            g_orig[i].hdef  = *(float*)(sub + kHeightDefOff);
            g_orig[i].hctrl = *(float*)(sub + kHeightCtrlOff);
            g_orig[i].latdef  = *(float*)(sub + kLatDefOff);
            g_orig[i].latctrl = *(float*)(sub + kLatCtrlOff);
            for (size_t j = 0; j < 4; j++) g_orig[i].fov[j] = *(float*)(sub + kFovOff[j]);
        }
        g_orig_captured = true;
    }

    // Live tuning (read every tick so config edits apply live). The per-device CURRENT mode index is
    // owned at runtime (R3 / key cycle) and only reset from cfg when the cycle definition changes.
    g_kbm_toggle_key = cfg.kbm_toggle_key;
    read_input_config();   // auto-read the panel hotkeys from BG3's own keybindings (live)
    {
        static int lastCycle[kMaxCycle] = {-1, -1, -1};
        static int lastCount = -1, lastDefC = -1, lastDefK = -1;
        bool changed = (cfg.switchable_count != lastCount)
                    || (cfg.controller_default_mode != lastDefC) || (cfg.kbm_default_mode != lastDefK);
        for (int i = 0; i < cfg.switchable_count && !changed; i++)
            if (cfg.switchable_modes[i] != lastCycle[i]) changed = true;
        if (changed) {
            int cnt = cfg.switchable_count > 0 ? cfg.switchable_count : 1;
            if (cnt > kMaxCycle) cnt = kMaxCycle;
            for (int i = 0; i < cnt; i++) g_cycle[i] = cfg.switchable_modes[i];
            g_cycle_count = cnt;
            // Start each device on its configured default (config.cpp guarantees it's in the cycle).
            int ic = 0, ik = 0;
            for (int i = 0; i < cnt; i++) { if (cfg.switchable_modes[i] == cfg.controller_default_mode) ic = i; }
            for (int i = 0; i < cnt; i++) { if (cfg.switchable_modes[i] == cfg.kbm_default_mode) ik = i; }
            g_mode_idx_controller = ic;
            g_mode_idx_kbm        = ik;
            for (int i = 0; i < kMaxCycle; i++) lastCycle[i] = i < cnt ? cfg.switchable_modes[i] : -1;
            lastCount = cnt; lastDefC = cfg.controller_default_mode; lastDefK = cfg.kbm_default_mode;
        }
    }
    g_fp_speed     = clampf(cfg.fp_pitch_speed, 0.05f, 30.0f);
    g_fp_yaw_speed = clampf(cfg.fp_yaw_speed, 0.05f, 10.0f);
    g_fp_invert    = cfg.fp_invert_pitch;
    g_fp_hide_model = cfg.fp_hide_model;
    g_fp_click_move = cfg.fp_click_move;
    g_tp_click_move = cfg.tp_click_move;
    g_crosshair    = cfg.crosshair;
    g_tp_speed     = clampf(cfg.tp_pitch_speed, 0.05f, 30.0f);
    g_tp_yaw_speed = clampf(cfg.tp_yaw_speed, 0.05f, 10.0f);
    g_tp_invert    = cfg.tp_invert_pitch;
    g_nrm_return_zoom = cfg.nrm_return_zoom;
    g_nrm_free_pitch = cfg.nrm_free_pitch;
    g_nrm_pitch_key  = cfg.nrm_pitch_key;
    g_free_mouse_key = cfg.free_mouse_key;
    // Reset the free-mouse state whenever hold/toggle changes (incl. first apply), so a live edit
    // between "hold" and "toggle" can't leave the cursor stuck free from the previous interpretation.
    static int lastFmToggle = -1;
    if (lastFmToggle != (int)cfg.free_mouse_toggle) { g_free_mouse = false; lastFmToggle = (int)cfg.free_mouse_toggle; }
    g_free_mouse_toggle = cfg.free_mouse_toggle;
    g_free_mouse_wasd_exit = cfg.free_mouse_wasd_exit;
    g_key_normal = cfg.key_normal; g_key_third_person = cfg.key_third_person; g_key_first_person = cfg.key_first_person;
    g_mouse_sens    = clampf(cfg.mouse_sensitivity, 0.05f, 20.0f);
    g_ctrl_look     = clampf(cfg.controller_look_speed, 0.05f, 20.0f);
    g_ctrl_deadzone = clampf(cfg.controller_deadzone, 0.0f, 0.9f);
    g_ctrl_toggle_double = cfg.controller_toggle_double;
    g_zoom_out_hold = cfg.zoom_out_hold > 0 ? cfg.zoom_out_hold : 45;
    g_fp_invert_yaw = cfg.fp_invert_yaw;
    g_tp_invert_yaw = cfg.tp_invert_yaw;
    g_look_smoothing = clampf(cfg.look_smoothing, 0.0f, 0.95f);
    // Pitch clamps (clamp to sane bounds; ensure min < max).
    g_fp_pitch_min = clampf(cfg.fp_pitch_min, -89.0f, 89.0f);
    g_fp_pitch_max = clampf(cfg.fp_pitch_max, g_fp_pitch_min + 1.0f, 89.0f);
    g_tp_pitch_min = clampf(cfg.tp_pitch_min, -89.0f, 89.0f);
    g_tp_pitch_max = clampf(cfg.tp_pitch_max, g_tp_pitch_min + 1.0f, 89.0f);
    update_crosshair_from_cfg(cfg);   // rebuild the reticle if its look changed

    int mode = effective_mode(controller_active(bg3.slide));

    // Precompute the exploration action-cam distance/eye-height for first/third person.
    float fpMax = clampf(cfg.fp_max_zoom, 0.2f, 50.0f);
    float fpMin = clampf(cfg.fp_min_zoom, 0.02f, fpMax - 0.05f);
    float tpMax = clampf(cfg.tp_max_zoom, 0.3f, 50.0f);
    float tpMin = clampf(cfg.tp_min_zoom, 0.05f, tpMax - 0.05f);
    g_tp_view_dist = tpMax;   // for the third-person pick-ray forward offset
    // normal-mode classic tweaks (0/false = keep vanilla).
    float nrmMax   = cfg.nrm_max_zoom > 0.0f ? fminf(200.0f, cfg.nrm_max_zoom) : 0.0f;
    float nrmMin   = cfg.nrm_min_zoom > 0.0f ? cfg.nrm_min_zoom : 0.0f;
    float nrmPitch = fminf(89.0f, fmaxf(1.0f, cfg.nrm_pitch));

    // Write each sub-block to a coherent state for the active mode. The exploration block (i==0)
    // carries first/third-person distance + eye height (pitch/yaw driven live via SetRotation, so no
    // pitch-curve write there); combat/special stay vanilla in those modes. In normal mode all blocks
    // get the classic zoom/pitch tweaks (or the captured vanilla values where a tweak is 0/false).
    bool wrote = false;
    for (size_t i = 0; i < kNumSub; i++) {
        uintptr_t sub = config_root + kSubblocks[i];
        bool exploration = (i == 0);
        float mx = g_orig[i].maxz, mn = g_orig[i].minz, raise = 0.0f, side = 0.0f, fovT = 0.0f;
        bool flatten = false;

        if (exploration && mode == CAM_FIRST_PERSON) { mx = fpMax; mn = fpMin; raise = fminf(3.0f, fmaxf(-1.0f, cfg.fp_eye_height)); if (cfg.fp_fov > 0.0f) fovT = fminf(120.0f, fmaxf(20.0f, cfg.fp_fov)); }
        else if (exploration && mode == CAM_THIRD_PERSON) { mx = tpMax; mn = tpMin; raise = fminf(3.0f, fmaxf(-1.0f, cfg.tp_eye_height)); side = fminf(4.0f, fmaxf(-4.0f, cfg.tp_side_offset)); if (cfg.tp_fov > 0.0f) fovT = fminf(120.0f, fmaxf(20.0f, cfg.tp_fov)); }
        else if (mode == CAM_NORMAL) {
            if (nrmMax > 0.0f) mx = nrmMax;
            if (nrmMin > 0.0f) mn = nrmMin;
            flatten = cfg.nrm_flatten;
            if (cfg.nrm_fov > 0.0f) fovT = clampf(cfg.nrm_fov, 20.0f, 120.0f);  // written on the exploration block below
        }
        // (else: combat/special in an action mode → keep vanilla g_orig values.)

        wrote |= set_field(sub + kMaxZoomOff, mx, "max zoom", kSubblocks[i]);
        if (mn > 0.0f && mn < mx) wrote |= set_field(sub + kMinZoomOff, mn, "min zoom", kSubblocks[i]);
        if (exploration) g_expl_min = (mn > 0.0f && mn < mx) ? mn : g_orig[i].minz;  // for the normal-return zoom pulse
        // Pitch curve: only normal-mode flatten writes it; action modes + non-flatten restore vanilla.
        for (size_t j = 0; j < 4; j++)
            wrote |= set_field(sub + kPitchCurveOff[j], flatten ? nrmPitch : g_orig[i].pitch[j], "pitch", kSubblocks[i]);
        for (size_t j = 0; j < 2; j++)
            wrote |= set_field(sub + kPitchFlatLimitOff[j], flatten ? fminf(g_orig[i].plimit[j], nrmPitch) : g_orig[i].plimit[j], "pitch limit", kSubblocks[i]);
        // Eye height only meaningful on exploration; keep others vanilla.
        if (exploration) {
            wrote |= set_field(sub + kHeightDefOff,  g_orig[i].hdef  + raise, "eye height", kSubblocks[i]);
            wrote |= set_field(sub + kHeightCtrlOff, g_orig[i].hctrl + raise, "eye height ctrl", kSubblocks[i]);
            wrote |= set_field(sub + kLatDefOff,  g_orig[i].latdef  + side, "side offset", kSubblocks[i]);
            wrote |= set_field(sub + kLatCtrlOff, g_orig[i].latctrl + side, "side offset ctrl", kSubblocks[i]);
            for (size_t j = 0; j < 4; j++)
                wrote |= set_field(sub + kFovOff[j], fovT > 0.0f ? fovT : g_orig[i].fov[j], "fov", kSubblocks[i]);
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
static volatile void*    g_player_manager = nullptr;  // captured by the bind hook
static volatile int      g_user_id        = 0;        // local user id (short)
static volatile int      g_bind_settle    = 0;        // frames to skip model-hide after a (re)bind
static volatile uint64_t g_camera_handle  = 0;        // camera entity (EntityRef arg +0x0)
static volatile void*    g_camera_world   = nullptr;  // camera entity's world (EntityRef arg +0x8)
static void*             g_hidden_visual  = nullptr;  // ls::Visual* we currently keep hidden

// Third hook: ecs::…SystemUpdate<ecl::CameraSystem> — a per-frame client camera update. We run the
// model-hide from here so the engine calls (GetLocalPlayer/GetVisual) happen ON THE GAME THREAD,
// in sync with the ECS, rather than racing it from our background pitch loop (which crashed on load).
static const uintptr_t kCameraUpdateStatic = 0x1010108a0;
extern "C" uint8_t* g_camupd_gateway = nullptr;
static intptr_t g_slide = 0;  // cached main-executable slide (set at init)

// Fourth hook: gui::ViewModelProvider::SetIsGameMenuOpen(this, short playerId, bool isOpen) — fires
// exactly when the in-game (ESC/pause) menu opens or closes. We capture the bool so first-person can
// release the cursor and disengage while a menu is up (the camera-mode gates don't cover UI overlays).
static const uintptr_t kSetGameMenuOpenStatic = 0x102a0fe4c;
extern "C" uint8_t* g_menuhook_gateway = nullptr;
static volatile bool g_menu_open = false;

// Fifth hook: ecl::GameInput::ChangeHoveredItemChar(this, playerId, TPlayerInputData&, EntityRef*).
// The single funnel for "what the cursor is hovering". In first/third-person the controlled character
// is centred under the aim reticle and would be hovered/selected instead of the world behind it, so
// when engaged and the new hovered handle == the controlled character we rewrite the EntityRef to
// the engine's "unassigned" sentinel before the original stores it → self is never hovered.
static const uintptr_t kChangeHoverStatic = 0x102fa1764;
extern "C" uint8_t* g_hover_gateway = nullptr;
static volatile uint64_t g_pick_ignore_handle = 0;  // controlled char to exclude from hover (0 = none)
static const uint64_t kUnassignedHandle = 0xFFC0000000000000ULL;

// Sixth hook: rf::RenderView::ScreenToWorldPos(rv, screenX, screenY, Vector3f& out1, Vector3f& out2,
// bool) @ 0x1064239e0 — builds the cursor pick ray in DoPick. We push the near/origin endpoint (out1)
// forward past the controlled character so the pick ray starts in front of it and hits the object
// ahead instead of the player's own collider. Scoped to DoPick's two call sites via the return addr.
static const uintptr_t kScreenToWorldStatic = 0x1064239e0;
static const uintptr_t kDoPickRet1 = 0x1035cfb40;   // return addr of DoPick's cone-ray call
static const uintptr_t kDoPickRet2 = 0x1035cfbb4;   // return addr of DoPick's centre-ray call
extern "C" uint8_t* g_s2w_gateway = nullptr;
static volatile float g_pick_ray_clear = 0.0f;      // metres to advance the ray origin (0 = off)

// Dialogue: ecl::TimelineSystem::OnDialogStateComponentChanged fires when an entity's
// eoc::dialog::StateComponent.m_IsInActiveDialog flips. We read the changed entity handle + new value
// and, when it's the controlled character, set g_in_dialog so the mode disengages (free the cursor)
// for the duration of the conversation — dialogue sets no camera flag we could otherwise read.
static const uintptr_t kDialogStateChangedStatic = 0x10374a620;
extern "C" uint8_t* g_dialog_gateway = nullptr;
static volatile bool     g_in_dialog = false;
static volatile uint64_t g_controlled_handle = 0;   // cached controlled-character entity handle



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

// Post-update variant: run the ORIGINAL first (blr gateway), THEN the handler, then return to the
// caller. Used so our writes land after the engine's per-frame camera update (which would otherwise
// overwrite them). Assumes the hooked function returns void (x0 is not preserved as a return value).
#define CAM_POST_TRAMPOLINE(handler, gwsym)               \
        "sub sp, sp, #0x120\n"                            \
        "stp x0, x1, [sp, #0x00]\n"  "stp x2, x3, [sp, #0x10]\n"   \
        "stp x4, x5, [sp, #0x20]\n"  "stp x6, x7, [sp, #0x30]\n"   \
        "stp x8, x9, [sp, #0x40]\n"  "stp x10, x11, [sp, #0x50]\n" \
        "stp x12, x13, [sp, #0x60]\n""stp x14, x15, [sp, #0x70]\n" \
        "stp x16, x17, [sp, #0x80]\n""str x30, [sp, #0x90]\n"      \
        "stp q0, q1, [sp, #0xA0]\n"  "stp q2, q3, [sp, #0xC0]\n"   \
        "stp q4, q5, [sp, #0xE0]\n"  "stp q6, q7, [sp, #0x100]\n"  \
        "adrp x16, " gwsym "@PAGE\n"                      \
        "ldr x16, [x16, " gwsym "@PAGEOFF]\n"             \
        "blr x16\n"                    /* run the original camera update */ \
        "ldp x0, x1, [sp, #0x00]\n"  "ldr x2, [sp, #0x10]\n"  /* restore its args for the handler */ \
        "bl " handler "\n"                                \
        "ldp q6, q7, [sp, #0x100]\n" "ldp q4, q5, [sp, #0xE0]\n"   \
        "ldp q2, q3, [sp, #0xC0]\n"  "ldp q0, q1, [sp, #0xA0]\n"   \
        "ldr x30, [sp, #0x90]\n"     "ldp x16, x17, [sp, #0x80]\n" \
        "ldp x14, x15, [sp, #0x70]\n""ldp x12, x13, [sp, #0x60]\n" \
        "ldp x10, x11, [sp, #0x50]\n""ldp x8, x9, [sp, #0x40]\n"   \
        "ldp x6, x7, [sp, #0x30]\n"  "ldp x4, x5, [sp, #0x20]\n"   \
        "ldp x2, x3, [sp, #0x10]\n"  "ldp x0, x1, [sp, #0x00]\n"   \
        "add sp, sp, #0x120\n"                            \
        "ret\n"

// Conditional trampoline: call the handler; if it returns nonzero, SKIP the original and return 0
// (suppress the hooked call); otherwise run the original. Used to block click-to-move on demand.
#define BLOCK_TRAMPOLINE(handler, gwsym)                  \
        "sub sp, sp, #0x60\n"                             \
        "stp x0, x1, [sp, #0x00]\n" "stp x2, x3, [sp, #0x10]\n" \
        "stp x4, x5, [sp, #0x20]\n" "stp x6, x7, [sp, #0x30]\n" \
        "str x30, [sp, #0x40]\n"                          \
        "bl " handler "\n"                                \
        "mov x9, x0\n"                                    \
        "ldp x0, x1, [sp, #0x00]\n" "ldp x2, x3, [sp, #0x10]\n" \
        "ldp x4, x5, [sp, #0x20]\n" "ldp x6, x7, [sp, #0x30]\n" \
        "ldr x30, [sp, #0x40]\n"                          \
        "add sp, sp, #0x60\n"                             \
        "cbz x9, 1f\n"                 /* handler said don't block → run original */ \
        "mov x0, #0\n" "ret\n"         /* block: return 0 to the caller, skip original */ \
        "1:\n"                                            \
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
    if (!evt || !g_fp_look) return;  // only when controller stick-look is engaged (set per frame)
    uint32_t id = 0;
    if (!safe_read((uintptr_t)evt, &id, 4)) return;
    if (id == 0x68 || id == 0x69) {
        // Zoom events: suppress (the right stick's vertical axis drives pitch instead).
        *(float*)((uint8_t*)evt + 0x08) = 0.0f;
        *(float*)((uint8_t*)evt + 0x0c) = 0.0f;
        *(float*)((uint8_t*)evt + 0x14) = 0.0f;
        *(float*)((uint8_t*)evt + 0x18) = 0.0f;
    } else if (id == 0x6b || id == 0x6c) {
        // Yaw events (turn left/right): scale the magnitude by the active horizontal speed.
        float s = g_look_yaw;
        if (s != 1.0f) {
            *(float*)((uint8_t*)evt + 0x08) *= s;
            *(float*)((uint8_t*)evt + 0x0c) *= s;
            *(float*)((uint8_t*)evt + 0x14) *= s;
            *(float*)((uint8_t*)evt + 0x18) *= s;
        }
    }
}
__attribute__((naked)) static void cam_entry() {
    __asm__ volatile(CAM_TRAMPOLINE("_on_camera_input", "_g_cam_gateway"));
}

// Capture PlayerManager* (x0), local user id (w1), and the CAMERA entity from the EntityRef arg
// (x2 → {EntityHandle @ +0x0, EntityWorld* @ +0x8}) on every camera (re)bind.
extern "C" void on_set_camera_target(void* self, void* userId, void* entityref) {
    int uid = (int)(short)(intptr_t)userId;
    if (self != g_player_manager || uid != g_user_id)
        log_line("BIND: player_manager=%p user_id=%d", self, uid);
    g_player_manager = self;
    g_user_id = uid;
    if (entityref) {
        uint64_t h = 0; uintptr_t w = 0;
        if (safe_read((uintptr_t)entityref, &h, 8)) g_camera_handle = h;
        if (safe_read((uintptr_t)entityref + 8, &w, 8)) {
            // On a world reload the previously hidden visual is freed — forget it (don't restore a
            // dangling pointer). A same-world party swap keeps it so model_hide_tick can re-show it.
            if ((void*)w != (void*)g_camera_world) g_hidden_visual = nullptr;
            g_camera_world = (void*)w;
        }
    }
    g_bind_settle = 150;  // let the world settle (~2.5s) after a (re)bind before touching visuals
}
__attribute__((naked)) static void pmgr_entry() {
    __asm__ volatile(CAM_TRAMPOLINE("_on_set_camera_target", "_g_pmgr_gateway"));
}

// Capture the in-game (ESC/pause) menu open state. x0=this, w1=playerId, w2=isOpen.
extern "C" void on_set_game_menu_open(void* self, void* playerId, void* isOpen) {
    (void)self; (void)playerId;
    g_menu_open = ((intptr_t)isOpen & 1) != 0;
}
__attribute__((naked)) static void menuhook_entry() {
    __asm__ volatile(CAM_TRAMPOLINE("_on_set_game_menu_open", "_g_menuhook_gateway"));
}

// Rewrite the hovered EntityRef (x3) to "nothing" when it's the controlled character (so the cursor
// never hovers/selects the player in first/third-person). Runs before the original stores it.
extern "C" void on_change_hover(void* self, void* playerId, void* inputData, void* entref) {
    (void)self; (void)playerId; (void)inputData;
    if (g_pick_ignore_handle && entref && *(uint64_t*)entref == g_pick_ignore_handle) {
        *(uint64_t*)entref = kUnassignedHandle;                 // handle = unassigned
        *(uint64_t*)((uint8_t*)entref + 8) = 0;                 // world = null
    }
}
__attribute__((naked)) static void hover_entry() {
    __asm__ volatile(CAM_TRAMPOLINE("_on_change_hover", "_g_hover_gateway"));
}

// Advance the pick ray's near endpoint (out1) toward the far endpoint (out2) by g_pick_ray_clear
// metres, but only for DoPick's ray calls (identified by the caller return address). Runs AFTER the
// original filled out1/out2.
extern "C" void on_screen_to_world(void* out1, void* out2, void* lr) {
    float clear = g_pick_ray_clear;
    if (clear <= 0.0f || !out1 || !out2) return;
    uintptr_t rel = (uintptr_t)lr - (uintptr_t)g_slide;
    if (rel != kDoPickRet1 && rel != kDoPickRet2) return;
    // out1 = near endpoint (eye), out2 = far endpoint; push the near point `clear` metres toward the
    // far point so the pick segment starts in front of the player capsule.
    float* a = (float*)out1;
    float* b = (float*)out2;
    float dx = b[0] - a[0], dy = b[1] - a[1], dz = b[2] - a[2];
    float len = sqrtf(dx * dx + dy * dy + dz * dz);
    if (len <= 0.001f) return;
    float k = clear / len;
    if (k >= 1.0f) return;   // never advance past the far endpoint (degenerate ray)
    a[0] += dx * k; a[1] += dy * k; a[2] += dz * k;
}
// Post trampoline: run the original (fills out1/out2), then call the handler with out1(x1), out2(x2)
// and the caller's return address, then return to the caller.
__attribute__((naked)) static void s2w_entry() {
    __asm__ volatile(
        "sub sp, sp, #0x40\n"
        "stp x0, x1, [sp, #0x00]\n"
        "stp x2, x3, [sp, #0x10]\n"
        "str x30, [sp, #0x20]\n"
        "adrp x16, _g_s2w_gateway@PAGE\n"
        "ldr x16, [x16, _g_s2w_gateway@PAGEOFF]\n"
        "blr x16\n"                          // original: fills *out1/*out2, returns success bool in x0
        "str x0, [sp, #0x28]\n"              // SAVE the return value (caller checks it)
        "ldr x0, [sp, #0x08]\n"              // out1
        "ldr x1, [sp, #0x10]\n"              // out2
        "ldr x2, [sp, #0x20]\n"              // caller LR
        "bl _on_screen_to_world\n"
        "ldr x0, [sp, #0x28]\n"              // RESTORE the return value
        "ldr x30, [sp, #0x20]\n"
        "add sp, sp, #0x40\n"
        "ret\n");
}

// Returns nonzero to suppress ecl::CharacterTask_MoveTo::OnInputEvent (blocking click-to-move).
extern "C" int should_block_click_move() { return g_block_click_move ? 1 : 0; }
__attribute__((naked)) static void moveto_entry() {
    __asm__ volatile(BLOCK_TRAMPOLINE("_should_block_click_move", "_g_moveto_gateway"));
}

// x1 = FieldChangeData&: [x1+8] = changed entity handle, [[x1+0x10]+1] = new m_IsInActiveDialog byte.
extern "C" void on_dialog_state_changed(void* self, void* arg, void* unused) {
    (void)self; (void)unused;
    uint64_t handle = 0; uintptr_t comp = 0; uint8_t newval = 0;
    if (!safe_read((uintptr_t)arg + 8, &handle, 8)) return;
    if (!safe_read((uintptr_t)arg + 0x10, &comp, 8) || !comp) return;
    if (!safe_read(comp + 1, &newval, 1)) return;
    if (handle == g_controlled_handle) g_in_dialog = (newval != 0);
}
__attribute__((naked)) static void dialog_entry() {
    __asm__ volatile(CAM_TRAMPOLINE("_on_dialog_state_changed", "_g_dialog_gateway"));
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

// Overwrite a single CBZ/CBNZ instruction with a NOP (used to defeat the controller-mode gate in
// CharacterTask_MoveController::CanExecute so WASD movement works in mouse/keyboard mode). Verifies
// the target really is a CBZ/CBNZ first, so a wrong offset on a changed build is a safe no-op.
static bool patch_nop_cbz(uintptr_t static_addr, intptr_t slide) {
    uint8_t* p = (uint8_t*)(static_addr + (uintptr_t)slide);
    uint32_t cur; memcpy(&cur, p, 4);
    if ((cur & 0x7E000000u) != 0x34000000u) {  // not a CBZ/CBNZ — refuse to patch
        log_line("MOVEGATE: unexpected instruction 0x%08x at %p — not patching", cur, p);
        return false;
    }
    uint32_t nop = 0xD503201F;
    long ps = sysconf(_SC_PAGESIZE);
    vm_address_t page = (vm_address_t)p & ~(vm_address_t)(ps - 1);
    if (vm_protect(mach_task_self(), page, ps * 2, false, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) != KERN_SUCCESS) {
        log_line("MOVEGATE: vm_protect(rw) failed"); return false;
    }
    memcpy(p, &nop, 4);
    vm_protect(mach_task_self(), page, ps * 2, false, VM_PROT_READ | VM_PROT_EXECUTE);
    sys_icache_invalidate(p, 4);
    log_line("MOVEGATE: NOP'd controller move-gate at %p (was 0x%08x)", p, cur);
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
static const uintptr_t kGetGameCamBehFn  = 0x100e45190;  // GetComponent<ecl::GameCameraBehavior>
static const uintptr_t kSetRotationFn    = 0x103348580;  // ecl::CameraSystem::SetRotation(gcb, pitch°, 0, 0)
typedef void* (*GetLocalPlayer_fn)(void* pm, short userId);
typedef void* (*GetVisual_fn)(void* character);
typedef void  (*SetVisibleAll_fn)(void* visual, bool visible);
typedef void* (*GetComponent_fn)(void* world, uint64_t handle);
typedef void  (*SetRotation_fn)(void* gcb, float pitchDeg, bool a, bool b);

static void set_visual_visible(intptr_t slide, void* visual, bool visible) {
    if (!visual) return;
    ((SetVisibleAll_fn)(kSetVisibleAllFn + (uintptr_t)slide))(visual, visible);
}

// Resolve the live GameCameraBehavior* for the captured camera entity; null if not ready. Guarded
// against a freed/mid-rebuild world so the engine call can't fault during save loads.
static void* resolve_gcb(intptr_t slide) {
    void* world = (void*)g_camera_world;
    uint64_t handle = g_camera_handle;
    if (!world || !handle) return nullptr;
    uintptr_t probe = 0;
    if (!safe_read((uintptr_t)world, &probe, 8)) return nullptr;
    return ((GetComponent_fn)(kGetGameCamBehFn + (uintptr_t)slide))(world, handle);
}


// Snap the game-camera vertical angle (pitch) to g_fp_pitch (degrees) with no smoothing. The view
// arm is built from two angles: horizontal at gcb+0xac and vertical at gcb+0x164. We overwrite the
// vertical angle and call SetRotation with the UNCHANGED horizontal value to rebuild the arm the
// renderer reads. Called post-update so it's the last write each frame → instant, drift-free.
static const size_t kGcbHorizOff  = 0xac;    // horizontal angle (what SetRotation's arg sets)
static const size_t kGcbVertOff   = 0x164;   // vertical angle (pitch)
static const size_t kGcbModeOff   = 0xa8;    // camera behavior flags; bit0 = combat mode
static const size_t kCfgSpecialOff = 0x1362; // config byte: nonzero = special camera (dialog/cinematic)
// Ease `applied` toward `target` by factor k (k=1 → instant). g_look_smoothing sets 1-k.
static float look_ease_k() { return g_look_smoothing <= 0.0f ? 1.0f : fmaxf(0.04f, 1.0f - g_look_smoothing); }
static float ease_angle(float applied, float target, float k) {
    float d = target - applied;
    while (d > 180.0f) d -= 360.0f;
    while (d < -180.0f) d += 360.0f;
    return applied + d * k;
}
// Read the camera's live vertical (pitch) angle clamped to [lo,hi], or `fallback` if unreadable. Used
// to seed our driven pitch from the current view so engaging a mode (or taking over) doesn't jump.
static float live_pitch_or(void* gcb, float lo, float hi, float fallback) {
    float vert = 0;
    return safe_read((uintptr_t)gcb + kGcbVertOff, &vert, 4) ? clampf(vert, lo, hi) : fallback;
}
static void drive_pitch_tick(void* gcb, intptr_t slide) {
    float horiz = 0;
    if (!safe_read((uintptr_t)gcb + kGcbHorizOff, &horiz, 4)) return;  // preserve current heading
    if (g_fp_seed) {  // just engaged: start from the live vertical angle so the view doesn't jump
        g_fp_pitch = live_pitch_or(gcb, g_pitch_min, g_pitch_max, g_fp_pitch);
        g_pitch_applied = g_fp_pitch;
        g_fp_seed = false;
    }
    g_pitch_applied += (g_fp_pitch - g_pitch_applied) * look_ease_k();  // smooth (no wrap on pitch)
    *(float*)((uintptr_t)gcb + kGcbVertOff) = g_pitch_applied;          // set vertical angle
    ((SetRotation_fn)(kSetRotationFn + (uintptr_t)slide))(gcb, horiz, false, false);  // rebuild arm
}

// True only in normal free-roam: the camera is neither in combat (gcb+0xa8 bit0) nor in a special
// mode (config+0x1362, used for dialog/cinematic). First-person only engages here; combat and
// dialog keep BG3's own vanilla cameras.
static bool fp_free_roam(void* gcb) {
    uint8_t mode = 0, special = 0;
    if (!safe_read((uintptr_t)gcb + kGcbModeOff, &mode, 1)) return false;
    if (g_config_root && !safe_read(g_config_root + kCfgSpecialOff, &special, 1)) return false;
    return (mode & 1) == 0 && special == 0;
}

// Mouse/keyboard captured FPS look: consume the accumulated mouse deltas and drive both yaw
// (gcb+0xac) and pitch (gcb+0x164) via SetRotation. Instant, no smoothing.
static void drive_mouselook(void* gcb, intptr_t slide) {
    double dx = g_mouse_dx, dy = g_mouse_dy;
    g_mouse_dx = 0.0; g_mouse_dy = 0.0;
    float yaw = 0;
    if (!safe_read((uintptr_t)gcb + kGcbHorizOff, &yaw, 4)) return;
    if (g_fp_seed) {
        g_fp_pitch = live_pitch_or(gcb, g_pitch_min, g_pitch_max, g_fp_pitch);
        g_pitch_applied = g_fp_pitch;
        g_yaw_target = yaw; g_yaw_applied = yaw;   // seed smoothing from the live angle
        g_fp_seed = false;
    }
    float ydir = g_look_invert_yaw ? -1.0f : 1.0f;                     // mouse right → turn right (unless inverted)
    g_yaw_target += (float)dx * ydir * g_look_yaw * kMouseYawScale * g_mouse_sens;
    float pdir = g_look_invert ? -1.0f : 1.0f;                         // mouse up → look up
    g_fp_pitch = clampf(g_fp_pitch + (float)dy * pdir * g_look_speed * kMousePitchScale * g_mouse_sens,
                        g_pitch_min, g_pitch_max);
    float k = look_ease_k();
    g_pitch_applied += (g_fp_pitch - g_pitch_applied) * k;             // smooth (k=1 → instant)
    g_yaw_applied = ease_angle(g_yaw_applied, g_yaw_target, k);
    *(float*)((uintptr_t)gcb + kGcbVertOff) = g_pitch_applied;
    ((SetRotation_fn)(kSetRotationFn + (uintptr_t)slide))(gcb, g_yaw_applied, false, false);
}

// Normal-mode manual vertical tilt: BG3's normal camera derives pitch from zoom (no manual input), so
// we take over the vertical angle when the player drag-tilts. While the tilt key is held we consume the
// mouse Y delta into g_nrm_pitch; once tilted we keep writing that angle each frame (post-update, so we
// win over the zoom curve) — the yaw (heading) is left untouched, so BG3's own rotation still works.
static void drive_nrm_pitch(void* gcb, intptr_t slide) {
    float horiz = 0;
    if (!safe_read((uintptr_t)gcb + kGcbHorizOff, &horiz, 4)) return;
    if (g_nrm_pitch_seed) {  // start from the live angle so the takeover doesn't jump
        g_nrm_pitch = live_pitch_or(gcb, 1.0f, 89.0f, g_nrm_pitch);
        g_nrm_pitch_seed = false;
    }
    if (g_nrm_pitch_hold) {
        double dy = g_mouse_dy; g_mouse_dx = 0.0; g_mouse_dy = 0.0;   // only Y tilts; ignore X (keep heading)
        // mouse up (negative dy) → lower pitch = toward the horizon; down → higher = more top-down.
        g_nrm_pitch = clampf(g_nrm_pitch + (float)dy * kMousePitchScale * g_mouse_sens, 1.0f, 89.0f);
        g_nrm_tilted = true;
    }
    *(float*)((uintptr_t)gcb + kGcbVertOff) = g_nrm_pitch;
    ((SetRotation_fn)(kSetRotationFn + (uintptr_t)slide))(gcb, horiz, false, false);
}

// Warp the cursor to the centre of the main display (aim reticle for third/first-person picking).
static void warp_cursor_center() {
    CGDirectDisplayID d = CGMainDisplayID();
    CGWarpMouseCursorPosition(CGPointMake(CGDisplayPixelsWide(d) * 0.5, CGDisplayPixelsHigh(d) * 0.5));
}

// SINGLE owner of OS-cursor visibility. CGDisplayShow/HideCursor is a reference COUNT shared with
// BG3 (which hides the OS cursor in controller mode), so multiple callers with their own bookkeeping
// drift out of balance across mode/device switches (that left the cursor stuck hidden). This tracks
// OUR net contribution as a tri-state and always undoes the previous one before applying the next, so
// our contribution is exactly the current intent no matter how the states interleave:
//   +1 = force-hide  (KBM clean-view aim, crosshair off)
//    0 = neutral      (let BG3 decide: KBM gameplay, menus, normal)
//   -1 = force-show   (controller reticle: reveal the cursor BG3 hides so the crosshair shows)
static void set_cursor_intent(int want) {
    static int cur = 0;
    if (want == cur) return;
    if      (cur == +1) CGDisplayShowCursor(kCGDirectMainDisplay);  // undo our hide
    else if (cur == -1) CGDisplayHideCursor(kCGDirectMainDisplay);  // undo our show
    if      (want == +1) CGDisplayHideCursor(kCGDirectMainDisplay);
    else if (want == -1) CGDisplayShowCursor(kCGDirectMainDisplay);
    cur = want;
}

// Capture: decouple the hardware cursor (so movement only yields look deltas) and lock it to screen
// centre. Visibility is owned separately by set_cursor_intent. Restore coupling on release.
static void set_mouse_capture(bool on) {
    static bool cur = false;
    if (on && !cur) { CGAssociateMouseAndMouseCursorPosition(false); warp_cursor_center(); }
    if (!on && cur) { CGAssociateMouseAndMouseCursorPosition(true); }
    cur = on;
}

// Controller reticle: no mouse capture, so just keep the OS cursor centred while engaged so the
// forced crosshair sits at the aim point. Visibility is owned by set_cursor_intent.
static void show_controller_reticle_cursor(bool on) {
    if (on) warp_cursor_center();
}

// Crosshair reticle: while aiming (captured) with crosshair enabled, replace BG3's own hand/arrow
// cursor with a drawn crosshair. BG3 re-sets its cursor every frame, so we swizzle -[NSCursor set]
// and substitute our cursor whenever the override is active; otherwise BG3's cursor passes through.
static NSCursor* g_crosshair_cursor = nil;
static NSCursor* g_bg3_last_cursor = nil;   // last cursor BG3 set while we weren't overriding
static IMP g_oc_set_orig = nullptr;
static void my_cursor_set(id self, SEL cmd) {
    if (g_reticle_want && g_crosshair && g_crosshair_cursor)
        ((void(*)(id, SEL))g_oc_set_orig)(g_crosshair_cursor, cmd);   // force our crosshair
    else {
        g_bg3_last_cursor = (NSCursor*)self;                          // remember BG3's real cursor
        ((void(*)(id, SEL))g_oc_set_orig)(self, cmd);                 // let BG3's cursor through
    }
}
// Force the correct cursor immediately on a world<->menu transition, instead of waiting for BG3's
// next set (which only fires on hover-change / click). Call on the main thread.
static void refresh_cursor_now() {
    bool xhair = g_reticle_want && g_crosshair && g_crosshair_cursor;
    NSCursor* c = xhair ? g_crosshair_cursor : (g_bg3_last_cursor ? g_bg3_last_cursor : [NSCursor arrowCursor]);
    dispatch_async(dispatch_get_main_queue(), ^{ [c set]; });
}
// Crosshair appearance (from config; rebuilt live when changed via update_crosshair_from_cfg).
static volatile float g_xh_gap = 4, g_xh_len = 8, g_xh_thick = 2, g_xh_r = 1, g_xh_g = 1, g_xh_b = 1;
static volatile float g_xh_opacity = 0.95f;
static volatile bool  g_xh_dot = true, g_xh_outline = true;
static NSCursor* make_crosshair_cursor() {
    CGFloat gap = fmaxf(0, g_xh_gap), len = fmaxf(1, g_xh_len), th = fmaxf(1, g_xh_thick);
    CGFloat pad = th + 2, s = 2 * (gap + len + pad), c = s / 2;
    NSImage* img = [[NSImage alloc] initWithSize:NSMakeSize(s, s)];
    [img lockFocus];
    NSBezierPath* p = [NSBezierPath bezierPath];
    [p moveToPoint:NSMakePoint(c, c - gap)]; [p lineToPoint:NSMakePoint(c, c - gap - len)];
    [p moveToPoint:NSMakePoint(c, c + gap)]; [p lineToPoint:NSMakePoint(c, c + gap + len)];
    [p moveToPoint:NSMakePoint(c - gap, c)]; [p lineToPoint:NSMakePoint(c - gap - len, c)];
    [p moveToPoint:NSMakePoint(c + gap, c)]; [p lineToPoint:NSMakePoint(c + gap + len, c)];
    CGFloat op = fmaxf(0.0f, fminf(1.0f, g_xh_opacity));
    if (g_xh_outline) { [[NSColor colorWithWhite:0.0 alpha:0.55 * op] set]; [p setLineWidth:th + 2.0]; [p stroke]; }
    [[NSColor colorWithRed:g_xh_r green:g_xh_g blue:g_xh_b alpha:op] set]; [p setLineWidth:th]; [p stroke];
    if (g_xh_dot) {
        NSBezierPath* dot = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(c - th / 2, c - th / 2, th, th)];
        [[NSColor colorWithRed:g_xh_r green:g_xh_g blue:g_xh_b alpha:op] set]; [dot fill];
    }
    [img unlockFocus];
    return [[NSCursor alloc] initWithImage:img hotSpot:NSMakePoint(c, c)];
}
// Rebuild the crosshair cursor if any appearance value changed (called live from the patcher).
static void update_crosshair_from_cfg(const Config& cfg) {
    static bool init = false;
    if (init && cfg.crosshair_gap == g_xh_gap && cfg.crosshair_length == g_xh_len &&
        cfg.crosshair_thickness == g_xh_thick && cfg.crosshair_dot == g_xh_dot &&
        cfg.crosshair_r == g_xh_r && cfg.crosshair_g == g_xh_g && cfg.crosshair_b == g_xh_b &&
        cfg.crosshair_opacity == g_xh_opacity && cfg.crosshair_outline == g_xh_outline) return;
    init = true;
    g_xh_gap = cfg.crosshair_gap; g_xh_len = cfg.crosshair_length; g_xh_thick = cfg.crosshair_thickness;
    g_xh_dot = cfg.crosshair_dot; g_xh_r = cfg.crosshair_r; g_xh_g = cfg.crosshair_g; g_xh_b = cfg.crosshair_b;
    g_xh_opacity = cfg.crosshair_opacity; g_xh_outline = cfg.crosshair_outline;
    dispatch_async(dispatch_get_main_queue(), ^{ g_crosshair_cursor = make_crosshair_cursor(); });
}
static void crosshair_setup_once() {
    if (g_crosshair_cursor) return;
    g_crosshair_cursor = make_crosshair_cursor();
    Method m = class_getInstanceMethod([NSCursor class], @selector(set));
    if (m) { g_oc_set_orig = method_getImplementation(m); method_setImplementation(m, (IMP)my_cursor_set); }
    log_line("crosshair cursor: %s", (m && g_crosshair_cursor) ? "installed" : "FAILED");
}

// Feed (or clear) the scripted WASD move vector into the config object. When on, route + enable the
// scripted-input branch and write the 2D vector (engine rotates it camera-relative). When off,
// disable and restore the route toggle to its captured original so vanilla/controller move is intact.
static void move_feed(uintptr_t root, bool on, float ax, float ay) {
    if (!root) return;
    static uint8_t routeOrig = 0; static bool captured = false;
    if (!captured) { routeOrig = *(uint8_t*)(root + kMoveRouteOff); captured = true; }
    if (on) {
        *(uint8_t*)(root + kMoveRouteOff)  = 1;
        *(uint8_t*)(root + kMoveEnableOff) = 1;
        *(float*)(root + kMoveAxisXOff)    = ax;
        *(float*)(root + kMoveAxisYOff)    = ay;
    } else {
        *(uint8_t*)(root + kMoveEnableOff) = 0;
        *(float*)(root + kMoveAxisXOff)    = 0.0f;
        *(float*)(root + kMoveAxisYOff)    = 0.0f;
        *(uint8_t*)(root + kMoveRouteOff)  = routeOrig;
    }
}

// Fully release first-person input state (used at the load/settle gates so the cursor never stays
// captured and the character never keeps walking while we're holding off).
static void fp_release() {
    g_fp_look = false;
    g_mouse_capture_want = false;
    g_wasd = 0;
    g_pick_ignore_handle = 0;
    g_open_menu = 0;
    g_block_click_move = false;
    g_reticle_want = false;
    g_ctrl_ui_open = false;
    g_free_mouse = false;
    set_cursor_intent(0);   // relinquish visibility to BG3 while disengaged
    set_mouse_capture(false);
    move_feed(g_config_root, false, 0.0f, 0.0f);
}

// Install (once) an NSEvent monitor on the main thread: accumulate mouse deltas while captured,
// track WASD, and advance the mouse/keyboard mode cycle on the configured toggle key, like R3.
static void mouse_input_setup_once() {
    static bool done = false;
    if (done) return; done = true;
    dispatch_async(dispatch_get_main_queue(), ^{
        // Track app focus so we release the locked cursor when the game is alt-tabbed away.
        NSNotificationCenter* nc = [NSNotificationCenter defaultCenter];
        [nc addObserverForName:NSApplicationDidResignActiveNotification object:nil queue:nil
                    usingBlock:^(NSNotification*) { g_app_active = false; }];
        [nc addObserverForName:NSApplicationDidBecomeActiveNotification object:nil queue:nil
                    usingBlock:^(NSNotification*) { g_app_active = true; }];
        crosshair_setup_once();   // drawn reticle that replaces BG3's cursor while aiming
        NSEventMask mask = NSEventMaskMouseMoved | NSEventMaskLeftMouseDragged |
                           NSEventMaskRightMouseDragged | NSEventMaskOtherMouseDragged |
                           NSEventMaskOtherMouseDown | NSEventMaskOtherMouseUp |
                           NSEventMaskKeyDown | NSEventMaskKeyUp | NSEventMaskFlagsChanged;
        [NSEvent addLocalMonitorForEventsMatchingMask:mask handler:^NSEvent*(NSEvent* e) {
            NSEventType t = e.type;
            // Any *_key option can be bound to a mouse button (encoded as 1000 + macOS buttonNumber);
            // macOS distinguishes the side back/next buttons even though BG3 sees them as one. Handle
            // those here (keyboard keys are handled in the KeyDown/KeyUp block below).
            if (t == NSEventTypeOtherMouseDown || t == NSEventTypeOtherMouseUp) {
                int code = 1000 + (int)e.buttonNumber;
                bool down = (t == NSEventTypeOtherMouseDown);
                if (code == g_free_mouse_key) {
                    if (g_free_mouse_allowed) { if (g_free_mouse_toggle) { if (down) g_free_mouse = !g_free_mouse; } else g_free_mouse = down; }
                    return nil;
                }
                if (g_nrm_free_pitch && code == g_nrm_pitch_key) { g_nrm_pitch_hold = down; return nil; }
                if (down) {
                    if (g_key_normal && code == g_key_normal)             { set_kbm_mode(CAM_NORMAL);       return nil; }
                    if (g_key_third_person && code == g_key_third_person) { set_kbm_mode(CAM_THIRD_PERSON); return nil; }
                    if (g_key_first_person && code == g_key_first_person) { set_kbm_mode(CAM_FIRST_PERSON); return nil; }
                    if (code == g_kbm_toggle_key) { cycle_advance(false); return nil; }
                }
                return e;   // any other mouse button passes through to the game
            }
            // Free-mouse hold key. When it's a MODIFIER (Option/Ctrl/Cmd/Shift, keyCode 54..63) it
            // arrives as flagsChanged: derive held-state from the matching modifier flag (don't
            // swallow — a modifier reaching BG3 is harmless). A regular key is handled in key up/down.
            if (t == NSEventTypeFlagsChanged && (int)e.keyCode == g_free_mouse_key) {
                NSEventModifierFlags mf = e.modifierFlags;
                int kc = (int)e.keyCode;
                NSEventModifierFlags bit = (kc == 58 || kc == 61) ? NSEventModifierFlagOption
                                         : (kc == 59 || kc == 62) ? NSEventModifierFlagControl
                                         : (kc == 55 || kc == 54) ? NSEventModifierFlagCommand
                                         : (kc == 56 || kc == 60) ? NSEventModifierFlagShift
                                         : 0;
                bool nowDown = bit && (mf & bit) != 0;
                static bool prevMod = false;
                if (g_free_mouse_allowed) {   // only in a KBM first/third-person mode
                    if (g_free_mouse_toggle) { if (nowDown && !prevMod) g_free_mouse = !g_free_mouse; }
                    else                     g_free_mouse = nowDown;
                }
                prevMod = nowDown;
                return e;
            }
            if (t == NSEventTypeKeyDown || t == NSEventTypeKeyUp) {
                bool down = (t == NSEventTypeKeyDown);
                if ((int)e.keyCode == g_free_mouse_key) {   // regular-key free-mouse (swallowed)
                    if (g_free_mouse_allowed) {
                        if (g_free_mouse_toggle) { if (down && !e.isARepeat) g_free_mouse = !g_free_mouse; }
                        else                     { g_free_mouse = down; }
                    }
                    return nil;
                }
                if (g_nrm_free_pitch && (int)e.keyCode == g_nrm_pitch_key) {  // hold-to-tilt (normal mode)
                    g_nrm_pitch_hold = down;
                    return nil;                          // swallow so BG3 doesn't also act on the held key
                }
                // Direct-mode keys: jump the KBM device straight to a mode (0 = unbound). Swallowed.
                if (down && !e.isARepeat) {
                    int mk = (int)e.keyCode;
                    if (g_key_normal && mk == g_key_normal)             { set_kbm_mode(CAM_NORMAL);       log_line("key_normal -> normal"); return nil; }
                    if (g_key_third_person && mk == g_key_third_person) { set_kbm_mode(CAM_THIRD_PERSON); log_line("key_third_person -> tp"); return nil; }
                    if (g_key_first_person && mk == g_key_first_person) { set_kbm_mode(CAM_FIRST_PERSON); log_line("key_first_person -> fp"); return nil; }
                }
                if (down && !e.isARepeat && (int)e.keyCode == g_kbm_toggle_key) {  // cycle key (cfg.kbm_toggle_key)
                    cycle_advance(false);                       // advance mouse/keyboard to the next mode
                    log_line("kbm cycle key: -> mode %d (idx %d)", effective_mode(false), g_mode_idx_kbm);
                }
                // Track UI-panel open/close from the menu hotkeys (frees/re-locks the cursor). Pass the
                // key through to BG3 (it does the actual opening); we only mirror the state.
                if (down && !e.isARepeat) {
                    int kc = (int)e.keyCode;
                    if (is_menu_key(kc))      g_open_menu = (g_open_menu == kc) ? 0 : kc;  // same=close, else open/switch
                    else if (kc == 53)        g_open_menu = 0;                              // Esc closes the panel
                    if (kc == g_tactical_key) g_tactical_on = !g_tactical_on;               // O toggles tactical cam
                }
                int bit = 0;  // physical WASD keyCodes
                switch (e.keyCode) { case 13: bit = 1; break; case 0: bit = 2; break;
                                     case 1: bit = 4; break; case 2: bit = 8; break; }
                if (bit) {
                    // Pressing a movement key means no UI panel is open (you can't walk with one up),
                    // so re-lock the aim cursor — this recovers the case where a panel was closed via
                    // its X icon (a mouse click we can't see), leaving g_open_menu stale. It also exits
                    // free-mouse (when free_mouse_wasd_exit is on) so you can walk without un-toggling.
                    if (down) { g_wasd |= bit; g_open_menu = 0; if (g_free_mouse_wasd_exit) g_free_mouse = false; }
                    else g_wasd &= ~bit;
                    if (g_mouse_capture_want) return nil;  // in FP: consume WASD so BG3 doesn't pan the camera
                }
            } else if (g_mouse_capture_want) {
                g_mouse_dx += e.deltaX; g_mouse_dy += e.deltaY;
            }
            return e;  // pass the event through to the game
        }];
    });
}

// The controlled ecl::Character*, or null if not resolvable yet. Defends against a freed or
// mid-rebuild PlayerManager during save loads (where the engine calls would fault): the player map
// (count @ PM+0x134, array @ PM+0x138) is sanity-checked with safe_read before GetLocalPlayer runs.
static void* controlled_character(intptr_t slide) {
    void* pm = (void*)g_player_manager;
    if (!pm) return nullptr;
    int32_t count = 0; uintptr_t arr = 0;
    if (!safe_read((uintptr_t)pm + 0x134, &count, 4) || count <= 0 || count > 64) return nullptr;
    if (!safe_read((uintptr_t)pm + 0x138, &arr, 8) || arr < 0x10000) return nullptr;
    return ((GetLocalPlayer_fn)(kGetLocalPlayerFn + (uintptr_t)slide))(pm, (short)g_user_id);
}

// The controlled character's ls::Visual*, or null if not resolvable yet. The character's world ref
// (@ Char+0x30) is sanity-checked with safe_read before the engine call.
static void* controlled_visual(intptr_t slide) {
    void* ch = controlled_character(slide);
    if (!ch) return nullptr;
    uintptr_t chWorld = 0;
    if (!safe_read((uintptr_t)ch + 0x30, &chWorld, 8) || chWorld < 0x10000) return nullptr;
    return ((GetVisual_fn)(kCharGetVisualFn + (uintptr_t)slide))(ch);
}

// The controlled character's own entity handle (Char+0x28), or 0. Used to exclude it from picking.
static uint64_t controlled_char_handle(intptr_t slide) {
    void* ch = controlled_character(slide);
    if (!ch) return 0;
    uint64_t h = 0;
    safe_read((uintptr_t)ch + 0x28, &h, 8);
    return h;
}

// Hide the controlled character each frame when want_hide; when the player swaps, re-show the
// previously hidden visual first. Re-applied every frame (the visibility cull flag is recomputed by
// other systems). When want_hide is false (FP off/toggled off, flag off, or in combat/dialog) it
// restores the model.
static void model_hide_tick(bool want_hide, intptr_t slide) {
    static int restoreFrames = 0;
    if (!want_hide) {
        // Restore over a short burst of frames (defeats a single-frame race with the engine's
        // visibility recompute), then stop touching it so we don't fight e.g. invisibility spells.
        if (g_hidden_visual) { restoreFrames = 30; g_hidden_visual = nullptr; }
        if (restoreFrames > 0) {
            void* v = controlled_visual(slide);
            if (v) set_visual_visible(slide, v, true);
            restoreFrames--;
        }
        return;
    }
    restoreFrames = 0;
    void* v = controlled_visual(slide);
    if (v != g_hidden_visual) {
        if (g_hidden_visual) set_visual_visible(slide, g_hidden_visual, true);  // restore previous on swap
        g_hidden_visual = v;
    }
    if (v) set_visual_visible(slide, v, false);
}

// Per-frame camera-update hook (POST-update): drives the pitch (SetRotation, last write before
// render → instant) and the model-hide, on the game thread. Skips a settle window after a (re)bind.
extern "C" void on_camera_update(void* x0, void* x1, void* x2) {
    (void)x0; (void)x1; (void)x2;
    // "World ready" gate: only call engine functions once the camera-config object resolves cleanly
    // (a cheap, fault-free proxy for "we're in a stable, loaded world"). This holds off during the
    // long load/teardown windows where the ECS is half-built and the calls would crash.
    if (!g_config_root || !config_root_live(g_config_root)) { fp_release(); return; }
    if (!g_app_active) { fp_release(); return; }  // alt-tabbed away → release the cursor, don't engage
    if (g_bind_settle > 0) { g_bind_settle--; fp_release(); return; }
    void* gcb = resolve_gcb(g_slide);
    bool controllerMode = controller_active(g_slide);
    int  mode = effective_mode(controllerMode);
    bool active = (mode == CAM_FIRST_PERSON || mode == CAM_THIRD_PERSON);
    // Cache the controlled character's entity handle (for dialogue matching + pick exclusion); reset
    // the dialogue flag if the character changed (party swap / reload) so it can't stick stale.
    uint64_t curHandle = active ? controlled_char_handle(g_slide) : 0;
    if (curHandle && curHandle != g_controlled_handle) { g_controlled_handle = curHandle; g_in_dialog = false; }
    // Pick the active look sensitivity for this mode (first_person vs third_person share the machinery).
    if (mode == CAM_FIRST_PERSON) { g_look_speed = g_fp_speed; g_look_yaw = g_fp_yaw_speed; g_look_invert = g_fp_invert; g_look_invert_yaw = g_fp_invert_yaw; g_pitch_min = g_fp_pitch_min; g_pitch_max = g_fp_pitch_max; }
    else                          { g_look_speed = g_tp_speed; g_look_yaw = g_tp_yaw_speed; g_look_invert = g_tp_invert; g_look_invert_yaw = g_tp_invert_yaw; g_pitch_min = g_tp_pitch_min; g_pitch_max = g_tp_pitch_max; }
    // Engage (look + WASD) only in a non-vanilla mode, in free-roam, and not in a menu. Combat/dialog
    // keep BG3's vanilla cameras. Look = controller stick; kbmLook = captured mouse look.
    if (!active) g_tactical_on = false;          // tactical-cam tracking only meaningful in our modes
    // Cycling back to normal → briefly zoom the camera out (top-down signal): raise the exploration
    // min-zoom for ~0.75 s so the engine clamps the distance out toward ~15, then restore it. Only on
    // an actual mode transition (not on load), and only if a wider view fits within the max.
    {
        static int prevModeZ = -1;
        if (mode == CAM_NORMAL && prevModeZ != CAM_NORMAL && prevModeZ != -1 && g_nrm_return_zoom > 0.0f) g_zoom_pulse = g_zoom_out_hold;
        if (mode != CAM_NORMAL) g_zoom_pulse = 0;   // cancel a pending pulse if we left normal
        prevModeZ = mode;
        if (mode == CAM_NORMAL && g_zoom_pulse > 0 && g_config_root) {
            uintptr_t sub = g_config_root + kSubblocks[0];
            float curMax = 0.0f;
            // Wait until normal-mode zoom is actually applied (max clearly bigger than the fp/tp maxes,
            // which are <= ~3.5) — otherwise the block still holds the tiny fp/tp max and writing a
            // large min would make min>max → invalid clamp → black screen.
            if (safe_read(sub + kMaxZoomOff, &curMax, 4) && curMax >= 8.0f) {
                g_zoom_pulse--;
                float target = fminf(g_nrm_return_zoom, curMax - 0.1f);   // keep strictly below max
                float v = (g_zoom_pulse > 0) ? target : g_expl_min;
                if (v > 0.0f && v < curMax) *(volatile float*)(sub + kMinZoomOff) = v;
            }
        }
    }
    // Tactical camera (BG3's top-down combat overview, toggled with 'o') → step aside to the native
    // camera while it's active, like combat/dialog/menus do.
    bool engaged  = active && gcb && !g_menu_open && !g_tactical_on && !g_in_dialog && fp_free_roam(gcb);
    // Block BG3's click-to-move in free-roam fp/tp when disabled for that mode (you move with WASD).
    g_block_click_move = engaged && ((mode == CAM_FIRST_PERSON && !g_fp_click_move) ||
                                     (mode == CAM_THIRD_PERSON && !g_tp_click_move));
    bool look     = engaged && controllerMode;   // controller stick-look
    bool kbmLook  = engaged && !controllerMode;  // mouse/keyboard captured FPS look
    if (!engaged) g_open_menu = 0;               // panel tracking meaningful while a mode is engaged (either device)
    g_free_mouse_allowed = active && !controllerMode;  // free-mouse only in a KBM first/third-person mode
    if (!g_free_mouse_allowed) g_free_mouse = false;   // never linger outside a KBM action mode
    // An open UI panel (menu hotkeys) OR the held free-mouse key frees the cursor: no capture/warp/
    // look/WASD, and the camera holds (driven with zero delta below) so you can click containers/hotbar.
    bool kbmCapture = kbmLook && g_open_menu == 0 && !g_free_mouse;
    g_fp_look = look;                            // gates the controller input hook (zoom/yaw)

    // Normal-mode free pitch: hold the tilt key + drag the mouse to tilt; the angle is then held.
    bool nrmPitchActive = (mode == CAM_NORMAL && g_nrm_free_pitch && gcb &&
                           !g_menu_open && !g_in_dialog && fp_free_roam(gcb));
    if (mode != CAM_NORMAL) g_nrm_tilted = false;   // leaving normal resets to BG3's zoom-driven tilt
    static bool nrmHoldPrev = false;
    bool nrmDrag = nrmPitchActive && g_nrm_pitch_hold;
    if (nrmDrag && !nrmHoldPrev) { g_nrm_pitch_seed = true; g_mouse_dx = 0.0; g_mouse_dy = 0.0; }  // seed, no jump
    nrmHoldPrev = nrmDrag;

    // Cursor capture follows the mouse-look state (set_mouse_capture is idempotent). The normal-mode
    // drag also decouples the mouse while the tilt key is held so its motion only yields deltas.
    g_mouse_capture_want = kbmCapture || nrmDrag;
    set_mouse_capture(kbmCapture || nrmDrag);
    if (!(active && controllerMode)) g_ctrl_ui_open = false;  // clear only on a real device/mode change (not engaged blips)
    // Show the crosshair reticle in gameplay for BOTH devices (KBM capture OR controller look).
    // Controller mirrors kbmCapture's gates: hide it when a panel is open (KBM hotkey or R2 radial).
    g_reticle_want = g_crosshair && (kbmCapture || (engaged && controllerMode && g_open_menu == 0 && !g_ctrl_ui_open));
    // Drive OS-cursor visibility through the single owner (balanced across device/mode switches):
    //   KBM aim with crosshair off -> force-hide; controller reticle -> force-show over BG3's hide;
    //   everything else -> neutral (BG3's own cursor for menus/gameplay).
    int cursorIntent = (kbmCapture && !g_crosshair)        ? +1
                     : (g_reticle_want && !kbmCapture)      ? -1
                                                            :  0;
    set_cursor_intent(cursorIntent);
    // Controller has no mouse capture, so centre the OS cursor each frame so the crosshair sits at aim.
    if (g_reticle_want && !kbmCapture) show_controller_reticle_cursor(true);
    // On the crosshair<->BG3-cursor transition, force the cursor image to update immediately (BG3
    // otherwise only re-sets it on the next hover-change/click, so the swap looked delayed).
    { static bool xhairPrev = false;
      bool xhairNow = g_reticle_want;
      if (xhairNow != xhairPrev) { xhairPrev = xhairNow; refresh_cursor_now(); } }
    // Seed the pitch from the live angle on the rising edge of either look, so the view doesn't jump.
    static bool anyLookPrev = false;
    bool anyLook = look || kbmLook;
    if (anyLook && !anyLookPrev) g_fp_seed = true;
    anyLookPrev = anyLook;

    // Keep driving the camera whenever a mode is engaged — even while a menu is open (cursor freed):
    // with no mouse deltas accumulating, drive_mouselook re-asserts the current angle each frame, so
    // the view holds instead of the engine pulling the pitch down. Warp only while actually capturing.
    if (look)         drive_pitch_tick(gcb, g_slide);
    else if (kbmLook) { drive_mouselook(gcb, g_slide); if (kbmCapture) warp_cursor_center(); }
    // Normal-mode manual tilt: consume the drag while held, and keep holding the angle once tilted.
    if (nrmPitchActive && (nrmDrag || g_nrm_tilted)) { drive_nrm_pitch(gcb, g_slide); if (nrmDrag) warp_cursor_center(); }
    // Hide the model only in first-person; third-person keeps it visible (over-the-shoulder). Unlike
    // `engaged`, this ignores the pause menu (g_menu_open): the ESC/pause overlay leaves the FP camera
    // at the head, so keep the model hidden — otherwise it pops into a weird head-close-up. Combat,
    // dialogue and tactical still show it (fp_free_roam / the flags below go false there).
    bool fpModelHide = active && mode == CAM_FIRST_PERSON && g_fp_hide_model && gcb &&
                       !g_tactical_on && !g_in_dialog && fp_free_roam(gcb);
    model_hide_tick(fpModelHide, g_slide);
    // In mouse/keyboard look, exclude the controlled character from cursor selection (it's centred
    // under the reticle) so you never accidentally select/click/move-to your own character.
    // Controller uses its own targeting, so only do this for mouse/keyboard. (The cursor simply
    // reports "nothing" while centred on yourself; picking the object strictly behind you isn't
    // reachable through any stable engine lever — see tools/re_notes.md.)
    g_pick_ignore_handle = kbmCapture ? g_controlled_handle : 0;
    // Push the cursor pick ray past the player so it hits the object in front. First-person: the
    // camera sits at the player, so ~1.2 m clears the capsule. Third-person: the camera is ~tp view
    // distance behind the player, so advance the near endpoint that far plus a capsule margin.
    if (!kbmCapture)                     g_pick_ray_clear = 0.0f;
    else if (mode == CAM_FIRST_PERSON)   g_pick_ray_clear = 1.2f;
    else                                 g_pick_ray_clear = g_tp_view_dist + 0.6f;

    // WASD → direct movement (mouse/keyboard first-person only). Build a 2D vector from the tracked
    // keys; the engine rotates it camera-relative and steers the character. Zero → the task stops.
    if (kbmCapture) {
        int w = g_wasd;
        float ax = ((w & 8) ? 1.0f : 0.0f) - ((w & 2) ? 1.0f : 0.0f);   // D − A (strafe)
        float ay = ((w & 1) ? 1.0f : 0.0f) - ((w & 4) ? 1.0f : 0.0f);   // W − S (forward)
        float m = sqrtf(ax * ax + ay * ay);
        if (m > 1.0f) { ax /= m; ay /= m; }                             // normalize diagonals
        move_feed(g_config_root, true, ax, ay);
    } else {
        move_feed(g_config_root, false, 0.0f, 0.0f);
    }
}
__attribute__((naked)) static void camupd_entry() {
    __asm__ volatile(CAM_POST_TRAMPOLINE("_on_camera_update", "_g_camupd_gateway"));
}

// Continuous first-person pitch driver. OnInputEvent only fires on discrete stick events, so it
// can't produce smooth motion while the stick is held. This ~60 fps loop reads the live right-stick
// Y directly from the connected controller (GameController framework) and accumulates the desired
// pitch angle; the per-frame camera hook snaps the live camera to it (drive_pitch_tick).
static void run_pitch_loop() {
    [NSThread detachNewThreadWithBlock:^{
        const float kRate     = 0.9f;    // degrees per unit stick per tick at speed 1 (~54°/s)
        bool prevR3 = false;             // previous R3 (right-stick click) state, for edge detection
        bool prevTrig = false, prevB = false;  // R2/L2 (radial open) / B (close) edge detection
        int  tapWindow = 0;              // frames left to land the 2nd tap of a double-tap
        while (true) {
            float y = 0.0f;              // strongest right-stick Y across connected controllers
            bool  r3 = false;            // any controller's R3 pressed
            bool  trig = false, bBtn = false;  // R2/L2 trigger / B (Circle) button
            for (GCController* c in [GCController controllers]) {
                GCExtendedGamepad* gp = c.extendedGamepad;
                if (!gp) continue;
                float v = gp.rightThumbstick.yAxis.value;
                if (fabsf(v) > fabsf(y)) y = v;
                if (gp.rightThumbstickButton && gp.rightThumbstickButton.pressed) r3 = true;
                if (gp.rightTrigger.pressed || gp.leftTrigger.pressed) trig = true;
                if (gp.buttonB.pressed) bBtn = true;
            }
            // Controller UI (R2/L2 radial → panel) has no readable flag: track it from the buttons so
            // the crosshair hides while a menu is up. R2/L2 TOGGLES the radial (press to open, press
            // again to close); B (Circle) always closes (e.g. backing out of a panel opened from it).
            if (trig && !prevTrig) g_ctrl_ui_open = !g_ctrl_ui_open;
            if (bBtn && !prevB)    g_ctrl_ui_open = false;
            prevTrig = trig; prevB = bBtn;

            // R3 advances the CONTROLLER through the mode cycle: single- or double-tap (config).
            if (r3 && !prevR3) {                     // press edge = one tap
                if (!g_ctrl_toggle_double) {         // single-tap mode: switch immediately
                    cycle_advance(true);
                    log_line("R3 tap: controller -> mode %d (idx %d)", effective_mode(true), g_mode_idx_controller);
                } else if (tapWindow > 0) {          // double-tap: second tap in time → switch
                    tapWindow = 0;
                    cycle_advance(true);
                    log_line("R3 double-tap: controller -> mode %d (idx %d)", effective_mode(true), g_mode_idx_controller);
                } else {
                    tapWindow = 25;                  // ~0.4 s to land the second tap
                }
            }
            prevR3 = r3;
            if (tapWindow > 0) tapWindow--;

            // Accumulate the desired pitch only while controller stick-look is actually engaged.
            if (g_fp_look && fabsf(y) > g_ctrl_deadzone) {
                float dir = g_look_invert ? +1.0f : -1.0f;  // stick up (y>0) => look up
                g_fp_pitch = fminf(g_pitch_max, fmaxf(g_pitch_min,
                                   g_fp_pitch + dir * y * g_look_speed * kRate * g_ctrl_look));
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
            // Poll fairly often so config edits and the R3 first-person toggle (which flips between
            // the fp_* zoom and the normal zoom) apply almost immediately.
            [NSThread sleepForTimeInterval:applied ? 0.3 : 1.0];
        }
    }];
}

} // namespace bg3zoom

// Runs when the dylib is loaded via DYLD_INSERT_LIBRARIES.
__attribute__((constructor))
static void bg3zoom_init() {
    using namespace bg3zoom;

    Config cfg = load_config();
    // The mode cycle + per-device start index are initialized on the first apply_value_tweaks tick.
    static const char* kModeName[] = { "normal", "third_person", "first_person", "?" };
    log_line("BG3MacCameraTweaks 0.9  controller_default=%s kbm_default=%s  tp_zoom=%.2f..%.2f fp_zoom=%.2f..%.2f",
             kModeName[cfg.controller_default_mode & 3], kModeName[cfg.kbm_default_mode & 3],
             cfg.tp_min_zoom, cfg.tp_max_zoom, cfg.fp_min_zoom, cfg.fp_max_zoom);

    ImageInfo bg3 = find_main_executable();
    if (!bg3.valid) { log_line("ERROR: main executable not found."); return; }
    g_slide = bg3.slide;
    log_line("Host: %s (slide 0x%lx)", bg3.path ? bg3.path : "?", (unsigned long)bg3.slide);

    // Action-mode hooks — installed unconditionally so first/third-person can be toggled at runtime.
    // They no-op while a mode is disengaged. In install order below: controller input (zoom→pitch,
    // yaw scale), camera-bind capture, per-frame drive+model-hide, ESC/pause-menu flag, cursor-hover
    // self-exclude, pick-ray push-past-self, click-to-move block, dialogue disengage; then the NOP
    // that frees direct movement for WASD.
    cam_install_detour(kCameraOnInputStatic, cam_entry, &g_cam_gateway);
    cam_install_detour(kSetCameraTargetStatic, pmgr_entry, &g_pmgr_gateway);
    cam_install_detour(kCameraUpdateStatic, camupd_entry, &g_camupd_gateway);
    cam_install_detour(kSetGameMenuOpenStatic, menuhook_entry, &g_menuhook_gateway);
    cam_install_detour(kChangeHoverStatic, hover_entry, &g_hover_gateway);       // null self as the hovered entity
    cam_install_detour(kScreenToWorldStatic, s2w_entry, &g_s2w_gateway);          // push pick ray past self
    cam_install_detour(kMoveToInputStatic, moveto_entry, &g_moveto_gateway);      // optionally block click-to-move
    cam_install_detour(kDialogStateChangedStatic, dialog_entry, &g_dialog_gateway);  // free cursor during dialogue
    patch_nop_cbz(kMoveGateNopStatic, bg3.slide);  // defeat the controller-only gate on direct movement

    mouse_input_setup_once();   // NSEvent monitor for mouse-look deltas + the KBM toggle key
    run_pitch_loop();
    run_patcher();
}
