# BG3MacCameraTweaks — Camera Tweaks for Baldur's Gate 3 (macOS)

A small, configurable camera mod for Baldur's Gate 3 on **macOS (Apple Silicon)**. It touches no
game files, is driven by a single live-editable config, and adds:

- **Zoom out much further** — raise the vanilla ~12 max distance to a configurable **30** (or more).
- **Zoom in closer** and a **flatter camera angle** (both optional).
- **Third-person** — an over-the-shoulder action cam: mouse/stick look + WASD, your model stays visible.
- **First-person** — a true ego view: look + WASD, your own model hidden.
- Works on **controller** (right-stick look, R3 to switch) and **mouse/keyboard** (captured mouse-look,
  WASD, a toggle key). Combat, dialogue and menus automatically fall back to BG3's normal cameras.

With no configuration you simply get the further zoom-out; everything else is opt-in.

---

## Quickstart

**Install & launch** (no build tools needed — a prebuilt signed binary is fetched on first run):

```bash
git clone https://github.com/IndyIndyIndy/BG3MacZoom.git
cd BG3MacZoom
./launch-bg3.sh
```

The script finds your BG3 install, downloads the mod, and launches the game with it loaded. **If you
use Steam:** keep the Steam client running and logged in, but start the game with `./launch-bg3.sh`
instead of Steam's Play button.

**The five things to know:**

