// USB side: an ordinary wired keyboard and mouse.
//
// Interface 0 is a boot-protocol keyboard, so it also works in BIOS/UEFI
// setup screens. Interface 1 carries the mouse, media keys and system keys
// with the same layout and report IDs as Twiddle's Bluetooth report map, so
// reports from the phone pass through byte for byte.

#include <string.h>

#include "esp_log.h"
#include "esp_mac.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "freertos/task.h"
#include "tinyusb.h"
#include "tinyusb_default_config.h"
#include "class/hid/hid_device.h"

#include "dongle.h"

static const char *TAG = "usb";

enum { ITF_KEYBOARD, ITF_OTHER, ITF_COUNT };
enum { EP_KEYBOARD = 0x81, EP_OTHER = 0x82 };

// pid.codes open-source vendor ID; the same IDs Twiddle reports over Bluetooth.
#define USB_VID 0x1209
#define USB_PID 0x0007

static const uint8_t keyboard_report_desc[] = {
    TUD_HID_REPORT_DESC_KEYBOARD(),
};

// Mouse (ID 2), consumer (ID 3) and system (ID 4) collections, copied from
// HIDKit's ReportDescriptor so the phone's reports fit unchanged. The
// Bluetooth output uses them too.
const uint8_t usb_hid_other_report_desc[] = {
    // Mouse: 5 buttons, 16-bit relative X/Y, wheel, horizontal pan
    0x05, 0x01, 0x09, 0x02, 0xA1, 0x01, 0x85, REPORT_MOUSE,
    0x09, 0x01, 0xA1, 0x00,
    0x05, 0x09, 0x19, 0x01, 0x29, 0x05, 0x15, 0x00, 0x25, 0x01,
    0x95, 0x05, 0x75, 0x01, 0x81, 0x02,
    0x95, 0x01, 0x75, 0x03, 0x81, 0x01,
    0x05, 0x01, 0x09, 0x30, 0x09, 0x31,
    0x16, 0x01, 0x80, 0x26, 0xFF, 0x7F, 0x75, 0x10, 0x95, 0x02, 0x81, 0x06,
    0x09, 0x38, 0x15, 0x81, 0x25, 0x7F, 0x75, 0x08, 0x95, 0x01, 0x81, 0x06,
    0x05, 0x0C, 0x0A, 0x38, 0x02, 0x15, 0x81, 0x25, 0x7F, 0x75, 0x08, 0x95, 0x01, 0x81, 0x06,
    0xC0, 0xC0,
    // Consumer: one 16-bit usage
    0x05, 0x0C, 0x09, 0x01, 0xA1, 0x01, 0x85, REPORT_CONSUMER,
    0x15, 0x00, 0x26, 0xFF, 0x03, 0x19, 0x00, 0x2A, 0xFF, 0x03,
    0x75, 0x10, 0x95, 0x01, 0x81, 0x00,
    0xC0,
    // System control: power down, sleep, wake up
    0x05, 0x01, 0x09, 0x80, 0xA1, 0x01, 0x85, REPORT_SYSTEM,
    0x19, 0x81, 0x29, 0x83, 0x15, 0x00, 0x25, 0x01,
    0x75, 0x01, 0x95, 0x03, 0x81, 0x02,
    0x95, 0x05, 0x81, 0x01,
    0xC0,
};
const size_t usb_hid_other_report_desc_len = sizeof usb_hid_other_report_desc;

#define CONFIG_TOTAL_LEN (TUD_CONFIG_DESC_LEN + ITF_COUNT * TUD_HID_DESC_LEN)

static const uint8_t config_desc[] = {
    TUD_CONFIG_DESCRIPTOR(1, ITF_COUNT, 0, CONFIG_TOTAL_LEN, TUSB_DESC_CONFIG_ATT_REMOTE_WAKEUP, 100),
    TUD_HID_DESCRIPTOR(ITF_KEYBOARD, 4, HID_ITF_PROTOCOL_KEYBOARD, sizeof keyboard_report_desc,
                       EP_KEYBOARD, 8, 1),
    TUD_HID_DESCRIPTOR(ITF_OTHER, 5, HID_ITF_PROTOCOL_NONE, sizeof usb_hid_other_report_desc,
                       EP_OTHER, 16, 1),
};

static const tusb_desc_device_t device_desc = {
    .bLength = sizeof(tusb_desc_device_t),
    .bDescriptorType = TUSB_DESC_DEVICE,
    .bcdUSB = 0x0200,
    .bDeviceClass = 0,
    .bDeviceSubClass = 0,
    .bDeviceProtocol = 0,
    .bMaxPacketSize0 = CFG_TUD_ENDPOINT0_SIZE,
    .idVendor = USB_VID,
    .idProduct = USB_PID,
    .bcdDevice = 0x0100,
    .iManufacturer = 1,
    .iProduct = 2,
    .iSerialNumber = 3,
    .bNumConfigurations = 1,
};

