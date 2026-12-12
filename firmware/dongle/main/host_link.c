// Bluetooth output: the dongle is also a Bluetooth keyboard and mouse,
// "Twiddle Relay", for devices that won't pair with an iPhone directly
// (Meta Quest, Google TV and other Android devices filter out phones).
//
// Unlike the iPhone, the dongle can advertise a keyboard Appearance, which is
// what those devices look for. It uses the same report map as the app, so
// reports from the phone pass through unchanged.
//
// Pairing is open while the button's short-press window (or the app's "Pair a
// Bluetooth Device") lasts, and on its own when nothing is paired yet and no
// USB host is connected (the dongle is on a charger). Paired devices can
// always reconnect.

#include <string.h>

#include "esp_log.h"
#include "nvs.h"

#include "nimble/nimble_port.h"
#include "host/ble_hs.h"
#include "services/gap/ble_svc_gap.h"

#include "dongle.h"

static const char *TAG = "relay-bt";

#define DEVICE_NAME "Twiddle Relay"
#define APPEARANCE_KEYBOARD 0x03C1
#define PAIRING_WINDOW_MS (2 * 60 * 1000)
#define MAX_HOSTS 6

enum {
    ARG_MANUFACTURER,
    ARG_PNP,
    ARG_BATTERY,
    ARG_INFO,
    ARG_MAP,
    ARG_CONTROL_POINT,
    ARG_PROTOCOL_MODE,
    ARG_INPUT_KEYBOARD,
    ARG_INPUT_MOUSE,
    ARG_INPUT_CONSUMER,
    ARG_INPUT_SYSTEM,
    ARG_OUTPUT_KEYBOARD,
};

// The keyboard collection of HIDKit's ReportDescriptor (report ID 1, with
// the LED output report); the rest is shared with the USB side.
static const uint8_t keyboard_report_desc[] = {
    0x05, 0x01, 0x09, 0x06, 0xA1, 0x01, 0x85, REPORT_KEYBOARD,
    0x05, 0x07, 0x19, 0xE0, 0x29, 0xE7, 0x15, 0x00, 0x25, 0x01,
    0x75, 0x01, 0x95, 0x08, 0x81, 0x02,
    0x95, 0x01, 0x75, 0x08, 0x81, 0x01,
    0x95, 0x05, 0x75, 0x01, 0x05, 0x08, 0x19, 0x01, 0x29, 0x05, 0x91, 0x02,
    0x95, 0x01, 0x75, 0x03, 0x91, 0x01,
    0x95, 0x06, 0x75, 0x08, 0x15, 0x00, 0x26, 0xFF, 0x00,
    0x05, 0x07, 0x19, 0x00, 0x2A, 0xFF, 0x00, 0x81, 0x00,
    0xC0,
};

static const uint8_t report_sizes[] = { 0, 8, 7, 2, 1 };

static uint16_t input_handles[5]; // by report ID
static uint16_t battery_handle;

static struct {
    uint16_t conn;
    bool ready;            // encrypted and accepted
    uint8_t leds;
    ble_addr_t peer;
    char name[32];
} host = { .conn = BLE_HS_CONN_HANDLE_NONE };

static ble_addr_t hosts[MAX_HOSTS]; // devices paired on this side, oldest first
static int host_count;
static bool window_open;
static uint8_t own_addr_type;
static bool synced;
static bool advertising_for_pairing;

static struct ble_npl_callout window_timer;
static struct ble_npl_callout retry_timer;
static struct ble_npl_event toggle_event;

static int gap_event(struct ble_gap_event *event, void *arg);
static void advertise(void);

// MARK: - Paired devices

static void load_hosts(void)
{
    nvs_handle_t nvs;
    host_count = 0;
    if (nvs_open("twiddle", NVS_READONLY, &nvs) != ESP_OK) {
        return;
    }
    size_t len = sizeof hosts;
    if (nvs_get_blob(nvs, "hosts", hosts, &len) == ESP_OK) {
        host_count = len / sizeof hosts[0];
    }
    nvs_close(nvs);
}

static void save_hosts(void)
{
    nvs_handle_t nvs;
    if (nvs_open("twiddle", NVS_READWRITE, &nvs) != ESP_OK) {
        return;
    }
    if (host_count > 0) {
        nvs_set_blob(nvs, "hosts", hosts, host_count * sizeof hosts[0]);
    } else {
        nvs_erase_key(nvs, "hosts");
    }
    nvs_commit(nvs);
    nvs_close(nvs);
}

