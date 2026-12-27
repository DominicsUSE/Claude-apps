# Architecture

## The decision that shapes everything

iPhones can protect a mirroring stream in two ways.

| | FairPlay route | Pairing-key route (used here) |
| --- | --- | --- |
| Video key | Wrapped with Apple's FairPlay | Derived from the pairing secret with HKDF |
| What a receiver needs | Keys recovered by reverse engineering Apple's code | Standard cryptography |
| Known to work with iPhones on a PC | Yes (UxPlay and others) | Yes, with one iPhone in our own trial. We found nobody else showing it |
| Licence effect | The available library is GPL, and its authors call its legal status unclear | None |

The project brief forbids bypassing Apple's authentication, so Nearglass uses the second route only. It never claims FairPlay or MFi support in what it advertises, and it refuses both if asked. We found no Apple SDK or licence for a software receiver on Windows. Apple's own pages could not be opened to confirm that.

Evidence that the route is real: [airplaydroid](https://github.com/AvianJay/airplaydroid) reports mirroring from Android to an Apple TV this way without touching FairPlay, and its capture of an iPhone shows the same pairing. The open question was whether an iPhone does this with a receiver that has no Apple certification. In the first trial, on 27 December 2026, an iPhone listed the PC and showed its live screen. The four connection modes advertise different abilities, because iPhones may differ in what they accept. The app offers no choice and uses mode A, the one that has worked.

## Parts

| Crate | Job |
| --- | --- |
| `crates/airplay` | Discovery, pairing, encryption, sessions, stream parsing. No Windows code. |
| `crates/app` | Window, decoding, drawing. |
| `crates/testsender` | Plays the phone's part in tests. Never shipped. |

**Rust** was chosen because this program parses untrusted network data while showing someone's private screen: memory safety matters, and there is no garbage collector to pause the picture. The interface is drawn with **Direct2D** into the same swap chain as the video, so no UI framework sits between a frame and the display.

## Path of a frame

```
TCP -> decrypt in place -> Media Foundation (GPU) -> newest-picture slot -> Direct3D -> Present
      |------------- one thread -------------|                 |------- one thread -------|
```

- **No queue before the decoder.** Each H.264 frame depends on the last, so none can be dropped there. If the PC falls behind, the TCP window closes and the phone slows down.
- **One slot after the decoder.** A newer picture replaces an unseen older one, and the replacement is counted.
- **The picture is chosen after Windows is ready for it**, using the swap chain's waitable object with a latency of one frame.
- **Three swap chain buffers, shown without waiting for a refresh.** Measured on two test machines without a graphics card:

  | Buffers, interval | Received to handed over, p95 | Frames skipped of 480 | Captures half drawn of 40 |
  | --- | --- | --- | --- |
  | 2, 0 | 17.0 and 20.7 ms | 18 and 74 | 1 and 6 |
  | **3, 0** | **5.6 and 6.6 ms** | **0 and 0** | **0 and 1** |
  | 2, 1 | 20.7 and 22.0 ms | 29 and 142 | 0 and 0 |
  | 3, 1 | 20.5 and 21.7 ms | 23 and 156 | 0 and 0 |

  Machines without a graphics card get six buffers, because the software renderer may draw into one that Windows is still reading. Waiting for each frame to finish drawing was tried instead: it raised the median from about 5 to 13 ms and did not help.
- The decoder runs in low-latency mode. The processor takes over when the graphics card cannot decode H.264.

## Security

- Before pairing, a connection can only read public receiver information and pair.
- Pairing without a code proves nothing about the phone, so a person must click Allow. No answer in 30 seconds means no.
- Codes are random and change after each wrong guess. Five wrong guesses block pairing for a minute.
- One session at a time. Another phone cannot take over a running one.
- Header, body, frame and connection counts are all limited. Damaged input ends that session, not the app.
- Only iPhones that entered a code can be remembered, because only they can prove who they are. The settings list them, and forgetting one deletes its key.
- The app has no administrator rights. The installer, the uninstaller and the buttons **Allow through firewall** and **Make it private** ask for them. The firewall rule is for incoming connections to this program, on private networks, from the local subnet.
- Windows can report the firewall as open on a public network where nothing gets through. A public network therefore counts as an obstacle until an iPhone has made contact.
- Nothing listens until the person starts receiving, and switching it off closes every port.
- The advertised hardware address is random, not the PC's own.

## The app around the picture

- `model.rs` decides what is on screen and where, without calling Windows, so tests on any system can check every page at every size. `paint.rs` only draws it.
- Settings are a plain text file. Anything damaged falls back to its default.
- `network.rs` asks Windows every five seconds whether the firewall and network type let iPhones in, and the window says what is in the way.
- The installer is made with Inno Setup and is not signed, because there is no certificate.

## Not handled yet

- The interface is drawn directly, so screen readers get the window title but not the controls. Everything can be reached with the keyboard.

- Sound is accepted and discarded.
- HEVC is not offered.
- The private pairing key relies on the Windows account's file permissions and has no further encryption.
