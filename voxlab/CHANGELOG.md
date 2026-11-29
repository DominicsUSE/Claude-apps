# Changelog

## 2.0.0 (2026-11-29)

- **Privacy & Security Center**: live status (microphone, recording, vault), what is stored and where,
  blocked-connection log, security checklist, and every data control in one place.
- **Network lockdown**: every http(s)/ws(s)/ftp request from the app is cancelled and counted in the main
  process; strict Content-Security-Policy on every file; Chromium background networking switched off;
  spell check (which downloads dictionaries from a Google server) switched off.
- **Encrypted vault** (optional): AES-256-GCM with an Argon2id password key. Protect recordings (audio and
  all details), private presets, and backups. Change password, lock, or delete protected items.
- **Encrypted backups** that can include imported sounds and recordings. Merge or replace on restore.
- **Data location**: standard folder (`%APPDATA%\VoxLab`) or portable mode (a `VoxLab Data` folder next to
  the exe). Moving data leaves no second copy behind.
- **Data controls**: delete selected or all recordings, delete presets, delete imported sounds, clear cache,
  reset settings, remove all VoxLab data and quit.
- **Audio**: master volume, output limiter switch, "hear everything I send", custom audio buffer size.
- **Quick access panel**: choose its buttons, voice picker, master volume, opacity, and whether clicking it
  may take focus from a game.
- **Updates**: manual only. Release notes and a SHA-256 file checker inside the app.
- **Security**: Electron 45.5.0 (38 had known high-severity vulnerabilities), fuses (no run-as-Node, no
  Node inspector flags, no NODE_OPTIONS, app loads only from its archive, cookie encryption), dev tools off
  in the release build, microphone-only permissions, sender-checked and validated IPC, no runtime npm
  dependencies.

## 1.0.0 (2026-11-29)

First release: voice changer with 20 voices, Voice Studio, soundboard, sound library, recorder, presets and
profiles, global hotkeys, quick access mode.
