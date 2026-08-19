# BG3MacCameraTweaks - Camera Tweaks for Baldur's Gate 3 (macOS)

A tiny, configurable camera mod for Baldur's Gate 3 on **macOS (Apple Silicon)**:

- **Zoom out much further**: Raise the max zoom-out distance from the vanilla ~12 to a configurable **30** (or more).
- **Zoom in closer** (optional): Lower the minimum distance below the vanilla 3.5.
- **Flatter camera angle** (optional): A more horizontal, 3rd-person-style view.
- **First-person view** (optional): A usable ego perspective on **controller** (right-stick look, R3
  toggle) or **mouse/keyboard** (captured FPS mouse-look + WASD movement, toggle key). Your own model
  is hidden; combat and dialog keep BG3's normal cameras automatically.

All options are toggleable via a config file, and you can edit it while the game is running:
changes apply within about two seconds. With no configuration you get the
further zoom-out and otherwise vanilla behaviour.

## Why

The default max zoom in Larian's games always makes me feel like I've got my nose
pressed against the screen. I want to lean back and actually see the area.

There are great camera mods that fix exactly this... and every one of them is
**Windows-only**. So I reverse-engineered the native
Apple-Silicon build and made my own. It's small, it touches no game files, and it's easy
to install. Sharing it in case other Mac players were just as annoyed.

## Requirements

- A Mac with **Apple Silicon** (M1 or newer)
- **Baldur's Gate 3** - Steam is tested; the GOG build should work too (it's the same game
  binary, and the mod finds the camera config by signature) but is currently untested

No build tools needed: on first run the launcher downloads a prebuilt, signed binary. (If
you'd rather build from source, install the Xcode Command Line Tools with
`xcode-select --install`. The launcher falls back to building if the download fails.)

## Setup

```bash
git clone https://github.com/IndyIndyIndy/BG3MacZoom.git
cd BG3MacZoom
./launch-bg3.sh
```

On first run the script downloads the prebuilt mod (or builds it, if you have the Command
Line Tools), finds your BG3 installation, and launches the game with the mod loaded. Load
a save and zoom out. You'll be able to pull the camera much further back.

**If using Steam:** Keep the Steam client running (logged in), but launch the game with
`./launch-bg3.sh` instead of Steam's Play button. 

## Configuration

A config file is created automatically on first launch at:

```
~/Library/Application Support/BG3Mods/BG3MacCameraTweaks/config.toml
```

(Set `$BG3MODS_HOME` to relocate the shared mods folder; a config from the former
`BG3MacZoom` folder is migrated here automatically on first run.)

Every option is documented inline in the file, including the vanilla values. Summary:

| Option            | Default   | What it does                                                                                         |
|-------------------|-----------|------------------------------------------------------------------------------------------------------|
| `max_zoom`        | `30.0`    | Max zoom-out distance. Vanilla: 12 (exploration) / 15 (combat) / 19 (special). Values up to 50 work. |
| `min_zoom_enable` | `false`   | Enable zooming in closer than vanilla.                                                               |
| `min_zoom`        | `1.5`     | Minimum distance when enabled. Vanilla is 3.5.                                                       |
| `unlock_pitch`    | `false`   | Fix the camera to a flatter angle (more horizon).                                                    |
| `pitch_deg`       | `20.0`    | The pitch angle when enabled - smaller = flatter, larger = steeper. Vanilla is ~40°.                 |

First-person keys (controller only; ignored with mouse/keyboard). When `first_person` is on, the
general zoom/pitch keys above are ignored and the exploration camera uses these instead:

