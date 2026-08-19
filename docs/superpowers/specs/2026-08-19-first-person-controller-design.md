# First-Person (Controller Mode) — Design

**Date:** 2026-08-19
**Repo:** bg3-zoom (BG3MacZoom mod), branch `main`
**Status:** approved for planning

## Goal

A `first_person` feature flag for BG3MacZoom that, **while the game is in controller mode**, turns
the camera into a usable first-person / ego view:

1. The camera is **pinned at the minimum (first-person) distance** and cannot be zoomed out while
   the flag is on (the low zoom is fixed, not user-overridable).
2. The **controlled character's own model is hidden** so you don't see your body / the back of the
   head.
3. The **right analog stick's vertical axis controls camera pitch (look up/down)** instead of
   zoom (zoom is fixed, so the vertical axis is repurposed). Horizontal stays yaw (unchanged).

Keyboard/mouse play is out of scope — the player uses a real controller. BG3's controller mode
already provides direct movement, camera orbit, and automatic combat/dialog camera switching
(validated on-device 2026-08-19); this feature only reshapes the exploration camera into
first-person on top of that.

## Background

BG3MacZoom is an injected dylib (`src/bg3zoom.mm`) that memory-patches BG3's camera **config
object** — a global struct with per-mode sub-blocks (exploration/combat/special) — writing floats
for max/min zoom distance and pitch. It resolves the config via a fixed static address (with a
signature-scan fallback) and re-reads `config.toml` on a ~1–2 s loop so edits apply live. It does
**not** hook functions, read input, or write the live camera transform. This feature extends that
foundation and adds two new capabilities (character visibility toggle; live pitch control).

Static analysis of the BG3 binary (arm64, macOS build) surfaced the relevant machinery:
- Controller camera distances are config fields: `ControllerCameraDistanceMin/Max/Default`, plus
  `ControllerCameraTargetHeightMod` (camera-target height for the controller cam).
- Pitch is a controlled quantity: `CameraPitchSpeed`, `ControllerCursorPitchSpeed`,
  `CollisionMaxPitch`, `CollisionPitchSearchSteps/StepSize`.
- Character visibility mechanism exists (used for cinematics): `SetVisible` ("Check if the object
  is set invisible or not with SetVisible."), `CharacterVisual`, `HiddenDuringCinematic`,
  `CinematicsHidden`, `ClientIsVisibleNode`.
- BG3 uses GameController.framework (`GCController`), so the live right-stick value is readable
  in-process from the connected controller.

## Non-goals

- No keyboard/mouse control, no synthetic controller input, no WASD, no mouse capture, no
  input-mode state machine. (All dropped from the earlier third-person idea.)
- No changes to combat/dialog cameras — BG3 handles those in controller mode. First-person only
  applies to the normal exploration camera; it disengages (model restored, camera released) when
  the game is not in the free-roam controller camera (combat/dialog/cinematics).
- Not a general FOV/head-bob/first-person-animation overhaul. Just camera distance + eye height +
  model hide + vertical-look remap.

## Approach

Behind `first_person = true`, and **only when controller mode is active**, apply three changes;
revert all of them when the flag is off, the input mode is keyboard/mouse, or the game is in
combat/dialog/cinematic.

### 1. Pin the zoom at first-person distance (config write — low risk)

Locate the controller-camera distance fields in the config object and write
`min = max = default = kFirstPersonDistance` (a small fixed value, e.g. ~0.0–0.3), so the camera
sits at first-person distance with **zero zoom range** — the vertical stick's zoom action then has
nothing to change. Raise `ControllerCameraTargetHeightMod` to bring the eye line to head height.
These are floats in the same config object the mod already maps; the offsets are found by RE
(Task: locate them by their vanilla values / by scanning while changing controller zoom).

When the flag is off, restore the captured vanilla values (the mod already snapshots originals
before writing).

### 2. Hide the controlled character's model (new capability — medium RE)

Toggle the controlled character's visual visibility using the engine's existing visibility
mechanism (the same one cinematics use via `HiddenDuringCinematic`/`SetVisible`). Requires finding
the controlled character entity and its visibility flag/call. Hidden while first-person is engaged;
restored otherwise. Fallback if the controlled-character visibility can't be safely toggled: rely
on the near-zero camera distance to clip past the model (accept seeing minimal/no body), and
document the limitation.

### 3. Right-stick vertical → pitch (the make-or-break — needs a spike)

With the zoom range collapsed to a point (change 1), the vertical stick axis should be free to
mean pitch. Two candidate mechanisms, to be settled by a spike:

- **(a) Native:** pinning the distance frees the engine to interpret right-stick-Y as pitch
  (or a config/pitch-limit tweak enables free pitch). If so, this is nearly free.
- **(b) Driven:** we read the connected controller's right-stick Y in-process (GameController
  framework — a real controller is present) and write the **live camera pitch each frame** from
  it, on a fast (~display-rate) loop. This needs the live camera-orientation/pitch field (found by
  RE) and a tighter loop than the current 1–2 s poller.
