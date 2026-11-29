# VoxLab 3.0.0 performance, latency and resource report

All numbers below were measured by the scripts in `test/` and can be re-run. Nothing here is estimated
unless it says "estimate". Where a value depends on hardware, the hardware is named.

**Test machines**

- *Container:* Linux 6.18, Intel Xeon @ 2.10 GHz, 4 cores, 15 GB RAM, Electron 45.5.0, virtual display
  (Xvfb, software rendering), fake microphone, no real sound card.
- *GitHub Windows runners:* Windows Server 2022 (AMD EPYC 9V74) and 2025 (AMD EPYC 9V45) VMs, no sound card.

So **these are not measurements of your PC's audio hardware**. The latency monitor and round-trip tool
inside VoxLab measure your own setup.

## 1. Audio architecture decision

| Option | Evaluated | Decision |
| --- | --- | --- |
| Web Audio + AudioWorklet (Chromium, WASAPI shared mode on Windows) | Measured below | **Kept.** VoxLab's own processing adds under 1 ms for voices without pitch shifting, and uses under 3 % of the real-time budget. |
| WASAPI exclusive mode / ASIO through a native module | Not implemented | It would need a native C++ audio engine, compiled and tested on Windows with real audio interfaces. It cannot be built or verified in this environment, and an untested native audio engine is the main crash risk in apps like this. Exclusive mode also takes the device away from Discord and other apps. This is the remaining path to sub-10 ms round trips. |

Most of the delay you hear comes from Windows' shared-mode audio engine and the device driver (usually
10 ms buffers each way), not from VoxLab. Bluetooth headsets add 100-200 ms that no software can remove.

## 2. Latency: what changed and what was measured

| Stage | 2.0.0 | 3.0.0 | How measured |
| --- | --- | --- | --- |
| Output limiter | +6 ms (Chromium compressor lookahead) | **0 ms** | Loopback tool on a known 100 ms loop: 2.0.0 read 106-109 ms, 3.0.0 reads 100.1-103.0 ms (the extra ≤ 2.9 ms is one Web Audio block required by the test loop itself) |
| Compressor effect (most voices) | +6 ms | **0 ms** | Same zero-lookahead processor; voice-path probe |
| Natural voice, mic input to "send to" output, inside VoxLab | ~12 ms | **0.16 ms** (first arrival), 0.85 ms (energy centre) | `test/bench.cjs` probe |
| Robot voice | ~12 ms | **0.41 ms** | probe |
| Pitch-shifted voices (Deep, Boltz-style) | +about 23 ms (45 ms window) | **8-14 ms** (first arrival 8-13 ms, energy centre 11-14 ms) with "Balanced" | probe, two runs; pitch shifting needs a window of past audio, so it cannot be zero |
| Reverb voices (Cave) | — | 0.16 ms first arrival | probe (the energy centre is late only because of the reverb tail, which is the effect) |
| Soundboard trigger (key/click to sound scheduled) | fired on release (+~100 ms on mouse) | **0.02-0.05 ms avg, 0.4 ms max** for decoded sounds | in-app timing over 40 presses (Linux and Windows) |

Reported by the audio system in the container (not a real sound card): 44.1 kHz, 441-frame (10 ms)
processing buffer, 30 ms output latency. On your PC, Settings > Latency monitor shows your values, and
**Measure round trip** measures the real total with a mic near the speaker or a loopback cable.

### Buffer sizes

Settings > Audio engine offers Auto, 64, 128, 256, 512 frames and a custom size. Chromium asks Windows for
that size; Windows' shared mode may round it up (often to 10 ms). The latency monitor shows the size the
system actually gave, not the size requested. Chromium in Electron 45 does not expose underrun counts
(`playoutStats` and `renderCapacity` are not available), so the monitor says "not reported" instead of
showing a number it cannot know.

## 3. DSP cost on the audio thread

128-frame block at 48 kHz = 2.667 ms budget. `test/dsp-bench.cjs`, 20 000 blocks each.

