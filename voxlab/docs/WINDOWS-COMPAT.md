# VoxLab 3.0.0 Windows compatibility report

## Where VoxLab was tested on Windows

Every change to VoxLab now runs `.github/workflows/voxlab-windows.yml` on two GitHub-hosted Windows
machines:

| Runner | OS build | CPU |
| --- | --- | --- |
| windows-2022 | Windows Server 2022 Datacenter 10.0.20348 (Windows 10 code base) | AMD EPYC 9V74 |
| windows-2025 | Windows Server 2025 10.0.26100 (Windows 11 code base) | AMD EPYC 9V45 |

These are real Windows installations (virtual machines), not emulation. They have **no sound card,
microphone or speakers**, so audio uses Chromium's fake capture device, and they run with administrator
rights in a session without a person at the screen.

## Results

RESULTS_TABLE

## Problems found only on Windows, and fixed

1. **"Remove all VoxLab data" left the folder behind.** The delete helper ran once, 2 s after exit,
   while Chromium helper processes could still hold files. It now deletes what it can before quitting and
   retries after exit until the folder is gone. (`docs/BUGS.md` #22)
2. **A "wpad" DNS lookup during a run.** Chromium followed Windows' "automatically detect proxy settings".
   VoxLab now never looks for or uses a proxy. (`docs/BUGS.md` #23)

## Not tested (needs physical Windows 10/11 PCs)

| Area | Status |
| --- | --- |
| Real microphones (USB headsets, laptop mics), real speakers/headphones | Not tested: runners have no audio hardware |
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