bool host_link_owns_bond(const void *addr)
{
    for (int i = 0; i < host_count; i++) {
        if (ble_addr_cmp(&hosts[i], (const ble_addr_t *)addr) == 0) {
            return true;
        }
    }
    return false;
}

// Drops devices whose keys are gone (forgotten, or pushed out of the store).
static void prune_hosts(void)
{
    ble_addr_t bonded[CONFIG_BT_NIMBLE_MAX_BONDS];
    int bonded_count = 0;
    if (ble_store_util_bonded_peers(bonded, &bonded_count, CONFIG_BT_NIMBLE_MAX_BONDS) != 0) {
        return;
    }
    int kept = 0;
    for (int i = 0; i < host_count; i++) {
        for (int j = 0; j < bonded_count; j++) {
            if (ble_addr_cmp(&hosts[i], &bonded[j]) == 0) {
                hosts[kept++] = hosts[i];
                break;
            }
        }
    }
    if (kept != host_count) {
        host_count = kept;
        save_hosts();
    }
}

static void remember_host(const ble_addr_t *addr)
{
    if (host_link_owns_bond(addr)) {
        return;
    }
    if (host_count == MAX_HOSTS) {
        ble_store_util_delete_peer(&hosts[0]);
        memmove(&hosts[0], &hosts[1], (MAX_HOSTS - 1) * sizeof hosts[0]);
        host_count--;
    }
    hosts[host_count++] = *addr;
    save_hosts();
    prune_hosts();
}

// MARK: - State

bool host_link_connected(void)
{
    return host.conn != BLE_HS_CONN_HANDLE_NONE && host.ready;
}

bool host_link_pairing_open(void)
{
    return window_open || (host_count == 0 && !usb_hid_mounted());
}

bool host_link_has_devices(void)
{
    return host_count > 0;
}

void host_link_peer(uint8_t address[6], char *name, size_t name_len)
{
    memcpy(address, host.peer.val, 6);
    strlcpy(name, host.name, name_len);
}

// MARK: - Reports

void host_link_send(uint8_t report_id, const uint8_t *data, size_t len)
{
    if (!host_link_connected() || report_id < REPORT_KEYBOARD || report_id > REPORT_SYSTEM) {
        return;
    }
    uint8_t buf[8] = { 0 };
    size_t size = report_sizes[report_id];
    memcpy(buf, data, len < size ? len : size);
    struct os_mbuf *om = ble_hs_mbuf_from_flat(buf, size);
    if (!om) {
        ESP_LOGW(TAG, "Out of buffers; dropped a report");
        return;
    }
    int rc = ble_gatts_notify_custom(host.conn, input_handles[report_id], om);
    if (rc != 0) {
        ESP_LOGW(TAG, "Notify failed (%d)", rc);
    }
}

void host_link_release_all(void)
{
    static const uint8_t zeros[8] = { 0 };
    for (uint8_t id = REPORT_KEYBOARD; id <= REPORT_SYSTEM; id++) {
        host_link_send(id, zeros, sizeof zeros);
    }
}

// MARK: - GATT server

static int append(struct os_mbuf *om, const void *data, size_t len)
{
    return os_mbuf_append(om, data, len) == 0 ? 0 : BLE_ATT_ERR_INSUFFICIENT_RES;
}

