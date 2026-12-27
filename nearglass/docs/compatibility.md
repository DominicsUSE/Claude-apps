# Compatibility

## Tested and working

| What | How |
| --- | --- |
| Discovery over mDNS | Found by pyatv, an unrelated AirPlay client, on Linux |
| Pairing with a code, without one, and as a remembered device | pyatv on Linux |
| Encrypted control channel | pyatv on Linux |
| Receiving video, rotation, disconnecting, reconnecting | Our own test sender, on Linux, without decoding or display |

## Implemented, not tested

| What | Why not |
| --- | --- |
| **Any iPhone, any iOS version** | No iPhone was available during development |
| The Windows app: window, decoding, display | Its automated test on Windows Server 2022 and 2025 has not passed yet |
| Windows 10 and 11 desktop editions | CI has the matching Server editions |
| Decoding on a graphics card | CI machines have none, so they use the processor |
| Display scaling above 100 % | CI desktops run at 100 % |

## Unsupported

- FairPlay and MFi handshakes, by design.
- Protected video. The iPhone decides what it will mirror, and Nearglass does not work around that.
- Sound, HEVC, USB, more than one phone at a time.
- Guest networks and routers that keep devices apart.
