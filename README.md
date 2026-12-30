# Twiddle

Turn your iPhone into a **trackpad, keyboard, media remote and macropad** for your Mac, PC, iPad, Linux box or Android device, over plain Bluetooth. With the optional [USB dongle](#usb-dongle) it also drives TVs and the Meta Quest. **Nothing to install on the computer.** It pairs like any Bluetooth keyboard and mouse.

<p align="center"><img src="Twiddle/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="128" alt="Twiddle icon"></p>

## Features

- **Multitouch trackpad.** Tap to click, tap-then-drag, two-finger scroll with momentum, two-finger tap for right click, pinch to zoom, and three-finger swipes for spaces, Mission Control and app windows.
- **Click buttons and a scroll strip** under the trackpad.
- **Layouts you arrange.** Put the trackpad on the left or right, resize or hide the keys, and move the click buttons above, below, beside the pad or out of the way. Portrait and landscape are set separately. Presets: Pad left, Pad right, Full trackpad and Keys only. Hold the rotate button at the top → **Edit Layout…** to change things live, with the phone next to your keyboard.
- **Edge scrolling.** One finger along the left or right edge of the trackpad scrolls, like a laptop touchpad; the bottom edge can scroll sideways (Settings → Gestures & edge scrolling).
- **Custom gestures.** Choose what three- and four-finger swipes and taps and pinches do: a system action, a click, a media key, any macro, or switching devices.
- **Sticky modifiers ⇧ ⌃ ⌥ ⌘.** Tap once for the next key, twice to lock.
- **Aa:** type with the iPhone keyboard, including dictation. You can also type the phone's clipboard into the computer, or compose longer text first.
- **Scan:** read text off the computer's screen, exactly, with the phone's camera. See [Text from the computer](#text-from-the-computer).
- **Clips:** the last 20 texts you scanned or pasted, to copy, share or type into the computer. They are never saved.
- **Fn:** Esc, F1–F12, navigation keys, brightness, Mission Control, Spotlight, dictation, Do Not Disturb and sleep.
- **Media:** play/pause, next and previous track, volume and brightness.
- **Macropad (#):** pages of buttons for shortcuts, text, pauses, media keys and clicks. Each button can run a sequence of these. Edit, export and import them as JSON.
- **App launcher:** tiles that open apps through Spotlight or Start, plus an app switcher (⌘Tab).
- **Air mouse:** hold the pad and point by turning the phone.
- **Per-OS shortcuts:** pick macOS, Windows, Linux, iPadOS, Meta Quest or Google TV, and gestures, panels and macros use the right keys. Quest and Google TV get Home, Back, Menu, Assistant and remote-style pages.
- **Two devices at once.** Tap the connection pill at the top to open **Devices**, turn on "Let a second device connect", and pair the second one. Tap a device in that list to switch to it. Held keys are let go on the old device.
- **Per-device profiles.** Each device remembers its name, kind, layout and speeds, which apply when you switch to it. A new device gets a "Name it" banner; edit or delete profiles in Devices.

## How it works

The iPhone acts as a standard **Bluetooth LE HID-over-GATT** keyboard and mouse, using only public CoreBluetooth APIs. iOS rejects the 16-bit form of the reserved HID service UUID (`1812`) but accepts the same UUID written out in full on the Bluetooth base UUID. Twiddle builds the HID service with those full-length UUIDs, then advertises the short form. The computer's built-in Bluetooth HID driver does the rest.

| Piece | Where |
|---|---|
| HID report descriptor, report encoding, US key map, gestures, macros | `Packages/HIDKit` (pure Swift, unit-tested) |
| Bluetooth HID peripheral | `Twiddle/Transport/BLEHIDTransport.swift` |
| UI (SwiftUI + a UIKit multitouch view) | `Twiddle/UI` |
| USB / Bluetooth relay dongle (ESP32-S3) | `firmware/dongle` |
| Text as QR codes: the web page, and the reader in the app | `web/clip`, `ClipCode.swift` in HIDKit |

The report descriptor covers a keyboard with LEDs, a 5-button mouse with 16-bit motion plus a wheel and horizontal pan, consumer (media) keys, and system sleep. **Hosts cache it.** After an update that changes `ReportDescriptor.version`, forget the device on the computer and pair it again.

## Install

Grab `Twiddle.ipa` from [Releases](../../releases). The [`nightly`](../../releases/tag/nightly) release always has the latest build from `main`.

- **LiveContainer:** open the `.ipa` link on the iPhone, then use Share → LiveContainer. Twiddle sends input **only while it's on screen** because LiveContainer doesn't allow background Bluetooth. Twiddle keeps the screen awake while connected.
- **SideStore / AltStore:** add the source `https://github.com/jossammil/twiddle/releases/latest/download/apps.json`, or install the `.ipa` directly. Installed this way, Bluetooth also works in the background.
- **Xcode:** see *Build* below.

### Updating

Twiddle checks GitHub for newer builds (**Settings → Updates**) and shows a dot on the settings button when one is ready. iOS doesn't let an app replace itself, so Twiddle hands the update to whatever installed it:

- **LiveContainer:** Twiddle copies the download link and switches back to LiveContainer's app list. Tap **+ → Install from URL**, paste, and choose **Replace**. Your settings and macros are kept.
- **SideStore / AltStore:** Twiddle opens the store's install link directly.
- Or download the `.ipa` in Safari.

Choose **Nightly** to get every change from `main`, or **Releases only** for tagged versions.

## Pair

1. Open Twiddle on the iPhone.
2. On the computer, open Bluetooth settings and connect to **Twiddle**. It may appear under your iPhone's name.
3. Accept the pairing prompt on the iPhone.

On a Mac, the Keyboard Setup Assistant may appear the first time. Finish it, picking ANSI, or close it.

**Same Apple ID on the computer and the iPhone?** The computer already knows your iPhone through iCloud, so its Bluetooth list hides Twiddle. Connect from the phone instead:

1. Keep the computer awake with its Bluetooth settings open.
2. In Twiddle, open Settings → **Connect from iPhone** and tap the computer.

The computer accepts the link with the keys iCloud already shared and starts using Twiddle's keyboard and mouse. Then the iPhone lets go and the computer reconnects by itself, which gives a steadier link. If it doesn't come back within a few seconds, the iPhone connects again. After that, Twiddle reconnects to it whenever the app is open.

**Trouble?** Forget the device on both the computer and the iPhone (Settings → Bluetooth), then pair again.

## Wi-Fi

Bluetooth from an iPhone to a Mac delivers pointer movement only about every 30 ms, so the cursor moves in small steps. Wi-Fi mode doesn't have that limit. It drives the Mac's built-in **Screen Sharing**, so nothing is installed on the computer either way.

1. On the Mac, open System Settings → General → Sharing and turn on **Screen Sharing**. Click ⓘ and make sure your account is allowed.
2. In Twiddle, open Settings → Connection → **Wi-Fi (Screen Sharing)** → Computer. Pick the Mac from the nearby list or type its address, then enter your Mac user name and password and tap **Save and Connect**.

The password stays in the iPhone's Keychain. Twiddle sends only input and never draws the screen. Media and volume keys don't work over Wi-Fi; use Bluetooth for those.

## Text from the computer

A keyboard can't read a computer's clipboard, but a camera can read its screen. Nothing is installed on the computer, and the text goes over no network.

1. On the computer, open **[jossammil.github.io/twiddle/clip](https://jossammil.github.io/twiddle/clip/)** in any browser. (Twiddle can type the address for you: **Aa → Scan → Type the address into the computer**.)
2. Copy some text there and click **Show what I copied**, or paste it into the box. The page shows it as a QR code, or as a series of moving codes if it is long.
3. In Twiddle, tap **Aa → Scan** and point the phone at the screen. The text is copied to the iPhone and kept in **Clips**.

Accents, emoji and curly quotes arrive as they were. Missed codes don't matter: any codes will do, once there are enough of them.

**Without Twiddle,** point any phone's camera at the code and open the link. The page shows the text with a **Copy** button, and for long texts it scans the moving codes itself. The text is in the part of the link after the `#`, which browsers don't send to the website.

[Plank](https://github.com/jossammil/plank) shows tables as the same codes. [web/clip/PROTOCOL.md](web/clip/PROTOCOL.md) describes them.

## USB dongle

For TVs, BIOS screens and computers without Bluetooth, an ESP32-S3 board (about $10) can act as a wired USB keyboard and mouse that Twiddle drives over Bluetooth. Google TV is one example: its Bluetooth pairing screen hides iPhone keyboards, but it accepts USB mice and keyboards, pointer included.

Flash the board from the [installer page](https://jossammil.github.io/twiddle/dongle/) or with `twiddle-dongle-esp32s3.bin` from the nightly release, plug it in, open Twiddle and accept the pairing prompt.

The dongle is also a Bluetooth keyboard and mouse, **Twiddle Relay**, for devices that won't pair with an iPhone, such as the **Meta Quest**: plug it into any USB charger and pair it from the device's Bluetooth settings. Twiddle shows the dongle's USB and Bluetooth sides as separate devices; tap the connection pill to switch. See [firmware/dongle](firmware/dongle) for details.

## Build

Requirements: Xcode 26 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
xcodegen generate
open Twiddle.xcodeproj
```

To run the HID logic tests:

```bash
swift test --package-path Packages/HIDKit
```

To build and test the web page for text from the computer (needs Node):

```bash
cd web/clip && npm ci && npm test && npm run build && npm run e2e
```

To build an unsigned `.ipa` into `dist/`:

```bash
scripts/package-ipa.sh
```

The iOS Simulator has no Bluetooth. There, Twiddle uses a log-only transport that shows the last HID report on the trackpad, so you can still try the interface.

To try Wi-Fi mode without a real Mac login, run the stand-in server and point Twiddle at `127.0.0.1`, port 5901 (its test account is in the script):

```bash
python3 scripts/fake-vnc-server.py
```

## Roadmap

- **Wi-Fi mode** for Linux desktops and other VNC servers, and over a USB cable using Personal Hotspot.
- More keyboard layouts besides US ANSI.
- Settle the Meta Quest defaults: the Fn panel on the Quest platform has a **Try** row (Meta, Meta ⏎, Esc, Fwd, Menu, PrtSc) for checking what each key does in the headset.
- Measure and tune latency through the dongle's Bluetooth output.

## License

MIT. See [LICENSE](LICENSE).