static int access(uint16_t conn, uint16_t attr, struct ble_gatt_access_ctxt *ctxt, void *arg)
{
    int which = (int)(intptr_t)arg;
    bool reading = ctxt->op == BLE_GATT_ACCESS_OP_READ_CHR || ctxt->op == BLE_GATT_ACCESS_OP_READ_DSC;

    // The phone can see these services too (one GATT table serves both
    // links). Keep it from using the dongle as a keyboard.
    if (conn != BLE_HS_CONN_HANDLE_NONE && conn == phone_link_conn() && which >= ARG_INFO) {
        return reading ? BLE_ATT_ERR_READ_NOT_PERMITTED : BLE_ATT_ERR_WRITE_NOT_PERMITTED;
    }

    if (ctxt->op == BLE_GATT_ACCESS_OP_READ_DSC) {
        // Report Reference: report ID and type (1 input, 2 output).
        uint8_t ref[2] = { 0, 1 };
        switch (which) {
        case ARG_INPUT_KEYBOARD: ref[0] = REPORT_KEYBOARD; break;
        case ARG_INPUT_MOUSE: ref[0] = REPORT_MOUSE; break;
        case ARG_INPUT_CONSUMER: ref[0] = REPORT_CONSUMER; break;
        case ARG_INPUT_SYSTEM: ref[0] = REPORT_SYSTEM; break;
        case ARG_OUTPUT_KEYBOARD: ref[0] = REPORT_KEYBOARD; ref[1] = 2; break;
        default: return BLE_ATT_ERR_UNLIKELY;
        }
        return append(ctxt->om, ref, sizeof ref);
    }

    if (ctxt->op == BLE_GATT_ACCESS_OP_WRITE_CHR) {
        if (which == ARG_OUTPUT_KEYBOARD) {
            uint8_t leds;
            if (os_mbuf_copydata(ctxt->om, 0, 1, &leds) == 0) {
                host.leds = leds;
                if (relay_output() == OUTPUT_BLUETOOTH) {
                    phone_link_set_leds(leds);
                }
            }
        }
        // Protocol Mode and Control Point (suspend) need no action.
        return 0;
    }

    static const uint8_t zeros[8] = { 0 };
    switch (which) {
    case ARG_MANUFACTURER:
        return append(ctxt->om, "Twiddle", 7);
    case ARG_PNP: {
        // USB-IF vendor source, pid.codes VID 0x1209, PID 0x0007, version 1.1
        static const uint8_t pnp[] = { 0x02, 0x09, 0x12, 0x07, 0x00, 0x01, 0x01 };
        return append(ctxt->om, pnp, sizeof pnp);
    }
    case ARG_BATTERY: {
        static const uint8_t full = 100;
        return append(ctxt->om, &full, 1);
    }
    case ARG_INFO: {
        static const uint8_t info[] = { 0x11, 0x01, 0x00, 0x02 }; // HID 1.11, normally connectable
        return append(ctxt->om, info, sizeof info);
    }
    case ARG_MAP: {
        int rc = append(ctxt->om, keyboard_report_desc, sizeof keyboard_report_desc);
        return rc ? rc : append(ctxt->om, usb_hid_other_report_desc, usb_hid_other_report_desc_len);
    }
    case ARG_PROTOCOL_MODE: {
        static const uint8_t report_mode = 1;
        return append(ctxt->om, &report_mode, 1);
    }
    case ARG_INPUT_KEYBOARD: return append(ctxt->om, zeros, report_sizes[REPORT_KEYBOARD]);
    case ARG_INPUT_MOUSE: return append(ctxt->om, zeros, report_sizes[REPORT_MOUSE]);
    case ARG_INPUT_CONSUMER: return append(ctxt->om, zeros, report_sizes[REPORT_CONSUMER]);
    case ARG_INPUT_SYSTEM: return append(ctxt->om, zeros, report_sizes[REPORT_SYSTEM]);
    case ARG_OUTPUT_KEYBOARD: return append(ctxt->om, &host.leds, 1);
    default: return BLE_ATT_ERR_UNLIKELY;
    }
}

#define ENC_READ (BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_READ_ENC)

#define INPUT_REPORT(arg_, handle_)                                                         \
    {                                                                                       \
        .uuid = BLE_UUID16_DECLARE(0x2A4D),                                                 \
        .access_cb = access,                                                                \
        .arg = (void *)(arg_),                                                              \
        .flags = ENC_READ | BLE_GATT_CHR_F_NOTIFY,                                          \
        .val_handle = (handle_),                                                            \
        .descriptors = (struct ble_gatt_dsc_def[]){                                         \
            { .uuid = BLE_UUID16_DECLARE(0x2908), .att_flags = BLE_ATT_F_READ | BLE_ATT_F_READ_ENC, \
              .access_cb = access, .arg = (void *)(arg_) },                                 \
            { 0 },                                                                          \
        },                                                                                  \
    }

