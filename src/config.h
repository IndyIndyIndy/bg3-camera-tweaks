#pragma once

struct Config {
    float max_zoom;         // vanilla 12/15/19; default 30
    bool  min_zoom_enable;
    float min_zoom;         // vanilla 3.5; default 1.5
    bool  unlock_pitch;
    float pitch_deg;        // smaller = flatter; default 20

    // First-person (controller mode only). See docs/superpowers/specs/2026-08-19-*.
    bool  first_person;     // master switch; default false
    float fp_distance;      // fixed camera distance in first-person (0..); default 0.15
    float fp_eye_height;    // eye-height adjustment; default 1.0
    float fp_pitch_speed;   // vertical-look sensitivity (driven-pitch path); default 1.0
    bool  fp_invert_pitch;  // invert vertical look; default false

    // RE poke tool (diagnostic): write poke_value to config_root + poke_offset each tick.
    // poke_offset < 0 disables. Used to locate the eye-height / collision fields.
    int   poke_offset;      // default -1 (off); accepts 0x hex
    float poke_value;       // default 0

    // RE camera-value locator (diagnostic diff-scanner). scan is a command that runs once when
    // it changes: 1 = baseline snapshot; 2 = keep candidates that CHANGED; 3 = keep UNCHANGED.
    // Only floats within [scan_lo, scan_hi] are considered; "changed" means |delta| >= scan_delta.
    int   scan;             // default 0 (idle)
    float scan_lo;          // default -6.3 (radians range)
    float scan_hi;          // default 6.3
    float scan_delta;       // default 0.05
};

Config config_defaults();

// Parses key = value lines ('#' comments), overwriting only the keys present.
void config_parse_string(const char* text, Config& cfg);

// BG3_ZOOM_MAX overrides max_zoom.
void config_apply_env(Config& cfg);

// Loads config.toml (creating it with commented defaults if absent), then applies env overrides.
Config load_config();
