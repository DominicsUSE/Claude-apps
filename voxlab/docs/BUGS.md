# VoxLab 3.0.0 bug report

Every bug below was found in the 3.0 audit of the 2.0.0 code (by reading the code, running the profiler,
the benchmarks or the layout test), reproduced, fixed at its cause, and covered by an automated test
unless stated otherwise. Tests live in `test/`; "regression" means `test/regression.cjs`.

| # | Severity | Bug | Root cause | Fix | Test | Result |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | High | A recording meant to be encrypted ("protect new recordings") was saved **unencrypted** if the vault was locked while recording | Stop handler checked `vault.unlocked` only at the end and fell back to a plain save | The intent is remembered at start; at stop VoxLab asks to unlock, and if refused asks before saving unencrypted (or discards) | regression: "protected recording is never saved unencrypted without asking" | Pass |
| 2 | High | Locking the vault during a password change left it **unlocked** afterwards | The change-password error path restored the old key after the lock | Vault has a busy counter; lock is refused while an encryption task runs | regression: "vault cannot be locked while an encryption task runs" | Pass |
| 3 | High | Navigation **disappeared** below 760 px window width, which is a normal laptop at 150-200 % Windows scaling | CSS hid the sidebar with no replacement | Icon rail below 1000 px; layouts reworked | `test/responsive.cjs`: 14 sizes x 10 pages | Pass |
| 4 | High | Every voice was delayed about **12 ms** more than needed | Chromium's `DynamicsCompressorNode` has 6 ms lookahead; one was the compressor effect, one the output limiter | Zero-lookahead compressor/limiter (`vox-dyn`) in the audio thread | regression: loopback tool measures a 100 ms loop as 100-103 ms (2.0.0: 106-109 ms); bench: Natural voice path 0.16 ms | Pass |
| 5 | Medium | After closing a dialog while it waited for "Press a key...", the **next key pressed anywhere was silently bound** | The capture listener stayed armed after its button was removed | Capture cancels when the button leaves the page, the window loses focus, or after 10 s | regression: "closing a dialog cancels hotkey capture" | Pass |
| 6 | Medium | A voice picked **during a preview was reverted** when the preview ended | Preview restored the saved voice unconditionally | Voice changes during a preview are queued and applied when it ends | regression: "preset chosen during a preview stays active" | Pass |
| 7 | Medium | "Restart" / "Stop other sounds" did **not stop overlaps** when a button was pressed quickly while the sound was still decoding | Play mode was applied before the asynchronous decode | Mode applied after decoding; decodes de-duplicated | regression: "Restart sounds never overlap" | Pass |
| 8 | Medium | Holding or hammering a pad created **unlimited** copies of a sound | No instance limit | Per-sound (default 4) and total (default 32) limits; lowest priority, oldest stops first; adjustable in Settings | regression: 25 rapid presses play 4 copies; total capped | Pass |
| 9 | Medium | Creating or unlocking the vault **froze the window** for about 0.4-0.5 s | Argon2id (64 MiB) ran on the UI thread | Argon2id runs in a Web Worker | regression: longest UI stall during unlock 9-11 ms | Pass |
| 10 | Medium | Unplugging the microphone during a recording kept **recording silence** and only offered "Reconnect" | Track-ended handler stopped the mic but not the recorder | Recording is stopped and saved, processing stops safely, the banner names the device and offers an available replacement | regression: dispatches the device-ended event mid-recording | Pass |
| 11 | Medium | Changing the audio buffer during a recording **silently destroyed** the recording | Re-creating the audio engine closed the recorder's stream | Buffer changes are refused while recording, with a message | regression: "audio buffer cannot be changed during a recording" | Pass |
| 12 | Medium | Switching between reverb voices caused **UI stalls up to 69 ms** and could click | A new room was synthesised with `Math.exp` per sample and Chromium re-prepared the convolver (FFT) on every switch; the buffer swap was abrupt | Faster IR synthesis, IR cache, a pool of prepared convolvers per room size with crossfade | `test/bench.cjs` stress: long tasks 84 to 0, worst action 83 to 28 ms | Pass |
| 13 | Low | CLIP lights were **red for 1.2 s at every launch** with no sound | "Last clip time" started at 0, so "clipped in the last 1.2 s" was true at startup | Starts far in the past | regression: "CLIP lights stay off at launch" | Pass |
| 14 | Low | Dragging any volume slider **rebuilt the whole top bar** on every move (stutter) | `setAudio`/`setVoice` always re-rendered the top bar | Re-render only when a value shown there changes | regression: "dragging volume sliders does not rebuild the top bar" | Pass |
| 15 | Low | **7.7 % CPU while idle** (mic off, nothing playing) | Meters and visualizer redrew 60 times a second, re-querying the page and computed styles each frame | Cached element lists, cached accent colour, loop sleeps when nothing can move | `test/bench.cjs`: idle 7.7 % to 3.6 % | Pass |
| 16 | Low | Effects that were **off still processed audio** (reverb convolver, oversampled distortion, filters) | All modules always connected with zero wet level | Inactive modules leave the audio path after fading out | regression: Natural runs only EQ + compressor; bench: 17.4 % to 12.0 % CPU with the mic on | Pass |
| 17 | Low | Soundboard pads fired on **release**, about 100 ms after the press | Used the `click` event | Fire on `pointerdown` (click only in Arrange mode); keyboard ignores auto-repeat | Smoke test plays pads; trigger time measured at 0.05 ms avg | Pass |
| 18 | Low | First press of a sound waited for decoding | Decoded on first press | Current page and favourites decode in the background at start and on page change | regression trigger timing (decoded sounds < 20 ms) | Pass |
| 19 | Low | Pitch shifter computed two `Math.sin` per sample | Window not precomputed | Precomputed window table: 53 to 24 us per 128-frame block | `test/dsp-bench.cjs` (timing plus a pitch-accuracy check) | Pass |
| 20 | Low | Preset changes could click on robot / whisper / bit-crush and pitch | Parameters jumped between blocks | Per-sample smoothing (30 ms) in the worklet; pitch ratio glides per block | No automated test: needs a listening check | Fixed, not auto-tested |
| 22 | Medium | **Windows only:** "Remove all VoxLab data" could leave the data folder behind | The delete helper was started by VoxLab, so it belonged to VoxLab's process tree: anything that ends that tree after exit (seen on the runners) also ended the helper; it also tried only once, 2 s after exit | VoxLab deletes what it can before quitting; the helper is started through `cmd /c start` so it is outside VoxLab's process tree, gets its command base64-encoded (no quoting problems with any path), and retries every second until the folder is gone | `test/electron.cjs` on the Windows runners (found there; Linux deletes instantly). Failed in runs 1-3, passes from run 4 on both Windows versions | Pass on Windows |
| 23 | Medium (privacy) | **Windows only:** a DNS lookup for "wpad" appeared while VoxLab ran | Chromium follows Windows' "automatically detect proxy settings", which looks up a proxy server on the local network | `--no-proxy-server` plus `session.setProxy({ mode: "direct" })`: VoxLab never looks for or uses a proxy | `test/network-win.cjs` on the Windows runners (DNS cache during a full run) | See WINDOWS-COMPAT.md |
| 21 | Low | The audio thread posted a message every 2048 samples (garbage on the real-time thread) | Gate state sent unconditionally | Sent only when the gate opens or closes | Code review | Fixed |

## Fixed in 2.0.0 and still covered

| Bug | Test |
| --- | --- |
| "null" text in the top bar, quick access and dialogs | regression: no "null"/"undefined" text on any page |
| A confirmation closed the dialog underneath | regression: confirmation stacks and closes alone |
| Folder dropdown squeezed recording names to zero width | regression: names stay readable |
| Save confirmation timing | `test/smoke.cjs` waits for the save toast |
| Portable-data migration | `test/portable.sh` (packaged build, both directions) |
| Spell-check dictionary download leaked a DNS lookup to Google | `test/network.cjs` (strace) and `test/network-win.cjs` |
| Vault operations | `test/vault.test.cjs`, `test/smoke.cjs` |

## Not reproduced / out of reach here

- **Running out of disk space while saving**: handled (the recording is kept in memory and a clear message
  is shown) but not tested, because the test machine cannot be made to run out of space safely.
- **Closing the app during a backup**: a backup is written only when complete (the browser save dialog
  receives the finished file), so a half-written backup cannot replace an old one. Not automated.
- **Restart after a crash**: settings are saved 250 ms after each change; at most the last change is lost.
  Not automated.
