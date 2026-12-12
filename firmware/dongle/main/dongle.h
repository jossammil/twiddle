// Shared interfaces between the Bluetooth sides, the USB side and the status LED.
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define TWIDDLE_FW_MAJOR 1
#define TWIDDLE_FW_MINOR 2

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
// The mouse, consumer and system collections (report IDs 2–4), shared with
// the Bluetooth output's report map.
extern const uint8_t usb_hid_other_report_desc[];
extern const size_t usb_hid_other_report_desc_len;

// --- Bluetooth to the phone (phone_link.c) ---
// Brings up Bluetooth for both links.
void phone_link_start(void);
// Forgets the paired phone and starts looking for a new one.
void phone_link_forget(void);
// Passes the keyboard LEDs (caps lock, …) back to the phone.
void phone_link_set_leds(uint8_t leds);
// The phone's connection, or BLE_HS_CONN_HANDLE_NONE.
uint16_t phone_link_conn(void);
// Tells the app what the dongle is connected to. Bluetooth task only.
void phone_link_send_status(void);

// --- Bluetooth to a computer, TV or headset (host_link.c) ---
// Registers the keyboard/mouse services. Before the Bluetooth task starts.
void host_link_register(void);
// Starts advertising once Bluetooth is up. Bluetooth task.
void host_link_on_sync(void);
bool host_link_connected(void);
bool host_link_pairing_open(void);
bool host_link_has_devices(void);
// Address (least significant byte first) and name of the connected device.
void host_link_peer(uint8_t address[6], char *name, size_t name_len);
// Sends one input report to the connected device. Bluetooth task.
void host_link_send(uint8_t report_id, const uint8_t *data, size_t len);
void host_link_release_all(void);
// Lets a new device pair for two minutes. Bluetooth task.
void host_link_open_pairing(void);
// Opens pairing, or closes it if open. Safe from any task.
void host_link_toggle_pairing_async(void);
// Forgets every paired device. Bluetooth task.
void host_link_forget(void);
// Starts, stops or changes advertising to match the state. Bluetooth task.
void host_link_refresh(void);
// Whether a bond belongs to a device paired on this side (not the phone).
bool host_link_owns_bond(const void *ble_addr);

// --- Routing (relay.c) ---
typedef enum {
    OUTPUT_NONE = 0,     // as a preference: automatic
    OUTPUT_USB = 1,
    OUTPUT_BLUETOOTH = 2,
} relay_output_t;

// Sends a report from the phone to the output in use. Bluetooth task.
void relay_send(uint8_t report_id, const uint8_t *data, size_t len);
// Which output the app wants used while it's connected.
void relay_prefer(relay_output_t output);
relay_output_t relay_preference(void);
relay_output_t relay_output(void);
// Something changed (USB, Bluetooth device, pairing): re-route and tell the app. Bluetooth task.
void relay_changed(void);
// The same, from any task.
void relay_changed_async(void);
// Sets up relay_changed_async. Once Bluetooth is initialised.
void relay_init_events(void);
// Builds the status message for the app (HIDKit DongleStatus). Returns its length.
size_t relay_status(uint8_t *buf, size_t max);

// --- Status LED and button (status.c) ---
typedef enum {
    STATUS_SEARCHING,  // looking for the phone
    STATUS_CONNECTING, // connecting, pairing or setting up
    STATUS_READY,      // relaying input
} link_status_t;

void status_start(void);
void status_set(link_status_t status);
// Short flash, e.g. after forgetting the phone.
void status_flash(uint8_t r, uint8_t g, uint8_t b);