1. **Three camera modes** — `normal` (BG3's usual top-down + click-to-move), `third_person`
   (over-the-shoulder), `first_person` (ego view). You start in **normal**.
2. **Switch modes** by cycling a ring (`normal → third_person → first_person`): press **`` ` ``**
   (grave/backtick, the `<` key next to Z/Y on a German ISO layout) on mouse/keyboard, or **double-tap
   R3** (press the right stick) on a controller. Controller and mouse/keyboard each remember their own
   mode.
3. **In third/first-person:** the **mouse looks** and **WASD moves** your character. The cursor is
   locked to the screen centre as an **aim reticle** — whatever is centred is what you hover and
   left-click.
4. **Need the cursor back** (to loot a container, click the hotbar, use UI)? **Hold left Option (⌥)** —
   the cursor frees and the camera holds; let go to aim again.
5. **It just steps aside** for combat, dialogue, the pause menu and tactical view, then re-engages
   your mode in free-roam.

**Tune it live:** every setting lives in a commented config file you can edit *while the game runs* —
save and the camera follows within ~2 seconds. Location:

```
~/Library/Application Support/BG3Mods/BG3MacCameraTweaks/config.toml
```

That's everything you need to play. The full option reference is below.

---

## Configuration

The config file is created automatically on first launch (path above). Every option is also
documented inline in the file. Set `$BG3MODS_HOME` to relocate the shared mods folder; a config from
the former `BG3MacZoom` folder is migrated automatically. All values are **live-editable** — save and
they apply within ~2 seconds, so it's easy to dial in zoom, pitch and sensitivity by feel.

**Key bindings** — every `*_key` / `key_*` option (`kbm_toggle_key`, `nrm_pitch_key`, `free_mouse_key`,
`key_normal`/`key_third_person`/`key_first_person`) takes the same kind of value: a **key name**
(letters, digits, `f1`–`f12`, `tab`, `grave`, …), a **modifier** (`option`/`alt`, `control`/`ctrl`,
`command`, `shift`, plus left/right variants), or a **mouse button** (`mousemiddle`, `mouseback`,
`mousenext`, or `mouse2`…`mouse6` by raw macOS button number). This means you can bind the side
back/next buttons individually — something BG3's own bindings can't do, since it sees them as one.
(A raw macOS keycode number also works.)

### Modes & switching

BG3 flips between controller and mouse/keyboard live, and each device keeps its own current mode. Each
device **starts** in its default and you **cycle** through a configurable ring at runtime.

| Option                    | Default                                | What it does                                          |
|---------------------------|----------------------------------------|-------------------------------------------------------|
| `controller_default_mode` | `"normal"`                             | Mode the controller starts in.                        |
| `kbm_default_mode`        | `"normal"`                             | Mode mouse/keyboard starts in.                        |
| `switchable_modes`        | `"normal, third_person, first_person"` | Ordered ring the runtime toggle cycles through.       |
| `kbm_toggle_key`          | `"grave"`                              | Key that cycles the mouse/keyboard mode.              |
| `controller_toggle`       | `"double"`                             | R3 to switch: `double`-tap or `single` tap.           |
| `key_normal`              | *(unbound)*                            | Key that jumps the KBM device straight to `normal`.   |
| `key_third_person`        | *(unbound)*                            | Key that jumps straight to `third_person`.            |
| `key_first_person`        | *(unbound)*                            | Key that jumps straight to `first_person`.            |

The three `key_*` options let you hop directly to a mode instead of cycling — e.g. bind one to pop to
`normal` for the hotbar/looting and another to jump back. Leave empty to keep them unbound.

The toggle advances the **active** device to the next mode in `switchable_modes` (wrapping). The key
is a physical key **name** — `grave`, `tab`, `f1`–`f12`, letters, digits, … (or a raw macOS keycode);
avoid W/A/S/D (movement). A default mode not listed in `switchable_modes` is appended automatically so
it stays reachable. (`controller_mode` / `kbm_mode` remain accepted as legacy aliases.)

### Normal-mode tweaks

Classic top-down camera. `0` / `false` leaves that aspect exactly vanilla.

| Option            | Default | What it does                                                          |
|-------------------|---------|-----------------------------------------------------------------------|
| `nrm_max_zoom`    | `30.0`  | Max zoom-out distance (`0` = vanilla ~12; higher = see more).         |
| `nrm_min_zoom`    | `0.5`   | Min zoom-in distance (`0` = vanilla 3.5; lower = closer).             |
| `nrm_flatten`     | `false` | Use a flatter, more horizontal fixed angle instead of the auto-tilt.  |
| `nrm_pitch`       | `20.0`  | That angle in degrees (smaller = flatter); only if `nrm_flatten`.     |
| `nrm_return_zoom` | `15.0`  | Zoom-out distance cued when you cycle back to normal (`0` = don't).   |
| `nrm_free_pitch`  | `true`  | Allow manual vertical tilt (BG3's normal cam only tilts with zoom).   |
| `nrm_pitch_key`   | `"t"`   | Hold this key + drag the mouse up/down to tilt; angle then holds.     |
| `nrm_fov`         | `0`     | Field of view in degrees (`0` = BG3 default ≈ 45; higher = wider).    |

Manual tilt: with `nrm_free_pitch` on, **hold `nrm_pitch_key` and drag the mouse** up/down to tilt the
normal camera; release and the angle stays put (zoom then only changes distance). Cycle away from
normal and back to reset to BG3's automatic tilt.

### Third-person (`tp_*`) & first-person (`fp_*`)

Both share the same look/move controls. First-person hides your model and sits at eye distance;
third-person keeps the model and pulls the camera back (`tp_max_zoom`).

| Option           | tp default | fp default | What it does                                                     |
|------------------|------------|------------|------------------------------------------------------------------|
| `*_min_zoom`     | `1.0`      | `0.01`     | Min camera distance.                                             |
| `*_max_zoom`     | `3.5`      | `0.01`     | Resting view distance (bigger = further back / more over-shoulder). |
| `*_pitch_speed`  | `1.0`      | `2.0`      | Vertical-look (up/down) sensitivity.                             |
| `*_yaw_speed`    | `1.0`      | `1.5`      | Horizontal-look (turn) speed.                                    |
| `*_invert_pitch` | `false`    | `false`    | Invert vertical look.                                            |
| `*_invert_yaw`   | `false`    | `false`    | Invert horizontal mouse-look.                                    |
| `*_eye_height`   | `0.15`     | `0.07`     | Raise (+) / lower (−) the eye/camera-target height (world units).|
| `*_fov`          | `0`        | `0`        | Field of view in degrees (`0` = BG3 default; higher = wider).     |
| `*_click_move`   | `false`    | `false`    | Keep BG3 click-to-move; `false` disables it (you move with WASD).|
| `*_pitch_min`    | `-60`      | `-60`      | Look-up limit in degrees (more negative = further up).          |
| `*_pitch_max`    | `75`       | `75`       | Look-down limit in degrees (larger = further down).             |
| `tp_side_offset` | `0.35`     | —          | (third-person) shift the camera sideways for over-the-shoulder (`+`/`−` = shoulder). |
| `fp_hide_model`  | —          | `true`     | (first-person) hide your own character's model.                 |

### Aim cursor & crosshair

In third/first-person the cursor is locked to screen centre as an aim reticle: whatever is centred is
what you hover and left-click. Your own centred character is excluded from selection (so you never
click/move-to yourself), and the pick ray is pushed past your body so you can target objects/NPCs
**directly in front of** you.

| Option                | Default   | What it does                                                       |
|-----------------------|-----------|--------------------------------------------------------------------|
| `crosshair`           | `true`    | Draw a crosshair reticle at centre (`false` = hide it).            |
| `crosshair_gap`       | `4`       | Empty gap in the middle (px).                                      |
| `crosshair_length`    | `8`       | Length of each arm (px).                                           |
| `crosshair_thickness` | `2`       | Line thickness (px).                                               |
| `crosshair_dot`       | `true`    | Small centre dot.                                                  |
| `crosshair_color`     | `"white"` | Name (white/green/red/yellow/cyan/magenta/orange/blue/gray) or `#RRGGBB`. |
| `crosshair_opacity`   | `0.95`    | Line/dot opacity, `0`–`1`.                                         |
| `crosshair_outline`   | `true`    | Dark halo behind the lines for contrast.                          |

### Free-mouse (reach the UI without leaving the mode)

While the aim cursor is locked you can't click a container's item list, the hotbar, or other UI. The
free-mouse key unlocks the cursor on demand while holding the camera still.

| Option                 | Default    | What it does                                                       |
|------------------------|------------|--------------------------------------------------------------------|
| `free_mouse_key`       | `"option"` | Key that frees the cursor (left Option ⌥). Accepts modifier names (`option`/`control`/`command`/`shift`, left/right variants), any letter/digit, or a **mouse button** (`mousemiddle`/`mouseback`/`mousenext` — BG3 can't bind the side buttons separately, but this mod can; use `mouse2`…`mouse6` if a button doesn't respond). |
| `free_mouse_mode`      | `"hold"`   | `"hold"` = free only while held; `"toggle"` = tap on/off.          |
| `free_mouse_wasd_exit` | `true`     | Pressing WASD exits free-mouse and re-locks the aim cursor (handy with `"toggle"` so you can just walk off). |

### Input tuning

Extra multipliers on top of the per-mode `*_pitch_speed` / `*_yaw_speed`.

| Option                  | Default | What it does                                                       |
|-------------------------|---------|--------------------------------------------------------------------|
| `mouse_sensitivity`     | `1.0`   | Mouse-only look multiplier.                                        |
| `controller_look_speed` | `1.0`   | Controller vertical-look multiplier.                              |
| `controller_deadzone`   | `0.15`  | Ignore right-stick input below this magnitude.                    |
| `zoom_out_hold`         | `45`    | Frames the normal-return zoom-out holds (see `nrm_return_zoom`).  |
| `look_smoothing`        | `0.0`   | `0` = instant/raw look; higher (up to ~`0.9`) = smoother but laggier. |

### Controls & automatic behaviour

- **Controller:** right stick — vertical looks up/down (drives pitch), horizontal turns; left stick
  moves. Double-tap **R3** to cycle modes.
- **Mouse/keyboard:** captured mouse-look + **WASD** movement (camera-relative). `kbm_toggle_key`
  cycles modes.
- **UI panels** (inventory, journal, spellbook, map, …): opening one with its hotkey frees the cursor;
  pressing the same hotkey again or **Esc** re-locks it. Panel hotkeys are read from your in-game
  keybindings automatically. If you close a panel by clicking its **X**, pressing a movement key
  re-locks the cursor. (Or just hold the free-mouse key any time.)
- **Tactical camera** (default **O**), **combat**, **dialogue** and the **pause menu** step aside to
  BG3's native cameras; free-roam re-engages your mode. Alt-tabbing releases the cursor; focus
  re-locks it. Party swap moves first-person's model-hide to the new character.

The mod writes a short log to `~/Library/Logs/BG3MacCameraTweaks.log` (patched values + `Camera
tweaks applied.` on success).

---

## How it works

Everything happens in memory in the running process. **No game files are modified.**

BG3's camera distance is clamped every frame to a per-mode maximum that lives in a global
camera-config object inside the game.

1. **Injection.** The native macOS build has no Hardened Runtime and no restrictive entitlements, so a
   plain `.dylib` loads via `DYLD_INSERT_LIBRARIES`. The launcher starts the game binary directly
   (setting `SteamAppId` for Steam installs).
2. **Find the config.** A background thread locates the camera-config object — first by a known
   address, then by a multi-point float **signature** as a fallback — validates it, and writes the
   enabled tweaks (max-zoom `+0x28`, min-zoom `+0x2c`, pitch curve `+0x160…`, FOV, eye-height, …). It
   captures the originals first, so disabling an option restores vanilla, and it re-reads `config.toml`
   every couple of seconds (this is what makes live editing work and survives level loads).
3. **Third/first-person** goes beyond config writes — it installs eight small **arm64 inline function
   hooks** (a detour ported from the BG3HueSync injector) that no-op until a mode is engaged: suppress
   the stick's zoom action (freeing the vertical axis for pitch) and scale yaw; capture the
   PlayerManager + controlled character on every camera bind; per frame drive pitch/yaw via the
   engine's own `SetRotation` and hide the controlled model; track the pause-menu and dialogue flags
   so those stay vanilla; exclude the centred player from cursor picking; and push the cursor pick ray
   past the player so you can target what's in front of you.
4. **WASD** reuses BG3's own direct-movement path (the one the controller left stick drives): its task
   is gated to controller mode by a single `cbz`, so the mod NOPs that one instruction and feeds a
   scripted, camera-relative stick vector through the config object. The engine steers, animates and
   network-syncs the character normally — no controller-mode spoof, so the HUD stays mouse/keyboard.

The active input device is read from an engine global that flips live between controller and
mouse/keyboard, so each device's mode engages independently. Controller look reads the right stick via
Apple's GameController framework; mouse/keyboard look uses an `NSEvent` monitor with the cursor
captured via CoreGraphics. Every read/write is guarded (`safe_read` + plausibility) so a wrong offset
degrades to a no-op rather than a crash. All reverse-engineered offsets and functions are recorded in
`tools/re_notes.md`.

---

## Known limitations

These only affect first-person / third-person; normal mode behaves like vanilla.

- **Clicking things the locked cursor can't reach** (container item lists, the hotbar, UI). The cursor
  is locked to centre as the aim reticle. **Fix: hold the free-mouse key (`free_mouse_key`, default
  left Option ⌥)** — the cursor frees and the camera holds; let go to aim again. (For containers you
  can also press Space to auto-loot, or switch back to normal mode.)
- **Interact / narrator subtitles in first-person.** The "narrator" text some objects show sits in the
  world above your character's head, so in first-person it's above/outside the view (tilt the camera
  up to read it). Relocating it to the bottom of the screen was investigated but isn't feasible
  without disproportionate, crash-prone reverse-engineering (see `tools/re_notes.md`). Third-person is
  unaffected.
- **Gnomes, in first-person.** Playing a gnome in first-person, you'll discover that life on the Sword
  Coast is not built with gnome accessibility in mind — the architecture, the tables, the countertops,
  all of it towers over you. Not a bug we can fix; take it up with the Lorekeepers of the tall folk.
  (Also affects halflings and, on a bad day, dwarves.)

---

## Troubleshooting

### The camera shakes slightly up and down (tiny vertical jitter)

If, in **third- or first-person**, the camera has a faint up/down shake while you stand still — most
noticeable in busy, GPU-heavy areas (a crowded city) — this is **frame-pacing jitter**, not a mod bug.
When the framerate drops **below your display's refresh rate** (e.g. ~55 fps on a 60 Hz panel) the
frame times become uneven, so the render camera catches up unevenly each frame. The close third/first-
person camera simply makes an oscillation that's invisible in the top-down view visible. (Verified: the
mod's camera *angle* is pinned and steady, and the camera *target* is rock-steady too — the shake is
purely in the engine's render-side interpolation, which the mod can't reach.)

