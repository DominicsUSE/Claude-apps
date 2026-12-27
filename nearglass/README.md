# Nearglass

Shows an iPhone's screen in a window on a Windows PC, over the local network, using the iPhone's own Screen Mirroring menu. No iPhone app, no account, no internet connection.

**Status:** a real iPhone has found the PC and shown its live screen. That is one iPhone so far. Which models and iOS versions work, and how large the delay is on real Wi-Fi, still has to be recorded. See [docs/compatibility.md](docs/compatibility.md).

- [User guide](docs/user-guide.md): installing, connecting, settings, solving problems
- [Compatibility and measurements](docs/compatibility.md): what was tested, how, and what was not
- [Architecture](docs/architecture.md): how it works and why
- [Third-party licences](THIRD-PARTY.txt)

## For developers

```
cargo test                      # protocol, layout and settings tests, any system
cargo build --release           # on Windows, builds the app
tools/windows-test.ps1          # drives the real app on a Windows desktop
tools/installer-test.ps1        # installs, upgrades and removes it; test machines only
tools/interop_pyatv.py          # checks pairing against an unrelated AirPlay client
tools/licences.py               # rewrites THIRD-PARTY.txt after a dependency change
ISCC /DVersion=0.9.0 installer/nearglass.iss    # builds the installer with Inno Setup 6
```
