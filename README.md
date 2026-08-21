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

Every option is documented inline in the file. There are three camera **modes**:

- **normal** — BG3's usual camera and click-to-move, with optional classic tweaks (below).
- **third_person** — over-the-shoulder action cam: stick/mouse look + WASD movement, model visible.
- **first_person** — ego view: look + WASD, your own character model hidden.

BG3 switches between controller and mouse/keyboard live, and each device keeps its own current mode.
Each device **starts** in its default and you **cycle** through a configurable ring of modes at runtime:

| Option                    | Default                              | What it does                                             |
|---------------------------|--------------------------------------|----------------------------------------------------------|
| `controller_default_mode` | `"normal"`                           | Mode the controller starts in.                           |
| `kbm_default_mode`        | `"normal"`                           | Mode mouse/keyboard starts in.                           |
| `switchable_modes`        | `"normal, third_person, first_person"` | Ordered ring the runtime toggle cycles through.        |
| `kbm_toggle_key`          | `"grave"`                            | Key that cycles the mouse/keyboard mode.                 |

The runtime toggle advances the active device to the **next mode in `switchable_modes`** (wrapping):
double-tap **R3** on the controller, or press **`kbm_toggle_key`** on mouse/keyboard. That key is a
physical key name — `grave` (default; backtick `` ` `` on US, the `<` key next to Z/Y on German ISO),
`tab`, `f1`–`f12`, letters, digits, … (or a raw macOS keycode); avoid W/A/S/D (used for movement). A
default mode not listed in `switchable_modes` is appended automatically so it stays reachable.
(`controller_mode` / `kbm_mode` are still accepted as legacy aliases for the two default-mode keys.)

Combat, dialog and menus always fall back to BG3's normal cameras automatically; free-roam re-engages
your mode.

**normal-mode tweaks** (classic camera; `0` / `false` = untouched vanilla):

| Option         | Default | What it does                                                         |
|----------------|---------|----------------------------------------------------------------------|
| `nrm_max_zoom` | `30.0`  | Max zoom-out distance (`0` = vanilla ~12; e.g. `30` to see much more). |
| `nrm_min_zoom` | `0.5`   | Min zoom-in distance (`0` = vanilla 3.5; lower = closer).            |
| `nrm_flatten`  | `false` | Fix a flatter, more horizontal camera angle.                        |
| `nrm_pitch`    | `20.0`  | That angle in degrees (smaller = flatter); only if `nrm_flatten`.   |
| `nrm_return_zoom` | `15.0` | Zoom-out distance cued when you cycle back to normal (`0` = don't). |

**third_person** (`tp_*`) and **first_person** (`fp_*`) share the same look/move controls and tuning:

| Option                | tp default | fp default | What it does                                          |
|-----------------------|------------|------------|-------------------------------------------------------|
| `*_min_zoom`          | `1.0`      | `0.01`     | Min camera distance.                                  |
| `*_max_zoom`          | `3.5`      | `0.01`     | View distance (bigger = further back / more over-shoulder). |
| `*_pitch_speed`       | `1.0`      | `2.0`      | Vertical-look (up/down) sensitivity.                  |
| `*_yaw_speed`         | `1.0`      | `1.5`      | Horizontal-look (turn) speed.                         |
| `*_invert_pitch`      | `false`    | `false`    | Invert vertical look.                                 |
| `*_invert_yaw`        | `false`    | `false`    | Invert horizontal mouse-look.                         |
| `fp_hide_model`       | —          | `true`     | (first-person only) hide your own character's model.  |
| `*_eye_height`        | `0.0`      | `0.07`     | Raise the eye/camera-target height (world units).     |
| `tp_side_offset`      | `0.0`      | —          | (third-person only) shift the camera sideways for an over-the-shoulder view (`+`/`-` picks the shoulder). |
| `*_click_move`        | `false`    | `false`    | Keep BG3's click-to-move; `false` disables it (you move with WASD). |
| `*_pitch_min`         | `-60`      | `-60`      | Look-up limit in degrees (more negative = further up).              |
| `*_pitch_max`         | `75`       | `75`       | Look-down limit in degrees (larger = further down).                 |
| `*_fov`               | `0`        | `0`        | Field of view in degrees (`0` = BG3 default ≈ 55; higher = wider).  |

### Third-person / first-person controls

Both action modes use the same controls; first-person additionally hides your model and sits at eye
distance, third-person keeps the model and pulls the camera back (`tp_max_zoom`).

- **Controller:** the right stick's **vertical** axis looks up/down (drives camera pitch instantly);
  **horizontal** turns. The left stick moves as usual. Double-tap **R3** to cycle to the next mode.
- **Mouse/keyboard:** captured **FPS mouse-look** — the mouse looks around and **WASD** moves your
  character (camera-relative). BG3 has no native keyboard strafing, so the mod feeds the engine's own
  direct-movement path while a mode is engaged (the engine steers, animates and network-syncs
  normally). The `kbm_toggle_key` cycles to the next mode.
- **Aim reticle:** the cursor is locked to screen centre, so whatever is centred is what you hover
  and left-click to interact with. `crosshair = true` draws a crosshair reticle there (replacing BG3's
  hand/arrow while aiming); `false` hides it. Its look is configurable and applied live
  (`crosshair_gap` / `crosshair_length` / `crosshair_thickness` / `crosshair_dot` / `crosshair_color`
  — a name or `#RRGGBB` — plus `crosshair_opacity` and `crosshair_outline`). Your own centred
  character is excluded from cursor
  selection, so you never accidentally click/move-to yourself — and you can target objects/NPCs
  *directly in front of* your own body: the cursor pick ray is pushed past your character so whatever
  is centred behind you becomes the hit (see `tools/re_notes.md`).
- **Click-to-move:** disabled by default in first/third-person (you move with WASD); a left-click on
  empty ground won't walk you there, but interacting with objects/NPCs still works. Set
  `fp_click_move` / `tp_click_move` to `true` to restore BG3's click-to-move.
- **UI panels:** opening a panel with its hotkey (inventory, journal, spellbook, character sheet,
  map, party, …) frees the locked cursor so you can click; pressing the same hotkey again (or **Esc**)
  re-locks it, and pressing a different panel hotkey switches panels and stays free. The camera keeps
  its orientation while a panel is open. The panel hotkeys are read automatically from your in-game
  keybindings (`inputconfig_p1.json`) — no configuration, and it follows any keys you rebound.
- **Tactical camera:** toggling BG3's tactical/overview camera (default **O**) steps aside to the
  native camera while it's active, then re-engages your mode when you toggle it off.
- Alt-tabbing away releases the locked cursor automatically; it re-locks when the game regains focus.
- Party swap moves the model-hide (first-person) to the new character automatically.
- The **ESC/pause menu**, combat and dialog release the cursor and fall back to BG3's normal camera;
  returning to free-roam re-engages your mode.

All `nrm_*` / `tp_*` / `fp_*` tuning values are live-tweakable. `controller_default_mode` /
`kbm_default_mode` set the startup mode per device; `switchable_modes` defines the ring and R3 /
`kbm_toggle_key` cycle through it at runtime.

**Input tuning** (extra, on top of the per-mode `*_pitch_speed` / `*_yaw_speed`): `mouse_sensitivity`
(mouse-only multiplier), `controller_look_speed` (controller vertical multiplier),
`controller_deadzone`, `controller_toggle` (`double`/`single`-tap R3 to switch mode),
`zoom_out_hold` (how long the normal-return zoom-out holds), and `look_smoothing` (`0` = instant/raw
look, higher up to ~`0.9` = smoother but with more lag).

### Tweak it live

You don't have to restart the game to try values. Keep BG3 running, open the config file
in any editor, change a value, and **save** - the camera follows within ~2 seconds. Great
for finding the zoom distance and pitch angle you like. Turning an option back to `false`
reverts it live too.

The mod writes a small log to `~/Library/Logs/BG3MacCameraTweaks.log`. On success you'll see the
patched values and `Camera tweaks applied.`

## Known limitations

These only affect first-person / third-person; normal mode behaves like vanilla.

- **Clicking things the locked cursor can't reach** (container item lists, the hotbar, UI). In
  first/third-person the cursor is locked to the screen centre as the aim reticle, so you can't
  move it onto those. **Workaround: hold the free-mouse key (`free_mouse_key`, default left
  Option ⌥)** — while held, the cursor unlocks and moves freely so you can click normally, and the
  camera holds still; let go to aim again. (For containers you can also just press Space to
  auto-loot everything, or switch back to normal mode.)
- **Interact / narrator subtitles in first-person.** The "narrator" text some objects show on
  interaction is anchored in the world above your character's head, so in first-person it sits
  above/outside the view (you can tilt the camera up to read it). Relocating it to a fixed spot
  at the bottom of the screen was investigated but isn't feasible without disproportionate,
  crash-prone reverse-engineering (see `tools/re_notes.md`). Third-person is unaffected.
- **Gnomes, in first-person.** Playing a gnome in first-person, you will discover that life on
  the Sword Coast is not built with gnome accessibility in mind — the architecture, the tables,
  the countertops, all of it towers over you. Not a bug we can fix; take it up with the
  Lorekeepers of the tall folk. (Also affects halflings and, on a bad day, dwarves.)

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

**First-person** goes beyond config writes — it installs eight small inline function hooks (an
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
- `ecl::GameInput::ChangeHoveredItemChar` — the cursor-hover setter; excludes the centred controlled
  character so you don't accidentally select/click yourself.
- `rf::RenderView::ScreenToWorldPos` — builds the cursor pick ray; when an action mode is engaged the
  ray's near endpoint is advanced past the player so you can target objects centred in front of your
  own (centred) body instead of hitting your own collider.
- `ecl::CharacterTask_MoveTo::OnInputEvent` — conditionally skips BG3's click-to-move in free-roam
  first/third-person (when `fp_click_move` / `tp_click_move` is off) so a click on empty ground doesn't
  walk you there while you're moving with WASD.
- `ecl::TimelineSystem::OnDialogStateComponentChanged` — reads the dialogue state flag; when the
  controlled character enters an active dialogue the mod disengages so BG3's conversation camera takes
  over, and re-engages when it ends.

WASD movement reuses BG3's own direct-movement path (the one the controller left stick uses): its
task is gated to controller mode by a single `cbz` on the input-device global, so the mod NOPs that
one instruction and feeds a scripted, camera-relative stick vector through the config object
(`+0x139c` enable, `+0x1394/+0x1398` axes). The engine then steers, animates, and network-syncs the
character normally — no controller-mode spoof, so the HUD stays mouse/keyboard.

The active input device is read from an engine global that flips live between controller and
mouse/keyboard, so each device's current mode (started from `controller_default_mode` /
`kbm_default_mode`, cycled through `switchable_modes`) engages independently. Controller look reads
the right stick via Apple's GameController framework (R3 double-tap cycles the mode);
mouse/keyboard look uses an `NSEvent` monitor for mouse deltas with the cursor captured/hidden via
CoreGraphics (`kbm_toggle_key` cycles it). Every read/write is guarded (`safe_read` + plausibility) so a
wrong offset degrades to a no-op rather than a crash. All reverse-engineered offsets and functions
are recorded in `tools/re_notes.md`.

Everything happens in memory in the running process. **No game files are modified.**