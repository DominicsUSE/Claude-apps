# Dependency licenses

Checked December 2026 from the license files of the exact versions in `go.mod` and
`desktop/package-lock.json`. Every dependency is free and open source; none needs a paid
license, and all allow use in a closed or commercial product.

## Go (service, CLI, control plane, node agent)

| Module | License |
| --- | --- |
| golang.zx2c4.com/wireguard (wireguard-go) | MIT |
| golang.zx2c4.com/wireguard/wgctrl | MIT |
| golang.zx2c4.com/wireguard/windows (tunnel service, firewall) | MIT |
| github.com/vishvananda/netlink, netns | Apache-2.0 |
| github.com/miekg/dns | BSD-3-Clause |
| github.com/Microsoft/go-winio | MIT |
| github.com/mdlayher/netlink, genetlink, socket; github.com/josharian/native | MIT |
| golang.org/x/crypto, sys, net, sync, text; the Go standard library | BSD-3-Clause |

In the module graph but not compiled into any Halyard binary (`go list -deps` checked for
Linux and Windows): golang.zx2c4.com/wintun (MIT), gvisor.dev/gvisor and
github.com/google/btree (Apache-2.0), github.com/google/go-cmp (BSD-3-Clause).

Apache-2.0 asks that its NOTICE files travel with binaries that include the code. MIT and
BSD ask that the copyright notice be included. A release should ship a third-party notices
file collected from these modules (not automated yet).

## Desktop app (all build-time; nothing from npm runs in the app except what is bundled)

| Package | License | Notes |
| --- | --- | --- |
| electron | MIT | bundles Chromium and Node.js; their licenses ship with every Electron build (`LICENSES.chromium.html`) |
| electron-builder and its dependencies | MIT, ISC, BSD, Apache-2.0, BlueOak-1.0.0, 0BSD | build tool only; three small helpers are WTFPL (or WTFPL/ISC, WTFPL/MIT), which is permissive |
| flag-icons | MIT | flag images bundled in the app |
| @fontsource/instrument-sans | OFL-1.1 | the font may be bundled with software; it may not be sold on its own |
| world-atlas, topojson-client | ISC | map outline; world-atlas data comes from Natural Earth (public domain) |

`npm ls` summary for the lock file: 246 MIT, 42 ISC, 9 BSD-3-Clause, 9 BlueOak-1.0.0,
6 BSD-2-Clause, 6 Apache-2.0, 1 OFL-1.1, 1 Python-2.0, 1 0BSD, 1 MIT/CC0, 3 WTFPL variants.

## WireGuardNT (`wireguard.dll`)

The Windows build downloads the signed WireGuardNT driver from download.wireguard.com, checks
its hash and its WireGuard LLC signature, and bundles it. WireGuardNT's prebuilt, signed
binaries come with their own license file (`LICENSE.txt` in the zip), which allows
redistributing them under conditions stated there. It could not be downloaded from the
machine this was written on (the host was blocked by its network policy), so read that file
before publishing an installer and keep it next to the DLL.

## This repository

The repository has no LICENSE file yet, so by default others have no right to reuse the code.
The project owner should choose one. All dependencies above are compatible with MIT,
Apache-2.0 or a proprietary license.
