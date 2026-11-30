# Changelog

## 3.3.1 (2026-11-30)

- Style: soundboard pad category colour drawn as an inset bar that follows the rounded corners; error toasts
  tinted red instead of a coloured side border.

## 3.3.0 (2026-11-30)

- Pitch shifter (both engines) matches splice points on audio already played: the crossfade no longer adds
  delay. Average 2.8-6.1 ms (about half the voice's pitch period), 1.5-4.4 ms measured from outside.
- Native engine measures the real voice path (PC clock, conservative) and shows it live in Settings with the
  pitch shifter included; device-clock timing shown as a second value.
- Native buffers: input safety margin 16 frames, shared output queue one period + 1 ms, both adaptive.
- "Set up lowest latency" button: native engine, exclusive mode, smallest periods.
- Measured on Windows (VB-CABLE): 6.9-7.2 ms voice path in exclusive mode; with pitch about 10 ms for higher
  voices and 11-13 ms for typical voices on that cable's 3 / 2 ms periods. See `docs/PERFORMANCE.md` section 0.

## 3.2.0 (2026-11-30)

**Low-latency pitch shifter (both engines)**
- New pitch shifter: one read head that jumps by whole waveform periods to the best-matching spot
  (energy-matched cross-correlation) and crossfades there. Average delay about 3-8 ms for voices at 100-220 Hz,
  -12 to +12 semitones; the old fixed-window shifter averaged 12.5-25 ms.
- Exact pitch (a 200 Hz tone becomes exactly 400 / 100 Hz) and no grain-rate warble.
- Pitch quality Fast / Balanced / Smooth now sets the splice crossfade (1.5 / 2.5 / 4 ms).
- The latency monitor shows the shifter's real average delay, which follows your voice.
- Tests: pitch accuracy and purity, and delay measured both by the shifter and from outside (syllable envelope),
  in `test/dsp-bench.cjs` and `test/native.test.cjs`.

## 3.1.0 (2026-11-30)

**Native low-latency engine (Windows)**
- New option in Settings > Audio engine: *Native low latency (WASAPI)*. A small separate program,
  `voxlab-audio.exe`, captures, processes and plays your voice with WASAPI and the smallest buffers your driver
  allows. VoxLab keeps running if it stops, and offers a restart.
- Three Windows modes: low-latency shared (`IAudioClient3`, other apps keep working), exclusive (lowest delay)
  and standard shared. Choose the period (smallest, 128, 256, 480 frames) and the native microphone and output.
- Pro Audio thread scheduling, clock-drift control between mic and output, an output queue held at two
  periods, and buffers that grow only when Windows actually runs dry.
- Latency monitor for the native engine: the periods and formats Windows gave, safety buffer, output queue,
  dropouts, audio-thread load, time inside VoxLab, and a measured round trip that covers every buffer.
- Measured on Windows (virtual cable): 9.2 ms inside VoxLab in exclusive mode with 0 dropouts. See
  `docs/PERFORMANCE.md` for what this means for total delay.
- Limits: with the native engine the soundboard, previews and recordings use the standard engine; voice
  recording and "hear myself" need the standard engine; reverb is algorithmic.

**Tests**
- `test/native.test.cjs` (helper protocol and voice DSP), `test/native-ui.cjs` (settings, sync, latency rows,
  errors), `test/native-live.cjs` (real WASAPI streams on Windows through VB-CABLE in all modes). The desktop
  test now checks the app-to-helper IPC on Windows. The static scan covers the helper's source and the DLLs it
  imports.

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
