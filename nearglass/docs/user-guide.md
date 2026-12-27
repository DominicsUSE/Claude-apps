# User guide

## Install

You need a 64-bit PC with Windows 11, or Windows 10 version 1809 or later, and an iPhone on the same Wi-Fi network.

1. Open `Nearglass-Setup-0.9.1.exe`.
2. The file has no digital signature, so Windows may say it protected your PC. Choose **More info**, then **Run anyway**, only if you got the file from the person who builds Nearglass.
3. Windows asks for an administrator's permission. It is needed to install into Program Files and to let iPhones on private networks through Windows Firewall. Nearglass itself runs without it.
4. Open Nearglass from the Start menu or the desktop.

## Show your iPhone

1. In Nearglass choose **Start mirroring** the first time. After that it is ready whenever it is open.
2. On the iPhone, open Control Center and tap **Screen Mirroring**.
3. Choose the name of your PC.
4. On the PC, choose **Allow** while the iPhone says Connecting. It waits only a short time. If it gives up, choose the PC on the iPhone again.

To stop, choose **Disconnect** on the PC, or Stop Mirroring on the iPhone.

| Key | Does |
| --- | --- |
| F11 | Full screen. Esc leaves it |
| F3 | Statistics |
| Esc | Leaves full screen or settings, or declines an iPhone |
| Tab, Enter | Move between controls, press one |

## Settings

| Section | What is there |
| --- | --- |
| General | Open with Windows, be ready on opening, keep running next to the clock, copy a report |
| Connection | Receiving on or off, whether the firewall is open, connection mode |
| Video | Graphics card, fill the window, full screen on connect, stay above other windows, statistics |
| Appearance | Same as Windows, light, dark |
| Privacy | Remembered iPhones, clear the log |

**Connection modes.** Mode A is the one an iPhone has worked with so far. In modes A, C and D you allow each connection on the PC. In mode B the PC shows a code to type on the iPhone, which is then remembered and can connect again without asking. Without a code an iPhone cannot prove who it is, so the other modes always ask.

The iPhone chooses the resolution and frame rate.

## When something does not work

**The PC is not in the iPhone's list.** Nearglass checks the usual reasons and shows what it finds.

- Both devices have to be on the same network. Guest networks usually keep devices apart. Turn off VPNs on both.
- Windows has to treat the network as private: Settings, Network & internet, the properties of your connection, **Private network**.
- The firewall has to let Nearglass through. If it does not, the button **Allow through firewall** appears.

**The iPhone lists the PC, but no picture comes.** Try another mode in Settings, Connection.

**A film or streaming app shows black.** The iPhone or the app does not allow that content to be mirrored. Nearglass does not work around this.

**The iPhone says it could not connect.** Look at the PC while the iPhone says Connecting, and choose **Allow** when Nearglass asks.

**There is no sound on the PC.** Nearglass does not play sound.

**Anything else.** Settings, General, **Copy report**, and send the text along. It holds timings, the iPhone's model and iOS version, and which steps ran. It has no names, addresses, codes, keys or pictures.

## Your privacy

- The picture goes straight from the iPhone to the PC, encrypted, and is only shown. It is not recorded, saved or sent anywhere.
- Nearglass makes no internet connections and collects no usage data.
- In `%LOCALAPPDATA%\Nearglass` it keeps its settings, its pairing key, the names of remembered iPhones and when they last connected, and a technical log of the last run.

## Remove

Windows Settings, Apps, Installed apps, Nearglass, **Uninstall**. This also removes the firewall rule, and the saved data of the Windows account that uninstalls it. If you use another person's administrator password, delete the folder above by hand.
