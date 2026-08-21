# Reverse-engineering notes — BG3 macOS (arm64)

Offsets/addresses are for the BG3 **4.1.1** arm64 build (Steam buildid 24532579). Static addresses
use the preferred image base `0x100000000`; at runtime add the main-executable slide. The binary
ships with full C++ symbols (`nm | c++filt`), which is how most of this was found.

## Camera config object (data — no hooks)

Resolved via the global pointer at static `0x108b25f40` (`config_root = *(0x108b25f40 + slide)`),
with a signature scan fallback. Validation/liveness uses fields we never write: `+0x50 ≈ 0.30` in
all three sub-blocks and `+0x58 ≈ 50` (see `config_root_live`). Per camera-mode sub-block:

| Sub-block   | Base offset |
|-------------|-------------|
| exploration | `0x7c4`     |
| combat      | `0x958`     |
| special     | `0xc80`     |

Fields within a sub-block:

| Field                         | Offset | Notes                                                        |
|-------------------------------|--------|--------------------------------------------------------------|
| max zoom distance             | `0x28` | vanilla 12 / 15 / 19                                          |
| min zoom distance             | `0x2c` | vanilla 3.5 / 4 / 0.5                                        |
| pitch curve (4 control pts)   | `0x160`–`0x16c` | feeds the smoothed pitch path; NOT used for first-person. Vanilla exploration ≈ `[40.7, 19.0, 49.2, 32.7]°` — this is the actual normal-mode pitch (purely zoom-driven; no manual input in vanilla). |
| lower pitch limit (2)         | `0x178` / `0x17c` | vanilla ≈ `39.7 / 32.7` — these do NOT clamp the curve (curve points fall outside them), so they're not a "free pitch" lever. `nrm_free_pitch` instead drives `gcb+0x164` directly (SetRotation). |
| camera target offset — lateral | `0x64` (default) / `0x70` (controller) | over-the-shoulder side shift (`tp_side_offset` adds to it) |
| camera target offset — vertical | `0x68` (default) / `0x74` (controller) | **eye height** (`fp_eye_height` / `tp_eye_height` adds to it) |

Config byte `config_root + 0x1362`: nonzero when a **special** camera (dialog/cinematic) is active.

Global byte `0x108b25d70` (static): nonzero = a **controller** is the active input device, zero =
mouse/keyboard. BG3 flips it live when you switch devices; used to enable first-person per device
(`first_person_controller` vs `first_person_kbm`). Found in `CalcCamTargetDest` (picks the
controller vs default camera-height field).

