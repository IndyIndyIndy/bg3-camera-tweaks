# BG3MacCameraTweaks — TODO

um die einzelnen characters ist ein kreis, der sie markiert als characters - der bewegt sich mit diesen auch immer mit. sobald ich aber auf fps wechsle, bleibt dieser kreis meines gewählten characters an ort und stelle stehen. evtl. sollten wir diesen im fps mode auch unsichtbar stellen.

schau /Users/christianessl/Library/Application Support/BG3Mods/BG3MacCameraTweaks/config.toml an - das, was da grad drin steht alles, sollten defaults werden, die bei der ersten installation des mods in die config geschrieben werden.

cleanup

umfangreichen händischen testplan für alle einzelnen aspekte der mod zusammenstellen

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