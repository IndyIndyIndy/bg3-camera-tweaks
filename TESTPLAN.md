# BG3 Mac Camera Tweaks — Manual Test Plan

A full manual pass over every feature and config option of the mod. Work top to
bottom: the early sections establish that injection and the core modes work, and
later sections lean on them.

Tick each check. When something fails, note the log line (see below) and the
exact device/mode you were in — almost every behaviour is gated on both.

---

## 0. Test environment & conventions

**Prerequisites**
- BG3 (Apple-Silicon build) launched with the dylib injected (via the mod loader
  or `DYLD_INSERT_LIBRARIES`).
- A save inside a loaded world with a controllable character (not the main menu).
- Both input devices available for the device-specific tests: mouse + keyboard,
  and a connected controller (Xbox/DualSense/etc.).
- The config file: `$BG3MODS_HOME/BG3MacCameraTweaks/config.toml`
  (default `~/Library/Application Support/BG3Mods/BG3MacCameraTweaks/config.toml`).

**Log file** (your primary evidence): `~/Library/Logs/BG3MacCameraTweaks.log`
- `tail -f ~/Library/Logs/BG3MacCameraTweaks.log` in a terminal while you test.

**Conventions used below**
- **KBM** = mouse/keyboard active; **PAD** = controller active. BG3 switches the
  active device the moment you touch one — most gates read that live.
