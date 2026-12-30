# Twiddle: notes for working on this repo

An iPhone app that acts as a Bluetooth LE HID trackpad, keyboard, media remote and macropad, plus an optional ESP32-S3 dongle that relays its input over USB or Bluetooth. `README.md` describes the features for users; `firmware/dongle/README.md` describes the dongle.

## Layout

| Path | What |
|---|---|
| `Packages/HIDKit` | Pure Swift, no UIKit. Report descriptor and encoding, key map, `GestureMapper` (touches → events), `GestureBindings`, macros, `Shortcuts` (per-platform `SystemAction` → keys), `DongleProtocol`, RFB (VNC). Unit-tested with Swift Testing. |
| `Twiddle/App` | `InputHub`: the app's centre. It owns settings, the transport and device profiles, and runs macros. |
| `Twiddle/Model` | `AppSettings` (UserDefaults), `ScreenLayout` (layouts and presets), `DeviceProfiles`, `Library` (macro pages), `Updater`. |
| `Twiddle/Transport` | `BLEHIDTransport` (CBPeripheralManager HID-over-GATT, several hosts, dongle control), `VNCTransport` (Wi-Fi), `SimulatedTransport` (simulator), `HostConnector` ("Connect from iPhone"). |
| `Twiddle/UI` | SwiftUI plus a UIKit multitouch view (`TrackpadSurface`). `RootView` builds the screen from the active `ScreenLayout`. |
| `firmware/dongle` | ESP-IDF 6.1 project (NimBLE + TinyUSB). `phone_link.c` (central to the phone), `host_link.c` (HID peripheral "Twiddle Relay"), `relay.c` (routing), `usb_hid.c`, `status.c`. `web/index.html` is the installer page. |
| `web/clip` | "Twiddle Clip", the page that shows a computer's text as QR codes and reads them on phones without Twiddle. One self-contained file is built into `dist/`. `PROTOCOL.md` describes the codes. |
| `scripts` | IPA packaging, build info, icon, AltStore source, a fake VNC server for testing. |
| `.github/workflows/build.yml` | Tests HIDKit, builds the unsigned IPA and firmware, publishes the `nightly` release on each push to `main` (a `v*` tag makes a real release), deploys GitHub Pages (installer page at `/dongle/`, Twiddle Clip at `/clip/`). |

## Build and test

```bash
xcodegen generate -q                               # after adding or removing files; the .xcodeproj is not committed
swift test --package-path Packages/HIDKit          # HIDKit tests
xcodebuild -project Twiddle.xcodeproj -scheme Twiddle -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/dd build -quiet
scripts/package-ipa.sh                             # unsigned IPA into dist/
```

Twiddle Clip, from `web/clip`: `npm ci`, `npm test`, `npm run build`, then `npm run e2e` (also with `BROWSER=webkit`). It uses the installed Chrome.

Firmware, from `firmware/dongle`:

```bash
docker run --rm -v "$PWD":/project -w /project espressif/idf:v6.1.1 idf.py build
```

`sdkconfig` is generated from `sdkconfig.defaults` and is not committed. After changing the defaults, delete the local `sdkconfig` so they take effect.

Everything under `build/`, `dist/`, `Packages/HIDKit/.build/`, `Twiddle.xcodeproj/`, `firmware/dongle/build/` and `managed_components/` is generated. If a build complains about stale paths (for example after the folder moves), delete those folders and build again.

The simulator has no camera: `SIMCTL_CHILD_TWIDDLE_CODES=/path/codes.txt xcrun simctl launch booted io.github.jossammil.twiddle` makes the scanner "see" the codes in that file, one per line.

The simulator has no Bluetooth; it uses `SimulatedTransport` with fake hosts. To exercise the Bluetooth host list in the simulator: `xcrun simctl spawn booted defaults write io.github.jossammil.twiddle transport bluetooth`.

## Things that are easy to break

- **HID report map.** Hosts cache it. Changing `ReportDescriptor` means bumping `ReportDescriptor.version` (users must re-pair), and updating the matching descriptors in `usb_hid.c` (`usb_hid_other_report_desc`) and `host_link.c`.
- **GATT layout.** The control service ("Twiddle Control", `DongleProtocol.service`) is added *after* the HID service so HID handles don't move. Keep new services at the end.
- **Dongle protocol** (`DongleProtocol.swift` ↔ `phone_link.c`/`relay.c`). Commands go app → dongle as notifications: 01 prefer(output), 02 open pairing, 03 forget Bluetooth, 04 request status. Status goes dongle → app as writes: `[0]=0x01, [1]=version 1, [2]=fw major, [3]=fw minor, [4]=flags (1 USB, 2 BT connected, 4 pairing open, 8 has devices), [5]=preference, [6]=output, [7..12]=BT address LSB first, [13..]=name`. Bump `TWIDDLE_FW_MINOR` in `dongle.h` with firmware changes; the app shows it in Devices.
- **Clip codes** (`web/clip/src/clipcode.js` ↔ `ClipCode.swift` ↔ Plank's copy of `clipcode.js`). `web/clip/test/vectors.json` holds examples that all three are tested against; `npm run vectors` rewrites it. Phones keep old app versions, so change the format only by raising the version in the mark (`TC1`), and keep reading the old one.
- **The clip page's address** is inside every code, including Plank's. Don't move `/twiddle/clip/`.
- **Host ids.** A dongle's outputs appear as virtual hosts `ble:<central UUID>/usb` and `ble:<central UUID>/bt:<addr hex>`; `BLEHIDTransport.linkID()` strips the suffix. Device profiles are keyed by these ids.
- **iOS HID UUIDs.** iOS rejects the 16-bit 0x1812 service when you register it, so Twiddle registers the 128-bit forms. The firmware compares UUIDs in both forms.

## Working conventions

- Pushing to `main` publishes a nightly that the owner installs through LiveContainer, so keep `main` building. Run the HIDKit tests and the simulator build before pushing.
- User-facing text uses plain words, and keys are named the way the platform names them.
- Docs to keep in step: `README.md`, `firmware/dongle/README.md`, `firmware/dongle/web/index.html`.

## State (December 2026)

Hardware: a Seeed XIAO ESP32-S3 dongle (firmware 1.2), a Mac Studio, a Meta Quest 3. Confirmed working: Twiddle on the Mac with the dongle plugged into it, the Quest paired to "Twiddle Relay" and taking input, and the Quest listed as its own device in the app.

Open:
- Quest key defaults. The Fn panel on the Quest platform has a **Try** row (Meta, Meta ⏎, Esc, Fwd, Menu, PrtSc, in `FunctionPanel.swift` `QuestKeyTester`). Once the owner reports what each key does, set the Quest defaults in `Shortcuts.swift` and remove the row.
- The latency of the dongle's Bluetooth output hasn't been measured or tuned.
- Google TV hasn't been checked with firmware 1.2, over USB or through the relay.
- Range: use the XIAO's U.FL antenna, and a USB extension to get the dongle out from behind the TV.
