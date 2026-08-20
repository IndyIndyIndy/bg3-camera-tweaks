#include "config.h"
#include <cstdlib>
#include <cstring>
#include <cstdio>
#include <strings.h>
#include <sys/stat.h>

Config config_defaults() {
    return Config{ /*controller_mode*/CAM_THIRD_PERSON, /*kbm_mode*/CAM_THIRD_PERSON, /*crosshair*/true,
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
                if      (!strcmp(k, "controller_mode")) parse_mode(v, cfg.controller_mode);
                else if (!strcmp(k, "kbm_mode"))        parse_mode(v, cfg.kbm_mode);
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
                "# Camera mode per input device. BG3 switches input live (controller vs mouse/keyboard);\n"
                "# each device gets its own mode. A runtime toggle flips the active device mode <-> vanilla:\n"
                "# double-tap R3 (controller), or the toggle key (mouse/keyboard).\n"
                "#   normal        - BG3's usual camera + click-to-move; optional classic tweaks below\n"
                "#   third_person  - over-the-shoulder action cam: stick/mouse look + WASD, model visible\n"
                "#   first_person  - ego view: look + WASD, your own model hidden\n"
                "# Combat, dialog and menus always fall back to BG3's normal cameras automatically.\n"
                "controller_mode = \"third_person\"\n"
                "kbm_mode        = \"third_person\"\n"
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
    return cfg;
}