- "Cycle key" = `kbm_toggle_key` (default **grave** `` ` `` / the `<` key on a
  German ISO layout). "R3" = right-stick click on the pad.
- "Live edit" = save `config.toml` while the game runs; changes should apply
  within ~1–2 s without a restart (the patcher polls every 0.3 s).
- Reset the config to defaults between major sections by deleting `config.toml`
  (it regenerates) unless a test says otherwise.

---

## 1. Injection, startup & config plumbing

### 1.1 Dylib loads and applies
- **Steps:** Launch the game with the mod. Load a save.
- **Expected (log):**
  - `BG3MacCameraTweaks 0.9 …` banner with the resolved default modes.
  - `Host: … (slide 0x…)`.
  - Eight `CAMHOOK: installed …` lines and one `MOVEGATE: NOP'd …` line.
  - `Camera config via fixed address @ 0x…` (or `via signature scan …`).
  - `Camera tweaks applied.` once in a loaded world.

### 1.2 Config auto-generation
- **Steps:** Quit. Delete `config.toml`. Relaunch.
- **Expected:** File is recreated with the full commented template; game runs with
  defaults (both devices in **normal**).

### 1.3 Config migration (optional, if you have an old install)
- **Steps:** Place a config at the old `…/BG3MacZoom/config.toml` with no new-path
  file present. Launch.
- **Expected:** File is moved to `…/BG3MacCameraTweaks/config.toml`; settings carry
  over.

### 1.4 Full-file parse (no truncation)
- **Steps:** Append many comment lines / options so the file exceeds ~9 KB, put a
  distinctive setting (e.g. `free_mouse_mode = "toggle"`) at the very end. Live-save.
- **Expected:** The trailing setting takes effect (regression guard for the old
  8 KB-buffer truncation bug).

### 1.5 Live reload
- **Steps:** With the game running, change `crosshair_color = "red"`. Save.
- **Expected:** Crosshair turns red within ~1–2 s, no restart.

### 1.6 Unsupported build safety (spot-check via log)
- **Expected:** No `CAMHOOK: non-relocatable prologue …` or `MOVEGATE: unexpected
  instruction …` lines. If they appear, that hook safely aborted and nothing was
  patched — expected only on a mismatched game build.

---

## 2. Camera modes — core

Default config: `switchable_modes = "normal, third_person, first_person"`, both
defaults `normal`.

### 2.1 Normal mode is the start state
- **Expected:** On load, both devices are in BG3's usual top-down cam with
  click-to-move working.

### 2.2 KBM cycle through all three
- **Steps:** With mouse active, press the cycle key repeatedly.
- **Expected:** normal → third_person → first_person → normal … Log:
  `kbm cycle key: -> mode N (idx M)`. View changes accordingly each press.

### 2.3 Controller cycle (R3 double-tap)
- **Steps:** With controller active, double-tap R3.
- **Expected:** PAD advances one mode per double-tap. Log: `R3 double-tap: …`.

### 2.4 Per-device independence
- **Steps:** Put KBM in first_person (cycle key). Now nudge the controller stick.
- **Expected:** The controller keeps ITS own mode (still normal). Switch back to
  mouse → KBM is still first_person. Each device remembers its own mode.

### 2.5 Live device switch mid-play
- **Steps:** In KBM first_person, mouse-look around, then press a controller button.
- **Expected:** Control hands to the pad's mode immediately; mouse capture releases.
  Touch the mouse again → back to KBM first_person.

---

## 3. Mode switching options

### 3.1 Single-tap R3
- **Config:** `controller_toggle = "single"`.
- **Expected:** One R3 press advances the pad's mode (log `R3 tap: …`). No double-tap
  needed.

### 3.2 Custom cycle ring
- **Config:** `switchable_modes = "first_person, normal"`.
- **Expected:** Cycle key alternates only first_person ↔ normal; third_person is
  never reached.

### 3.3 Cycle normalization (default always reachable)
- **Config:** `switchable_modes = "third_person"`, `kbm_default_mode = "normal"`.
- **Expected:** `normal` is auto-appended to the ring so the cycle key can return to
  it; KBM still starts in normal.

### 3.4 Per-device default modes
- **Config:** `controller_default_mode = "third_person"`, `kbm_default_mode = "first_person"`.
- **Expected:** On load, pad = third_person, mouse = first_person (log banner shows
  both). Confirm by touching each device.

### 3.5 Direct-mode keys
- **Config:** `key_normal = "1"`, `key_third_person = "2"`, `key_first_person = "3"`.
- **Steps (KBM):** Press 1 / 2 / 3.
- **Expected:** Jumps straight to that mode regardless of cycle position (log
  `key_normal -> normal`, etc.). These keys are swallowed (don't trigger BG3
  hotbar 1/2/3 — verify they don't fire abilities).

### 3.6 Cycle key on a mouse side button
- **Config:** `kbm_toggle_key = "mouseback"`.
- **Expected:** The mouse's back side-button advances the mode cycle. (If it
  doesn't respond, try `mouse3`/`mouse4` to find the button number.)

### 3.7 Switch is blocked under tactical cam
- **Steps:** Toggle BG3 tactical camera (default `o`), then press the cycle key.
- **Expected:** No mode change while tactical is up (guarded).

---

## 4. Normal-mode classic tweaks

Put the active device in **normal** for this section.

### 4.1 Max zoom out
- **Config:** `nrm_max_zoom = 30`.
- **Expected:** Camera zooms out much further than vanilla (~12). Set `= 0` →
  vanilla limit restored live.

### 4.2 Min zoom in
- **Config:** `nrm_min_zoom = 0.5`.
- **Expected:** Camera zooms in far closer (near over-the-shoulder). `= 0` → vanilla.

### 4.3 Flatten angle
- **Config:** `nrm_flatten = true`, `nrm_pitch = 20`.
- **Expected:** Camera sits at a flatter, more horizontal angle. Lower `nrm_pitch`
  = flatter, higher = steeper. `nrm_flatten = false` → BG3's auto tilt returns.

### 4.4 FOV
- **Config:** `nrm_fov = 75`.
- **Expected:** Wider field of view in normal mode. `= 0` → BG3 default.

### 4.5 Return-to-normal zoom pulse
- **Config:** `nrm_return_zoom = 15`, `zoom_out_hold = 45`.
- **Steps:** Cycle from first_person back to normal.
- **Expected:** On arrival, the camera briefly pulls out to ~15 (top-down cue),
  then settles. Larger `zoom_out_hold` = longer hold. `nrm_return_zoom = 0` →
  no pulse (distance left as-is). Confirm it does NOT fire on initial load, only
  on an actual mode transition, and never produces a black screen.

### 4.6 Manual free-pitch (hold + drag)
- **Config:** `nrm_free_pitch = true`, `nrm_pitch_key = "t"`.
- **Steps:** In normal mode, hold **T** and drag the mouse up/down.
- **Expected:** Camera tilts vertically; mouse up → toward horizon, down → more
  top-down. Release T → the angle stays put; heading (yaw) is unaffected and BG3's
  own rotate still works. Cycle away from normal and back → resets to BG3 auto tilt.
- **Also:** Bind `nrm_pitch_key` to a mouse button and repeat.

---

## 5. Third-person mode

Put the active device in **third_person**.

### 5.1 Model stays visible
- **Expected:** Your character is drawn (over-the-shoulder), NOT hidden.

### 5.2 View distance
- **Config:** `tp_max_zoom = 3.5`, `tp_min_zoom = 1.0`.
- **Expected:** Camera rests ~3.5 behind the character. Raise `tp_max_zoom` → further
  back / more cinematic.

### 5.3 Side offset (over-the-shoulder)
- **Config:** `tp_side_offset = 0.35`.
- **Expected:** Character sits off-centre to one side. `= 0` → centred; negative →
  other shoulder.

### 5.4 Eye height
- **Config:** `tp_eye_height = 0.15` then `= 0.6`.
- **Expected:** Look point rises. Negative lowers it.

### 5.5 Look speeds
- **Config:** `tp_pitch_speed`, `tp_yaw_speed` (try 0.5 and 2.0).
- **Expected:** Vertical / horizontal look sensitivity scales accordingly (both
  mouse and controller).

### 5.6 Invert
- **Config:** `tp_invert_pitch = true`, then `tp_invert_yaw = true`.
- **Expected:** Vertical look inverts; then horizontal look inverts. Test each alone.

### 5.7 FOV
- **Config:** `tp_fov = 70`.
- **Expected:** Wider FOV in third_person. `= 0` → BG3 default (~55).

### 5.8 Pitch limits
- **Config:** `tp_pitch_min = -60`, `tp_pitch_max = 75`.
- **Expected:** Can't look further up than -60° / down than 75°. Tighten (e.g.
  `-20`/`20`) and confirm the clamp moves.

### 5.9 Click-to-move gate
- **Config:** `tp_click_move = false` (default).
- **Expected:** Left-clicking the ground does NOT walk the character (you move with
  WASD). Set `= true` → click-to-move works again. Object interaction (clicking a
  lever/NPC) still works in both settings.

---

## 6. First-person mode

Put the active device in **first_person**.

### 6.1 Own model hidden
- **Config:** `fp_hide_model = true` (default).
- **Expected:** Your character model is not in view. Set `= false` → model becomes
  visible (you'll see the back of the head). Restore to `true`.

### 6.2 Model stays hidden in the pause menu
- **Steps:** In first_person free-roam, press **Esc** (pause/game menu).
- **Expected:** No weird head/face close-up — the model remains hidden behind the
  menu. Close the menu → still hidden, look resumes.

### 6.3 Eye distance / height
- **Config:** `fp_max_zoom = 0.01`, `fp_min_zoom = 0.01`, `fp_eye_height = 0.07`.
- **Expected:** View sits at the eyes. Raise `fp_eye_height` → viewpoint rises.
  (Keep zooms tiny; ~0 collapses to black — see 12.4.)

### 6.4 Look speeds / invert / FOV / pitch limits
- Repeat 5.5–5.8 with `fp_*` keys (`fp_pitch_speed`, `fp_yaw_speed`,
  `fp_invert_pitch`, `fp_invert_yaw`, `fp_fov`, `fp_pitch_min`, `fp_pitch_max`).

### 6.5 Click-to-move gate
- Same as 5.9 but with `fp_click_move`.

---

## 7. Look input (both modes)

### 7.1 Mouse look (KBM)
- **Expected:** In engaged fp/tp, moving the mouse turns/looks; the cursor is
  captured (decoupled, centred). No view jump on engage (seeded from live angle).

### 7.2 Controller stick look (PAD)
- **Expected:** Right stick looks up/down/around smoothly (continuous, not steppy).
  The right stick no longer zooms while engaged.

### 7.3 Mouse sensitivity
- **Config:** `mouse_sensitivity = 2.0`.
- **Expected:** Mouse look roughly twice as fast; controller look unaffected.

### 7.4 Controller look speed
- **Config:** `controller_look_speed = 2.0`.
- **Expected:** Controller vertical look faster; mouse unaffected.

### 7.5 Controller deadzone
- **Config:** `controller_deadzone = 0.15` then `= 0.4`.
- **Expected:** Larger deadzone → more stick travel before the camera moves; no
  drift when the stick is centred.

### 7.6 Look smoothing
- **Config:** `look_smoothing = 0.0` then `= 0.8`.
- **Expected:** 0 = instant/raw; high = smoother but laggier look. Confirm no
  runaway drift and that pitch still respects clamps.

---

## 8. WASD movement (KBM fp/tp)

### 8.1 Move with WASD
- **Steps:** In KBM first_person, hold W/A/S/D.
- **Expected:** Character walks forward/strafe/back, camera-relative (W = where
  you're looking). Real, networked movement (companions follow in party as normal).

### 8.2 WASD swallowed from camera pan
- **Expected:** While engaged, WASD does NOT also pan BG3's camera — it only moves.

### 8.3 Diagonals normalized
- **Expected:** W+D isn't faster than W alone.

### 8.4 Controller movement intact
- **Steps:** Switch to controller, use the left stick.
- **Expected:** Left-stick movement still works normally (the move-gate NOP didn't
  break controller move).

### 8.5 Third-person WASD
- **Expected:** Same as 8.1 in third_person.

---

## 9. Aim reticle / crosshair

### 9.1 Crosshair on
- **Config:** `crosshair = true`.
- **Expected:** A drawn crosshair replaces BG3's cursor while aiming in fp/tp
  (both devices). It turns into BG3's hand over interactables.

### 9.2 Crosshair off (clean view)
- **Config:** `crosshair = false`.
- **Expected (KBM):** No cursor at all in engaged fp/tp — completely clean view.

### 9.3 Appearance knobs (live)
- **Config:** vary `crosshair_gap`, `crosshair_length`, `crosshair_thickness`,
  `crosshair_dot`, `crosshair_opacity`, `crosshair_outline`.
- **Expected:** Each visibly changes the reticle within ~1–2 s. `crosshair_dot =
  false` removes the centre dot; `crosshair_outline = false` removes the dark halo.

### 9.4 Color by name and hex
- **Config:** `crosshair_color = "green"`, then `= "#ff8800"`.
- **Expected:** Reticle recolours accordingly.

### 9.5 Aim-through-self
- **Steps (KBM fp/tp):** Stand facing an interactable object; centre the reticle on it.
- **Expected:** You hover/target the object AHEAD, not your own character. Left-click
  interacts with it.

### 9.6 Self never selected
- **Expected:** Centring the reticle on where your body is never hovers/selects/
  walks-to your own character (it reports "nothing" over yourself).

---

## 10. Free-mouse (KBM fp/tp only)

### 10.1 Hold to free (default)
- **Config:** `free_mouse_key = "option"`, `free_mouse_mode = "hold"`.
- **Steps:** In KBM first_person, hold **left Option** and move the mouse.
- **Expected:** The cursor frees from centre and moves; you can click the hotbar /
  a container's item list. Camera holds still while held. Release → re-locks and
  aim resumes. No view jump.

### 10.2 Toggle mode
- **Config:** `free_mouse_mode = "toggle"`.
- **Expected:** Tap the key → cursor stays free; tap again → re-locks. (Regression
  guard: after this live edit the cursor must not be stuck free — state resets on
  the hold/toggle change.)

### 10.3 WASD exit
- **Config:** `free_mouse_mode = "toggle"`, `free_mouse_wasd_exit = true`.
- **Steps:** Toggle free-mouse on, then press W.
- **Expected:** Free-mouse exits and the cursor re-locks so you can walk without
  tapping the key again. Set `free_mouse_wasd_exit = false` → W does not exit.

### 10.4 Modifier variants
- **Config:** `free_mouse_key = "control"` (arrives as flagsChanged).
- **Expected:** Holding Control frees the cursor; releasing re-locks. Works in
  both hold and toggle.

### 10.5 Mouse side-button binding
- **Config:** `free_mouse_key = "mousenext"` (or `mouseback`).
- **Expected:** The side button frees the cursor. (BG3 can't bind side buttons
  individually — this is the mod's value-add.)

### 10.6 Gated to fp/tp KBM
- **Steps:** In normal mode, or with the controller active, press the free-mouse key.
- **Expected:** Nothing happens (free-mouse only allowed in a KBM action mode).

---

## 11. UI panels & automatic disengage

### 11.1 Menu-hotkey cursor free
- **Steps (KBM fp/tp):** Press **I** (inventory), then **J** (journal), etc.
- **Expected:** Cursor frees so you can click the panel; the camera holds. Log:
  `menu keys (from BG3 bindings): …`. Pressing the same key again, or **Esc**,
  re-locks the aim cursor.

### 11.2 Rebound hotkeys are followed
- **Steps:** Rebind inventory to a different key in BG3 options; relaunch or wait
  for the live re-read.
- **Expected:** The NEW key frees the cursor (bindings read from
  `inputconfig_p1.json`), the old one no longer does.

### 11.3 Panel closed via X icon recovery
- **Steps:** Open a panel with its hotkey, close it by clicking its X, then press W.
- **Expected:** Pressing a movement key re-locks the aim cursor (recovers the stale
  "panel open" state we couldn't see the click for).

### 11.4 Combat disengages
- **Steps:** Enter combat while in fp/tp.
- **Expected:** The mod steps aside — BG3's vanilla combat camera takes over; the
  reticle/capture releases. Leave combat → your mode resumes.

### 11.5 Dialogue disengages + frees cursor
- **Steps:** Start a conversation in fp/tp.
- **Expected:** Vanilla dialogue camera; cursor freed so you can click replies.
  End dialogue → mode resumes. (Model shown again during dialogue if it was hidden.)

### 11.6 Pause/ESC menu
- **Steps:** Press Esc in fp/tp.
- **Expected:** Cursor freed for the menu; camera holds. (First-person model stays
  hidden — see 6.2.) Close → resumes.

### 11.7 Tactical camera
- **Steps:** Toggle tactical (default `o`) in fp/tp.
- **Expected:** Native tactical top-down takes over; mode-switch key is inert; model
  shown. Toggle off → mode resumes.

### 11.8 Alt-tab release
- **Steps:** In captured KBM fp/tp, Cmd-Tab away from the game.
- **Expected:** Cursor is released (not stuck captured/hidden); you can use other
  apps. Return to the game → capture resumes.

---

## 12. Controller UI & cursor ownership

### 12.1 Controller reticle
- **Steps (PAD fp/tp):** Engage look.
- **Expected:** The crosshair is shown and centred (the OS cursor BG3 hides is
  force-shown so the reticle is visible).

### 12.2 R2/L2 radial hides reticle
- **Steps:** Press R2 or L2 (opens a radial/panel).
- **Expected:** Crosshair hides while the radial is up. Press R2/L2 again, or **B**,
  to close → crosshair returns.

### 12.3 Cursor-visibility balance (stress)
- **Steps:** Rapidly switch device (mouse↔pad) and cycle modes ~20 times, mixing in
  menu opens and combat.
- **Expected:** The OS cursor is never left stuck hidden or stuck visible in the
  wrong context — it always matches the current mode/device (single-owner tri-state).

---

## 13. Robustness / edge cases

### 13.1 Party swap
- **Steps:** In first_person (model hidden), swap to another party member.
- **Expected:** The new controlled character's model is hidden; the previous one is
  shown again. No crash, no lingering-invisible companion.

### 13.2 Save load / world reload
- **Steps:** Load a save while in an action mode.
- **Expected:** During the load the mod holds off (log: no crashes; `fp_release`
  behaviour); after the world settles (~2.5 s bind-settle) the mode re-engages. No
  black screen, no cursor stuck.

### 13.3 Fast-travel / level transition
- **Steps:** Fast-travel between regions in fp/tp.
- **Expected:** Clean handoff through the load; mode resumes on the other side.

### 13.4 First-person degenerate zoom guard
- **Config:** `fp_max_zoom = 0.01` (default). Try `0.2`.
- **Expected:** View stays valid (never a black screen). Values are clamped to a
  safe floor internally.

### 13.5 Invalid config values
- **Config:** Set an out-of-range value, e.g. `tp_pitch_speed = -5`, `crosshair_gap
  = 9999`, `fp_pitch_min = 200`.
- **Expected:** Values are clamped / ignored sensibly; no crash; sane behaviour
  (positive floats reject ≤0 and keep the prior value).

### 13.6 Signature-scan fallback (informational)
- **Expected (log):** Normally `via fixed address`. If a future build moves the
  global, `via signature scan @ 0x…` should appear instead and the mod still works.

### 13.7 Invisibility / other visual effects don't fight model-hide
- **Steps:** In first_person, cast/trigger an effect that changes your visibility,
  then leave first_person.
- **Expected:** Leaving fp restores visibility over a short burst then stops touching
  it — the mod shouldn't permanently fight an invisibility spell.

---

## 14. Regression sweep (quick smoke after any code change)

1. Load save → both devices in normal, click-to-move works. (1.1, 2.1)
2. KBM cycle → tp → fp → normal, view changes each step. (2.2)
3. fp: mouse-look + WASD move + reticle + aim-through-self. (6, 7.1, 8.1, 9.5)
4. Hold Option → free-mouse → click hotbar → release re-locks. (10.1)
5. Open inventory (I) → cursor frees → Esc re-locks. (11.1)
6. Enter combat → vanilla cam → leave → mode resumes. (11.4)
7. Esc in fp → model stays hidden, no head close-up. (6.2)
8. Controller: R3 double-tap cycles, right-stick looks, R2 hides reticle. (2.3, 7.2, 12.2)
9. Cursor never stuck after 20 mixed device/mode switches. (12.3)
10. Log clean: 8 hooks + move-gate NOP, no prologue/instruction warnings. (1.1, 1.6)
