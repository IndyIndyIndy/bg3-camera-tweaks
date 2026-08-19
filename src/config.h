#pragma once

struct Config {
    // Normal camera (mouse/keyboard or controller). Ignored entirely when first_person is on.
    float max_zoom;         // vanilla 12/15/19; default 30
    bool  min_zoom_enable;
    float min_zoom;         // vanilla 3.5; default 1.5
    bool  unlock_pitch;
    float pitch_deg;        // smaller = flatter; default 20

    // First-person, a self-contained mode. When engaged, the settings above are ignored; the
    // exploration camera uses the fp_* values below. Enabled per input device (BG3 switches between
    // controller and mouse/keyboard live): first_person_controller applies in controller mode,
    // first_person_kbm in mouse/keyboard mode. See docs/superpowers/specs/2026-08-19-*.
    bool  first_person_controller;  // first-person while a controller is the active input; default false
    bool  first_person_kbm;         // first-person while mouse/keyboard is active; default false
    float fp_min_zoom;      // fixed first-person min distance; default 0.1
    float fp_max_zoom;      // fixed first-person max distance (effectively the view distance); default 1.0
    float fp_pitch_speed;   // vertical-look sensitivity; default 1.0
    float fp_yaw_speed;     // horizontal-look (turn) speed multiplier; default 1.0 (vanilla)
    bool  fp_invert_pitch;  // invert vertical look; default false
    bool  fp_hide_model;    // hide the controlled character's own model; default true
    float fp_eye_height;    // additive eye-height raise (world units); default 0.0
};

Config config_defaults();

// Parses key = value lines ('#' comments), overwriting only the keys present.
void config_parse_string(const char* text, Config& cfg);

// BG3_ZOOM_MAX overrides max_zoom.
void config_apply_env(Config& cfg);

// Loads config.toml (creating it with commented defaults if absent), then applies env overrides.
Config load_config();
