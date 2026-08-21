#include "config.h"
#include <cstdlib>
#include <cstring>
#include <cstdio>
#include <strings.h>
#include <sys/stat.h>

Config config_defaults() {
    return Config{ /*controller_default_mode*/CAM_NORMAL, /*kbm_default_mode*/CAM_NORMAL,
                   /*switchable_modes*/{CAM_NORMAL, CAM_THIRD_PERSON, CAM_FIRST_PERSON}, /*switchable_count*/3,
                   /*kbm_toggle_key*/50, /*crosshair*/true,
                   /*crosshair_gap*/4.0f, /*crosshair_length*/8.0f, /*crosshair_thickness*/2.0f,
                   /*crosshair_dot*/true, /*crosshair_r,g,b*/1.0f, 1.0f, 1.0f,
                   /*nrm_max_zoom*/30.0f, /*nrm_min_zoom*/0.5f, /*nrm_flatten*/false, /*nrm_pitch*/20.0f,
                   /*nrm_return_zoom*/15.0f,
                   /*tp_min_zoom*/1.0f, /*tp_max_zoom*/3.5f, /*tp_pitch_speed*/1.0f,
                   /*tp_yaw_speed*/1.0f, /*tp_invert_pitch*/false, /*tp_eye_height*/0.15f,
                   /*tp_side_offset*/0.35f, /*tp_click_move*/false,
                   /*tp_pitch_min*/-60.0f, /*tp_pitch_max*/75.0f,
                   /*fp_min_zoom*/0.01f, /*fp_max_zoom*/0.01f, /*fp_pitch_speed*/2.0f,
                   /*fp_yaw_speed*/1.5f, /*fp_invert_pitch*/false, /*fp_hide_model*/true,
                   /*fp_eye_height*/0.07f, /*fp_click_move*/false,
                   /*fp_pitch_min*/-60.0f, /*fp_pitch_max*/75.0f,
                   /*mouse_sensitivity*/1.0f, /*controller_look_speed*/1.0f, /*controller_deadzone*/0.15f,
                   /*controller_toggle_double*/true, /*zoom_out_hold*/45, /*crosshair_opacity*/0.95f,
                   /*crosshair_outline*/true, /*tp_invert_yaw*/false, /*fp_invert_yaw*/false,
                   /*tp_fov*/0.0f, /*fp_fov*/0.0f, /*look_smoothing*/0.0f,
                   /*nrm_free_pitch*/true, /*nrm_pitch_key*/17 /* 't' */,
                   /*free_mouse_key*/58 /* left Option */, /*free_mouse_toggle*/false,
                   /*free_mouse_wasd_exit*/true,
                   /*nrm_fov*/0.0f, /*key_normal*/0, /*key_third_person*/0, /*key_first_person*/0 };
}

static void trim(char*& s, char*& end) {
    while (s < end && (*s==' '||*s=='\t'||*s=='\r'||*s=='\n')) ++s;
    while (end > s && (end[-1]==' '||end[-1]=='\t'||end[-1]=='\r'||end[-1]=='\n')) --end;
}

// Parse a positive float; leaves `out` unchanged and returns false if unparseable.
static bool parse_float(const char* v, float& out) {
    char* end = nullptr;
    float f = strtof(v, &end);
    if (end == v || f <= 0.0f) return false;
    out = f;
    return true;
}

// Parse any float (allows 0 / negative), e.g. eye-height offsets.
static void parse_float_any(const char* v, float& out) {
    char* end = nullptr;
    float f = strtof(v, &end);
    if (end != v) out = f;
}

static void parse_bool(const char* v, bool& out) {
    if (!strcasecmp(v, "true")  || !strcmp(v, "1")) out = true;
    else if (!strcasecmp(v, "false") || !strcmp(v, "0")) out = false;
    // anything else: leave unchanged
}

