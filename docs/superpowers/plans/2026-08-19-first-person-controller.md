# First-Person (Controller Mode) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax.

**Goal:** A `first_person` flag for BG3MacZoom that makes the controller-mode exploration camera a usable first-person view — zoom pinned at eye distance, own character model hidden, right-stick vertical repurposed from zoom to pitch.

**Architecture:** Extend the existing memory-patching dylib (`src/bg3zoom.mm`), which already resolves BG3's camera config object and writes floats on a live-reload loop. Add: controller-camera distance/eye-height writes, a character-visibility toggle, right-stick-Y→pitch, and engage/disengage gating on input mode + combat/dialog state.

**Tech Stack:** C++/Obj-C++ dylib injected via `DYLD_INSERT_LIBRARIES`; GameController.framework for reading the live stick; the existing `config.toml` mechanism.

**Spec:** `docs/superpowers/specs/2026-08-19-first-person-controller-design.md`

## Global Constraints

- Work on branch `main` (repo default; no remote). Commit per task; end messages with
  `Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>`.
- macOS Apple Silicon; arm64 dylib built with the repo's existing clang invocation
  (see `pack.sh` / `launch-bg3.sh`).
- **No unit-test harness exists** — every task ends with a concrete in-game verification the user
  performs with a controller connected, launched via BG3 Mod Launcher (so the dylib is injected)
  in controller mode.
- All patches must **fully revert** to captured vanilla values when the flag/engage condition is
  off (extend the existing `g_orig` snapshot pattern to any new field written).
- RE offsets are build-specific; guard every new read/write with the existing `safe_read` +
  plausibility checks so a wrong offset can never crash the game. Record every offset/mechanism in
  `tools/re_notes.md`.

---

### Task 1: Config fields for first-person

**Files:**
- Modify: `src/config.h` (Config struct), `src/config.cpp` (defaults, parse, generated comments)

**Interfaces:**
- Produces: `Config` gains `bool first_person; float fp_distance, fp_eye_height, fp_pitch_speed; bool fp_invert_pitch;` with defaults `false / 0.15 / 1.0 / 1.0 / false`.

- [ ] **Step 1:** Add the five fields to `Config` in `config.h` and to `config_defaults()`.
- [ ] **Step 2:** Parse them in `config_parse_string` (bool via the existing `parse_bool`, floats
      via `parse_float`; note `parse_float` rejects `<= 0`, so read `fp_distance`/`fp_eye_height`
      with a variant that allows `0`, or clamp after — `fp_distance` may legitimately be `0`).
- [ ] **Step 3:** Extend the auto-generated config text with a commented block for the new keys.
- [ ] **Step 4: Build** the dylib (repo's clang line in `pack.sh`) — compiles cleanly.
- [ ] **Step 5: Verify:** delete the mod's `config.toml`, launch once so it regenerates, confirm
      the new keys appear with defaults and documentation.
- [ ] **Step 6: Commit** (`feat(config): first_person + fp_* settings`).

---

### Task 2: Pin the controller camera at first-person distance + eye height

**Files:**
- Modify: `src/bg3zoom.mm`, `tools/re_notes.md`

**Interfaces:**
- Consumes: Task 1 config fields; the existing `resolve_config_root`, `set_field`, `g_orig`.
- Produces: constants for the controller-camera distance fields + target-height offset; writes
  them when `first_person` engaged, reverts otherwise.

- [ ] **Step 1: RE — find the offsets.** The config object holds `ControllerCameraDistanceMin/
      Max/Default` and `ControllerCameraTargetHeightMod`. Add a temporary diagnostic build that
      dumps floats around the known sub-blocks (and near the existing zoom offsets) to the log, and
      identify the controller-distance triple by its vanilla values (read them with a real
      controller: note the default/max/min the controller cam uses) and the height-mod field.
      Record offsets in `re_notes.md`. (Method mirrors how the existing zoom offsets were found.)
- [ ] **Step 2:** Add `kCtrlDistMinOff/MaxOff/DefaultOff` and `kCtrlTargetHeightOff` constants and
      capture their vanilla values into `g_orig` (extend the snapshot struct).
- [ ] **Step 3:** In `apply_value_tweaks`, when `cfg.first_person` is on, write
      `min=max=default=clamp(fp_distance)` and set target-height from `fp_eye_height`; when off,
      restore the snapshot. Gate behind a helper `first_person_should_engage(cfg)` that for now
      just returns `cfg.first_person` (real gating added in Task 5).
- [ ] **Step 4: Build.**
- [ ] **Step 5: Verify in-game (controller):** with `first_person=true`, in controller mode the
      camera sits at eye distance and **cannot be zoomed out**; toggling the flag off (live-reload)
      restores normal controller zoom. Note whether the vertical stick now does nothing (expected —
      Task 3 gives it pitch) and whether you see your own model (Task 4 hides it).
- [ ] **Step 6: Commit** (`feat(fp): pin controller camera at first-person distance + eye height`).

---

### Task 3: Right-stick vertical → camera pitch (spike-first)

**Files:**
- Modify: `src/bg3zoom.mm`, `tools/re_notes.md`

**Interfaces:**
- Consumes: Task 2 (zoom pinned). Produces: vertical-look behavior in first-person.

- [ ] **Step 1: Spike (a) native.** With the distance pinned (Task 2), test in-game whether the
      right-stick vertical already moves pitch, or whether relaxing `CollisionMaxPitch` / a pitch
      limit in the config frees it. If free pitch works natively, record it and skip to Step 4.
- [ ] **Step 2: Spike (b) driven — feasibility.** If not native: add a diagnostic that reads the
      connected controller's right-stick Y via GameController
      (`GCController.current.extendedGamepad.rightThumbstick.yAxis.value`) on a fast loop and logs
      it; and locate the **live camera pitch/orientation** field (RE: find the active camera object;
      scan for the value that changes as you orbit vertically). Record offsets.
- [ ] **Step 3: Implement the chosen path.** Native: expose the pitch limits via config. Driven:
      add a fast (~display-rate) loop that each tick reads right-stick Y, applies
      `fp_pitch_speed`/`fp_invert_pitch`, and writes the live camera pitch (clamped to a safe
      range), only while first-person is engaged. Keep the existing 1–2 s config poller separate.
      **Fallback:** if neither is smooth/safe, write a fixed horizon pitch from a config angle and
      log that free vertical look is unavailable on this build.
- [ ] **Step 4: Build.**
- [ ] **Step 5: Verify in-game:** right-stick up/down looks up/down smoothly (or the fixed-angle
      fallback gives a level ego view); horizontal still yaws; zoom stays pinned.
- [ ] **Step 6: Commit** (`feat(fp): right-stick vertical controls pitch`).

---

### Task 4: Hide the controlled character's model

**Files:**
- Modify: `src/bg3zoom.mm`, `tools/re_notes.md`

**Interfaces:**
- Consumes: engage state. Produces: own-model hidden in first-person, restored on disengage.

- [ ] **Step 1: RE — visibility mechanism.** Find how the engine hides a character's visual (the
      cinematic-hide path: `SetVisible` / `HiddenDuringCinematic` / a visibility flag on the
      character visual). Identify the **controlled** character entity and the flag/call that hides
      its render. Record in `re_notes.md`.
