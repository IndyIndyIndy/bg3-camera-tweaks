#pragma once

// A key binding of the form (kMouseCodeBase + macOS buttonNumber) is a mouse button rather than a
// keyCode; parse_key encodes side/middle mouse buttons this way and the input monitor decodes them.
static const int kMouseCodeBase = 1000;

// Camera mode, selectable per input device.
enum CamMode {
    CAM_NORMAL = 0,        // BG3's normal camera + optional classic tweaks (nrm_*); defaults to untouched
    CAM_THIRD_PERSON = 1,  // over-the-shoulder action cam: stick/mouse look + WASD, model visible
    CAM_FIRST_PERSON = 2,  // ego view: look + WASD, own model hidden
};

struct Config {
    // Each input device starts in its default mode and can be cycled at runtime through
    // switchable_modes (R3 double-tap on the pad, kbm_toggle_key on mouse/keyboard). BG3 switches the
    // active input device live (controller vs mouse/keyboard); each device keeps its own current mode.
    int controller_default_mode;  // CamMode the controller starts in; default CAM_NORMAL
    int kbm_default_mode;         // CamMode mouse/keyboard starts in; default CAM_NORMAL
    int switchable_modes[3];      // ordered cycle ring; the toggle advances through these
    int switchable_count;         // number of valid entries in switchable_modes (1..3)
    int kbm_toggle_key;           // physical keyCode of the mouse/keyboard cycle key; default 50

    // In third/first-person on mouse/keyboard the cursor is locked to screen centre (aim reticle):
    // whatever's centred is what you hover/target, left-click interacts. crosshair keeps that centre
    // cursor visible (turns into BG3's hand over interactables); false hides it for a clean view.
    bool crosshair;         // default true
    // Crosshair appearance (when crosshair = true). Colour accepts a name (white/black/red/green/
    // blue/yellow/cyan/magenta/orange/gray/grey) or #RRGGBB; stored as RGB 0..1.
    float crosshair_gap;        // half-size of the centre gap (px); default 4
    float crosshair_length;     // arm length (px); default 8
    float crosshair_thickness;  // line thickness (px); default 2
    bool  crosshair_dot;        // draw a centre dot; default true
    float crosshair_r, crosshair_g, crosshair_b;  // colour; default white (1,1,1)

    // normal (BG3's usual camera + click-to-move). Optional classic tweaks; 0 / false = untouched.
    float nrm_max_zoom;     // max zoom-out distance (0 = vanilla ~12/15/19); e.g. 30 to see more
    float nrm_min_zoom;     // min zoom-in distance (0 = vanilla 3.5); lower = closer
    bool  nrm_flatten;      // fix a flatter camera angle
    float nrm_pitch;        // that angle in degrees (smaller = flatter); only if nrm_flatten
    float nrm_return_zoom;  // zoom-out distance cued when cycling back to normal (0 = disable); default 15

    // third_person (over-the-shoulder): look + WASD, model stays visible, camera pulled back.
    float tp_min_zoom;      // min camera distance; default 1.0
    float tp_max_zoom;      // view distance (bigger = further back / more over-the-shoulder); default 3.5
    float tp_pitch_speed;   // vertical-look sensitivity; default 1.0
    float tp_yaw_speed;     // horizontal-look (turn) speed; default 1.0
    bool  tp_invert_pitch;  // invert vertical look; default false
    float tp_eye_height;    // additive eye/camera-target height (world units); default 0.15
    float tp_side_offset;   // over-the-shoulder lateral camera offset (world units, +/-); default 0.35
    bool  tp_click_move;    // allow BG3 click-to-move in third_person; default false (disabled)
    float tp_pitch_min;     // look-up limit in degrees (negative = up); default -60
    float tp_pitch_max;     // look-down limit in degrees (positive = down); default 75

    // first_person (ego): look + WASD, own model hidden, camera at eye distance.
    float fp_min_zoom;      // fixed min distance; default 0.01
    float fp_max_zoom;      // fixed view distance (small = closer to true eye); default 0.01
    float fp_pitch_speed;   // vertical-look sensitivity; default 2.0
    float fp_yaw_speed;     // horizontal-look (turn) speed; default 1.5
    bool  fp_invert_pitch;  // invert vertical look; default false
    bool  fp_hide_model;    // hide the controlled character's own model; default true
    float fp_eye_height;    // additive eye-height raise (world units); default 0.07
    bool  fp_click_move;    // allow BG3 click-to-move in first_person; default false (disabled)
    float fp_pitch_min;     // look-up limit in degrees (negative = up); default -60
    float fp_pitch_max;     // look-down limit in degrees (positive = down); default 75

    // Input fine-tuning + reticle/toggle extras (defaults preserve current behaviour).
    float mouse_sensitivity;       // extra mouse-only look multiplier; default 1.0
    float controller_look_speed;   // extra controller pitch-rate multiplier; default 1.0
    float controller_deadzone;     // controller right-stick deadzone; default 0.15
    bool  controller_toggle_double;// R3 mode toggle: true = double-tap, false = single tap; default true
    int   zoom_out_hold;           // frames the normal-return zoom pulse holds; default 45
    float crosshair_opacity;       // crosshair line/dot opacity 0..1; default 0.95
    bool  crosshair_outline;       // draw the dark halo behind the crosshair; default true
    bool  tp_invert_yaw;           // invert horizontal mouse-look in third_person; default false
    bool  fp_invert_yaw;           // invert horizontal mouse-look in first_person; default false
    float tp_fov;                  // field of view in third_person (degrees; 0 = leave BG3 default)
    float fp_fov;                  // field of view in first_person (degrees; 0 = leave BG3 default ≈ 45)
    float look_smoothing;          // 0 = instant/raw look (default); higher (→1) = smoother, more lag

    // normal-mode manual vertical tilt (BG3's normal camera has no native pitch input; we add one).
    bool  nrm_free_pitch;   // enable: HOLD nrm_pitch_key + drag the mouse up/down to tilt; default true
    int   nrm_pitch_key;    // physical keyCode held to drag-tilt in normal mode; default 't'

    // free-mouse hold (first/third-person): HOLD this key to free the locked aim cursor so you can
    // move it and click (containers, hotbar); the camera holds while held. Default left Option (58).
    int   free_mouse_key;   // physical keyCode; accepts modifier names (option/control/...) and mouse
                            // buttons (mousemiddle/mouseback/mousenext, encoded as 1000 + buttonNumber)
    bool  free_mouse_toggle;// free_mouse_mode: false = hold (default), true = toggle (tap on/off)
    bool  free_mouse_wasd_exit; // exit free-mouse when a movement key is pressed; default true

    float nrm_fov;          // field of view in normal mode (degrees; 0 = leave BG3 default ≈ 45)
    // Direct-mode keys: jump the mouse/keyboard device straight to a mode (0 = unbound). Handy to pop
    // to normal for the hotbar/looting and back, instead of cycling switchable_modes.
    int   key_normal;       // key → normal
    int   key_third_person; // key → third_person
    int   key_first_person; // key → first_person
};

Config config_defaults();

// Parses key = value lines ('#' comments), overwriting only the keys present.
void config_parse_string(const char* text, Config& cfg);

// Loads config.toml, creating it with commented defaults if absent.
Config load_config();
