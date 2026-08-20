# BG3MacCameraTweaks — TODO

schau /Users/christianessl/Library/Application Support/BG3Mods/BG3MacCameraTweaks/config.toml an - 
das, was da grad drin steht alles, sollten defaults werden, die bei der ersten installation des mods in die config geschrieben werden.
alles einfach verständlich dokumentiert.
danach mit den neuen default configs überschreibst du meine config.toml mit der default-vorlage, damit ich alle aktuellen config-parameter dort habe.

cleanup

umfangreichen händischen testplan für alle einzelnen aspekte der mod zusammenstellen

## Camera full-parity — bring "Native Camera Tweaks" to macOS (NEXT)
- [x] **Free pitch (normal mode, mouse/keyboard)** — done. BG3's normal camera has NO native pitch
      input (angle is purely zoom-driven via the pitch curve; the `0x178/0x17c` "limits" don't clamp
      it), so we ADD manual tilt: `nrm_free_pitch` + hold `nrm_pitch_key` and drag the mouse to take
      over `gcb+0x164` via SetRotation (post-update). Angle holds after release; resets on mode change.
- [~] **Tactical (top-down) camera** — DROPPED (not needed). Note: the tactical/overview cam does
      NOT read the `0xc80` "special" block (that's dialog/cinematic) — probed and confirmed no effect;
      it has its own config elsewhere. Revisit only if wanted later.
- [ ] **Disable auto-rotate / camera follow** — find the `GameCameraAutoRotate*` flags and expose
      toggles.
- [ ] **Docs + README** — document the full camera feature set; rename framing from "zoom" to
      "camera tweaks" throughout.