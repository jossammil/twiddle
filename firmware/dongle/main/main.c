// Twiddle USB dongle for ESP32-S3.
//
// Connects to the Twiddle app on an iPhone the same way a computer does:
// over Bluetooth LE, as a HID-over-GATT host. Every input report the phone
// sends is passed on, unchanged, to a USB keyboard and mouse, so the
// computer (or TV) sees an ordinary wired keyboard and mouse; or to a
// Bluetooth keyboard and mouse, "Twiddle Relay", for devices that won't pair
// with an iPhone (Meta Quest, Google TV).

#include "esp_log.h"
#include "nvs_flash.h"

#include "dongle.h"

void app_main(void)
{
    esp_err_t err = nvs_flash_init();
    if (err == ESP_ERR_NVS_NO_FREE_PAGES || err == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        ESP_ERROR_CHECK(nvs_flash_erase());
        err = nvs_flash_init();
    }
    ESP_ERROR_CHECK(err);

    status_start();
    usb_hid_start();
    phone_link_start();
    ESP_LOGI("twiddle", "Twiddle USB dongle running");
}