static const struct ble_gatt_svc_def services[] = {
    {
        .type = BLE_GATT_SVC_TYPE_PRIMARY,
        .uuid = BLE_UUID16_DECLARE(0x180A), // Device Information
        .characteristics = (struct ble_gatt_chr_def[]){
            { .uuid = BLE_UUID16_DECLARE(0x2A29), .access_cb = access, .arg = (void *)ARG_MANUFACTURER,
              .flags = BLE_GATT_CHR_F_READ },
            { .uuid = BLE_UUID16_DECLARE(0x2A50), .access_cb = access, .arg = (void *)ARG_PNP,
              .flags = BLE_GATT_CHR_F_READ },
            { 0 },
        },
    },
    {
        .type = BLE_GATT_SVC_TYPE_PRIMARY,
        .uuid = BLE_UUID16_DECLARE(0x180F), // Battery
        .characteristics = (struct ble_gatt_chr_def[]){
            { .uuid = BLE_UUID16_DECLARE(0x2A19), .access_cb = access, .arg = (void *)ARG_BATTERY,
              .flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_NOTIFY, .val_handle = &battery_handle },
            { 0 },
        },
    },
    {
        .type = BLE_GATT_SVC_TYPE_PRIMARY,
        .uuid = BLE_UUID16_DECLARE(0x1812), // HID
        .characteristics = (struct ble_gatt_chr_def[]){
            { .uuid = BLE_UUID16_DECLARE(0x2A4A), .access_cb = access, .arg = (void *)ARG_INFO, .flags = ENC_READ },
            { .uuid = BLE_UUID16_DECLARE(0x2A4B), .access_cb = access, .arg = (void *)ARG_MAP, .flags = ENC_READ },
            { .uuid = BLE_UUID16_DECLARE(0x2A4C), .access_cb = access, .arg = (void *)ARG_CONTROL_POINT,
              .flags = BLE_GATT_CHR_F_WRITE_NO_RSP | BLE_GATT_CHR_F_WRITE_ENC },
            { .uuid = BLE_UUID16_DECLARE(0x2A4E), .access_cb = access, .arg = (void *)ARG_PROTOCOL_MODE,
              .flags = ENC_READ | BLE_GATT_CHR_F_WRITE_NO_RSP | BLE_GATT_CHR_F_WRITE_ENC },
            INPUT_REPORT(ARG_INPUT_KEYBOARD, &input_handles[REPORT_KEYBOARD]),
            INPUT_REPORT(ARG_INPUT_MOUSE, &input_handles[REPORT_MOUSE]),
            INPUT_REPORT(ARG_INPUT_CONSUMER, &input_handles[REPORT_CONSUMER]),
            INPUT_REPORT(ARG_INPUT_SYSTEM, &input_handles[REPORT_SYSTEM]),
            {
                .uuid = BLE_UUID16_DECLARE(0x2A4D),
                .access_cb = access,
                .arg = (void *)ARG_OUTPUT_KEYBOARD,
                .flags = ENC_READ | BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_WRITE_NO_RSP | BLE_GATT_CHR_F_WRITE_ENC,
                .descriptors = (struct ble_gatt_dsc_def[]){
                    { .uuid = BLE_UUID16_DECLARE(0x2908), .att_flags = BLE_ATT_F_READ | BLE_ATT_F_READ_ENC,
                      .access_cb = access, .arg = (void *)ARG_OUTPUT_KEYBOARD },
                    { 0 },
                },
            },
            { 0 },
        },
    },
    { 0 },
};

// MARK: - Pairing window

static void close_window(struct ble_npl_event *ev)
{
    if (!window_open) {
        return;
    }
    window_open = false;
    ESP_LOGI(TAG, "Pairing closed");
    relay_changed();
}

void host_link_open_pairing(void)
{
    window_open = true;
    ble_npl_callout_reset(&window_timer, ble_npl_time_ms_to_ticks32(PAIRING_WINDOW_MS));
    ESP_LOGI(TAG, "Pairing open for 2 minutes: pick \"" DEVICE_NAME "\" in the device's Bluetooth settings");
    if (host.conn != BLE_HS_CONN_HANDLE_NONE) {
        // One device at a time: make room for the new one.
        ble_gap_terminate(host.conn, BLE_ERR_REM_USER_CONN_TERM);
    }
    relay_changed();
}

static void on_toggle(struct ble_npl_event *ev)
{
    if (window_open) {
        ble_npl_callout_stop(&window_timer);
        close_window(NULL);
    } else {
        host_link_open_pairing();
    }
}

void host_link_toggle_pairing_async(void)
{
    if (synced) {
        ble_npl_eventq_put(nimble_port_get_dflt_eventq(), &toggle_event);
    }
}

void host_link_forget(void)
{
    ESP_LOGI(TAG, "Forgetting %d paired device(s)", host_count);
    for (int i = 0; i < host_count; i++) {
        ble_store_util_delete_peer(&hosts[i]);
    }
    host_count = 0;
    save_hosts();
    if (host.conn != BLE_HS_CONN_HANDLE_NONE) {
        ble_gap_terminate(host.conn, BLE_ERR_REM_USER_CONN_TERM);
    }
    relay_changed();
}

