# BG3MacCameraTweaks — TODO

keyboardmouse mode in fps und tps: wie gehen wir mit containers um? - wenn ein container geöffnet wird, dann den mauscursor steuerbar machen? oder besser: mit wasd-steuerung durch die items navigieren, wie im controller mode?

icon for bg3 mod loader

put together a comprehensive manual test plan covering every individual aspect of the bg3-zoom mod

first-person: anchor the interact/narrator subtitle at the bottom of the screen instead of over the
active character's head (TP unaffected). SHELVED after a deep RE spike — see tools/re_notes.md
("Overhead / interact-narrator subtitle relocation"). Trigger is solved (DCOverheads::OnShowOverheadMessage,
controlled char + feedback==3); relocation needs either an adrp-fixup detour engine + multi-site
coordinate overrides in DCOverheads::Update, or a self-drawn AppKit overlay (resolve eoc::Text loca).