// Parse a camera mode name. Also accepts a couple of short/legacy spellings.
static void parse_mode(const char* v, int& out) {
    if      (!strcasecmp(v, "normal") || !strcasecmp(v, "vanilla")) out = CAM_NORMAL;
    else if (!strcasecmp(v, "third_person") || !strcasecmp(v, "third") || !strcasecmp(v, "3p")) out = CAM_THIRD_PERSON;
    else if (!strcasecmp(v, "first_person") || !strcasecmp(v, "first") || !strcasecmp(v, "1p")) out = CAM_FIRST_PERSON;
    // anything else: leave unchanged
}

// Parse a comma-separated list of mode names into cfg.switchable_modes / switchable_count. Unknown
// tokens and duplicates are skipped. Leaves the config unchanged if nothing valid parses.
static void parse_switchable(const char* v, int* modes, int& count) {
    int tmp[3]; int n = 0;
    char buf[128]; strncpy(buf, v, sizeof(buf) - 1); buf[sizeof(buf) - 1] = 0;
    for (char* tok = strtok(buf, ",; "); tok && n < 3; tok = strtok(nullptr, ",; ")) {
        int m = -1;
        parse_mode(tok, m);
        if (m < 0) continue;
        bool dup = false;
        for (int i = 0; i < n; i++) if (tmp[i] == m) dup = true;
        if (!dup) tmp[n++] = m;
    }
    if (n > 0) { for (int i = 0; i < n; i++) modes[i] = tmp[i]; count = n; }
}

// Map a physical key name to its macOS virtual keycode (layout-independent). Also accepts a raw
// numeric keycode. Leaves `out` unchanged if unrecognised.
static void parse_key(const char* v, int& out) {
    struct { const char* name; int code; } tbl[] = {
        {"grave",50},{"backtick",50},{"tab",48},{"space",49},{"return",36},{"enter",36},
        {"capslock",57},{"caps",57},{"leftbracket",33},{"rightbracket",30},{"backslash",42},
        {"semicolon",41},{"quote",39},{"comma",43},{"period",47},{"slash",44},{"minus",27},{"equal",24},
        {"f1",122},{"f2",120},{"f3",99},{"f4",118},{"f5",96},{"f6",97},{"f7",98},{"f8",100},
        {"f9",101},{"f10",109},{"f11",103},{"f12",111},
        {"q",12},{"w",13},{"e",14},{"r",15},{"t",17},{"y",16},{"u",32},{"i",34},{"o",31},{"p",35},
        {"a",0},{"s",1},{"d",2},{"f",3},{"g",5},{"h",4},{"j",38},{"k",40},{"l",37},
        {"z",6},{"x",7},{"c",8},{"v",9},{"b",11},{"n",45},{"m",46},
        {"1",18},{"2",19},{"3",20},{"4",21},{"5",23},{"6",22},{"7",26},{"8",28},{"9",25},{"0",29},
        // modifiers (macOS keyCodes; usable as hold keys, e.g. free_mouse_key)
        {"option",58},{"alt",58},{"leftoption",58},{"loption",58},{"rightoption",61},{"roption",61},
        {"control",59},{"ctrl",59},{"leftcontrol",59},{"lctrl",59},{"rightcontrol",62},{"rctrl",62},
        {"command",55},{"cmd",55},{"leftcommand",55},{"lcmd",55},
        {"shift",56},{"leftshift",56},{"lshift",56},{"rightshift",60},{"rshift",60},
        // mouse buttons, encoded as 1000 + macOS buttonNumber. Left/right (0/1) stay for gameplay;
        // the usable ones are middle (2) and the side back/next buttons (typically 3 / 4).
        {"mousemiddle",kMouseCodeBase+2},{"middlemouse",kMouseCodeBase+2},
        {"mouseback",kMouseCodeBase+3},{"mousenext",kMouseCodeBase+4},{"mouseforward",kMouseCodeBase+4},
    };
    // generic "mouseN" → kMouseCodeBase + N (N = raw macOS buttonNumber; handy for unusual mice)
    if (!strncasecmp(v, "mouse", 5)) {
        char* end = nullptr; long b = strtol(v + 5, &end, 10);
        if (end != v + 5 && *end == 0 && b >= 0 && b < 32) { out = kMouseCodeBase + (int)b; return; }
    }
    for (auto& e : tbl) if (!strcasecmp(v, e.name)) { out = e.code; return; }
    char* end = nullptr; long n = strtol(v, &end, 10);   // fall back to a raw numeric keycode
    if (end != v && n >= 0 && n < 256) out = (int)n;
}

