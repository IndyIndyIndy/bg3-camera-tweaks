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
};

Config config_defaults();

// Parses key = value lines ('#' comments), overwriting only the keys present.
void config_parse_string(const char* text, Config& cfg);

// BG3_ZOOM_MAX overrides max_zoom.
void config_apply_env(Config& cfg);

// Loads config.toml (creating it with commented defaults if absent), then applies env overrides.
Config load_config();