// MARK: - Advertising

void host_link_refresh(void)
{
    advertise();
}

static void retry_advertising(struct ble_npl_event *ev)
{
    advertise();
}

static void advertise(void)
{
    if (!synced || host.conn != BLE_HS_CONN_HANDLE_NONE) {
        return;
    }
    bool pairing = host_link_pairing_open();
    if (!pairing && host_count == 0) {
        // Nothing paired and not pairing: stay quiet.
        if (ble_gap_adv_active()) {
            ble_gap_adv_stop();
        }
        return;
    }
    if (ble_gap_adv_active()) {
        if (advertising_for_pairing == pairing) {
            return;
        }
        ble_gap_adv_stop(); // pairing opened or closed: change how it advertises
    }
    advertising_for_pairing = pairing;

    // Listed in Bluetooth settings only while pairing; paired devices reconnect either way.
    struct ble_hs_adv_fields fields = { 0 };
    fields.flags = BLE_HS_ADV_F_BREDR_UNSUP | (pairing ? BLE_HS_ADV_F_DISC_GEN : 0);
    fields.appearance = APPEARANCE_KEYBOARD;
    fields.appearance_is_present = 1;
    static const ble_uuid16_t hid = BLE_UUID16_INIT(0x1812);
    fields.uuids16 = &hid;
    fields.num_uuids16 = 1;
    fields.uuids16_is_complete = 1;
    fields.name = (const uint8_t *)DEVICE_NAME;
    fields.name_len = strlen(DEVICE_NAME);
    fields.name_is_complete = 1;
    int rc = ble_gap_adv_set_fields(&fields);
    if (rc != 0) {
        ESP_LOGE(TAG, "Advertising data rejected (%d)", rc);
        return;
    }

    struct ble_gap_adv_params params = {
        .conn_mode = BLE_GAP_CONN_MODE_UND,
        .disc_mode = pairing ? BLE_GAP_DISC_MODE_GEN : BLE_GAP_DISC_MODE_NON,
        .itvl_min = BLE_GAP_ADV_ITVL_MS(pairing ? 40 : 100),
        .itvl_max = BLE_GAP_ADV_ITVL_MS(pairing ? 60 : 150),
    };
    rc = ble_gap_adv_start(own_addr_type, NULL, BLE_HS_FOREVER, &params, gap_event, NULL);
    if (rc != 0 && rc != BLE_HS_EALREADY) {
        ESP_LOGW(TAG, "Advertising failed (%d); retrying", rc);
        ble_npl_callout_reset(&retry_timer, ble_npl_time_ms_to_ticks32(2000));
    }
}

// MARK: - GAP events

static void on_name(uint16_t conn, const struct ble_gatt_error *error, struct ble_gatt_attr *attr)
{
    if (error->status == 0 && attr && conn == host.conn) {
        uint16_t len = OS_MBUF_PKTLEN(attr->om);
        if (len > sizeof host.name - 1) {
            len = sizeof host.name - 1;
        }
        os_mbuf_copydata(attr->om, 0, len, host.name);
        host.name[len] = 0;
        ESP_LOGI(TAG, "Connected to \"%s\"", host.name);
        relay_changed();
    }
}

static int on_name_read(uint16_t conn, const struct ble_gatt_error *error, struct ble_gatt_attr *attr, void *arg)
{
    on_name(conn, error, attr);
    return 0;
}

static void accept(uint16_t conn)
{
    struct ble_gap_conn_desc desc;
    if (ble_gap_conn_find(conn, &desc) != 0) {
        return;
    }
    bool known = host_link_owns_bond(&desc.peer_id_addr);
    if (!known) {
        if (!host_link_pairing_open()) {
            ESP_LOGW(TAG, "A device that isn't paired tried to pair while pairing is closed; refusing");
            ble_store_util_delete_peer(&desc.peer_id_addr);
            ble_gap_terminate(conn, BLE_ERR_AUTH_FAIL);
            return;
        }
        remember_host(&desc.peer_id_addr);
        if (window_open) {
            ble_npl_callout_stop(&window_timer);
            window_open = false;
        }
        ESP_LOGI(TAG, "Paired a new device");
    }
    host.ready = true;
    host.peer = desc.peer_id_addr;
    // HID wants a short interval; the device has the final say.
    struct ble_gap_upd_params params = {
        .itvl_min = 6, .itvl_max = 12, .latency = 0, .supervision_timeout = 300,
    };
    ble_gap_update_params(conn, &params);
    ble_gattc_read_by_uuid(conn, 1, 0xFFFF, BLE_UUID16_DECLARE(BLE_SVC_GAP_CHR_UUID16_DEVICE_NAME),
                           on_name_read, NULL);
    relay_changed();
}

