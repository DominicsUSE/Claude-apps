# VoxLab 3.2.0 automated test results

Run on 2026-11-30. Linux results are from the development container (Electron 45.5.0, Chromium via
Playwright 1.63.0, fake microphone, virtual display). Windows results are from GitHub Actions
(`.github/workflows/voxlab-windows.yml`), see [WINDOWS-COMPAT.md](WINDOWS-COMPAT.md).

| Suite | What it covers | Linux | Windows 2022 / 2025 |
| --- | --- | --- | --- |
| `test/static-scan.cjs` | Every shipped file: no network APIs, outside URLs, telemetry, updater, crash reporter, secrets; native helper source and its imported DLLs | Pass | Pass / Pass |
| `test/vault.test.cjs` | Argon2id reference vector, AES-256-GCM round trip, wrong password, tampering, purpose binding, 200 unique nonces, unique salts, crafted-parameter guard, protected recording hides metadata | Pass | Pass / Pass |
| `test/dsp-bench.cjs` | Audio-thread cost per 128-frame block; pitch accuracy and purity (×2, ×0.5, ×1); pitch shifter delay < 10 ms at 100-220 Hz, ±5/±12 semitones (own report and syllable-envelope measurement) | Pass | Pass / Pass |
| `test/native.test.cjs` | Native helper: protocol (ready, devices, invalid settings, malformed values, quit) and voice DSP (no added delay, pitch ×2/×0.5/+7 st exact, pitch shifter delay < 10 ms measured from outside and as reported, limiter ceiling, gate, telephone filter, echo timing, reverb tail, mute, push-to-talk, balance, all effects, real-time cost) | 24/24 | 23/23 / 23/23 (real device list on Windows instead of the non-Windows message) |
| `test/native-ui.cjs` | Native engine settings with a stand-in helper: device lists, start routing, settings sync (only changed values), mute, latency rows, measure, mode/period restart, start error and lost-engine banners, back to standard | 24/24 | 24/24 / 24/24 |
| `test/native-live.cjs` | Real WASAPI streams through a VB-CABLE loopback: low-latency shared, standard shared, exclusive (smallest and 128 frames). Each checks start, level and stats events, thread load, measured round trip and clean stop; plus settings changes while running | n/a (Windows) | 28/28 / 28/28 (numbers in [PERFORMANCE.md](PERFORMANCE.md) 1a) |
| `test/smoke.cjs` | Onboarding, every page, voices, Studio, effect order, soundboard (play, stop-all hotkey, numpad hotkey, search, edit, import WAV), library, recorder, presets, vault (create, protect, lock, wrong password, unlock), private preset, encrypted backup export + restore, delete selected, quick access, troubleshooter, light theme | Pass | Pass / Pass |
| `test/regression.cjs` | 28 checks: migration from 2.0, unit tests (hotkeys, WAV, effect rules) and one test per bug in [BUGS.md](BUGS.md) | 28/28 | 28/28 / 28/28 |
| `test/responsive.cjs` | 14 resolution/scaling combinations (1280×720 to 3840×2160, 100-200 %) × 10 pages + a large dialog | Pass, 0 problems | Pass / Pass |
| `test/electron.cjs` | Real desktop app: preload bridge, no Node in the page, mic via permission handler, hotkey validation, global hotkeys, quick access window on top, native-helper IPC (bad input refused; on Windows the helper answers through the app), data folder, Remove all data | Pass | Pass / Pass (also with the firewall blocking all outbound traffic) |
| `test/network.cjs` | Desktop app under `strace -f`: every feature, every process; CSP, in-app blocker, camera denied | Pass: 0 internet socket calls | n/a (Linux tool) |
| `test/network-win.cjs` | Desktop app while polling Windows' TCP table for VoxLab processes; DNS cache | n/a | Pass / Pass: 0 outbound connections |
| `test/portable.sh` | Packaged build: data moves to portable mode and back, no copies left | Pass | n/a |
| Packaged exe and single portable exe launch | Window opens, renderer ready, data folder created | n/a | Pass / Pass |
| `test/bench.cjs` | CPU, memory, voice-path latency, page switching, 2-minute stress | Results in [PERFORMANCE.md](PERFORMANCE.md) | — |

Screenshots of every page at 1366×768, 1920×1080 and 1920×1080 at 200 % scaling: [screenshots](screenshots).
