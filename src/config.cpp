#include "config.h"
#include <cstdlib>
#include <cstring>
#include <cstdio>
#include <strings.h>
#include <sys/stat.h>

Config config_defaults() {
    return Config{ /*controller_default_mode*/CAM_THIRD_PERSON, /*kbm_default_mode*/CAM_THIRD_PERSON,
                   /*switchable_modes*/{CAM_NORMAL, CAM_THIRD_PERSON, CAM_FIRST_PERSON}, /*switchable_count*/3,
                   /*kbm_toggle_key*/50, /*crosshair*/true,
                   /*nrm_max_zoom*/0.0f, /*nrm_min_zoom*/0.0f, /*nrm_flatten*/false, /*nrm_pitch*/20.0f,
                   /*tp_min_zoom*/1.0f, /*tp_max_zoom*/3.5f, /*tp_pitch_speed*/1.0f,
                   /*tp_yaw_speed*/1.0f, /*tp_invert_pitch*/false, /*tp_eye_height*/0.0f,
                   /*fp_min_zoom*/0.01f, /*fp_max_zoom*/0.01f, /*fp_pitch_speed*/2.0f,
                   /*fp_yaw_speed*/1.5f, /*fp_invert_pitch*/false, /*fp_hide_model*/true,
                   /*fp_eye_height*/0.05f };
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
    };
    for (auto& e : tbl) if (!strcasecmp(v, e.name)) { out = e.code; return; }
    char* end = nullptr; long n = strtol(v, &end, 10);   // fall back to a raw numeric keycode
    if (end != v && n >= 0 && n < 256) out = (int)n;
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
                else if (!strcmp(k, "nrm_max_zoom"))    parse_float_any(v, cfg.nrm_max_zoom);
                else if (!strcmp(k, "nrm_min_zoom"))    parse_float_any(v, cfg.nrm_min_zoom);
                else if (!strcmp(k, "nrm_flatten"))     parse_bool(v, cfg.nrm_flatten);
                else if (!strcmp(k, "nrm_pitch"))       parse_float(v, cfg.nrm_pitch);
                else if (!strcmp(k, "tp_min_zoom"))     parse_float(v, cfg.tp_min_zoom);
                else if (!strcmp(k, "tp_max_zoom"))     parse_float(v, cfg.tp_max_zoom);
                else if (!strcmp(k, "tp_pitch_speed"))  parse_float(v, cfg.tp_pitch_speed);
                else if (!strcmp(k, "tp_yaw_speed"))    parse_float(v, cfg.tp_yaw_speed);
                else if (!strcmp(k, "tp_invert_pitch")) parse_bool(v, cfg.tp_invert_pitch);
                else if (!strcmp(k, "tp_eye_height"))   parse_float_any(v, cfg.tp_eye_height);
                else if (!strcmp(k, "fp_min_zoom"))     parse_float(v, cfg.fp_min_zoom);
                else if (!strcmp(k, "fp_max_zoom"))     parse_float(v, cfg.fp_max_zoom);
                else if (!strcmp(k, "fp_pitch_speed"))  parse_float(v, cfg.fp_pitch_speed);
                else if (!strcmp(k, "fp_yaw_speed"))    parse_float(v, cfg.fp_yaw_speed);
                else if (!strcmp(k, "fp_invert_pitch")) parse_bool(v, cfg.fp_invert_pitch);
                else if (!strcmp(k, "fp_hide_model"))   parse_bool(v, cfg.fp_hide_model);
                else if (!strcmp(k, "fp_eye_height"))   parse_float_any(v, cfg.fp_eye_height);
            }
        }
        if (!nl) break;
        p = nl + 1;
    }
}

void config_apply_env(Config& cfg) { (void)cfg; }

// The parent dirs (~/Library/Application Support) already exist, so one mkdir suffices.
static void ensure_dir(const char* path) { mkdir(path, 0755); }

