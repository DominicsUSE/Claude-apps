# VoxLab privacy verification report (3.1.0)

This report lists what was tested, how, and what remains outside VoxLab's control. Every test is in
`test/` and can be re-run by anyone.

## Summary

| Claim | How it is enforced | How it was verified | Result |
| --- | --- | --- | --- |
| No outbound network traffic during normal use | Main-process blocker cancels all http(s)/ws(s)/ftp requests; strict CSP; Chromium background networking off; spell check off | `test/network.cjs`: real desktop app under `strace -f`, every feature exercised, every `connect()`/`sendto()`/`sendmsg()` from every process logged | **0** internet socket calls (0 AF_INET/AF_INET6 calls at all) |
| The page cannot reach the internet | `connect-src 'self' data: blob:` and `default-src 'none'` | `fetch('https://example.com')` from the page | Blocked |
| The app process cannot reach the internet | `session.webRequest.onBeforeRequest` cancels | `session.defaultSession.fetch('https://example.com')` | `net::ERR_BLOCKED_BY_CLIENT`, counted in the log |
| No account, email, telemetry, analytics, crash reporting, auto-updater | None of this code exists | `test/static-scan.cjs` over every shipped file; `package.json` has no runtime dependencies | None found |
| Only the microphone is available | Permission handler allows audio only; device permissions denied | Camera request from the page | `NotAllowedError` |
| Node.js is not reachable from the page | `contextIsolation`, `sandbox`, `nodeIntegration: false` | `typeof require` / `typeof process` in the page | Not defined |
| IPC input is validated | Sender URL check on every channel; type and format checks | Malformed hotkey strings sent through the bridge | Rejected |
| Vault crypto is correct | AES-256-GCM (WebCrypto/BoringSSL), Argon2id (hash-wasm, reference C code in WebAssembly) | `test/vault.test.cjs` | Argon2id matches the reference test vector; wrong password, tampering and purpose swaps are rejected; 200/200 unique nonces; unique salts; crafted KDF parameters rejected |
| Protected recordings leak no details | Audio and all metadata encrypted; only id and size stored in plain | `test/smoke.cjs` reads the raw IndexedDB record | No name, date, length or folder in plain |
| Private presets leak no names | Encrypted into `vaultPresets` | `test/smoke.cjs` searches the settings store | Name absent |
| Encrypted backups hide contents | Whole backup sealed with a password | `test/smoke.cjs` exports and inspects the file, then restores it | Ciphertext only; restore works |
| Data stays in one documented folder | Electron `userData`; portable mode moves it next to the exe | `test/electron.cjs`, `test/portable.sh` (packaged build) | Correct folder; moves both ways; no copies left behind |
| "Remove all VoxLab data" removes it | Clears storage, then deletes the data folder after quitting | `test/electron.cjs` | Folder gone |
| Hardened release build | Electron fuses | `npx @electron/fuses read` on `VoxLab.exe` | RunAsNode, NODE_OPTIONS and inspect flags disabled; OnlyLoadAppFromAsar and cookie encryption enabled |

## 3.1.0: the native audio helper

3.1.0 adds `voxlab-audio.exe`, a separate program that VoxLab starts for the native engine.

| Check | Result |
| --- | --- |
| DLLs the helper imports (read from the built exe, `test/static-scan.cjs` and CI `objdump -p`) | `KERNEL32`, `ole32`, `AVRT`, `msvcrt` only. No `ws2_32`, `winhttp`, `wininet`, `urlmon`, `dnsapi` or any other networking DLL, so it cannot open a connection |
| Helper source scan | No socket, HTTP, DNS or download calls and no URLs. It writes no files. It reads files only in the offline test mode (`--process`) used by `test/native.test.cjs`, and the app never starts it that way |
| What the app can send it | Fixed line commands built in `main.js` from validated values: device ids (letters, digits, `{}.#_-`), mode names, numbers and known setting names. Anything else is refused before it reaches the helper (`test/electron.cjs`) |
| What it sends back | Device names, levels, buffer sizes, dropout counts, round-trip timings. No audio leaves the helper except to the output device you chose |
| Windows network check and firewall test | Run with the helper built and available. 0 outbound connections from any VoxLab process (`docs/WINDOWS-COMPAT.md`) |

## 3.0.0 privacy regression check

3.0.0 changed the audio engine, the UI and added a Web Worker and new audio processors, so every privacy
test was run again:

