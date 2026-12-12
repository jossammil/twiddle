idf_component_register(
    SRCS "main.c" "phone_link.c" "host_link.c" "relay.c" "usb_hid.c" "status.c"
    INCLUDE_DIRS "."
    PRIV_REQUIRES bt nvs_flash esp_driver_gpio esp_timer
)