| Option                    | Default | What it does                                                                    |
|---------------------------|---------|---------------------------------------------------------------------------------|
| `first_person_controller` | `false` | First-person while a **controller** is the active input. Double-tap R3 toggles it at runtime. (Legacy `first_person` still works as an alias.) |
| `first_person_kbm`        | `false` | First-person while **mouse/keyboard** is active (see note below).               |
| `fp_min_zoom`             | `0.1`   | Fixed first-person min camera distance (keep > 0).                              |
| `fp_max_zoom`     | `1.0`   | Fixed first-person view distance — smaller = closer to true eye level.                |
| `fp_pitch_speed`  | `1.0`   | Vertical-look (up/down) sensitivity.                                                   |
| `fp_yaw_speed`    | `1.0`   | Horizontal-look (turn) speed. `1.0` = vanilla, higher = faster.                       |
| `fp_invert_pitch` | `false` | Invert vertical look.                                                                 |
| `fp_hide_model`   | `true`  | Hide your own character's model in first-person.                                      |
| `fp_eye_height`   | `0.0`   | Raise the eye/camera height (world units; try `0.5`–`1.5`).                           |

### First-person

First-person is enabled **per input device**, and BG3 switches between controller and mouse/keyboard
live (moving the mouse switches to KBM). The mod reads the active device every frame and engages the
matching flag: `first_person_controller` in controller mode, `first_person_kbm` in mouse/keyboard mode.
So if you enable it only for the controller and then nudge the mouse, first-person turns off
automatically until you pick the controller back up.

**Controller** — connect a controller and launch in controller mode (`-startInControllerMode`, which
the launcher passes). With `first_person_controller = true` (or after a **double-tap of R3** in game):

- The right stick's **vertical** axis looks up/down (drives camera pitch instantly); **horizontal**
  still turns. Zoom is repurposed to the fixed `fp_*` distance.
- Your controlled character's model is hidden (`fp_hide_model`), and switching party member moves the
  hide to the new character automatically.
- **Combat and dialog** fall back to BG3's normal cameras (model visible, no pitch override); free-roam
  re-engages first-person automatically.
- **Double-tap R3** (right-stick click) any time to drop back to full vanilla control and back.

**Mouse/keyboard** — with `first_person_kbm = true` (or after pressing the toggle key in game), you get
captured **FPS mouse-look**: the cursor is hidden and the mouse looks around (left/right turns,
up/down pitch), your model is hidden, and the camera sits at the fixed `fp_*` distance. Sensitivity
uses `fp_pitch_speed` / `fp_yaw_speed`; `fp_invert_pitch` flips vertical.

