# Lost Ghost Alert

The user's own addon, for WoW Forever and retail (16001, 120100, 120105). It warns when a hard-to-find quest NPC is near: it watches nameplates, vignettes and the unit under the mouse, and re-alerts for the same unit at most every 120 s. The NPCs are the Duskwood "Lost" ghosts, Hillsbrad's Shadowy Assassins (spawn points shown on the world map) and Riverglades' Ghostmaw. It also logs sightings, NPC speech and quest turn-ins, and has an optional Town Crier alert (off by default, Hillsbrad only). There's no README and no remote.

- Zones are matched by map ID (retail and classic IDs; Forever's aren't verified), with the English zone name as a fallback.
- The Shadowy Assassin spawn points come from RXPGuides' Forever dangerous-mob data.
- **Deploy history:** on 2026-11-27 the copy in the game folder had been edited (on 11-24) and was overwritten by a robocopy that ran before anyone read the newer-file check. The edit survived only because it was also uncommitted here. Always run the check as its own step, and read it first.
