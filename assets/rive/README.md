# Whittle Rive Assets

Compiled `.riv` binaries live in this folder (built from `rive_src/`):

- `whittle_bird.riv` — State Machine `BirdSM` (`mood: 0=Idle, 1=Peck, 2=Rest, 3=Happy, 4=Surprised`)
- `nav_files.riv`, `nav_cleanup.riv`, `nav_sessions.riv` — State Machine `NavSM` (`isSelected: bool`)
- `dock_discard.riv`, `dock_keep.riv`, `dock_undo.riv` — State Machine `DockSM` (`pressed: trigger`)
- `access_vault.riv`, `empty_clean.riv`, `scan_radar.riv`, `cleanup_done.riv` — Milestone artboards
