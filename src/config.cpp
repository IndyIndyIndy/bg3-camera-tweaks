#include "config.h"
#include <cstdlib>
#include <cstring>
#include <cstdio>
#include <strings.h>
#include <sys/stat.h>

Config config_defaults() {
    return Config{ /*max_zoom*/30.0f, /*min_zoom_enable*/false, /*min_zoom*/1.5f,
                   /*unlock_pitch*/false, /*pitch_deg*/20.0f,
                   /*first_person_controller*/false, /*first_person_kbm*/false,
                   /*fp_min_zoom*/0.1f, /*fp_max_zoom*/1.0f,
                   /*fp_pitch_speed*/1.0f, /*fp_yaw_speed*/1.0f, /*fp_invert_pitch*/false,
                   /*fp_hide_model*/true, /*fp_eye_height*/0.0f };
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

static void parse_bool(const char* v, bool& out) {
    if (!strcasecmp(v, "true")  || !strcmp(v, "1")) out = true;
    else if (!strcasecmp(v, "false") || !strcmp(v, "0")) out = false;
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
            if (*k && *v) {
                if      (!strcmp(k, "max_zoom"))        parse_float(v, cfg.max_zoom);
                else if (!strcmp(k, "min_zoom"))        parse_float(v, cfg.min_zoom);
                else if (!strcmp(k, "pitch_deg"))       parse_float(v, cfg.pitch_deg);
                else if (!strcmp(k, "min_zoom_enable")) parse_bool(v, cfg.min_zoom_enable);
                else if (!strcmp(k, "unlock_pitch"))    parse_bool(v, cfg.unlock_pitch);
                else if (!strcmp(k, "first_person_controller")) parse_bool(v, cfg.first_person_controller);
                else if (!strcmp(k, "first_person_kbm"))        parse_bool(v, cfg.first_person_kbm);
                else if (!strcmp(k, "first_person"))    parse_bool(v, cfg.first_person_controller);  // legacy alias
                else if (!strcmp(k, "fp_min_zoom"))     parse_float(v, cfg.fp_min_zoom);
                else if (!strcmp(k, "fp_max_zoom"))     parse_float(v, cfg.fp_max_zoom);
                else if (!strcmp(k, "fp_pitch_speed"))  parse_float(v, cfg.fp_pitch_speed);
                else if (!strcmp(k, "fp_yaw_speed"))    parse_float(v, cfg.fp_yaw_speed);
                else if (!strcmp(k, "fp_invert_pitch")) parse_bool(v, cfg.fp_invert_pitch);
                else if (!strcmp(k, "fp_hide_model"))   parse_bool(v, cfg.fp_hide_model);
                else if (!strcmp(k, "fp_eye_height"))   { char* e=nullptr; float f=strtof(v,&e); if (e!=v) cfg.fp_eye_height=f; }
            }
        }
        if (!nl) break;
        p = nl + 1;
    }
}

void config_apply_env(Config& cfg) {
    if (const char* v = getenv("BG3_ZOOM_MAX")) parse_float(v, cfg.max_zoom);
}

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
                "# Created automatically on first launch. Edit and save while the game runs;\n"
                "# changes apply within a couple of seconds, no restart needed.\n"
                "# Environment variables override these values (e.g. BG3_ZOOM_MAX overrides max_zoom).\n"
                "\n"
                "# Maximum camera zoom-out distance (how far the camera can pull back).\n"
                "# Vanilla limits are 12 (exploration), 15 (combat), 19 (special cameras).\n"
                "# This raises all of them to the value below. Values up to 50 work; the default is 30.\n"
                "max_zoom        = 30.0\n"
                "\n"
                "# Allow zooming in CLOSER than vanilla. Vanilla minimum distance is 3.5 (exploration).\n"
                "# When enabled, the minimum is lowered to min_zoom. Leave false for vanilla behaviour.\n"
                "min_zoom_enable = false\n"
                "min_zoom        = 1.5\n"
                "\n"
                "# Camera pitch (vertical angle). Vanilla keeps a fairly top-down angle (~40 degrees)\n"
                "# that automatically steepens as you zoom out; there is no free vertical tilt with\n"
                "# mouse/keyboard. When enabled, the camera is fixed to a flatter angle (more horizon,\n"
                "# a 3rd-person feel). pitch_deg is that angle in degrees: smaller = flatter,\n"
                "# larger = steeper/more top-down. Leave false for vanilla behaviour.\n"
                "unlock_pitch    = false\n"
                "pitch_deg       = 20.0\n"
                "\n"
                "# First-person view, a self-contained mode. When engaged, ALL of the settings above\n"
                "# are ignored: the exploration camera is fixed to the fp_* zoom distances below and\n"
                "# (controller) the right stick's vertical axis looks up/down instead of zooming.\n"
                "# Enabled per input device -- BG3 switches between controller and mouse/keyboard live:\n"
                "#   first_person_controller: applies while a controller is the active input.\n"
                "#   first_person_kbm:        applies while mouse/keyboard is active.\n"
                "# Switching input device engages/disengages accordingly. Double-tap R3 toggles the\n"
                "# controller one at runtime. Combat and dialog keep BG3's normal cameras.\n"
                "first_person_controller = false\n"
                "first_person_kbm        = false\n"
                "fp_min_zoom     = 0.1\n"    // fixed first-person min distance (keep > 0)
                "fp_max_zoom     = 1.0\n"    // fixed first-person view distance (smaller = closer)
                "fp_pitch_speed  = 1.0\n"    // vertical-look (up/down) sensitivity
                "fp_yaw_speed    = 1.0\n"    // horizontal-look (turn) speed; 1.0 = vanilla, >1 faster
                "fp_invert_pitch = false\n"  // flip look up/down
                "fp_hide_model   = true\n"   // hide your own character's model (live-toggleable)
                "fp_eye_height   = 0.0\n",   // raise the eye/camera height (world units; try 0.5-1.5)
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
