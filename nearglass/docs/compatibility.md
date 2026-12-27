# Compatibility

## Tested and working

| What | How |
| --- | --- |
| Discovery over mDNS | Found by pyatv, an unrelated AirPlay client, on Linux |
| Pairing with a code, without one, and as a remembered device | pyatv on Linux |
| Encrypted control channel | pyatv on Linux |
| The Windows app: approval, picture, rotation, full screen, eight sessions in a row, closing | Our own test sender, on Windows Server 2022 and 2025 |

## Implemented, not tested

| What | Why not |
| --- | --- |
| **Any iPhone, any iOS version** | No iPhone was available during development |
| Windows 10 and 11 desktop editions | CI has the matching Server editions |
| Decoding on a graphics card | CI machines have none, so they use the processor |
| Display scaling above 100 % | CI desktops run at 100 % |

## Known faults

- On the test machines, which have no graphics card, screenshots sometimes catch a frame whose upper part is not drawn yet. Whether PCs with a graphics card are affected is not known.

## Measured

Windows Server 2022 test machine, 886 x 1920 at 60 frames per second from the test sender on the same computer, decoded and drawn by the processor. There is no Wi-Fi and no iPhone in these numbers, so they do not describe real use.

| | p50 / p95 / p99 |
| --- | --- |
| Decoding | 4.3 / 5.3 / 6.1 ms |
| Drawing | 0.6 / 0.8 / 1.1 ms |
| Received to handed to Windows for display | 5.9 / 17.1 / 21.6 ms |

31 of 960 frames were skipped because a newer one was ready. The time from there until the screen lights up is not measured.

## Unsupported

- FairPlay and MFi handshakes, by design.
- Protected video. The iPhone decides what it will mirror, and Nearglass does not work around that.
- Sound, HEVC, USB, more than one phone at a time.
- Guest networks and routers that keep devices apart.