// Parse a colour name or #RRGGBB into RGB 0..1. Leaves outputs unchanged if unrecognised.
static void parse_color(const char* v, float& r, float& g, float& b) {
    struct { const char* name; float r, g, b; } tbl[] = {
        {"white",1,1,1},{"black",0,0,0},{"red",1,0.15f,0.15f},{"green",0.2f,1,0.2f},
        {"blue",0.3f,0.5f,1},{"yellow",1,1,0.2f},{"cyan",0.2f,1,1},{"magenta",1,0.2f,1},
        {"orange",1,0.6f,0.1f},{"gray",0.6f,0.6f,0.6f},{"grey",0.6f,0.6f,0.6f},
    };
    for (auto& e : tbl) if (!strcasecmp(v, e.name)) { r = e.r; g = e.g; b = e.b; return; }
    const char* h = (v[0] == '#') ? v + 1 : v;
    if (strlen(h) == 6) {
        char* end = nullptr; long n = strtol(h, &end, 16);
        if (end && *end == 0) { r = ((n >> 16) & 0xFF) / 255.0f; g = ((n >> 8) & 0xFF) / 255.0f; b = (n & 0xFF) / 255.0f; }
    }
}

void config_parse_string(const char* text, Config& cfg) {
    if (!text) return;
    const char* p = text;
    while (*p) {
        const char* nl = strchr(p, '\n');
        const char* lineEnd = nl ? nl : p + strlen(p);
        char buf[256];
        size_t n = (size_t)(lineEnd - p); if (n > 255) n = 255;
        memcpy(buf, p, n); buf[n] = 0;

        if (char* hash = strchr(buf, '#')) *hash = 0;
        if (char* eq = strchr(buf, '=')) {
            *eq = 0;
            char* k = buf;    char* kend = k + strlen(k);
            char* v = eq + 1; char* vend = v + strlen(v);
            trim(k, kend); *kend = 0;
            trim(v, vend); *vend = 0;
            // strip surrounding quotes on the value (mode names may be quoted)
            if (vend - v >= 2 && ((v[0]=='"' && vend[-1]=='"') || (v[0]=='\'' && vend[-1]=='\''))) { v[strlen(v)-1]=0; ++v; }
            if (*k && *v) {
                if      (!strcmp(k, "controller_default_mode") || !strcmp(k, "controller_mode")) parse_mode(v, cfg.controller_default_mode);
                else if (!strcmp(k, "kbm_default_mode") || !strcmp(k, "kbm_mode"))               parse_mode(v, cfg.kbm_default_mode);
                else if (!strcmp(k, "switchable_modes")) parse_switchable(v, cfg.switchable_modes, cfg.switchable_count);
                else if (!strcmp(k, "kbm_toggle_key"))  parse_key(v, cfg.kbm_toggle_key);
                else if (!strcmp(k, "crosshair"))       parse_bool(v, cfg.crosshair);
                else if (!strcmp(k, "crosshair_gap"))       parse_float_any(v, cfg.crosshair_gap);
                else if (!strcmp(k, "crosshair_length"))    parse_float_any(v, cfg.crosshair_length);
                else if (!strcmp(k, "crosshair_thickness")) parse_float_any(v, cfg.crosshair_thickness);
                else if (!strcmp(k, "crosshair_dot"))       parse_bool(v, cfg.crosshair_dot);
                else if (!strcmp(k, "crosshair_color"))     parse_color(v, cfg.crosshair_r, cfg.crosshair_g, cfg.crosshair_b);
                else if (!strcmp(k, "crosshair_opacity"))   parse_float_any(v, cfg.crosshair_opacity);
                else if (!strcmp(k, "crosshair_outline"))   parse_bool(v, cfg.crosshair_outline);
                else if (!strcmp(k, "mouse_sensitivity"))   parse_float(v, cfg.mouse_sensitivity);
                else if (!strcmp(k, "controller_look_speed")) parse_float(v, cfg.controller_look_speed);
                else if (!strcmp(k, "controller_deadzone")) parse_float_any(v, cfg.controller_deadzone);
                else if (!strcmp(k, "controller_toggle"))   cfg.controller_toggle_double = strcasecmp(v, "single") != 0;
                else if (!strcmp(k, "zoom_out_hold"))       { char* e = nullptr; long n = strtol(v, &e, 10); if (e != v && n >= 1 && n <= 600) cfg.zoom_out_hold = (int)n; }
                else if (!strcmp(k, "nrm_max_zoom"))    parse_float_any(v, cfg.nrm_max_zoom);
                else if (!strcmp(k, "nrm_min_zoom"))    parse_float_any(v, cfg.nrm_min_zoom);
                else if (!strcmp(k, "nrm_flatten"))     parse_bool(v, cfg.nrm_flatten);
                else if (!strcmp(k, "nrm_pitch"))       parse_float(v, cfg.nrm_pitch);
                else if (!strcmp(k, "nrm_return_zoom")) parse_float_any(v, cfg.nrm_return_zoom);
                else if (!strcmp(k, "nrm_free_pitch"))  parse_bool(v, cfg.nrm_free_pitch);
                else if (!strcmp(k, "nrm_pitch_key"))   parse_key(v, cfg.nrm_pitch_key);
                else if (!strcmp(k, "free_mouse_key"))  parse_key(v, cfg.free_mouse_key);
                else if (!strcmp(k, "free_mouse_mode"))  cfg.free_mouse_toggle = strcasecmp(v, "toggle") == 0;
                else if (!strcmp(k, "free_mouse_wasd_exit")) parse_bool(v, cfg.free_mouse_wasd_exit);
                else if (!strcmp(k, "nrm_fov"))          parse_float_any(v, cfg.nrm_fov);
                else if (!strcmp(k, "key_normal"))       parse_key(v, cfg.key_normal);
                else if (!strcmp(k, "key_third_person")) parse_key(v, cfg.key_third_person);
                else if (!strcmp(k, "key_first_person")) parse_key(v, cfg.key_first_person);
                else if (!strcmp(k, "tp_min_zoom"))     parse_float(v, cfg.tp_min_zoom);
                else if (!strcmp(k, "tp_max_zoom"))     parse_float(v, cfg.tp_max_zoom);
                else if (!strcmp(k, "tp_pitch_speed"))  parse_float(v, cfg.tp_pitch_speed);
                else if (!strcmp(k, "tp_yaw_speed"))    parse_float(v, cfg.tp_yaw_speed);
                else if (!strcmp(k, "tp_invert_pitch")) parse_bool(v, cfg.tp_invert_pitch);
                else if (!strcmp(k, "tp_eye_height"))   parse_float_any(v, cfg.tp_eye_height);
                else if (!strcmp(k, "tp_side_offset"))  parse_float_any(v, cfg.tp_side_offset);
                else if (!strcmp(k, "tp_click_move"))   parse_bool(v, cfg.tp_click_move);
                else if (!strcmp(k, "tp_pitch_min"))    parse_float_any(v, cfg.tp_pitch_min);
                else if (!strcmp(k, "tp_pitch_max"))    parse_float_any(v, cfg.tp_pitch_max);
                else if (!strcmp(k, "tp_invert_yaw"))   parse_bool(v, cfg.tp_invert_yaw);
                else if (!strcmp(k, "tp_fov"))          parse_float_any(v, cfg.tp_fov);
                else if (!strcmp(k, "fp_min_zoom"))     parse_float(v, cfg.fp_min_zoom);
                else if (!strcmp(k, "fp_max_zoom"))     parse_float(v, cfg.fp_max_zoom);
                else if (!strcmp(k, "fp_pitch_speed"))  parse_float(v, cfg.fp_pitch_speed);
                else if (!strcmp(k, "fp_yaw_speed"))    parse_float(v, cfg.fp_yaw_speed);
                else if (!strcmp(k, "fp_invert_pitch")) parse_bool(v, cfg.fp_invert_pitch);
                else if (!strcmp(k, "fp_hide_model"))   parse_bool(v, cfg.fp_hide_model);
                else if (!strcmp(k, "fp_eye_height"))   parse_float_any(v, cfg.fp_eye_height);
                else if (!strcmp(k, "fp_click_move"))   parse_bool(v, cfg.fp_click_move);
                else if (!strcmp(k, "fp_pitch_min"))    parse_float_any(v, cfg.fp_pitch_min);
                else if (!strcmp(k, "fp_pitch_max"))    parse_float_any(v, cfg.fp_pitch_max);
                else if (!strcmp(k, "fp_invert_yaw"))   parse_bool(v, cfg.fp_invert_yaw);
                else if (!strcmp(k, "fp_fov"))          parse_float_any(v, cfg.fp_fov);
                else if (!strcmp(k, "look_smoothing"))  parse_float_any(v, cfg.look_smoothing);
            }
        }
        if (!nl) break;
        p = nl + 1;
    }
}

