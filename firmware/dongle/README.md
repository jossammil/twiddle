# Twiddle USB dongle

Firmware for an **ESP32-S3** board that turns Twiddle into a wired USB keyboard and mouse. The board connects to the phone over Bluetooth, the same way a computer does, and passes every report on to USB unchanged. Whatever it's plugged into sees an ordinary keyboard and mouse, with no setup.

Use it for:

- **TVs** such as Google TV, whose Bluetooth pairing screen hides iPhone-based keyboards. Google TV shows a mouse pointer for USB mice.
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
3. Tap **Pair** when the iPhone asks to pair with "Twiddle USB".

After that it reconnects whenever Twiddle is open nearby. The dongle recognises the phone by Twiddle's pairing name (Settings → Pairing name); if you change that name, pair again.

| Light | Meaning |
|---|---|
| Blue, slow blink | Looking for the phone |
| Yellow, fast blink | Connecting or pairing |
| Green | Ready |
| Red, slow blink | Nothing on the USB side (charger, or the TV/computer is off) |
| White flash | Phone forgotten |

**Forget the phone:** hold **BOOT** for 3 seconds. Then forget "Twiddle USB" on the iPhone too (Settings → Bluetooth) before pairing again.

**Not finding the phone?** Twiddle stops advertising while a computer is connected to it. Disconnect that computer first, for example by turning off its Bluetooth.

## How it works

- **Bluetooth** ([phone_link.c](main/phone_link.c)): NimBLE central. Scans for a device advertising the HID service (0x1812) with a name, connects asking for a 7.5–15 ms connection interval, bonds (Just Works, Secure Connections), then finds every HID Report characteristic, reads its Report Reference to learn the report ID, and subscribes to the input reports. iOS registers the HID UUIDs in their 128-bit form, so every UUID comparison accepts both forms.
- **USB** ([usb_hid.c](main/usb_hid.c)): TinyUSB with two HID interfaces. Interface 0 is a boot keyboard (report 1 from the phone, minus its ID). Interface 1 carries the mouse, media and system reports with exactly the layout of Twiddle's report map ([ReportDescriptor.swift](../../Packages/HIDKit/Sources/HIDKit/ReportDescriptor.swift)), so those pass through byte for byte. Caps-lock and other keyboard lights from the host are written back to the phone.
- **Status** ([status.c](main/status.c)): the RGB light and the forget button.

Changing Twiddle's report map means changing `other_report_desc` in `usb_hid.c` to match.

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
