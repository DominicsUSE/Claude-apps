# Nearglass

Shows an iPhone's screen in a window on a Windows PC, over the local network, using the iPhone's own Screen Mirroring menu. No iPhone app, no account, no internet connection.

**Status: test build.** The protocol works end to end with a test sender on Linux. The Windows app has not passed its own tests yet. Whether a real iPhone accepts it is not known, and this build exists to find out. See [docs/compatibility.md](docs/compatibility.md).

## Try it with your iPhone

1. Put `nearglass.exe` anywhere on a Windows 10 or 11 PC and open it. Nothing is installed.
2. If Windows Firewall asks, allow **private networks**. Without that the iPhone cannot reach the PC. The file is not code signed, so SmartScreen may also warn; choose "More info", then "Run anyway".
3. Connect the iPhone to the same Wi-Fi network as the PC. Turn off any VPN on both.
4. On the iPhone open Control Center, tap Screen Mirroring and choose the PC's name.
5. When Nearglass asks, choose **Allow**.
6. If no picture appears, pick the next connection mode (A, B, C, D) and repeat from step 4.
7. Choose **Copy report** and send the text back, whatever happened.

The report holds timings, the iPhone's model and iOS version, and which protocol steps ran. It leaves out names, addresses, codes, keys and anything on the screen.

| Key | Does |
| --- | --- |
| F11 | Full screen, Esc to leave |
| F3 | Statistics |
| Tab, Enter | Move between buttons, press one |

## Privacy

- The picture goes from the iPhone to the PC and is never written to disk or sent anywhere.
- A phone needs a click on the PC, or a code shown there, before anything is displayed.
- Nearglass keeps its pairing key, remembered phones and the last log in `%LOCALAPPDATA%\Nearglass`. Deleting that folder resets it.

## For developers

```
cargo test                      # protocol and layout tests, any system
cargo build --release           # on Windows, builds the app
tools/windows-test.ps1          # drives the real app on a Windows desktop
tools/interop_pyatv.py          # checks pairing against an unrelated AirPlay client
```

[docs/architecture.md](docs/architecture.md) explains how it fits together.
