# Compatibility

## Tested and working

| What | How |
| --- | --- |
| **An iPhone finds the PC and shows its live screen** | One trial, on 27 December 2026, with the build of commit 4bfdeb0, in connection mode A. At first the PC was missing from the list. It appeared after the network and firewall steps now in the user guide |
| Discovery over mDNS | Also found by pyatv, an unrelated AirPlay client, on Linux |
| Pairing with a code, without one, and as a remembered device | pyatv on Linux |
| Encrypted control channel | pyatv on Linux |
| The Windows app: approval, picture, rotation, full screen, eight sessions in a row, closing | Our own test sender, on Windows Server 2022 and 2025 |
| Settings, both themes, notification area, opening with Windows, remembered iPhones, blocked firewall | The real app, clicked through on Windows Server 2022 and 2025 |
| Installing, installing over a running copy, uninstalling with nothing left behind | Windows Server 2022 and 2025 |

## Implemented, not tested

| What | Why not |
| --- | --- |
| **Which iPhone models and iOS versions work** | The model and iOS version of the trial are not recorded yet, and modes B, C and D were not reported on |
| Delay and frame rate with an iPhone on Wi-Fi | Not measured yet |
| Long sessions, and coming back after Wi-Fi drops out | Not tried with an iPhone |
| Windows 10 and 11 desktop editions | CI has the matching Server editions |
| Decoding on a graphics card | CI machines have none, so they use the processor |
| Display scaling above 100 % | CI desktops run at 100 % |

## Measured

Windows Server test machines, 886 x 1920 at 60 frames per second from the test sender on the same computer, decoded and drawn by the processor. There is no Wi-Fi and no iPhone in these numbers, so they do not describe real use. Taken at commit 4bfdeb0.

| p50 / p95 / p99 | Server 2022 | Server 2025 |
| --- | --- | --- |
| Decoding | 3.3 / 4.0 / 7.9 ms | 4.0 / 5.5 / 8.0 ms |
| Drawing | 0.8 / 1.0 / 1.3 ms | 0.8 / 1.5 / 2.4 ms |
| Received to handed to Windows for display | 4.2 / 4.9 / 9.3 ms | 5.1 / 7.2 / 9.4 ms |
| Frames skipped for a newer one | 11 of 1560 | 0 of 1560 |

The time from there until the screen lights up is not measured.

## Unsupported

- FairPlay and MFi handshakes, by design.
- Protected video. The iPhone decides what it will mirror, and Nearglass does not work around that.
- Sound, HEVC, USB, more than one phone at a time.
- Guest networks and routers that keep devices apart.
