// Shared interfaces between the Bluetooth side, the USB side and the status LED.
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// Report IDs, matching Twiddle's HID report map (HIDKit ReportDescriptor).
enum {
    REPORT_KEYBOARD = 1, // 8 bytes: modifiers, reserved, 6 keys (boot layout)
    REPORT_MOUSE = 2,    // 7 bytes: buttons, int16 X, int16 Y, wheel, pan
    REPORT_CONSUMER = 3, // 2 bytes: one consumer usage
    REPORT_SYSTEM = 4,   // 1 byte: power down / sleep / wake bits
};

// --- USB (usb_hid.c) ---
void usb_hid_start(void);
// Queues one input report from the phone for the computer. Safe from any task.
void usb_hid_send(uint8_t report_id, const uint8_t *data, size_t len);
// Lets go of every key and button.
void usb_hid_release_all(void);
bool usb_hid_mounted(void);

// --- Bluetooth (phone_link.c) ---
void phone_link_start(void);
// Forgets the paired phone and starts looking for a new one.
void phone_link_forget(void);
// Passes the computer's keyboard LEDs (caps lock, …) back to the phone.
void phone_link_set_leds(uint8_t leds);

// --- Status LED and forget button (status.c) ---
typedef enum {
    STATUS_SEARCHING,  // looking for the phone
    STATUS_CONNECTING, // connecting, pairing or setting up
    STATUS_READY,      // relaying input
} link_status_t;

void status_start(void);
void status_set(link_status_t status);
// Short flash, e.g. after forgetting the phone.
void status_flash(uint8_t r, uint8_t g, uint8_t b);