**Fix: lock the framerate.** A *steady* framerate is smoother than a floating one. In BG3's
**Options → Graphics**, enable a **frame-rate limit** and set it to a value your Mac can hold
consistently — a clean divisor of your refresh rate works best (**30** on a 60 Hz display; **45** or
**60** if you can sustain it). VSync (even with triple buffering) **alone** does not fix it — you need
the cap. If the jitter also vanishes the moment you lower the resolution enough to hit your refresh
rate, that confirms it's frame-pacing: the cap lets you keep the higher resolution instead.

---

## Requirements

- A Mac with **Apple Silicon** (M1 or newer).
- **Baldur's Gate 3** — Steam is tested; the GOG build should work (same binary; the mod finds the
  config by signature) but is untested.

No build tools are required (the launcher fetches a prebuilt signed binary). To build from source
instead, install the Xcode Command Line Tools (`xcode-select --install`); the launcher falls back to
building if the download fails.

## Tested on

|                 |                                        |
|-----------------|----------------------------------------|
| Mac             | MacBook Pro (Mac16,8), Apple M4 Pro    |
| macOS           | 26.5.2 (build 25F84)                   |
| Baldur's Gate 3 | 4.1.1.7398727 (Steam buildid 24532579) |

It should work on other Apple-Silicon Macs and BG3 versions: the mod finds the camera settings by a
data signature, so it survives most game updates. If Larian ever changes the camera internals, the mod
detects the mismatch and **does nothing** (it never writes to unverified memory).

## Why

The default max zoom in Larian's games always makes me feel like I've got my nose pressed against the
screen — I want to lean back and see the area. Every camera mod that fixes this is **Windows-only**, so
I reverse-engineered the native Apple-Silicon build and made my own. It's small, touches no game files,
and is easy to install. Sharing it in case other Mac players were just as annoyed.