| Processor | Xeon 2.1 GHz (container) | Windows Server 2022, AMD EPYC 9V74 | Windows Server 2025, AMD EPYC 9V45 |
| --- | --- | --- | --- |
| Core, clean voice (gate only) | 1.8 µs (0.07 %) | 1.9 µs (0.07 %) | 1.6 µs (0.06 %) |
| Core, pitch shift | 24-27 µs (1.0 %), was 53 µs before the window table | 45.5 µs (1.7 %) | 38.5 µs (1.4 %) |
| Core, pitch + robot + whisper + bit crush | 50 µs (1.9 %) | 88.6 µs (3.3 %) | 72.3 µs (2.7 %) |
| Compressor (zero lookahead) | 20.7 µs (0.8 %) | 25.8 µs (1.0 %) | 23.0 µs (0.9 %) |
| Output limiter | 3.0 µs (0.1 %) | 2.4 µs (0.09 %) | 2.0 µs (0.07 %) |

Pitch accuracy check: a 200 Hz tone comes out at 429 Hz (×2) and 86 Hz (×0.5). That is the target plus or
minus one grain rate (28.6 / 14.3 Hz), which is how granular pitch shifting works; a phase vocoder would be
cleaner but adds more delay.

## 4. CPU and memory (desktop app, `test/bench.cjs`, 8 s per scenario)

CPU is the sum over all VoxLab processes (100 % = one core), from `app.getAppMetrics()`, two runs. The
container uses software rendering, so absolute numbers are higher than on a PC with a GPU; compare the rows.

| Scenario | 2.0.0 behaviour | 3.0.0 |
| --- | --- | --- |
| Idle, mic off | 7.7 % | **3.6-3.7 %** |
| Mic on, Natural voice | 16.1-17.4 % (all effects kept in the path) | **12.0-12.1 %** |
| Mic on, Deep (pitch shift) | — | 12.3-12.6 % |
| Mic on, Cave (reverb + echo) | — | 15.4-15.8 % |
| Mic on + 8 looping sounds | — | 18.7-19.9 % |
| Memory, all processes | — | 635-720 MB working set (Chromium baseline included) |

## 5. Responsiveness

| Measure | Result |
| --- | --- |
| Startup: page navigation to app ready | 307-326 ms |
| Page switch (render to next frame), all 10 pages | 31-45 ms (two display frames) |
| Preset switch, any page, after first use of a room size | 2-13 ms |
| First use of a new reverb room size (once per session) | ~45 ms (Chromium prepares the convolver) |
| Vault unlock: longest UI stall during Argon2id | 7-11 ms (was 400-500 ms) |
| 2-minute stress (754 preset switches, 377 sound triggers, 50 page switches) | **0 long tasks** (was 84), worst action 28-37 ms (was 83 ms) |

## 6. Long session

During the 2-minute stress run the JavaScript heap went from 6.4 to 8.8 MB, DOM nodes stayed bounded
(606 → 405, depends on the page shown), and total working set grew 758 → 779 MB (+2.8 %). That is not a
leak signature, but a 2-minute run cannot prove the absence of slow leaks over hours; a multi-hour soak on
real hardware is still recommended.

## 7. Targets

| Target | Result |
| --- | --- |
| Soundboard trigger < 20 ms (software) | **Met**: 0.4 ms max |
| UI interaction < 100 ms | **Met**: worst 28-37 ms in stress; one-time 45 ms per new room size |
| Page switch < 200 ms | **Met**: ≤ 45 ms |
| No interruption on preset switch | **Met in tests**: parameters glide, effects cross-fade; needs a listening check on real hardware |
| < 10 ms round trip | **Not met through Chromium**: VoxLab's own processing is < 1 ms for most voices, but Windows shared-mode buffers set the floor. Needs the native WASAPI exclusive/ASIO engine described in section 1 |
| No underruns | **Not measurable here** (no sound card; Chromium does not report underruns) |
| Stable memory | **Met over 2 minutes**; longer soak not done |