static char serial[13];
static const char *strings[] = {
    (const char[]){ 0x09, 0x04 }, // English
    "Twiddle",
    "Twiddle USB",
    serial,
    "Twiddle Keyboard",
    "Twiddle Mouse",
};

// Reports from the Bluetooth task wait here until their endpoint is free.
typedef struct {
    uint8_t itf;
    uint8_t report_id; // 0 on the keyboard interface (boot layout has no ID)
    uint8_t len;
    uint8_t data[8];
} pending_t;

static QueueHandle_t queue;
static TaskHandle_t sender;

void usb_hid_send(uint8_t report_id, const uint8_t *data, size_t len)
{
    pending_t p = { 0 };
    switch (report_id) {
    case REPORT_KEYBOARD:
        p.itf = ITF_KEYBOARD;
        p.report_id = 0;
        p.len = 8;
        break;
    case REPORT_MOUSE:
        p.len = 7;
        break;
    case REPORT_CONSUMER:
        p.len = 2;
        break;
    case REPORT_SYSTEM:
        p.len = 1;
        break;
    default:
        return; // not one of ours
    }
    if (report_id != REPORT_KEYBOARD) {
        p.itf = ITF_OTHER;
        p.report_id = report_id;
    }
    memcpy(p.data, data, len < p.len ? len : p.len);
    if (xQueueSend(queue, &p, 0) != pdTRUE) {
        ESP_LOGW(TAG, "USB queue full; dropped a report");
    }
}

void usb_hid_release_all(void)
{
    static const uint8_t zeros[8] = { 0 };
    usb_hid_send(REPORT_KEYBOARD, zeros, 8);
    usb_hid_send(REPORT_MOUSE, zeros, 7);
    usb_hid_send(REPORT_CONSUMER, zeros, 2);
    usb_hid_send(REPORT_SYSTEM, zeros, 1);
}

bool usb_hid_mounted(void)
{
    return tud_mounted();
}

static void sender_task(void *arg)
{
    pending_t p;
    for (;;) {
        xQueueReceive(queue, &p, portMAX_DELAY);
        if (!tud_mounted()) {
            continue;
        }
        if (tud_suspended()) {
            // Key press or click while the computer sleeps: wake it.
            tud_remote_wakeup();
            continue;
        }
        for (int tries = 0; !tud_hid_n_ready(p.itf) && tries < 20; tries++) {
            ulTaskNotifyTake(pdTRUE, pdMS_TO_TICKS(2));
        }
        if (!tud_hid_n_report(p.itf, p.report_id, p.data, p.len)) {
            ESP_LOGW(TAG, "USB busy; dropped a report");
        }
    }
}

void usb_hid_start(void)
{
    uint8_t mac[6];
    esp_read_mac(mac, ESP_MAC_WIFI_STA);
    snprintf(serial, sizeof serial, "%02X%02X%02X%02X%02X%02X",
             mac[0], mac[1], mac[2], mac[3], mac[4], mac[5]);

    queue = xQueueCreate(64, sizeof(pending_t));
    xTaskCreate(sender_task, "usb_send", 3072, NULL, 6, &sender);

    tinyusb_config_t config = TINYUSB_DEFAULT_CONFIG();
    config.descriptor.device = &device_desc;
    config.descriptor.string = strings;
    config.descriptor.string_count = sizeof strings / sizeof strings[0];
    config.descriptor.full_speed_config = config_desc;
    ESP_ERROR_CHECK(tinyusb_driver_install(&config));
    ESP_LOGI(TAG, "USB keyboard and mouse started");
}

// MARK: - TinyUSB callbacks

uint8_t const *tud_hid_descriptor_report_cb(uint8_t instance)
{
    return instance == ITF_KEYBOARD ? keyboard_report_desc : usb_hid_other_report_desc;
}

uint16_t tud_hid_get_report_cb(uint8_t instance, uint8_t report_id, hid_report_type_t report_type,
                               uint8_t *buffer, uint16_t reqlen)
{
    return 0;
}

void tud_hid_set_report_cb(uint8_t instance, uint8_t report_id, hid_report_type_t report_type,
                           uint8_t const *buffer, uint16_t bufsize)
{
    // Caps lock and other keyboard LEDs from the computer.
    if (instance == ITF_KEYBOARD && report_type == HID_REPORT_TYPE_OUTPUT && bufsize >= 1
        && relay_output() == OUTPUT_USB) {
        phone_link_set_leds(buffer[0]);
    }
}

void tud_hid_report_complete_cb(uint8_t instance, uint8_t const *report, uint16_t len)
{
    if (sender) {
        xTaskNotifyGive(sender);
    }
}