static int gap_event(struct ble_gap_event *event, void *arg)
{
    switch (event->type) {
    case BLE_GAP_EVENT_CONNECT:
        if (event->connect.status != 0) {
            advertise();
            return 0;
        }
        if (host.conn != BLE_HS_CONN_HANDLE_NONE) {
            ble_gap_terminate(event->connect.conn_handle, BLE_ERR_CONN_LIMIT);
            return 0;
        }
        memset(&host, 0, sizeof host);
        host.conn = event->connect.conn_handle;
        ESP_LOGI(TAG, "Device connected; securing the link");
        ble_gap_security_initiate(host.conn);
        return 0;

    case BLE_GAP_EVENT_ENC_CHANGE:
        if (event->enc_change.conn_handle != host.conn) {
            return 0;
        }
        if (event->enc_change.status != 0) {
            ESP_LOGW(TAG, "Pairing failed (%d)", event->enc_change.status);
            ble_gap_terminate(host.conn, BLE_ERR_REM_USER_CONN_TERM);
            return 0;
        }
        accept(host.conn);
        return 0;

    case BLE_GAP_EVENT_SUBSCRIBE:
        if (event->subscribe.conn_handle == host.conn && host.ready) {
            // The device's identity address is certain by now; keep that one.
            struct ble_gap_conn_desc desc;
            if (ble_gap_conn_find(host.conn, &desc) == 0 && !host_link_owns_bond(&desc.peer_id_addr)) {
                remember_host(&desc.peer_id_addr);
                host.peer = desc.peer_id_addr;
            }
        }
        return 0;

    case BLE_GAP_EVENT_REPEAT_PAIRING: {
        // The device forgot the dongle but the dongle still has its old keys.
        struct ble_gap_conn_desc desc;
        if (ble_gap_conn_find(event->repeat_pairing.conn_handle, &desc) == 0) {
            ble_store_util_delete_peer(&desc.peer_id_addr);
        }
        return BLE_GAP_REPEAT_PAIRING_RETRY;
    }

    case BLE_GAP_EVENT_DISCONNECT:
        if (event->disconnect.conn.conn_handle == host.conn) {
            ESP_LOGI(TAG, "Device disconnected (reason 0x%x)", event->disconnect.reason);
            memset(&host, 0, sizeof host);
            host.conn = BLE_HS_CONN_HANDLE_NONE;
            relay_changed();
        }
        advertise();
        return 0;

    case BLE_GAP_EVENT_ADV_COMPLETE:
        advertise();
        return 0;

    case BLE_GAP_EVENT_CONN_UPDATE: {
        struct ble_gap_conn_desc desc;
        if (ble_gap_conn_find(event->conn_update.conn_handle, &desc) == 0) {
            ESP_LOGI(TAG, "Interval %.2f ms", desc.conn_itvl * 1.25);
        }
        return 0;
    }

    default:
        return 0;
    }
}

// MARK: - Start-up

void host_link_register(void)
{
    load_hosts();
    ble_npl_callout_init(&window_timer, nimble_port_get_dflt_eventq(), close_window, NULL);
    ble_npl_callout_init(&retry_timer, nimble_port_get_dflt_eventq(), retry_advertising, NULL);
    ble_npl_event_init(&toggle_event, on_toggle, NULL);

    ble_svc_gap_device_name_set(DEVICE_NAME);
    ble_svc_gap_device_appearance_set(APPEARANCE_KEYBOARD);
    int rc = ble_gatts_count_cfg(services);
    if (rc == 0) {
        rc = ble_gatts_add_svcs(services);
    }
    if (rc != 0) {
        ESP_LOGE(TAG, "Couldn't register the keyboard/mouse services (%d)", rc);
    }
}

void host_link_on_sync(void)
{
    ble_hs_id_infer_auto(0, &own_addr_type);
    synced = true;
    prune_hosts();
    advertise();
}
