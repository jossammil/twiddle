// Status LED and the button.
//
//   purple, slow blink  a Bluetooth device can pair ("Twiddle Relay")
//   red, slow blink     nothing to send to: no USB host and no Bluetooth device
//   blue, slow blink    looking for the phone
//   yellow, fast blink  connecting to or pairing with the phone
//   green               relaying input over USB
//   cyan                relaying input over Bluetooth
//   white flash         phone forgotten
//
// Press the BOOT button briefly to let a Bluetooth device pair (press again
// to stop). Hold it for 3 seconds to forget the paired phone.

#include "driver/gpio.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "led_strip.h"

#include "dongle.h"

static const char *TAG = "status";

#define BRIGHTNESS 24 // of 255; these LEDs are bright
#define HOLD_TO_FORGET_MS 3000
#define SHORT_PRESS_MS 800

static led_strip_handle_t strips[2];
static volatile link_status_t current = STATUS_SEARCHING;
static volatile int64_t flash_until;
static volatile uint8_t flash_rgb[3];

static void add_strip(int index, int gpio)
{
    if (gpio < 0) {
        return;
    }
    led_strip_config_t strip_config = {
        .strip_gpio_num = gpio,
        .max_leds = 1,
        .led_model = LED_MODEL_WS2812,
        .color_component_format = LED_STRIP_COLOR_COMPONENT_FMT_GRB,
    };
    led_strip_rmt_config_t rmt_config = {
        .clk_src = RMT_CLK_SRC_DEFAULT,
        .resolution_hz = 10 * 1000 * 1000,
    };
    if (led_strip_new_rmt_device(&strip_config, &rmt_config, &strips[index]) != ESP_OK) {
        ESP_LOGW(TAG, "No status LED on GPIO %d", gpio);
        strips[index] = NULL;
    }
}

static void show(uint8_t r, uint8_t g, uint8_t b)
{
    for (int i = 0; i < 2; i++) {
        if (strips[i]) {
            led_strip_set_pixel(strips[i], 0, r, g, b);
            led_strip_refresh(strips[i]);
        }
    }
}

static void status_task(void *arg)
{
    const int button = CONFIG_TWIDDLE_FORGET_GPIO;
    int64_t pressed_since = 0;
    bool forgot = false;
    bool was_mounted = false;
    uint8_t last[3] = { 1, 1, 1 };

    for (uint32_t tick = 0;; tick++) {
        int64_t now = esp_timer_get_time() / 1000;

        // Forget button (active low).
        if (button >= 0 && gpio_get_level(button) == 0) {
            if (pressed_since == 0) {
                pressed_since = now;
            } else if (!forgot && now - pressed_since >= HOLD_TO_FORGET_MS) {
                forgot = true;
                phone_link_forget();
                status_flash(BRIGHTNESS, BRIGHTNESS, BRIGHTNESS);
            }
        } else {
            if (pressed_since != 0 && !forgot && now - pressed_since < SHORT_PRESS_MS) {
                host_link_toggle_pairing_async();
            }
            pressed_since = 0;
            forgot = false;
        }

        // A computer or TV came or went: re-route, and tell the app.
        bool mounted = usb_hid_mounted();
        if (mounted != was_mounted) {
            was_mounted = mounted;
            relay_changed_async();
        }

        // Colour for this 50 ms tick.
        uint8_t rgb[3] = { 0, 0, 0 };
        bool slow_on = (tick / 10) % 2 == 0; // 0.5 s on, 0.5 s off
        bool fast_on = (tick / 3) % 2 == 0;
        if (now < flash_until) {
            rgb[0] = flash_rgb[0];
            rgb[1] = flash_rgb[1];
            rgb[2] = flash_rgb[2];
        } else if (host_link_pairing_open()) {
            rgb[0] = slow_on ? BRIGHTNESS * 2 / 3 : 0;
            rgb[2] = slow_on ? BRIGHTNESS : 0;
        } else if (relay_output() == OUTPUT_NONE) {
            rgb[0] = slow_on ? BRIGHTNESS : 0;
        } else {
            switch (current) {
            case STATUS_SEARCHING:
                rgb[2] = slow_on ? BRIGHTNESS : 0;
                break;
            case STATUS_CONNECTING:
                rgb[0] = fast_on ? BRIGHTNESS : 0;
                rgb[1] = fast_on ? BRIGHTNESS * 2 / 3 : 0;
                break;
            case STATUS_READY:
                rgb[1] = BRIGHTNESS / 2;
                if (relay_output() == OUTPUT_BLUETOOTH) {
                    rgb[2] = BRIGHTNESS / 2;
                }
                break;
            }
        }
        if (rgb[0] != last[0] || rgb[1] != last[1] || rgb[2] != last[2]) {
            show(rgb[0], rgb[1], rgb[2]);
            last[0] = rgb[0];
            last[1] = rgb[1];
            last[2] = rgb[2];
        }
        vTaskDelay(pdMS_TO_TICKS(50));
    }
}

void status_start(void)
{
    add_strip(0, CONFIG_TWIDDLE_LED_GPIO);
    if (CONFIG_TWIDDLE_LED_GPIO_ALT != CONFIG_TWIDDLE_LED_GPIO) {
        add_strip(1, CONFIG_TWIDDLE_LED_GPIO_ALT);
    }
    if (CONFIG_TWIDDLE_FORGET_GPIO >= 0) {
        gpio_config_t io = {
            .pin_bit_mask = 1ULL << CONFIG_TWIDDLE_FORGET_GPIO,
            .mode = GPIO_MODE_INPUT,
            .pull_up_en = GPIO_PULLUP_ENABLE,
        };
        gpio_config(&io);
    }
    xTaskCreate(status_task, "status", 3072, NULL, 2, NULL);
}

void status_set(link_status_t status)
{
    current = status;
}

void status_flash(uint8_t r, uint8_t g, uint8_t b)
{
    flash_rgb[0] = r;
    flash_rgb[1] = g;
    flash_rgb[2] = b;
    flash_until = esp_timer_get_time() / 1000 + 600;
}