Config load_config() {
    Config cfg = config_defaults();
    const char* home = getenv("HOME");
    if (!home) { config_apply_env(cfg); return cfg; }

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
                "# BG3MacCameraTweaks configuration.\n"
                "# Edit and save while the game runs; changes apply within a second or two.\n"
                "\n"
                "# Camera modes. BG3 switches the active input device live (controller vs mouse/keyboard);\n"
                "# each device keeps its own current mode. Available modes:\n"
                "#   normal        - BG3's usual camera + click-to-move; optional classic tweaks below\n"
                "#   third_person  - over-the-shoulder action cam: stick/mouse look + WASD, model visible\n"
                "#   first_person  - ego view: look + WASD, your own model hidden\n"
                "# Combat, dialog and menus always fall back to BG3's normal cameras automatically.\n"
                "\n"
                "# The mode each device STARTS in (must be one of switchable_modes, else it's added):\n"
                "controller_default_mode = \"third_person\"\n"
                "kbm_default_mode        = \"third_person\"\n"
                "# The ordered ring of modes the runtime toggle cycles through. Toggle = double-tap R3\n"
                "# (controller) or kbm_toggle_key (mouse/keyboard); each press advances to the next.\n"
                "switchable_modes = \"normal, third_person, first_person\"\n"
                "# Physical key that cycles the mouse/keyboard mode. Names: grave (default, = backtick on\n"
                "# US / '<' on German ISO), tab, f1-f12, letters, digits, ... or a raw macOS keycode.\n"
                "# Avoid w/a/s/d (used for movement).\n"
                "kbm_toggle_key = \"grave\"\n"
                "\n"
                "# In third/first-person on mouse/keyboard the cursor locks to screen centre (aim\n"
                "# reticle): what's centred is what you hover/target; left-click interacts. crosshair\n"
                "# keeps that centre cursor visible (BG3's hand appears over interactables); false hides it.\n"
                "crosshair = true\n"
                "\n"
                "# --- normal-mode tweaks: classic zoom/pitch for BG3's usual camera. Apply only in\n"
                "#     'normal' mode. 0 / false = leave that aspect at untouched vanilla. ---\n"
                "# How far the camera can pull OUT. 0 = vanilla (~12). Higher = see more (e.g. 30).\n"
                "nrm_max_zoom = 0.0\n"
                "# Nearest distance you can zoom IN to. 0 = vanilla (3.5). LOWER = deeper (e.g. 0.5 is\n"
                "# right over the shoulder). Must be below nrm_max_zoom to take effect.\n"
                "nrm_min_zoom = 0.0\n"
                "# Fix a flatter, more horizontal camera angle (more horizon) instead of vanilla's\n"
                "# auto-steepening top-down. false = vanilla angle.\n"
                "nrm_flatten  = false\n"
                "# The flattened angle in degrees (only if nrm_flatten = true). Smaller = flatter,\n"
                "# larger = steeper; vanilla is ~40.\n"
                "nrm_pitch    = 20.0\n"
                "\n"
                "# --- third_person settings ---\n"
                "tp_min_zoom     = 1.0\n"    // min camera distance
                "tp_max_zoom     = 3.5\n"    // view distance (bigger = further back)
                "tp_pitch_speed  = 1.0\n"    // vertical-look sensitivity
                "tp_yaw_speed    = 1.0\n"    // horizontal-look (turn) speed
                "tp_invert_pitch = false\n"  // flip look up/down
                "tp_eye_height   = 0.0\n"    // raise the camera-target height (world units)
                "\n"
                "# --- first_person settings ---\n"
                "fp_min_zoom     = 0.01\n"   // fixed min distance (keep > 0)
                "fp_max_zoom     = 0.01\n"   // fixed view distance (smaller = closer to true eye)
                "fp_pitch_speed  = 2.0\n"    // vertical-look sensitivity
                "fp_yaw_speed    = 1.5\n"    // horizontal-look (turn) speed
                "fp_invert_pitch = false\n"  // flip look up/down
                "fp_hide_model   = true\n"   // hide your own character's model
                "fp_eye_height   = 0.05\n",  // raise the eye/camera height (world units)
                w);
            fclose(w);
        }
    } else {
        char buf[8192];
        size_t n = fread(buf, 1, sizeof(buf) - 1, f);
        buf[n] = 0;
        fclose(f);
        config_parse_string(buf, cfg);
    }
    config_apply_env(cfg);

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
