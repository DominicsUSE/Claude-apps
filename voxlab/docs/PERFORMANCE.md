# VoxLab 3.3.0 performance, latency and resource report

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
| Native WASAPI engine (3.1.0) | Built and tested on Windows, see section 1a | **Added as an option** (Settings > Audio engine > Native low latency). Runs in a separate helper process so a crash there cannot take VoxLab down. |
| ASIO | Not implemented | Needs the Steinberg ASIO SDK (licence) and per-interface drivers; WASAPI exclusive mode reaches similar buffer sizes on most hardware. |

Most of the delay you hear comes from Windows' shared-mode audio engine and the device driver (usually
10 ms buffers each way), not from VoxLab. Bluetooth headsets add 100-200 ms that no software can remove.

## 1a. Native WASAPI engine (3.1.0)

**How it works.** `voxlab-audio.exe` (about 1.1 MB, C++, statically linked, no dependencies beyond Windows) opens the microphone and
the output with WASAPI and runs one audio thread with Windows' "Pro Audio" scheduling (MMCSS):

- *Low-latency shared* (default): `IAudioClient3` with the smallest shared period the driver offers (often
  128 frames / 2.67 ms on Windows 10/11 inbox drivers). Other apps keep using the device. Falls back to
  standard shared mode if the driver has no small periods.
- *Exclusive*: event-driven exclusive mode with the device's minimum period, format negotiation (32-bit float,
  24/32-bit and 16-bit PCM) and the documented re-try for aligned buffer sizes. Other apps lose the device
  while it runs.
- *Standard shared*: Windows' 10 ms engine period.

Mic and output run on separate clocks, so captured audio goes through a small ring with a resampler that
keeps the backlog at a target: half a mic period plus one output period plus 32 frames. The target grows
only if the input runs dry. In shared mode the output keeps two periods queued, and that grows only if the
output starves. The voice effects are a C++ port of the standard engine with the same settings. Voices
without pitch shifting add 0 samples of delay (`test/native.test.cjs`). Reverb is algorithmic here, so it
sounds slightly different from the standard engine.