- **Fallback:** if neither yields smooth free pitch, expose a fixed, configurable first-person
  pitch angle (horizon-level look, no free up/down). Ego view still stands; vertical look is just
  not free.

## Config

Added to `config.toml` (all defaulted; existing keys unchanged):

| Key                  | Default | Meaning                                                                 |
|----------------------|---------|-------------------------------------------------------------------------|
| `first_person`       | `false` | Master switch for first-person (controller mode only).                  |
| `fp_distance`        | `0.15`  | Fixed camera distance in first-person (small = closer to true eye).     |
| `fp_eye_height`      | `1.0`   | Eye-height adjustment (maps to `ControllerCameraTargetHeightMod`).      |
| `fp_pitch_speed`     | `1.0`   | Vertical look sensitivity (used only if we drive pitch — approach 3b).  |
| `fp_invert_pitch`    | `false` | Invert vertical look.                                                   |

When `first_person` is on, the general `min_zoom`/`max_zoom` are not applied to the controller
camera (the fixed `fp_distance` wins); the existing keys still govern the mouse/keyboard camera.

## Controller-mode detection & engage/disengage

First-person engages only when: `first_person` is true AND the active input device is the
controller (`UI_InputDevice_PAD`) AND the game is in the free-roam camera (not combat / dialog /
cinematic). The mod reads the input-mode and combat/dialog state (readable flags exist:
`CharacterIsInTurnBasedMode`, `ForceTurnBasedMode`, `DialogActiveRollOpen`); on any of those,
disengage — restore the character model and vanilla camera distances so BG3's own combat/dialog
cameras behave normally. Re-engage when back to free roam.

## Architecture / files

- `src/config.{h,cpp}` — add the five `fp_*`/`first_person` fields, defaults, parse, and the
  generated-config comments.
- `src/bg3zoom.mm` — the core. New pieces:
  - RE constants for the controller-camera distance fields + target-height (config object offsets),
    the character-visibility mechanism, and (for 3b) the live camera pitch field.
  - Engage/disengage logic gated on flag + input mode + combat/dialog state.
  - Model-hide toggle.
  - If approach 3b: an in-process GameController read of the right-stick Y and a fast pitch-write
    loop (separate from the 1–2 s config poller).
- `tools/re_notes.md` — record the new offsets/mechanisms.

## Testing

The mod's effects are only observable in-game with a controller; there is no unit-test harness in
this repo. Verification is manual, staged per task (each task below ends with a concrete in-game
check the user performs). Reverting the flag must restore vanilla behavior.

## Open questions / spikes (resolved during implementation)

1. **Controller-camera distance offsets** in the config object (Task 1 finds them; vanilla values
   like `ControllerCameraDistanceMin/Max/Default` used as the signature).
2. **Right-stick-Y → pitch** — native (3a) vs driven (3b) vs fixed-angle fallback. Spike early; it
   shapes how much of §3 gets built.
3. **Character-visibility toggle** for the controlled character (Task 2); fallback = clip past
   model.
4. **Live camera pitch field** + a safe fast write loop (only if 3b is needed).
