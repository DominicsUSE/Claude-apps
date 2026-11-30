# VoxLab 3.2.0 Windows compatibility report

## Where VoxLab was tested on Windows

Every change to VoxLab now runs `.github/workflows/voxlab-windows.yml` on two GitHub-hosted Windows
machines:

| Runner | OS build | CPU |
| --- | --- | --- |
| windows-2022 | Windows Server 2022 Datacenter 10.0.20348 (Windows 10 code base) | AMD EPYC 9V74 |
| windows-2025 | Windows Server 2025 10.0.26100 (Windows 11 code base) | AMD EPYC 9V45 |

These are real Windows installations (virtual machines), not emulation. They have **no sound card,
microphone or speakers**. The standard engine uses Chromium's fake capture device. They run with administrator
rights in a session without a person at the screen.

For the native engine, CI starts the Windows Audio service and installs VB-CABLE, a signed virtual audio
cable. Its "CABLE Input" playback device feeds its "CABLE Output" recording device, so the native engine runs
through Windows' real audio stack. CI also turns on "Let desktop apps access your microphone", which is off
on the runner image.

## 3.1.0 native engine on Windows

[CI run 46386808991](https://github.com/DominicsUSE/Claude-apps/actions/runs/46386808991) (every step passed on both machines): the helper was built on each runner with MinGW-w64 and tested there.

| Test | Windows Server 2022 | Windows Server 2025 |
| --- | --- | --- |
| Build `voxlab-audio.exe`; imports only KERNEL32, ole32, AVRT, msvcrt | Pass | Pass |
| Protocol + voice DSP tests (`test/native.test.cjs`), incl. the 3.2.0 pitch shifter delay and accuracy | 23/23 | 23/23 |
| Native settings UI (`test/native-ui.cjs`) | 24/24 | 24/24 |
| Live WASAPI tests (`test/native-live.cjs`) | 28/28 | 28/28 |
| Device list: VB-CABLE found with its WASAPI periods (recording: shared min 480, exclusive min 144 frames; playback: shared min 128, exclusive min 96) | Pass | Pass |
| Low-latency shared, standard shared, exclusive (smallest and 128 frames): start, level/stats events, round trip measured, clean stop | Pass | Pass |
| Settings changed 40 times while streaming: no errors | Pass | Pass |
| Desktop app talks to the real helper (device list through the app) | Pass | Pass |
| Packaged exe includes the helper (`resources/voxlab-audio.exe`) | Pass | Pass |

First native run: the microphone failed with "Access was denied". The runner image blocks desktop apps from
the microphone. VoxLab showed the right message, which points to Windows Settings > Privacy & security >
Microphone, and the run passed once access was allowed. Latency and dropout numbers are in
[PERFORMANCE.md](PERFORMANCE.md) section 1a.

## Results

3.0.0 final run: [run 5](https://github.com/DominicsUSE/Claude-apps/actions/runs/46318701577). Every step passed on both
machines. For 3.1.0 every step below passed again in
[run 46386808991](https://github.com/DominicsUSE/Claude-apps/actions/runs/46386808991), with the native helper built and
available to the app. For 3.2.0 (new pitch shifter) every step passed in
[run 46404853512](https://github.com/DominicsUSE/Claude-apps/actions/runs/46404853512), including building and launching the
portable exe from that commit on both machines. The delivered `VoxLab-3.2.0.exe` was built from the same commit
with the same electron-builder configuration in the Linux development container (the CI copy could not be
downloaded there).

| Test | Windows Server 2022 | Windows Server 2025 |
| --- | --- | --- |
| Static scan, crypto test vectors, DSP cost + pitch accuracy | Pass | Pass |
| Browser tests: smoke (every page and feature), 28 regression tests, 14 layouts × 10 pages | Pass | Pass |
| Desktop app: preload bridge, no Node in the page, mic via permission handler, hotkey validation, global hotkeys, quick access window on top, data folder, Remove all data | Pass | Pass |
| Network check: Windows TCP table polled for every VoxLab process during a full run; DNS cache | Pass: 0 outbound connections; DNS cache only the runner's own names | Pass: 0 outbound connections |
| Desktop tests again with Windows Firewall blocking all outbound traffic for the app | Pass | Pass |
| Build the single portable exe; read its Electron fuses | Pass (fuses as intended) | Pass |
| Launch the packaged, hardened `VoxLab.exe` | Pass: window in about 1.5 s, renderer ready, `%APPDATA%\VoxLab` created | Pass |
| Launch the single portable `VoxLab-<version>.exe` | Pass: window within about 12 s on first launch (it unpacks itself first) | Pass: within about 9 s |

Run history: runs 1-3 failed on the two Windows-only problems below, which were fixed and pass from run 4
on. In run 2, the network check on Server 2025 once timed out waiting for the vault to be created; it did not
happen in runs 3-5 or on Server 2022 and could not be reproduced, so it is recorded here as an intermittent,
unexplained failure. Timings come from the CI step timestamps (fixed waits subtracted), so they are
approximate.

## Problems found only on Windows, and fixed

1. **"Remove all VoxLab data" left the folder behind.** The delete helper was started by VoxLab, so it
   belonged to VoxLab's process tree, and ending that tree after exit also ended the helper; it also tried
   only once. VoxLab now deletes what it can before quitting, starts the helper outside its process tree,
   and the helper retries until the folder is gone. Confirmed by diagnostics in runs 3-4. (`docs/BUGS.md` #22)
2. **A "wpad" DNS lookup during a run.** Chromium followed Windows' "automatically detect proxy settings".
   VoxLab now never looks for or uses a proxy. (`docs/BUGS.md` #23)

## Not tested (needs physical Windows 10/11 PCs)

| Area | Status |
| --- | --- |
| Real microphones (USB headsets, laptop mics), real speakers/headphones | Not tested: runners have no audio hardware |
| Native engine with real sound cards: small shared periods, exclusive mode, total mic-to-ear delay, dropouts under load | Not tested on hardware. Tested only through VB-CABLE on the runners |
| Bluetooth audio devices | Not tested |
| Sample rates other than the default (44.1/48/96 kHz devices) and different drivers | Not tested |
| Windows microphone privacy setting (Settings > Privacy > Microphone) on/off | Not tested: runners have no microphone. VoxLab shows a specific message when access is blocked |
| VB-CABLE routing into Discord/OBS | Not tested |
| Global hotkeys while a game is in the foreground | Registration tested; use inside a game not tested |
| Display scaling 125/150/200 % | Tested as layouts at the matching sizes in Chromium on both runners (`test/responsive.cjs`); not tested as real Windows DPI settings |
| Windows Defender / third-party antivirus, SmartScreen | Not tested. The exe is not code-signed, so SmartScreen will warn on first run |
| Disconnecting a real device mid-session | Simulated (the browser's device-ended event); not tested with a physical unplug |

## How to check on your own PC

1. Run VoxLab. Settings > Run audio check, and Settings > Latency monitor > Measure round trip.
2. Open Resource Monitor > Network (or Sysinternals TCPView) and filter for `VoxLab.exe`: there should be
   no remote connections.
3. Optional: add a Windows Firewall outbound block rule for `VoxLab.exe`; everything should keep working.