// The parent dirs (~/Library/Application Support) already exist, so one mkdir suffices.
static void ensure_dir(const char* path) { mkdir(path, 0755); }

Config load_config() {
    Config cfg = config_defaults();
    const char* home = getenv("HOME");
    if (!home) return cfg;

    // Centralized under the shared mods home ($BG3MODS_HOME, default the BG3Mods folder in
    // Application Support) so every mod's config lives in one place — via the loader or standalone.
    const char* mods_home = getenv("BG3MODS_HOME");
    char base[1024], dir[1152], file[1280];
    if (mods_home && *mods_home) snprintf(base, sizeof(base), "%s", mods_home);
    else snprintf(base, sizeof(base), "%s/Library/Application Support/BG3Mods", home);
    ensure_dir(base);
    snprintf(dir, sizeof(dir), "%s/BG3MacCameraTweaks", base);
    ensure_dir(dir);
    snprintf(file, sizeof(file), "%s/config.toml", dir);

    // One-time migration of the config from earlier locations/names: the pre-centralization
    // path, then the former BG3MacZoom folder (renamed to BG3MacCameraTweaks).
    struct stat st;
    if (stat(file, &st) != 0) {
        char oldfile[1280];
        snprintf(oldfile, sizeof(oldfile), "%s/BG3MacZoom/config.toml", base);
        if (stat(oldfile, &st) != 0)
            snprintf(oldfile, sizeof(oldfile), "%s/Library/Application Support/BG3MacZoom/config.toml", home);
        if (strcmp(oldfile, file) != 0 && stat(oldfile, &st) == 0) rename(oldfile, file);
    }

    FILE* f = fopen(file, "r");
    if (!f) {
        FILE* w = fopen(file, "w");
        if (w) {
            fputs(
                "# ============================================================================\n"
                "#  BG3MacCameraTweaks  -  configuration\n"
                "# ============================================================================\n"
                "# You can edit this file WHILE the game is running - just save, and the camera\n"
                "# updates within a second or two. Great for dialing in values by feel.\n"
                "# Lines starting with '#' are comments. Text values go in \"quotes\", numbers and\n"
                "# true/false do not. Delete this file to regenerate it with these defaults.\n"
                "#\n"
                "# Any *_key / key_* option takes a key name (letters, digits, f1-f12, tab, grave, ...),\n"
                "# a modifier (option/alt, control/ctrl, command, shift, left/right variants), OR a mouse\n"
                "# button (mousemiddle / mouseback / mousenext, or mouse2..mouse6 by macOS button number).\n"
                "# The mod can bind the side back/next buttons individually, which BG3's own bindings can't.\n"
                "\n"
                "\n"
                "# ============================================================================\n"
                "#  CAMERA MODES\n"
                "# ============================================================================\n"
                "# There are three camera modes:\n"
                "#\n"
                "#   normal        BG3's usual camera: free zoom + click-to-move. Optional classic\n"
                "#                 tweaks (further zoom-out, etc.) are in the 'normal mode' section.\n"
                "#   third_person  Over-the-shoulder action cam. You steer the look with the stick\n"
                "#                 or mouse and move with WASD; your character stays visible.\n"
                "#   first_person  True ego view: look around, move with WASD, your own character\n"
                "#                 model is hidden so it doesn't block the view.\n"
                "#\n"
                "# Controller and mouse/keyboard are tracked separately - BG3 knows which you're\n"
                "# using and each remembers its own mode. During combat, dialogue and menus the\n"
                "# mod automatically steps aside and BG3's normal cameras take over.\n"
                "\n"
                "# The mode each input device STARTS in when you load a game.\n"
                "# One of: normal / third_person / first_person.\n"
                "controller_default_mode = \"normal\"\n"
                "kbm_default_mode        = \"normal\"\n"
                "\n"
                "# The list of modes you can flip through in-game, in order. Pressing the toggle\n"
                "# (see below) switches the ACTIVE device to the next mode here and wraps around.\n"
                "# Trim it to just the modes you want, e.g. \"first_person, normal\".\n"
                "switchable_modes = \"normal, third_person, first_person\"\n"
                "\n"
                "# How you switch modes at runtime:\n"
                "#   Controller       -  double-tap R3 (press the right stick in). Fixed, not configurable.\n"
                "#   Mouse/keyboard   -  press the key named below.\n"
                "# kbm_toggle_key accepts a key NAME: grave (the default; that's the backtick ` key\n"
                "# on a US layout, or the < key next to Z/Y on a German ISO layout), tab, f1-f12,\n"
                "# any letter or digit, and more. (A raw macOS keycode number also works.)\n"
                "# Tip: don't use w/a/s/d - those move your character.\n"
                "kbm_toggle_key = \"grave\"\n"
                "\n"
                "# Optional: jump the mouse/keyboard device STRAIGHT to a mode with one key (instead of\n"
                "# cycling). Handy to pop to normal for the hotbar/looting and back. Empty = unbound.\n"
                "key_normal       = \"\"\n"
                "key_third_person = \"\"\n"
                "key_first_person = \"\"\n"
                "\n"
                "# Cursor freeing for UI panels: in third/first-person the cursor is locked to the aim\n"
                "# reticle, but when you open a menu (inventory, journal, spellbook, ...) it is freed so\n"
                "# you can click; pressing the same panel key again (or Esc) re-locks it. The panel\n"
                "# hotkeys are read automatically from your in-game keybindings, so this needs no config.\n"
                "\n"
                "\n"
                "# ============================================================================\n"
                "#  AIM CURSOR  (third-person & first-person, mouse/keyboard)\n"
                "# ============================================================================\n"
                "# In these modes the mouse cursor is locked to the centre of the screen and acts\n"
                "# as an aim reticle: whatever is centred is what you hover and left-click to use.\n"
                "# Your own (centred) character is skipped, and the mod aims THROUGH your body so\n"
                "# you can target the thing right in front of you.\n"
                "#   true   keep that centre cursor visible (turns into BG3's hand over usable things)\n"
                "#   false  hide it for a completely clean view\n"
                "crosshair = true\n"
                "# Crosshair look (only when crosshair = true), all in pixels:\n"
                "crosshair_gap       = 4      # empty gap in the middle\n"
                "crosshair_length    = 8      # length of each arm\n"
                "crosshair_thickness = 2      # line thickness\n"
                "crosshair_dot       = true   # small dot in the centre\n"
                "crosshair_color     = \"white\"  # white/green/red/yellow/cyan/magenta/orange/gray or #RRGGBB\n"
                "crosshair_opacity   = 0.95   # 0..1 line/dot opacity\n"
                "crosshair_outline   = true   # dark halo behind the lines for contrast\n"
                "\n"
                "# Free-mouse hold key: HOLD it (in first/third-person) to unlock the aim cursor so you\n"
                "# can move it freely and click things the locked reticle can't reach - container item\n"
                "# lists, the hotbar, UI. The camera holds still while you hold it; let go to re-lock and\n"
                "# aim again. Accepts a key name including modifiers (option/alt, control/ctrl, command,\n"
                "# shift, left/right variants), any letter/digit, OR a mouse button: mousemiddle,\n"
                "# mouseback, mousenext (BG3 can't bind the side buttons separately, but this mod can;\n"
                "# if a side button doesn't respond, try mouse2..mouse6 to find its number).\n"
                "free_mouse_key = \"option\"   # left Option (⌥), between Control and Command\n"
                "# How the free-mouse key behaves: \"hold\" (free only while held) or \"toggle\" (tap on/off).\n"
                "free_mouse_mode = \"hold\"\n"
                "# Pressing a movement key (WASD) exits free-mouse and re-locks the aim cursor. Handy with\n"
                "# \"toggle\" so you don't have to tap the key again to walk. true / false.\n"
                "free_mouse_wasd_exit = true\n"
                "\n"
                "\n"
                "# ============================================================================\n"
                "#  INPUT TUNING\n"
                "# ============================================================================\n"
                "# Per-mode look sensitivity is *_pitch_speed / *_yaw_speed below. These are extra,\n"
                "# device-specific fine-tuning knobs on top of that.\n"
                "mouse_sensitivity     = 1.0    # extra multiplier for mouse look (mouse only)\n"
                "controller_look_speed = 1.0    # extra multiplier for controller vertical look\n"
                "controller_deadzone   = 0.15   # ignore right-stick input below this magnitude\n"
                "controller_toggle     = \"double\" # R3 mode switch: 'double' (double-tap) or 'single'\n"
                "zoom_out_hold         = 45     # frames the normal-return zoom-out holds (see nrm_return_zoom)\n"
                "look_smoothing        = 0.0    # 0 = instant/raw look; higher (up to ~0.9) = smoother but laggier\n"
                "\n"
                "\n"
                "# ============================================================================\n"
                "#  NORMAL MODE  -  classic tweaks for BG3's usual camera\n"
                "# ============================================================================\n"
                "# These only apply in 'normal' mode. Set a value to 0 (or false) to leave that\n"
                "# aspect exactly as vanilla BG3.\n"
                "\n"
                "# How far the camera can zoom OUT. Vanilla stops at about 12.\n"
                "# Higher = lean back and see much more of the area. 0 = leave vanilla.\n"
                "nrm_max_zoom = 30.0\n"
                "\n"
                "# How close the camera can zoom IN. Vanilla stops at about 3.5.\n"
                "# LOWER = get closer (0.5 is right over the shoulder). Must be below nrm_max_zoom.\n"
                "# 0 = leave vanilla.\n"
                "nrm_min_zoom = 0.5\n"
                "\n"
                "# Allow a flatter, more horizontal angle instead of BG3's auto top-down tilt.\n"
                "# true = use the angle below, false = leave vanilla.\n"
                "nrm_flatten = false\n"
                "\n"
                "# The flattened angle in degrees (only used when nrm_flatten = true).\n"
                "# Smaller = flatter / more horizon, larger = steeper. Vanilla is around 40.\n"
                "nrm_pitch = 20.0\n"
                "\n"
                "# When you cycle back to normal mode, the camera zooms out to this distance as a\n"
                "# top-down cue. 0 = don't (leave the distance as-is).\n"
                "nrm_return_zoom = 15.0\n"
                "\n"
                "# Manual vertical tilt for the normal camera (BG3 normally only tilts with zoom).\n"
                "# With this on, HOLD the key below and drag the mouse up/down to tilt the camera;\n"
                "# let go and the angle stays put (zoom then only changes distance, not the angle).\n"
                "# Cycle away from normal and back to reset to BG3's automatic tilt.\n"
                "nrm_free_pitch = true\n"
                "# The key you HOLD to drag-tilt. Accepts a key name (letters, digits, f1-f12, tab,\n"
                "# grave, ...). Pick one you don't need during play - it's swallowed while held.\n"
                "nrm_pitch_key  = \"t\"\n"
                "\n"
                "# Field of view in normal mode, in degrees (0 = leave BG3's default ≈ 45; higher = wider).\n"
                "nrm_fov = 0\n"
                "\n"
                "\n"
                "# ============================================================================\n"
                "#  THIRD-PERSON MODE\n"
                "# ============================================================================\n"
                "# Over-the-shoulder action cam. Look + WASD; your character stays visible.\n"
                "\n"
                "tp_min_zoom     = 1.0    # closest the camera can sit to your character\n"
                "tp_max_zoom     = 3.5    # resting distance - bigger = further back / more over-the-shoulder\n"
                "tp_pitch_speed  = 1.0    # how fast looking up/down responds (bigger = faster)\n"
                "tp_yaw_speed    = 1.0    # how fast turning left/right responds (bigger = faster)\n"
                "tp_invert_pitch = false  # true = push up to look down (inverted vertical look)\n"
                "tp_invert_yaw   = false  # true = invert horizontal mouse-look\n"
                "tp_fov          = 0      # field of view in degrees (0 = leave BG3 default; default is ~55)\n"
                "tp_eye_height   = 0.15   # nudge the look point up (+) or down (-), in world units\n"
                "tp_side_offset  = 0.35   # over-the-shoulder: shift camera sideways so you're off-centre (+/-)\n"
                "tp_click_move   = false  # true = keep BG3 click-to-move; false = disable it (you move with WASD)\n"
                "tp_pitch_min    = -60    # look-UP limit in degrees (more negative = look further up)\n"
                "tp_pitch_max    = 75     # look-DOWN limit in degrees (larger = look further down)\n"
                "\n"
                "\n"
                "# ============================================================================\n"
                "#  FIRST-PERSON MODE\n"
                "# ============================================================================\n"
                "# True ego view. Look + WASD; your own model is hidden.\n"
                "\n"
                "fp_min_zoom     = 0.01   # keep just above 0 (0 collapses the camera to a black screen)\n"
                "fp_max_zoom     = 0.01   # camera distance - keep tiny so the view sits right at the eyes\n"
                "fp_pitch_speed  = 2.0    # how fast looking up/down responds (bigger = faster)\n"
                "fp_yaw_speed    = 1.5    # how fast turning left/right responds (bigger = faster)\n"
                "fp_invert_pitch = false  # true = push up to look down (inverted vertical look)\n"
                "fp_invert_yaw   = false  # true = invert horizontal mouse-look\n"
                "fp_fov          = 0      # field of view in degrees (0 = leave BG3 default ≈ 45; higher = wider)\n"
                "fp_hide_model   = true   # hide your own character model so it doesn't fill the view\n"
                "fp_eye_height   = 0.07   # raise (+) or lower (-) the eye height, in world units\n"
                "fp_click_move   = false  # true = keep BG3 click-to-move; false = disable it (you move with WASD)\n"
                "fp_pitch_min    = -60    # look-UP limit in degrees (more negative = look further up)\n"
                "fp_pitch_max    = 75     # look-DOWN limit in degrees (larger = look further down)\n",
                w);
            fclose(w);
        }
    } else {
        // Read the whole file — the generated template plus user additions can exceed a small fixed
        // buffer, and truncating silently drops trailing keys (they fall back to defaults).
        fseek(f, 0, SEEK_END);
        long size = ftell(f);
        if (size < 0) size = 0;
        fseek(f, 0, SEEK_SET);
        char* buf = (char*)malloc((size_t)size + 1);
        if (buf) {
            size_t n = fread(buf, 1, (size_t)size, f);
            buf[n] = 0;
            fclose(f);
            config_parse_string(buf, cfg);
            free(buf);
        } else {
            fclose(f);
        }
    }

    // Normalize the cycle: never empty, and always able to reach each device's default mode. Append
    // any default that isn't listed (so a runtime toggle can always return to where it started).
    if (cfg.switchable_count < 1) {
        cfg.switchable_modes[0] = cfg.controller_default_mode;
        cfg.switchable_count = 1;
    }
    int wanted[2] = { cfg.controller_default_mode, cfg.kbm_default_mode };
    for (int d = 0; d < 2; d++) {
        bool present = false;
        for (int i = 0; i < cfg.switchable_count; i++) if (cfg.switchable_modes[i] == wanted[d]) present = true;
        if (!present && cfg.switchable_count < 3) cfg.switchable_modes[cfg.switchable_count++] = wanted[d];
    }
    return cfg;
}
