# Project audit, 25 December 2026

- **Repository:** `Claude-apps` holds several finished, unrelated apps (`siteless`, `realestate-globe`, `money-charted`, `pulse`). There was no game or engine project, so the game lives in its own folder, `dont-drop-it/`, and that folder is the project root for PROGRESS.md and CLAUDE.md.
- **Engine:** none was installed. Godot 4.8-stable is the latest stable release. It was downloaded from the official `godotengine/godot-builds` release and its SHA-512 checksum matched.
- **Documentation:** the `stable` branch of `godotengine/godot-docs`, which is version 4.8.
- **Build machine:** Ubuntu 24.04 in the cloud, no graphics card, no Windows. The game can be exported for Windows from here but not started on Windows here.
- **Assets:** none existed and none were added. Everything on screen is generated from primitive shapes.

## Risks

1. How the carrying feels can only be judged by people. Gate 1 stops for that.
2. Network delay may spoil a feel that is good on one machine. Gate 2 tests this before any more content is made.
3. Real frame rate is unmeasured, because the build machine draws in software.
