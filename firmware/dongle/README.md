# Twiddle USB dongle

Firmware for an **ESP32-S3** board that turns Twiddle into a wired USB keyboard and mouse, or a Bluetooth one that any device will pair with. The board connects to the phone over Bluetooth, the same way a computer does, and passes every report on unchanged. Whatever it's connected to sees an ordinary keyboard and mouse, with no setup.

Use it for:

- **TVs** such as Google TV, whose Bluetooth pairing screen hides iPhone-based keyboards. Google TV shows a mouse pointer for USB mice.
- **Meta Quest** and other devices that won't pair with an iPhone: the dongle is also a Bluetooth keyboard and mouse, **Twiddle Relay**. It can sit on any USB charger.
- **BIOS/UEFI screens**. The keyboard is boot-protocol compatible.
- Computers without Bluetooth, or where pairing is blocked.

## Hardware

Any ESP32-S3 board with a USB port wired to the chip's native USB (GPIO 19/20). The plain ESP32 and the ESP32-C3 can't act as a USB device. Two examples:

- **Espressif ESP32-S3-DevKitC-1**: plug its **USB** port into the TV or computer. The **UART** port shows logs.
- **Seeed XIAO ESP32S3**: tiny, one USB-C port.

The status light works on DevKitC-1 boards, both GPIO 48 (v1.0) and GPIO 38 (v1.1).

## Install

Open the [installer page](https://jossammil.github.io/twiddle/dongle/) in Chrome or Edge, connect the board and click **Install**. Or flash `twiddle-dongle-esp32s3.bin` from the [nightly release](https://github.com/jossammil/twiddle/releases/tag/nightly) at offset `0x0` with any ESP flashing tool:

```bash
esptool --chip esp32s3 write-flash 0x0 twiddle-dongle-esp32s3.bin
```

Once the dongle firmware runs, the board's USB port is a keyboard and mouse, not a serial port. To flash it again, hold **BOOT** while plugging it in.

## Use

1. Plug the dongle into the TV or computer.
2. Open Twiddle on the iPhone with Settings → Connection set to **Bluetooth**, and hold the phone near the dongle.
3. Tap **Pair** when the iPhone asks to pair with "Twiddle Relay" (older firmware: "Twiddle USB").

After that it reconnects whenever Twiddle is open nearby. The dongle recognises the phone by Twiddle's pairing name (Settings → Pairing name); if you change that name, pair again.

In Twiddle, tap the connection pill at the top to see the dongle. Each thing it's connected to (USB, and a Bluetooth device) is listed as its own device with its own settings; tap one to send input there.

### Bluetooth output (Meta Quest, Google TV, …)

1. Plug the dongle into a USB charger (or leave it in the TV) and let it connect to the phone.
2. Open pairing: in Twiddle, tap the connection pill → **Pair a Bluetooth Device…**, or press **BOOT** briefly. The light blinks purple for 2 minutes. On a charger with nothing paired yet, pairing is already open.
3. On the device, open its Bluetooth settings and pick **Twiddle Relay**. On a Quest: Settings → Devices → Bluetooth → Pair.

Paired devices reconnect on their own. The dongle uses one Bluetooth device at a time and remembers up to six. To forget them all, use **Forget Bluetooth Devices** in Twiddle, then remove "Twiddle Relay" on the devices.

| Light | Meaning |
|---|---|
| Purple, slow blink | A Bluetooth device can pair now |
| Red, slow blink | Nothing to send to: no USB host and no Bluetooth device |
| Blue, slow blink | Looking for the phone |
| Yellow, fast blink | Connecting or pairing with the phone |
| Green | Ready, sending over USB |
| Cyan | Ready, sending over Bluetooth |
| White flash | Phone forgotten |

**Forget the phone:** hold **BOOT** for 3 seconds. Then forget the dongle on the iPhone too (Settings → Bluetooth) before pairing again. Paired Bluetooth devices are kept.

**Not finding the phone?** In Twiddle, tap the connection pill and turn on "Let a second device connect", or disconnect the other computer first.

## How it works

- **Bluetooth** ([phone_link.c](main/phone_link.c)): NimBLE central. Scans for a device advertising the HID service (0x1812) with a name, connects asking for a 7.5–15 ms connection interval, bonds (Just Works, Secure Connections), then finds every HID Report characteristic, reads its Report Reference to learn the report ID, and subscribes to the input reports. iOS registers the HID UUIDs in their 128-bit form, so every UUID comparison accepts both forms.
- **USB** ([usb_hid.c](main/usb_hid.c)): TinyUSB with two HID interfaces. Interface 0 is a boot keyboard (report 1 from the phone, minus its ID). Interface 1 carries the mouse, media and system reports with exactly the layout of Twiddle's report map ([ReportDescriptor.swift](../../Packages/HIDKit/Sources/HIDKit/ReportDescriptor.swift)), so those pass through byte for byte. Caps-lock and other keyboard lights from the host are written back to the phone.
- **Bluetooth output** ([host_link.c](main/host_link.c)): NimBLE peripheral with HID over GATT (HID, Battery, Device Information), advertising service 0x1812 and the keyboard Appearance (0x03C1), which Android-based devices look for. Its report map is Twiddle's, so reports pass through unchanged. New devices can bond (Just Works) only while pairing is open; others are refused.
- **Routing** ([relay.c](main/relay.c)): sends each report to USB or Bluetooth. The app picks; otherwise whichever side connected last (pairing or turning on a Quest moves input to it). Switching lets go of held keys on the old side.
- **Control channel**: the app offers a "Twiddle Control" characteristic (HIDKit [DongleProtocol.swift](../../Packages/HIDKit/Sources/HIDKit/DongleProtocol.swift)). The dongle subscribes to it before the reports, writes its status there (firmware, USB, Bluetooth device and name, pairing), and takes commands: pick an output, open pairing, forget Bluetooth devices.
- **Status** ([status.c](main/status.c)): the RGB light and the BOOT button.

Changing Twiddle's report map means changing `usb_hid_other_report_desc` in `usb_hid.c` and the keyboard part in `host_link.c` to match.

## Build

With [ESP-IDF](https://docs.espressif.com/projects/esp-idf/) 6.x:

```bash
idf.py build
idf.py -p PORT flash monitor
```

Or with Docker, which is what CI does:

```bash
docker run --rm -v "$PWD":/project -w /project espressif/idf:v6.1.1 idf.py build merge-bin -o twiddle-dongle-esp32s3.bin
```

Options (status light pins, forget button, how close a new phone must be) are under **Twiddle dongle** in `idf.py menuconfig`.
