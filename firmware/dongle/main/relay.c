// Routing: input from the phone goes to USB or to the Bluetooth device.
//
// The app picks one (it lists each output as its own device). Until it does,
// or when the one it picked isn't connected, input goes to whichever
// connected last: pairing or turning on a Quest moves input to it, and
// plugging into a computer moves it back.

#include <string.h>

#include "esp_log.h"
#include "nimble/nimble_port.h"

#include "dongle.h"

static const char *TAG = "relay";

static relay_output_t preference = OUTPUT_NONE;
static relay_output_t newest = OUTPUT_USB; // the output that connected last
static relay_output_t last_output = OUTPUT_NONE;
static bool usb_was_mounted;
static bool bt_was_connected;

relay_output_t relay_output(void)
{
    bool usb = usb_hid_mounted();
    bool bt = host_link_connected();
    if (preference == OUTPUT_BLUETOOTH && bt) {
        return OUTPUT_BLUETOOTH;
    }
    if (preference == OUTPUT_USB && usb) {
        return OUTPUT_USB;
    }
    if (newest == OUTPUT_BLUETOOTH && bt) {
        return OUTPUT_BLUETOOTH;
    }
    return usb ? OUTPUT_USB : bt ? OUTPUT_BLUETOOTH : OUTPUT_NONE;
}

relay_output_t relay_preference(void)
{
    return preference;
}

static void release(relay_output_t output)
{
    if (output == OUTPUT_USB) {
        usb_hid_release_all();
    } else if (output == OUTPUT_BLUETOOTH) {
        host_link_release_all();
    }
}

// Lets go of everything on the old output when input moves to another.
static relay_output_t route(void)
{
    relay_output_t output = relay_output();
    if (output != last_output) {
        ESP_LOGI(TAG, "Input now goes to %s",
                 output == OUTPUT_USB ? "USB" : output == OUTPUT_BLUETOOTH ? "Bluetooth" : "nothing");
        release(last_output);
        last_output = output;
    }
    return output;
}

void relay_send(uint8_t report_id, const uint8_t *data, size_t len)
{
    switch (route()) {
    case OUTPUT_USB:
        usb_hid_send(report_id, data, len);
        break;
    case OUTPUT_BLUETOOTH:
        host_link_send(report_id, data, len);
        break;
    default:
        break;
    }
}

void relay_prefer(relay_output_t output)
{
    if (output > OUTPUT_BLUETOOTH) {
        return;
    }
    preference = output;
    relay_changed();
}

void relay_changed(void)
{
    bool usb = usb_hid_mounted();
    bool bt = host_link_connected();
    if (usb && !usb_was_mounted) {
        newest = OUTPUT_USB;
    }
    if (bt && !bt_was_connected) {
        newest = OUTPUT_BLUETOOTH;
    }
    usb_was_mounted = usb;
    bt_was_connected = bt;
    route();
    host_link_refresh();
    phone_link_send_status();
}

static struct ble_npl_event changed_event;
static bool changed_event_ready;

static void on_changed_event(struct ble_npl_event *ev)
{
    relay_changed();
}

void relay_changed_async(void)
{
    if (!changed_event_ready) {
        return; // Bluetooth isn't up yet; it reports once it is
    }
    ble_npl_eventq_put(nimble_port_get_dflt_eventq(), &changed_event);
}

void relay_init_events(void)
{
    ble_npl_event_init(&changed_event, on_changed_event, NULL);
    changed_event_ready = true;
}

size_t relay_status(uint8_t *buf, size_t max)
{
    if (max < 13) {
        return 0;
    }
    uint8_t flags = 0;
    if (usb_hid_mounted()) {
        flags |= 1;
    }
    if (host_link_connected()) {
        flags |= 2;
    }
    if (host_link_pairing_open()) {
        flags |= 4;
    }
    if (host_link_has_devices()) {
        flags |= 8;
    }
    char name[32] = { 0 };
    buf[0] = 0x01; // status
    buf[1] = 1;    // protocol version
    buf[2] = TWIDDLE_FW_MAJOR;
    buf[3] = TWIDDLE_FW_MINOR;
    buf[4] = flags;
    buf[5] = preference;
    buf[6] = relay_output();
    memset(buf + 7, 0, 6);
    if (host_link_connected()) {
        host_link_peer(buf + 7, name, sizeof name);
    }
    size_t len = 13;
    size_t name_len = strnlen(name, sizeof name);
    if (name_len > max - len) {
        name_len = max - len;
    }
    memcpy(buf + len, name, name_len);
    return len + name_len;
}