| Check | 3.0.0 result |
| --- | --- |
| strace network test (Linux, every feature, every process) | 0 internet socket calls (0 AF_INET/AF_INET6 calls at all) |
| Windows network check (Windows Server 2022/2025): Windows TCP connection table polled for every VoxLab process during a full run, DNS cache inspected | See `docs/WINDOWS-COMPAT.md` for the run results |
| Desktop tests with Windows Firewall blocking all outbound traffic for the app | See `docs/WINDOWS-COMPAT.md` |
| Static scan of every shipped file (now 19 files, incl. the new key worker) | No network APIs, telemetry, updater, crash reporter, remote content or secrets. The worker only loads the bundled `vendor/argon2.min.js` |
| CSP, network blocker, camera denied, Node unreachable, IPC validation, data wipe | Pass (desktop tests) |
| Vault crypto vectors, tamper, nonces | Pass; Argon2id now runs in a Web Worker with the same parameters |
| New privacy fixes | A recording meant to be encrypted can no longer be saved unencrypted without asking; the vault cannot be locked mid-operation and end up unlocked; Windows data wipe now retries until the folder is gone (`docs/BUGS.md` #1, #2, #22) |
| New code that could talk to the network | None. The only additions are local: audio processors, a key-derivation worker, a local performance mark and one local console line |

## A second problem found on Windows and fixed

The first Windows network check showed a DNS lookup for "wpad" during the run: Chromium follows Windows'
"automatically detect proxy settings" and asks the local network for a proxy server. It never left the
local network and no connection followed, but it is a lookup VoxLab does not need. VoxLab now runs with
`--no-proxy-server` and a direct-only proxy setting, so it never looks for or uses a proxy.

## A real problem the network test found and fixed

The first strace run showed six DNS lookups for `redirector.gvt1.com`. That is the Google server Electron
uses to download spell-check dictionaries. The download runs outside `session.webRequest`, so the in-app
blocker never saw it. Spell check is now disabled and its download address points at a local dead end
before any window opens. The rerun showed zero internet socket calls. This is why the network test watches
the operating-system level, not just the app's own blocker.

## Test environment

- Linux container, Electron 45.5.0 (the same version as the Windows build), Chromium via Playwright,
  virtual display (Xvfb), fake microphone device.
- The Windows exe was built and its fuses and contents inspected, but **it was not run on Windows**.

## Not tested here (needs a real Windows 10/11 PC)

- Running the Windows exe, Windows microphone privacy settings, real audio devices, VB-CABLE routing,
  global hotkeys inside games.
- Behaviour with Windows Firewall blocking all outbound traffic (expected to make no difference, because
  the app makes no connections; verify with a firewall rule or Resource Monitor > Network).
- Antivirus and SmartScreen behaviour (the exe is not code-signed, so SmartScreen will warn).
- To verify on Windows yourself: run VoxLab with Resource Monitor (Network tab) or Sysinternals TCPView
  open and filter for `VoxLab.exe`; no remote connections should appear.

## Outside VoxLab's control

- Windows itself, drivers (including virtual audio cables), antivirus, and apps that receive your audio
  (Discord, OBS, games) have their own data practices.
- Help links (VB-CABLE, BlackHole) open in your web browser only when you click them; you can turn this off
  in Privacy & Security, and then they are shown as text.
- Deleting files does not guarantee forensic erasure on SSDs or with File History, restore points or
  cloud-synced folders. Use full-disk encryption (BitLocker) for strong protection.
- JavaScript cannot wipe a typed password from memory; VoxLab drops its references and zeroes the derived key
  bytes, and the key itself is a non-extractable WebCrypto key.
- While a private preset is in use, its settings are part of the current (unencrypted) setup; locking the
  vault switches back to the Natural voice.

## Not enabled, and why

- **Embedded asar integrity validation** (an Electron fuse): it can stop the app from starting if anything
  goes wrong, and it could not be tested on Windows here. Everything else in the hardening list is on.
- **Code signing**: needs a paid certificate. Verify downloads with the published SHA-256 instead.

## Dependencies

- Shipped: no npm runtime dependencies. One vendored file: `app/vendor/argon2.min.js` (hash-wasm 4.13.0,
  MIT), scanned: no network code.
- Build-time only: `electron` 45.5.0, `electron-builder` 26.18.0. `npm audit` reports one moderate issue in
  `minimatch` inside electron-builder's build tooling; it does not ship in the app.

## Re-run everything

```bash
npm install
node test/static-scan.cjs
node test/vault.test.cjs
node test/smoke.cjs
xvfb-run -a node test/electron.cjs
xvfb-run -a node test/network.cjs
npx electron-builder --linux dir && xvfb-run -a bash test/portable.sh
```