**Measured on Windows** (CI runs [46385059237](https://github.com/DominicsUSE/Claude-apps/actions/runs/46385059237)
and [46386808991](https://github.com/DominicsUSE/Claude-apps/actions/runs/46386808991): GitHub Windows Server 2022
and 2025 VMs, 48 kHz, 4 runs per mode). The runners have no sound card, so the loop is VB-CABLE: the helper
plays into "CABLE Input" and records from "CABLE Output".

- *Inside VoxLab*: mic period + input safety buffer + output queue, as the helper reports them.
- *Round trip*: a click timed from the moment VoxLab hands it to the output buffer until VoxLab reads it back
  from the mic buffer (median of 7).
- *Cable*: the part between the devices, timed with the device clocks.

| Mode (periods the cable allowed) | Inside VoxLab | Round trip through VB-CABLE | Cable (device clocks) | Dropouts in about 6 s | Audio thread peak load |
| --- | --- | --- | --- | --- | --- |
| Exclusive, smallest (mic 144 / out 96 frames = 3.0 / 2.0 ms) | **9.2 ms in all 4 runs** (3.0 + 4.2 + 2.0) | 15.2-29.9 ms | 14.0-32.5 ms | **0 in all 4 runs** | ≤ 2.1 % |
| Exclusive, 128-frame output | 10.5-13.2 ms | 13.2-30.6 ms | 13.6-31.4 ms | 0-4 (the input buffer then grew by itself) | ≤ 2.2 % |
| Low-latency shared (mic 480 = the cable's minimum, out 128) | 26.3-29.7 ms | 71.1-74.4 ms | 44.6-50.8 ms | 4-9, all while the input buffer settled at start | ≤ 0.7 % |
| Standard shared (480 / 480) | 45.7-55.7 ms | 100.7-118.9 ms | 52.4-63.2 ms | 6-15 at start, while the buffers settled | ≤ 0.9 % |

Exclusive mode got the cable's own minimum periods. Low-latency shared could not go below 480 frames on the
cable's recording side. VB-CABLE's own delay changed from run to run (14-33 ms in exclusive mode), while
VoxLab's part stayed the same. In exclusive mode the device-clock time was sometimes a little larger than the
whole software round trip, so these virtual-driver clocks are loose: treat that column as indicative.

**What this means for "under 10 ms".**

- **VoxLab's own part is under 10 ms in exclusive mode**: 9.2 ms at the smallest periods the cable offered.
  On hardware with 2 ms (96-frame) exclusive periods on both sides, the same formula gives about 7.7 ms.
- **Your total mic-to-ear delay** adds your sound card's converters and driver, often 1-5 ms on USB
  headsets and interfaces. A total under 10 ms needs exclusive mode, hardware with about 2-3 ms periods, and
  a voice without pitch shifting. **This was not verified on physical hardware**: the runners have no sound
  card. Settings > Latency monitor > Measure round trip measures it on your PC.
- **Through VB-CABLE (Discord, games)**, the cable itself added 14-63 ms in these tests, so under 10 ms is not
  possible through it here. Physical routing does not have this cost: a second sound card, an interface's
  loopback, or "hear myself" on the same headset.
- **Pitch-shifted voices** add the pitch shifter's own delay: about 3-8 ms since 3.2.0 (was 12-25 ms), see
  section 2a. In exclusive mode that puts VoxLab's part at about 12-17 ms for a pitched voice, so under 10 ms
  is reachable only for voices without pitch shifting.
- Low-latency shared mode depends on the driver offering small shared periods. Many inbox Windows 10/11 drivers
  do; VB-CABLE's recording side does not.

## 0. Pitch voices under 10 ms? (3.3.0 summary)

3.3.0 cuts both parts of the delay and measures the result in the app:

1. **Pitch shifter at about half a voice period.** Splice points are matched on audio that has already been
   played, so the crossfade no longer adds delay. At large upward shifts the crossfade is shortened so the
   fading-out read head runs at most 1 ms ahead. Average delay: **2.8-6.1 ms** at 100-220 Hz, -12 to +12
   semitones (about P/2 for a pitch period P), and **1.5-4.4 ms** measured from outside (`test/dsp-bench.cjs`,
   `test/native.test.cjs`). A seamless splice must move by a whole waveform period, so about P/2 is the floor
   for this kind of shifter.
2. **Smaller native buffers.** The input safety margin went from 32 to 16 frames. In shared mode the output
   queue is now one period + 1 ms (was two periods). Both grow by themselves if Windows runs dry.
3. **Measured voice path.** The helper times each sample from its recording to its playback with the PC clock
   (QPC), plus the audio queued ahead of it. This is conservative: it assumes the sample was recorded at the
   latest, just before Windows delivered it. Settings shows it live, pitch shifter included. The drivers'
   own device-clock timing is shown next to it; on VB-CABLE it read lower than VoxLab's own buffers, so it is
   not used for the headline.

**Measured on Windows** ([CI run 46412886159](https://github.com/DominicsUSE/Claude-apps/actions/runs/46412886159), VB-CABLE loopback, Server 2022 / 2025):

| Mode (cable's periods) | Voice path, PC clock | + pitch shifter for a 220 / 150 / 100 Hz voice | Dropouts |
| --- | --- | --- | --- |
| Exclusive, smallest (mic 3.0 ms / out 2.0 ms) | **7.2 / 6.9 ms** | **≈ 9.7-10.5** / ≈ 10.8-11.6 / ≈ 12.5-13.3 ms | 0 / 0 |
| Exclusive, 128-frame output | 8.3 / 9.0 ms | ≈ 11-12 / 12-13 / 14-15 ms | 0 / 0 |
| Low-latency shared (mic 10 ms, the cable's minimum) | 18.0 / 21.7 ms | +2.8-6.1 ms | at start only |
| Standard shared | 36.9 / 44.6 ms | +2.8-6.1 ms | at start only |

The pitch figures are the shifter's measured averages from the offline tests (it needs a voice, which the
loopback cannot supply), added to the live buffer measurement.

**Verdict.**

- **On these test machines' virtual cable** (3 ms / 2 ms minimum periods), pitch voices land at about 10 ms
  for higher voices (220 Hz) and 11-13 ms for typical and low voices. Under 10 ms for every pitch voice is
  **not reached on this hardware**.
- **On a sound card with 1.33 ms (64-frame) exclusive periods**, the same structure gives about 4 ms of
  buffers. Pitch voices then come in under 10 ms for voices down to about 90 Hz. This is calculated, **not
  measured**: the runners have no such hardware. The in-app readout shows the real value on your PC.
- The floor is structural: the input buffer must cover half a mic period plus one output period, and a
  seamless pitch splice needs about half a voice period. Only smaller periods (hardware) lower the first part.
- Your sound card's converters add about 1-3 ms on top. VB-CABLE adds 10-60 ms of its own when you route to
  Discord through it.

## 2a. Low-latency pitch shifter (3.2.0)

**Before:** two read heads crossfaded over a fixed window (25 / 35 / 50 ms). The average delay was half the
window, 12.5-25 ms, whatever the voice. The splices fell anywhere in the waveform, which adds a grain-rate warble.

Windows CI ([run 46404853512](https://github.com/DominicsUSE/Claude-apps/actions/runs/46404853512)) gave the same delay and pitch results on Server 2022 and 2025 in both
engines.

**Now (both engines, same algorithm):** one read head moves through a short delay line at the pitch ratio.
When the delay runs out (pitch up) or grows by one pitch period (pitch down), the head jumps by a whole
waveform period. The jump target is the spot that best matches what is playing, found by energy-matched
cross-correlation over 2-15 ms (500-67 Hz voices), and the head crossfades there over 1.5 / 2.5 / 4 ms (Fast /
Balanced / Smooth). The delay therefore stays near crossfade + half of your voice's pitch period. Splices
land on matching waveform, so the pitch is exact and there is no grain warble. In silence, and at the start of
a word where nothing matches yet, the shifter takes the jump that keeps the delay lowest.

| Measurement | Old (35 ms window) | New (Balanced) | How |
| --- | --- | --- | --- |
| Average delay, voice-like signals at 100 / 150 / 220 Hz, -12 to +12 semitones | 17.5 ms | **3.6-8.2 ms** (worst: 100 Hz voice) | `test/dsp-bench.cjs` (web) and `test/native.test.cjs` (native), the shifter's own average while there is voice |
| Delay measured from outside: syllable envelope cross-correlation (80 ms syllables) | — | **2.9-7.2 ms** | Same tests. The envelope survives pitch shifting, so this does not rely on the shifter's report. It weights word starts, where the delay is lowest, so the reported average is the higher, conservative number |
| Real app, voice path inside VoxLab (mic input to "send to" output), click probe | Deep 10.4 ms first arrival / 11.4 ms energy centre; Boltz-style 8.0 / 13.3 ms | **Deep 5.5 / 6.2 ms; Boltz-style 2.8 / 4.1 ms** | `test/bench.cjs` in the desktop app (Electron, container) |
| Whole-app CPU with Deep voice on (8 s) | 12.3 % | 10.3 % | `test/bench.cjs` (same container, run-to-run noise about ±2 %) |
| 200 Hz tone ×2 / ×0.5 | 429 / 86 Hz (target ± one grain rate) | **400 / 100 Hz**, 98 % of the energy within 6 Hz | Goertzel scan |
| +7 semitones (native) | — | 300 Hz (target 299.7) | `test/native.test.cjs` |
| Audio thread cost per 128-frame block | Xeon 24-27 µs (1.0 %); Windows runners 38.5-45.5 µs (1.4-1.7 %) | Xeon 53-60 µs (2.0-2.3 %); Windows runners 83.5-87.7 µs (3.1-3.3 %) | `test/dsp-bench.cjs`. The correlation search costs about twice the old window. Still a small share of the 2.67 ms budget |

Real speech was only checked as spectrograms of synthesized speech (espeak-ng), old vs new at ±5 semitones:
the harmonics are as clean as before and the speech arrives earlier. **No listening test was done.** Rough or
breathy voices may splice less cleanly than steady vowels. If you hear roughness, use Smooth.

## 2. Latency: what changed and what was measured

| Stage | 2.0.0 | 3.0.0 | How measured |
| --- | --- | --- | --- |
| Output limiter | +6 ms (Chromium compressor lookahead) | **0 ms** | Loopback tool on a known 100 ms loop: 2.0.0 read 106-109 ms, 3.0.0 reads 100.1-103.0 ms (the extra ≤ 2.9 ms is one Web Audio block required by the test loop itself) |
| Compressor effect (most voices) | +6 ms | **0 ms** | Same zero-lookahead processor; voice-path probe |
| Natural voice, mic input to "send to" output, inside VoxLab | ~12 ms | **0.16 ms** (first arrival), 0.85 ms (energy centre) | `test/bench.cjs` probe |
| Robot voice | ~12 ms | **0.41 ms** | probe |
| Pitch-shifted voices (Deep, Boltz-style) | +about 23 ms (45 ms window) | **8-14 ms** (first arrival 8-13 ms, energy centre 11-14 ms) with "Balanced". **3.2.0: 2.8-5.5 ms first arrival, 4.1-6.2 ms energy centre** (section 2a) | probe, two runs; pitch shifting needs a window of past audio, so it cannot be zero |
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

Pitch accuracy check (3.2.0): a 200 Hz tone comes out at exactly 400 Hz (×2) and 100 Hz (×0.5). The 3.0.0
granular shifter gave 429 / 86 Hz. The pitch shift rows above are from 3.0.0; the 3.2.0 shifter costs about 2×
as much (section 2a).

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
| < 10 ms round trip | **VoxLab's part met** with the native engine in exclusive mode: 9.2 ms of buffering and 0 dropouts in all 4 Windows runs (virtual cable). **Total mic-to-ear not verified**: it adds the sound card's converters, needs hardware with about 2-3 ms periods and a voice without pitch shifting, and is not reachable through VB-CABLE (+14-63 ms measured). Not reachable through Chromium (standard engine) |
| No underruns | Standard engine: **not measurable** (Chromium does not report underruns). Native engine: **0 in exclusive mode at the smallest periods** in all 4 Windows runs. Shared modes had 4-15 at start while the buffers adapted |
| Stable memory | **Met over 2 minutes**; longer soak not done |