- [ ] **Step 2: Implement** a `set_player_model_hidden(bool)` that toggles it, guarded by
      `safe_read`/plausibility. Hide when first-person engages, restore when it disengages (and on
      dylib unload / flag off).
- [ ] **Step 3: Build.**
- [ ] **Step 4: Verify in-game:** in first-person the own body/head is not visible; turning the
      flag off (or entering combat/dialog once Task 5 lands) restores the model. Confirm no effect
      on other characters.
- [ ] **Step 5: Commit** (`feat(fp): hide the controlled character's model in first-person`).
- [ ] **Fallback (if Step 1 can't be pinned safely):** rely on the near-zero distance to clip past
      the model; document the limitation in `re_notes.md` and the README, and drop this task's
      writes.

---

### Task 5: Engage/disengage gating (controller mode + combat/dialog)

**Files:**
- Modify: `src/bg3zoom.mm`, `tools/re_notes.md`

**Interfaces:**
- Produces: `first_person_should_engage(cfg)` returns true only when `cfg.first_person` AND the
  active input device is the controller AND the game is in free-roam (not combat/dialog/cinematic).

- [ ] **Step 1: RE — state reads.** Locate readable flags for input mode (`UI_InputDevice_PAD`
      active) and for combat/dialog (`CharacterIsInTurnBasedMode` / `ForceTurnBasedMode` /
      `DialogActiveRollOpen`). If a robust input-mode read is hard, start with combat/dialog only
      and treat "controller mode" as assumed-on (documented), refining later.
- [ ] **Step 2: Implement** `first_person_should_engage` from those reads; replace the Task 2
      stub. On disengage, revert camera distance/height (Task 2), restore the model (Task 4), and
      stop the pitch loop (Task 3) so BG3's native combat/dialog cameras run untouched.
- [ ] **Step 3: Build.**
- [ ] **Step 4: Verify in-game:** first-person is active only during controller free-roam; entering
      **combat** restores the normal top-down camera and the model; a **dialog** shows the normal
      dialog camera; leaving them re-engages first-person. Switching to keyboard/mouse disengages.
- [ ] **Step 5: Commit** (`feat(fp): engage only in controller free-roam; disengage in combat/dialog`).

---

### Task 6: Docs

**Files:**
- Modify: `README.md`, `tools/re_notes.md` (final), generated-config comments (verify)

- [ ] **Step 1:** Document the `first_person` feature + all `fp_*` keys in `README.md`, including
      that it is controller-mode only and what each spike resolved to (native pitch vs driven vs
      fixed angle; model-hide vs clip fallback).
- [ ] **Step 2:** Ensure `re_notes.md` records every new offset/mechanism with how it was found.
- [ ] **Step 3: Commit** (`docs: first-person feature + RE notes`).

---

## Self-Review

- **Spec coverage:** zoom-pin + eye-height (Task 2), model-hide (Task 4), stick-Y→pitch (Task 3),
  flag + config (Task 1), controller/combat/dialog gating (Task 5), docs (Task 6). All spec
  sections map to a task; the three spec "open questions/spikes" are Tasks 2/3/4 Step 1 with
  explicit fallbacks.
- **Placeholder scan:** none — each task has concrete files, RE method, and an in-game check.
- **Risk ordering:** cheap config-driven win first (Task 2), the make-or-break pitch spike early
  (Task 3), each risky task carries a stated fallback so the feature still ships a usable ego view
  even if pitch stays fixed and the model can't be toggled.
- **Revert safety:** every task that writes memory extends the `g_orig` snapshot/restore so
  toggling the flag or disengaging returns vanilla behavior — a Global Constraint and re-checked
  in Task 5's verification.
