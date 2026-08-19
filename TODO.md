# BG3MacCameraTweaks — TODO

## First-person (existing feature, polish)

können wir die config reworken, dass sie mit allen unseren verschiedenen modi einfach zu setzen ist?
wir haben dann ja 3 modi als endresultat für kameraverhalten:
- vanilla
- first person
- third person

und jeweils für "keyboard_mouse" und "controller" input mode wollen wir separat diese 3 modi setzbar machen. 
also evtl. etwas wie:
kbm_mode = "first_person"
controller_mode = "third_person"
-> aber besseres naming und struktur solltest du dir da ausdenken.

## Camera full-parity — bring "Native Camera Tweaks" to macOS (NEXT)
Extend the config-patcher / hooks to match the most-downloaded camera mod. Each is a small RE
spike (find the field/limit in the camera config object we already map, or hook the relevant
`ecl::CameraSystem` function) + a config key + in-game verification.
- [ ] **FOV control** — locate the FOV field (camera config object or a `SetFOV`/camera-param
      function) and expose `fov` in config. Verify no HUD/clipping breakage.
- [ ] **Free pitch (mouse/keyboard, in AND out of combat)** — relax `CollisionMaxPitch` / the pitch
      limits so vertical tilt is free without controller/first-person; config `unlock_pitch_free`.
      (We already drive pitch for controller first-person; this is the general-camera version.)
- [ ] **Controller stick tuning** — expose right-stick rotate/zoom sensitivity + optional axis
      invert (via the config fields `CameraPitchSpeed`/`ControllerCursorPitchSpeed`, or the
      `OnInputEvent` hook we already use).
- [ ] **Tactical (top-down) camera** — height/angle/max-height tweaks for the tactical cam
      (special sub-block 0xc80 fields); config keys.
- [ ] **Disable auto-rotate / camera follow** — find the `GameCameraAutoRotate*` flags and expose
      toggles.
- [ ] **Docs + README** — document the full camera feature set; rename framing from "zoom" to
      "camera tweaks" throughout.

## Later: WASD character movement
Windows mod BG3WASD is a native DLL (input injection) — no macOS equivalent, and outside
bg3se-macos's scope. Our niche.
- [ ] Hook input handling + movement dispatch to translate WASD (and stick) into direct character
      movement instead of point-and-click pathing. Builds on the `ecl::CameraSystem::OnInputEvent`
      hook groundwork. Gate to free-roam; coexist with first-person + camera yaw.

## Later: True Third-Person (over-the-shoulder)
Windows mod (native DLL) that attaches an over-the-shoulder camera to the character. Natural
follow-on once FOV + free pitch land.
- [ ] Camera-attach: offset the camera target to shoulder height + a lateral offset, low fixed
      distance, free pitch/yaw. Likely combines the camera config fields with a per-frame transform
      nudge via the `ecl::CameraSystem` update hook. Pairs well with WASD for a true action-cam feel.
