# Changelog

## 3.0.0 (2026-11-29)

**Audio**
- Zero-lookahead compressor and output limiter in the audio thread. Chromium's compressor delays audio by
  6 ms and VoxLab had two in the voice path: about 12 ms less delay for most voices.
- Effects that are off leave the audio path (no CPU spent on them); idle CPU roughly halved.
- Smooth parameter changes on the audio thread; reverb room changes cross-fade; prepared reverbs are reused.
- Pitch shifter 2.2× cheaper; choose Fast, Balanced or Smooth pitch quality.
- Buffer choice: Auto, 64, 128, 256, 512 frames or custom; adjustable limiter ceiling and release.
- Latency monitor with values reported by the audio system, and a round-trip measurement tool.
- Microphone unplugged mid-recording: the recording is saved, processing stops safely, and an available
  microphone is offered.

**Soundboard**
- Pads fire on press, not release. Sounds on the current page and favourites are decoded in advance.
- Runaway protection: at most 4 copies of one sound and 32 sounds at once (adjustable).

**Interface**
- New design system and layout: Home with live status, a new Voice Changer page with a large voice picker
  and advanced panel, console-style soundboard, 10 sections (Voice Effects and Favorites merged in,
  Presets and Profiles split). Works from 1280×720 to 4K and at 100-200 % Windows scaling.
- No stutter while dragging sliders; meters sleep when nothing can move; vault unlocking no longer
  freezes the window.

**Fixes**: 22 bugs, see `docs/BUGS.md`. New voice: Boltz-style streamer.

**Testing**: regression, layout, DSP, benchmark and network tests; the app is now tested on Windows Server
2022 and 2025 by GitHub Actions on every change (`.github/workflows/voxlab-windows.yml`).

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
