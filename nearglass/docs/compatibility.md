# Compatibility

## Tested and working

| What | How |
| --- | --- |
| **An iPhone finds the PC and shows its live screen** | One trial, on 27 December 2026, with the build of commit 4bfdeb0, and by the person's account again the same day with 0.9.0. Later attempts that day failed on a network that Windows treated as public. At first the PC was missing from the list. It appeared after the network and firewall steps now in the user guide |
| Discovery over mDNS | Also found by pyatv, an unrelated AirPlay client, on Linux |
| Pairing with a code, without one, and as a remembered device | pyatv on Linux |
| Encrypted control channel | pyatv on Linux |
| The Windows app: approval, picture, rotation, full screen, eight sessions in a row, closing | Our own test sender, on Windows Server 2022 and 2025 |
| Settings, both themes, notification area, opening with Windows, remembered iPhones, blocked firewall | The real app, clicked through on Windows Server 2022 and 2025 |
| Installing, installing over a running copy, uninstalling with nothing left behind | Windows Server 2022 and 2025 |

## Implemented, not tested

| What | Why not |
| --- | --- |
| **Which iPhone models and iOS versions work** | The model and iOS version of the trial are not recorded yet |
| Delay and frame rate with an iPhone on Wi-Fi | Not measured yet |
| Long sessions, and coming back after Wi-Fi drops out | Not tried with an iPhone |
| Windows 10 and 11 desktop editions | CI has the matching Server editions |
| Decoding on a graphics card | CI machines have none, so they use the processor |
| Display scaling above 100 % | CI desktops run at 100 % |

## Measured

Windows Server test machines, 886 x 1920 at 60 frames per second from the test sender on the same computer, decoded and drawn by the processor. There is no Wi-Fi and no iPhone in these numbers, so they do not describe real use. Taken from one 4-minute session of 14,520 frames.

| p50 / p95 / p99, in ms | Server 2022 | Server 2025 |
| --- | --- | --- |
| Decoding | 4.7 / 5.6 / 7.0 | 4.4 / 5.0 / 5.4 |
| Drawing | 1.0 / 1.5 / 1.7 | 1.3 / 1.5 / 1.7 |
| Received to handed to Windows for display | 5.9 / 6.8 / 8.2 | 5.8 / 6.4 / 7.6 |
| Frames skipped for a newer one | 0 of 14,520 | 1 of 14,520 |
| Memory after 30 s and after 220 s | 40 and 41 MB | 38 and 39 MB |

The time from there until the screen lights up is not measured.

## Unsupported

- FairPlay and MFi handshakes, by design.
- Protected video. The iPhone decides what it will mirror, and Nearglass does not work around that.
- Sound, HEVC, USB, more than one phone at a time.
- Guest networks and routers that keep devices apart.
