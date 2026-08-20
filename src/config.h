#pragma once

// Camera mode, selectable per input device.
enum CamMode {
    CAM_NORMAL = 0,        // BG3's normal camera + optional classic tweaks (nrm_*); defaults to untouched
    CAM_THIRD_PERSON = 1,  // over-the-shoulder action cam: stick/mouse look + WASD, model visible
    CAM_FIRST_PERSON = 2,  // ego view: look + WASD, own model hidden
};

struct Config {
    // Which camera mode each input device uses. BG3 switches input device live (controller vs
    // mouse/keyboard); each gets its own mode. A runtime toggle (R3 / key) flips mode <-> normal.
    int controller_mode;    // CamMode; default CAM_THIRD_PERSON
    int kbm_mode;           // CamMode; default CAM_THIRD_PERSON

    // In third/first-person on mouse/keyboard the cursor is locked to screen centre (aim reticle):
    // whatever's centred is what you hover/target, left-click interacts. crosshair keeps that centre
    // cursor visible (turns into BG3's hand over interactables); false hides it for a clean view.
    bool crosshair;         // default true

    // normal (BG3's usual camera + click-to-move). Optional classic tweaks; 0 / false = untouched.
    float nrm_max_zoom;     // max zoom-out distance (0 = vanilla ~12/15/19); e.g. 30 to see more
    float nrm_min_zoom;     // min zoom-in distance (0 = vanilla 3.5); lower = closer
    bool  nrm_flatten;      // fix a flatter camera angle
    float nrm_pitch;        // that angle in degrees (smaller = flatter); only if nrm_flatten

    // third_person (over-the-shoulder): look + WASD, model stays visible, camera pulled back.
    float tp_min_zoom;      // min camera distance; default 1.0
    float tp_max_zoom;      // view distance (bigger = further back / more over-the-shoulder); default 3.5
    float tp_pitch_speed;   // vertical-look sensitivity; default 1.0
    float tp_yaw_speed;     // horizontal-look (turn) speed; default 1.0
    bool  tp_invert_pitch;  // invert vertical look; default false
    float tp_eye_height;    // additive eye/camera-target height (world units); default 0.0

    // first_person (ego): look + WASD, own model hidden, camera at eye distance.
    float fp_min_zoom;      // fixed min distance; default 0.1
    float fp_max_zoom;      // fixed view distance (small = closer to true eye); default 1.0
    float fp_pitch_speed;   // vertical-look sensitivity; default 1.0
    float fp_yaw_speed;     // horizontal-look (turn) speed; default 1.0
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
