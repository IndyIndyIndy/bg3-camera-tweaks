# BG3MacCameraTweaks — TODO


wichtig: wenn ich in fp/tp-mode einen dialog starte oder das inventar (oder irgendwelche anderen menüs) öffne, ist der cursor immer noch locked im zentrum - da muss der cursor immer überall freigegeben werden. 
auch wenn ein kampf startet. und sobald wir wieder in den normalen "travel"-mode wechseln, wird der cursor wieder fixiert im zentrum.

und wenn wir durch die modi togglen und auf "normal" zurückkommen, soll die kamera immer etwas rauszoomen (so auf zoom 15.0?), um zu verdeutlichen, dass wir wieder im top-down-view mode sind.

gibt es noch aspekte, die wir konfigurierbar machen sollten?

crosshair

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