### WASD direct movement (KBM first-person)
BG3's direct (controller left-stick) movement is driven by `ecl::CharacterTask_MoveController`
(`CanExecute` `0x1034443f0`, `Enter` `0x103444868`, `Update` `0x1034449b4`). It's hard-gated to
controller mode by a single check in `CanExecute`:
```
0x103444544  ldrb w8,[0x108b25d70]      ; controller-active byte
0x103444548  cbz  w8, <fail>            ; <-- the ONLY controller gate in the whole move pipeline
```
We NOP `0x103444548` (`0xD503201F`; verified it's a CBZ first). `Enter`/`Update`/`GetRotatedInput`
(`0x103446808`) and the consumers (`eoc::legacy::PathingSystem::UpdateSystem` `0x101c14b64`, the
blueprint/anim update, camera target) do NOT read the controller global — so with the gate NOP'd the
task runs and moves the character in KBM mode, no `0x108b25d70` spoof needed (HUD stays KBM).

Feed a scripted, camera-relative stick vector through the config object (`GetRotatedInput` reads it
and rotates by the live camera transform):
- `config_root + 0x139c` (u8): 1 = use scripted stick input instead of hardware.
- `config_root + 0xe98`  (u8): 1 = route CanExecute/Update through the scripted-input branch (restore original when off).
- `config_root + 0x1394` (f32) / `+0x1398` (f32): stick X / Y (magnitude ≤ 1; ≥ ~0.01 to move).
`CharacterTask_MoveController::Enter` adds `eoc::controller::LocomotionComponent` itself and removes
it on Exit (when the vector goes to zero), so we never touch the component. WASD is read via the
NSEvent monitor (physical keyCodes W=13/A=0/S=1/D=2) and consumed while captured so BG3 doesn't pan.

### Mouse/keyboard captured look (no new offsets — macOS APIs)
Not memory-based: an `NSEvent` local monitor (added on the main thread) accumulates `deltaX/deltaY`
while captured; `CGAssociateMouseAndMouseCursorPosition(false)` + `CGDisplayHideCursor` capture/hide
the cursor. Each frame the deltas drive yaw (`GameCameraBehavior+0xac`) and pitch (`+0x164`) via
`SetRotation`. The mode-cycle key is configurable (`kbm_toggle_key`, a physical keyCode resolved from
a name table in config.cpp; default 50 = backtick US / `<` German ISO). Frameworks: AppKit,
CoreGraphics.

### Runtime mode cycle
Each device (controller / KBM) holds a current index into a configurable ring `switchable_modes`
(g_cycle / g_cycle_count in bg3zoom.mm). The toggle advances the active device to the next entry
(wrapping): controller = R3 double-tap (GameController poll loop), KBM = `kbm_toggle_key` (NSEvent
monitor). `controller_default_mode` / `kbm_default_mode` (legacy aliases: `controller_mode` /
`kbm_mode`) set the start index; config.cpp guarantees each default is present in the ring. The index
is only reset from config when the ring/default definition changes (not on every live re-read), so
runtime switching survives config polling.

## First-person (function hooks + engine calls)

Inline arm64 detour (LDR x16,#8 / BR x16 / .quad), pre- or post-update trampolines. Hooked:

| Function                                                   | Static addr    | Role |
|------------------------------------------------------------|----------------|------|
| `ecl::CameraSystem::OnInputEvent(EntityRef&, InputEvent&)` | `0x10332b12c`  | suppress zoom, scale yaw |
| `ecl::PlayerManager::SetCameraOnPlayerRenderView(short, EntityRef const&, ...)` | `0x1030f17f4` | capture controlled player + camera entity on (re)bind |
| `ecs::…SystemUpdate<ecl::CameraSystem>(System&, EntityWorld&, GameTime const&)` | `0x1010108a0` | per-frame: drive pitch/yaw (post-update) + hide model |
| `gui::ViewModelProvider::SetIsGameMenuOpen(this, short playerId, bool isOpen)` | `0x102a0fe4c` | capture ESC/pause-menu open flag (w2); release cursor / disengage while open |
| `ecl::GameInput::ChangeHoveredItemChar(this, short, TPlayerInputData&, EntityRef*)` | `0x102fa1764` | null out self as the hovered entity (see cursor section) |
| `rf::RenderView::ScreenToWorldPos(float, float, Vector3f&, Vector3f&, bool) const` | `0x1064239e0` | POST: advance the pick-ray near endpoint past the player (see cursor section) — MUST preserve w0 |
| `ecl::CharacterTask_MoveTo::OnInputEvent(ls::InputEvent const&)` | `0x103449124` | conditional skip (BLOCK_TRAMPOLINE) — suppress click-to-move in free-roam fp/tp when `*_click_move` is off |
| `ecl::TimelineSystem::OnDialogStateComponentChanged(FieldChangeData&)` | `0x10374a620` | read the changed entity + new `m_IsInActiveDialog` (`[x1+8]`=handle, `[[x1+0x10]+1]`=byte); set g_in_dialog for the controlled character → disengage during dialogue |

### Input event layout (`ls::InputEvent`, from OnInputEvent x2)
`+0x00` event id; `+0x08`/`+0x0c` and `+0x14`/`+0x18` = stick magnitude (each duplicated).
Right-stick event ids: zoom in/out = `0x68`/`0x69`; yaw left/right = `0x6c`/`0x6b`. There is **no**
pitch input event — controller pitch does not exist in vanilla, which is why we drive it ourselves.

### EntityRef (SetCameraOnPlayerRenderView x2)
Pointer to `{ EntityHandle @ +0x0 ; ecs::EntityWorld* @ +0x8 }`. This entity is the **camera** entity
(carries `GameCameraBehavior`/`CameraComponent`), not the character.

### Functions called from the dylib
| Function                                                    | Static addr   | ABI |
|-------------------------------------------------------------|---------------|-----|
| `ecs::EntityWorld::GetComponent<ecl::GameCameraBehavior,true>` | `0x100e45190` | `(x0=world, x1=handle by value) -> GameCameraBehavior*` |
| `ecl::CameraSystem::SetRotation(GameCameraBehavior&, float, bool, bool)` | `0x103348580` | `(x0=gcb, s0=pitch°, w1=0, w2=0)` — hard-sets pitch + rebuilds view arm, no smoothing |
| `ecl::PlayerManager::GetLocalPlayer(short)`                 | `0x1030f371c` | `(x0=PlayerManager*, w1=userId) -> ecl::Character*` (tracks party swaps) |
| `ecl::Character::GetVisual() const`                         | `0x103354d70` | `(x0=Character*) -> ls::Visual*` (does the entity-hop to the visual) |
| `ls::Visual::SetVisibleForAllRenderViews(bool)`             | `0x1062606f8` | `(x0=Visual*, w1=visible)` — visibility is a recomputed cull flag, so re-apply every frame |

### GameCameraBehavior fields
| Field                    | Offset  | Notes |
|--------------------------|---------|-------|
| horizontal angle (yaw)   | `0xac`  | what `SetRotation`'s float arg writes |
| vertical angle (pitch)   | `0x164` | we write this, then call `SetRotation` to rebuild the arm |
| mode flags               | `0xa8`  | bit0 set = combat mode (first-person only engages when clear) |
| smoothed pitch cache     | `0x1e0` / valid flag `0x1e4` | returned by `GetCameraPitchDegrees`; the renderer does NOT read it — dead end, do not use |
| view arm (dir vector)    | `0x7c`/`0x84` (+ mirror `0x70`) | rebuilt by `SetRotation` from `0xac`+`0x164` |
| view arm distance        | `0x12c` | eye = target + armDir·distance |
| camera target/pivot pos  | `0x24` (x,y) / `0x2c` (z, vertical; **Z-up**) | written by `ecl::CameraSystem::CalcCamTargetDest` @ `0x10332e3e8` (party/selected centroid + eye-height on z); mirrored to `+0x3c`/`0x44` and the snap-fade copy `+0x48`/`0x50` by `ecl::CameraSystem::UpdateGameCameraBehavior` @ `0x10333a884` |

### DEAD END — vertical camera-position low-pass (`cam_y_smoothing`, attempted then removed)
Goal was to damp the below-refresh **frame-pacing jitter** (tiny up/down shake in fp/tp when fps <
display refresh; invisible top-down, visible with the close camera) from inside the mod. **It can't be
done gcb-side — the camera target does not jitter.** Instrumented in-game: `gcb+0x2c` (the camera
target vertical z) is *perfectly stable* while the shake is visible (`rawZspread = 0.0000` over many
90-frame windows). The jitter is purely in the engine's **render-side interpolation** between update
and present, downstream of everything reachable here. The reliable fix is a **framerate cap** (a steady
sub-refresh fps has even frame times); documented in the README. Two attempts failed before the
instrumentation nailed it — recorded so neither is retried:
1. Writing the target z from the **post-`SystemUpdate` hook** (where we drive pitch): **zero effect**.
   The target is *regenerated output*, not persistent input — every frame `CalcCamTargetDest`
   @ `0x10332e3e8` recomputes it from the party centroid → `gcb+0x2c` (store @ `0x10332ea4c`), and
   `UpdateGameCameraBehavior` copies `+0x2c → +0x50`/`+0x44` (@ `0x10333b76c`) *before* the eye is built
   from `+0x50` (@ `0x1033412e4`), all inside `SystemUpdate<CameraSystem>` @ `0x1010108a0`. A post-hook
   write lands after the eye is built and is overwritten next frame. (Pitch `+0x164` works only because
   it's persistent input nothing overwrites.)
2. **POST-hooking `CalcCamTargetDest`** itself and low-passing `gcb+0x2c` before the caller's copy
   (`x1` = `EntityView`, `*(void**)x1` = gcb; return value unused → CAM_POST_TRAMPOLINE safe; prologue
   4× `stp d…`, hookable): also **zero effect** — because, per the instrumentation, `gcb+0x2c` never
   varied in the first place. The jitter is not in the target.

If ever revisited: the only remaining lever is the **render camera** itself — the eye lives in
`rf::CameraController` (translate xy @ `+0x2c`, vertical z @ `+0x34`; getter `GetWorldTranslate`
@ `0x106405de4`, setter `SetWorldTranslate` @ `0x106405dec`; reachable via `GameRenderView+0x2260`,
the view via `ecl::PlayerManager::GetPlayerActiveRenderView(short)` @ `0x1030f4768`). But the setters
have no direct callers (the engine fills the controller via inlined stores inside
`ls::GameRenderView::ApplyCurrentCameraSettings` @ `0x105f8eed4`), and the live eye is baked into the
view-matrix rows (`+0x44/+0x4c`), not the `+0x34` scalar — so filtering it would mean a POST-hook on
`ApplyCurrentCameraSettings` and matrix-row surgery. Not worth it versus the framerate cap.

### PlayerManager player map (sanity-checked before GetLocalPlayer)
`+0x134` = bucket count (int); `+0x138` = bucket array (ptr); node key u16 `+0x8`, character handle
`+0x10`. `ecl::Character + 0x28/+0x30` = its own `{EntityHandle, EntityWorld*}`.

### Global
`ecl::HUB::m_ptr` @ `0x108a24c78` → client `EntityWorld = *(void**)(*(HUB**)0x108a24c78)`. (Not needed
for the current path — the camera EntityRef carries its own world — but recorded for reference.)

## Cursor targeting in third/first-person (KBM)
The cursor is locked to screen centre (`CGWarpMouseCursorPosition` each frame + decouple) as an aim
reticle. To stop the centred (own) character from being the cursor selection:
- Hook `ecl::GameInput::ChangeHoveredItemChar(this, short playerId, TPlayerInputData&, EntityRef*)`
  @ `0x102fa1764` — the single "what is hovered" setter (funnel for KBM + controller; sole caller
  `ecl::GameStateRunning::Update` @ `0x102fc04ac`). Arg x3 = the new hovered `EntityRef`
  `{handle@+0x0, world@+0x8}`; stored into `TPlayerInputData+0x10/+0x18`. When engaged and the new
  handle == the controlled character, rewrite it to the unassigned sentinel (handle
  `0xFFC0000000000000`, world 0) before the original runs → self is never hovered/selected.
- Global `ecl::GameInput::m_ptr` @ `0x108a24148` (not needed for the hook).

### Freeing the cursor for UI panels (no readable "panel open" flag exists)
Exhaustively verified that opening a panel (inventory/journal/…) changes **nothing** in any reachable
C++ global — `ls::InputManager::m_ptr` (`0x108b25d08`), `ecl::UIManager::m_ptr` (`0x108a327f0`),
`ecl::CursorControl::m_ptr` (`0x108a1e6e8`), `ecl::GameInput::m_ptr` — nor in the hover result or the
DoPick activity (the world pick keeps running behind the panel). `ui::NoesisUIManager::SetBlockMouseEvents`
and `ecl::CursorControl::Add/RemoveForcedMouseCursor` are never called (BG3's UI is CoherentUI, not
Noesis). The panel-open state lives only in the CoherentUI/ECS layer; the move-command block is
enforced at click-consumption time, not as a passive flag. So there is nothing to poll.

Instead we track panel state from the **menu hotkeys** the player presses (in the NSEvent monitor):
pressing a panel key frees the locked cursor (suspend warp/capture/WASD/look), the same key again or
Esc re-locks, a different panel key switches and stays free. While freed, keep re-asserting the current
camera angle via `SetRotation` (zero mouse delta) so the engine doesn't pull the pitch down.

The hotkeys are read from BG3's **own keybindings** — `~/Documents/Larian Studios/Baldur's Gate 3/
PlayerProfiles/Public/inputconfig_p1.json` (a JSON of only the player's REBOUND actions; format:
`"ActionName" : [ "key:NAME" ]`; absent → stock default). Actions: `ToggleInventory` (i, confirmed),
`ToggleInspiration` (p), `UIToggleAlchemy` (h), `ToggleJournal` (j), `ToggleSpells` (k),
`ToggleReactions` (l), `UIToggleTadpolePowers` (b), `ToggleCharacterOverview` (n), `ToggleMap` (m),
`TogglePartyCharacterView` (tab). Key names map to macOS keyCodes (letters/digits by position, `tab`,
`fN`). Tactical/overview camera (`ToggleTacticalCamera`, default `o`) is tracked the same way and, while
on, disengages the mode to the native camera (like combat/dialog). All hardcoded/auto — no toml config.

Additional disengage trigger — **dialogue**: no camera flag reflects it, so hook
`ecl::TimelineSystem::OnDialogStateComponentChanged` (fires on `eoc::dialog::StateComponent
.m_IsInActiveDialog` changes); when the changed entity is the controlled character, mirror the new
byte into `g_in_dialog` → disengage for the conversation. The controlled entity handle is cached each
frame (`Char+0x28`) and compared to the change's `[x1+8]`.

### Crosshair reticle (drawn cursor)
BG3 drives its cursor via `-[NSCursor set]` (per frame while our warp generates mouse-moved events).
We swizzle it: while aiming (captured) with `crosshair` on, substitute a drawn crosshair `NSCursor`;
otherwise pass BG3's cursor through (and remember it). On the capture edge we force an immediate set so
the crosshair<->BG3-cursor swap is instant (BG3 only re-sets on hover-change/click otherwise).

### SOLVED — "hover the object BEHIND the player" (ray-origin offset)
The clean lever is the **pick ray**, not the entity. The KBM hover ray is built in
`ecl::PickingHelper::DoPick` (`0x1035cf96c`) by calling `rf::RenderView::ScreenToWorldPos`
(`0x1064239e0`), which fills two `Vector3f&` out-params: **out1 = near/eye point (x1), out2 =
far point (x2)** — a world-space segment (confirmed by dumping: out1 y≈eye, out2 far below,
span≈1090 m). DoPick copies them into a `{start,end}` pair and raycasts start→end.

We POST-hook `ScreenToWorldPos` and, only when a KBM action mode is engaged **and** the caller
return address is one of DoPick's two `bl` sites, advance the near endpoint toward the far one so
the segment starts *in front of* the player capsule:
- ret `0x1035cfb40` = the controller cone-scan loop call (gated by the controller byte `0x108b25d70`
  at DoPick+288, so it never fires in KBM).
- ret `0x1035cfbb4` = the **KBM single-ray** call (the one we actually hit).

`clear` distance: first-person ≈ 1.2 m (camera at the player, clears the ~0.4 m capsule);
third-person ≈ `tp_max_zoom + 0.6 m` (camera sits that far behind the player). Reversible,
entity-agnostic, no persistent state; gated to FP/TP KBM + the DoPick return addresses.

**CRITICAL trampoline detail:** `ScreenToWorldPos` returns a **success bool in `w0`**, and DoPick
rejects the pick when it's false (`cbz w0,…` / `mov x22,x0`). A POST trampoline MUST save x0 across
the handler call and restore it before `ret` — clobbering it (e.g. loading out1 into x0 to pass to
the handler) makes *every* pick fail, which looks exactly like "targeting is completely broken."

### Earlier dead ends for the same goal (entity-side; all confirmed unreachable)
- `ecl::PickingHelper::CanObjectBeTarget` @ `0x1035d9b78` — only the ability/selectable-target scan;
  never fires for the plain exploration hover (verified: hook installed, handler never entered).
- Per-hit pick predicates `ls::IsFading` (`0x105e0d2dc`) / `ecl::IsOnClosedRoom` (`0x1034a3bc0`,
  called from the pick loop in `GameObjectPick::ExecuteWTKernel` @ `0x1035cc068`) — forcing them true
  for self drops the self hit, BUT they are SHARED predicates: forcing `IsOnClosedRoom` true also
  makes the camera-follow system treat the char as occluded → **camera stops following** (observed).
- Flipping the character's pick physics group (`ls::PhysicsObject+0x60`, pick mask `0x0004CA20`, via
  `SetPhysicsGroup` @ `0x10607c3e0`, component via `GetComponent<ls::PhysicsComponent>` @ `0x102f00e70`)
  — the selectable collider has **no stable offset** in PhysicsComponent (data-driven; at pc+0x28 one
  session, pc+0x00[n]/pc+0x40[n] another), so it can't be reliably reached/flipped. The one at pc+0
  is the movement capsule (group `0x00800200`).
- Pick-buffer substitution — the multi-hit, distance-sorted buffers belong to the targeting/spell
  paths (`InRangeEntity`, `spell_cast::TargetingComponent`), not the plain KBM hover, which resolves
  a single closest hit and is controller-gated in `GameStateRunning::Update`. No behind-player entry
  to substitute.
Conclusion: excluding self from selection is clean (the setter hook). Seeing *past* the centred
player is not achievable entity-side, but IS solved on the ray (see the ScreenToWorldPos offset
above) — that's the approach that shipped.

## Dead ends (recorded so they aren't retried)
- Pinning `max == min` zoom for first-person → black screen (defeats camera collision).
- Writing `GameCameraBehavior+0x1e0` (smoothed pitch cache) → held our value but the renderer ignored
  it (`+0x1e4` valid flag never stuck); the view is built from `+0xac`/`+0x164` via the arm.
- Writing the pitch **curve** (`sub-block+0x160`) → works but goes through the engine's smoothing
  lerp (spline-weighted), causing lag + post-release drift. `SetRotation` bypasses it.

## Overhead / interact-narrator subtitle relocation (investigated, SHELVED)
Goal: in first-person, move the interact "narrator" subtitle (floats over the active character's
head, only visible when looking up) to a fixed spot at the bottom of the screen. TP unaffected.
Findings:
- Entry point: `gui::DCOverheads::OnShowOverheadMessage(ls::ID const&, ecl::EFeedbackType, eoc::Text
  const&, float dur, ...)` @ `0x10243325c`. **controlled character + `EFeedbackType == 3`** = the
  narrator subtitle (an interact also fires a `feedback==4` overhead on the object entity). The
  entity handle here matches our `g_controlled_handle`. This is a reliable trigger/discriminator.
- The text is an `eoc::Text` format builder (not a plain string): `+0x0` data ptr, `+0x8` heap ptr
  (loca/TranslatedString part), `+0x10` low32 = count/enum (6), rest `0xffff…`. The visible string is
  resolved on demand via `ls::TranslatedString::Get` / `ls::TranslatedStringRepository::Get`
  (@ `0x10654bf40`) from the loca handle — no readable string sits in the struct.
- The positioned view-model is `gui::VMWorldText`: screen positions are stored **base @ +0x48/+0x4c**,
  **top @ +0x68/+0x6c** (getters: `GetBaseScreenPosition` = `this+0x48`, `GetTopScreenPosition` =
  `this+0x68`). Written per-frame in `gui::DCOverheads::Update(AnyView&, float)` @ `0x102424248`
  (direct base-X `str` @ `0x102424a64` and `0x102424c48`; Y/other fields via a property-set+notify
  helper @ `0x103845400`).
Why every relocation lever failed:
- `DCOverheads::GetEntityOverhead(id, bool)` @ `0x10242acd8` returns a per-entity container whose
  pointer fields do NOT lead to the positioned `VMWorldText` (+0x48 stays 0; scanning its pointers
  gives garbage floats).
- `fn@0x10242ab00` (returns `x27`/the VM inside the Update loop) **allocates a fresh empty entry**
  each call (side effect) when called from outside with `(this, &id)` — not a getter.
- Reroute to the subtitle bar: `DCOverheads` has `CurrentSubtitle` @ `+0x8b8` (a `FixedString<24>` =
  a **handle**, not free text) + duration @ `+0x8f0`; this is the dialogue-subtitle handle system,
  can't be fed the narrator's overhead text.
- Mid-loop hook to overwrite `x27+0x48…`: blocked — the write window is peppered with pc-relative
  `adrp` (property-set sequences), so `cam_install_detour` can't relocate 4 clean instructions; it
  would need an adrp/adr-fixup relocator. Plus the position is written across two branches and many
  fields, and the coordinate units are unknown.
- Projection source (`anchor+0x20`) is only *copied* inside Update (struct copy) — the actual
  world→screen projection that fills it lives in a separate, unlocated function.
Remaining options if revisited: (a) an adrp-fixup detour engine + multi-site coordinate overrides, or
(b) draw the subtitle ourselves (resolve `eoc::Text` loca → a transparent always-on-top AppKit
overlay window over the game). Both are their own mini-projects.