- **Toggle key:** the physical key at **keyCode 50** — backtick `` ` `` on a US layout, the `<` key
  (bottom-left, next to Z/Y) on a German ISO layout — turns mouse/keyboard first-person on/off, the
  keyboard counterpart of the controller's R3 double-tap.
- **WASD moves your character** (camera-relative FPS movement), not the vanilla camera pan — BG3 has
  no native keyboard strafing, so the mod feeds the engine's own direct-movement path a scripted
  stick vector while first-person is engaged. The engine handles steering, animation and collision.
- Opening the **ESC/pause menu** (or any modal UI), and combat/dialog, automatically release the
  cursor and fall back to the vanilla camera; returning to free-roam re-engages.

The `fp_*` tuning values are live-tweakable. The two `first_person_*` flags set the startup state per
device; the controller one toggles live with R3, the mouse/keyboard one with the toggle key.

### Tweak it live

You don't have to restart the game to try values. Keep BG3 running, open the config file
in any editor, change a value, and **save** - the camera follows within ~2 seconds. Great
for finding the zoom distance and pitch angle you like. Turning an option back to `false`
reverts it live too.

The mod writes a small log to `~/Library/Logs/BG3MacCameraTweaks.log`. On success you'll see the
patched values and `Camera tweaks applied.`

## Tested on

|                 |                                        |
|-----------------|----------------------------------------|
| Mac             | MacBook Pro (Mac16,8), Apple M4 Pro    |
| macOS           | 26.5.2 (build 25F84)                   |
| Baldur's Gate 3 | 4.1.1.7398727 (Steam buildid 24532579) |

It should work on other Apple-Silicon Macs and BG3 versions: the mod finds the camera
settings by a data signature, so it survives most game updates. If Larian ever changes
the camera internals, the mod detects the mismatch and **does nothing** (it never writes
to unverified memory).

## How it works

BG3's camera distance is clamped every frame to a per-mode maximum (exploration ≈ 12,
combat ≈ 15) that lives in a global camera-config object inside the game.

1. **Injection.** The native macOS build has no Hardened Runtime and no restrictive
   entitlements, so a plain `.dylib` can be loaded via `DYLD_INSERT_LIBRARIES`. The launcher
   starts the game binary directly (setting `SteamAppId` for Steam installs).
2. **Find the limit.** The build ships with full symbols. Using an lldb watchpoint on the
   live camera-distance field, the zoom clamp was traced to
   `ecl::CameraSystem::UpdateGameCameraBehavior`, where the target distance is capped to a
   maximum read from the camera-config object (field `+0x28` of each mode sub-block).
3. **Patch.** On load, a background thread locates that config object. First via a known
   address, then by a multi-point float signature as a fallback, validates it, and writes
   the enabled tweaks: the max-zoom field (`+0x28`), the min-zoom field (`+0x2c`), and the
   pitch fields (`+0x160…`). The game's own logic then uses the new values. Every couple of
   seconds it re-reads `config.toml` and re-applies, which is what makes live editing work
   and keeps the tweaks in place across level loads. Original values are captured first, so
   disabling an option restores vanilla.

The min-zoom and pitch fields were found the same way (lldb watchpoints and live memory
pokes into the same config object). All three tweaks are just values in that one struct, so
the mod is a small, self-validating set of guarded writes.

**First-person** goes beyond config writes — it installs four small inline function hooks (an
arm64 detour ported from the BG3HueSync injector):

- `ecl::CameraSystem::OnInputEvent` — suppresses the right stick's zoom action (so the vertical axis
  is free for pitch) and scales the turn (yaw) input by `fp_yaw_speed`.
- `ecl::PlayerManager::SetCameraOnPlayerRenderView` — fires on every camera (re)bind; captures the
  PlayerManager, local user id and camera entity so the mod always knows who is controlled.
- `SystemUpdate<ecl::CameraSystem>` (per frame, post-update) — drives the pitch (and, for mouse-look,
  the yaw) by calling the engine's own `ecl::CameraSystem::SetRotation` (which hard-sets the camera's
  angles and rebuilds the view direction, bypassing the smoothing that made earlier attempts lag),
  and hides the controlled character's model via `PlayerManager::GetLocalPlayer` →
  `Character::GetVisual` → `Visual::SetVisibleForAllRenderViews`. It only engages in free-roam (reads
  the camera mode + the menu flag, so combat/dialog/menus stay vanilla) and holds off during loads
  until the config object validates.
- `gui::ViewModelProvider::SetIsGameMenuOpen` — captures the ESC/pause-menu open flag so mouse-look
  releases the cursor while a menu is up.

WASD movement reuses BG3's own direct-movement path (the one the controller left stick uses): its
task is gated to controller mode by a single `cbz` on the input-device global, so the mod NOPs that
one instruction and feeds a scripted, camera-relative stick vector through the config object
(`+0x139c` enable, `+0x1394/+0x1398` axes). The engine then steers, animates, and network-syncs the
character normally — no controller-mode spoof, so the HUD stays mouse/keyboard.

The active input device is read from an engine global that flips live between controller and
mouse/keyboard, so first-person engages per device (`first_person_controller` / `first_person_kbm`).
Controller look reads the right stick via Apple's GameController framework (R3 double-tap toggles it);
mouse/keyboard look uses an `NSEvent` monitor for mouse deltas with the cursor captured/hidden via
CoreGraphics (a toggle key flips it). Every read/write is guarded (`safe_read` + plausibility) so a
wrong offset degrades to a no-op rather than a crash. All reverse-engineered offsets and functions
are recorded in `tools/re_notes.md`.

Everything happens in memory in the running process. **No game files are modified.**