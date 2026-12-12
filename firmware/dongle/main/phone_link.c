// Bluetooth side: find the phone running Twiddle, bond with it, and
// subscribe to its HID input reports, the way a computer would. Reports go
// on to USB or to the Bluetooth output (relay.c).
//
// The app also offers a "Twiddle Control" characteristic. The dongle
// subscribes to it before the reports, so the app knows it's a dongle, and
// writes its status there; the app sends commands back (HIDKit DongleProtocol).
//
// Which phone: before any phone is paired, the first Twiddle advertiser
// close to the dongle. After pairing, only a phone advertising the same name.
// (iPhones change their Bluetooth address every few minutes, so the name is
// the steadiest thing to recognise them by; the bond itself is resolved from
// the phone's identity key.)

#include <string.h>

#include "esp_log.h"
#include "nvs.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"

#include "nimble/nimble_port.h"
#include "nimble/nimble_port_freertos.h"
#include "host/ble_hs.h"
#include "host/util/util.h"
#include "services/gap/ble_svc_gap.h"
#include "services/gatt/ble_svc_gatt.h"

#include "dongle.h"

void ble_store_config_init(void);

static const char *TAG = "phone";

// SIG-assigned 16-bit UUIDs. iOS registers them in their full 128-bit form,
// so every comparison accepts both spellings.
enum {
    UUID_HID_SERVICE = 0x1812,
    UUID_REPORT = 0x2A4D,
    UUID_REPORT_REFERENCE = 0x2908,
    UUID_CCCD = 0x2902,
};

enum { REPORT_TYPE_INPUT = 1, REPORT_TYPE_OUTPUT = 2 };

// Twiddle Control: 7E1D5A00-3C4B-4F6E-9A21-8B5C0D7E1F30 and …5A01…, least significant byte first.
static const ble_uuid128_t CONTROL_SERVICE = BLE_UUID128_INIT(
    0x30, 0x1F, 0x7E, 0x0D, 0x5C, 0x8B, 0x21, 0x9A, 0x6E, 0x4F, 0x4B, 0x3C, 0x00, 0x5A, 0x1D, 0x7E);
static const ble_uuid128_t CONTROL_CHR = BLE_UUID128_INIT(
    0x30, 0x1F, 0x7E, 0x0D, 0x5C, 0x8B, 0x21, 0x9A, 0x6E, 0x4F, 0x4B, 0x3C, 0x01, 0x5A, 0x1D, 0x7E);

enum {
    CMD_PREFER = 0x01,
    CMD_OPEN_PAIRING = 0x02,
    CMD_FORGET_BLUETOOTH = 0x03,
    CMD_STATUS = 0x04,
};

// Connection interval asked for, in 1.25 ms units: 7.5–15 ms. Apple allows
// HID accessories as low as 11.25 ms; the phone picks within this range.
#define CONN_ITVL_MIN 6
#define CONN_ITVL_MAX 12

#define MAX_CHRS 16
#define PHONE_NAME_MAX 32

typedef struct {
    uint16_t def_handle;
    uint16_t val_handle;
    uint16_t end_handle;
    uint16_t ref_handle;
    uint16_t cccd_handle;
    bool is_report;
    uint8_t report_id;
    uint8_t report_type;
} chr_t;

static struct {
    uint16_t conn;
    uint16_t svc_start, svc_end;
    chr_t chrs[MAX_CHRS];
    int chr_count;
    int step; // index into chrs while walking descriptors, references, subscriptions
    uint16_t output_handle;
    uint16_t ctl_start, ctl_end; // Twiddle Control service
    uint16_t ctl_handle;         // its characteristic's value
    uint16_t ctl_cccd;
    bool ctl_ready;
    bool status_in_flight; // a status write is waiting for the app's reply
    bool status_dirty;     // and another is due after it
    bool ready;
    bool retried_pairing;
    char name[PHONE_NAME_MAX]; // advertised name of the phone being connected
} s = { .conn = BLE_HS_CONN_HANDLE_NONE };

static uint8_t own_addr_type;
static char saved_name[PHONE_NAME_MAX]; // the paired phone's name; empty = none yet

// Advertisers seen recently: iOS may put the name and the service list in
// separate packets (advertisement and scan response).
#define SEEN_MAX 8
static struct {
    ble_addr_t addr;
    bool hid;
    char name[PHONE_NAME_MAX];
} seen[SEEN_MAX];
static int seen_next;

static int gap_event(struct ble_gap_event *event, void *arg);
static void start_scan(void);
static void walk_descriptors(void);
static void read_references(void);
static void subscribe_inputs(void);
static void discover_hid(void);
static void discover_control(void);

// MARK: - Saved phone

static void load_saved_name(void)
{
    nvs_handle_t nvs;
    saved_name[0] = 0;
    if (nvs_open("twiddle", NVS_READONLY, &nvs) != ESP_OK) {
        return;
    }
    size_t len = sizeof saved_name;
    if (nvs_get_str(nvs, "phone", saved_name, &len) != ESP_OK) {
        saved_name[0] = 0;
    }
    nvs_close(nvs);
}

static void store_saved_name(const char *name)
{
    nvs_handle_t nvs;
    if (nvs_open("twiddle", NVS_READWRITE, &nvs) != ESP_OK) {
        return;
    }
    if (name && name[0]) {
        nvs_set_str(nvs, "phone", name);
    } else {
        nvs_erase_key(nvs, "phone");
    }
    nvs_commit(nvs);
    nvs_close(nvs);
    strlcpy(saved_name, name ? name : "", sizeof saved_name);
}

// MARK: - Helpers

static bool uuid_is(const ble_uuid_t *uuid, uint16_t short_id)
{
    if (uuid->type == BLE_UUID_TYPE_16) {
        return BLE_UUID16(uuid)->value == short_id;
    }
    if (uuid->type == BLE_UUID_TYPE_128) {
        // 0000xxxx-0000-1000-8000-00805F9B34FB, stored little-endian.
        static const uint8_t base[12] = {
            0xFB, 0x34, 0x9B, 0x5F, 0x80, 0x00, 0x00, 0x80, 0x00, 0x10, 0x00, 0x00,
        };
        const uint8_t *v = BLE_UUID128(uuid)->value;
        return memcmp(v, base, sizeof base) == 0 && v[12] == (short_id & 0xFF) &&
               v[13] == (short_id >> 8) && v[14] == 0 && v[15] == 0;
    }
    return false;
}

static void fail(const char *why, int rc)
{
    ESP_LOGW(TAG, "%s (error %d); disconnecting", why, rc);
    if (s.conn != BLE_HS_CONN_HANDLE_NONE) {
        ble_gap_terminate(s.conn, BLE_ERR_REM_USER_CONN_TERM);
    }
}

static void reset_link(void)
{
    uint16_t conn = s.conn;
    memset(&s, 0, sizeof s);
    s.conn = conn;
}

// MARK: - Scanning

static void consider(const ble_addr_t *addr, int8_t rssi, const uint8_t *data, uint8_t len)
{
    struct ble_hs_adv_fields fields;
    if (ble_hs_adv_parse_fields(&fields, data, len) != 0) {
        return;
    }

    int slot = -1;
    for (int i = 0; i < SEEN_MAX; i++) {
        if (ble_addr_cmp(&seen[i].addr, addr) == 0) {
            slot = i;
            break;
        }
    }
    if (slot < 0) {
        slot = seen_next;
        seen_next = (seen_next + 1) % SEEN_MAX;
        memset(&seen[slot], 0, sizeof seen[slot]);
        seen[slot].addr = *addr;
    }

    for (int i = 0; i < fields.num_uuids16; i++) {
        if (uuid_is(&fields.uuids16[i].u, UUID_HID_SERVICE)) {
            seen[slot].hid = true;
        }
    }
    for (int i = 0; i < fields.num_uuids128; i++) {
        if (uuid_is(&fields.uuids128[i].u, UUID_HID_SERVICE)) {
            seen[slot].hid = true;
        }
    }
    if (fields.name && fields.name_len > 0) {
        size_t n = fields.name_len < PHONE_NAME_MAX - 1 ? fields.name_len : PHONE_NAME_MAX - 1;
        memcpy(seen[slot].name, fields.name, n);
        seen[slot].name[n] = 0;
    }

    if (!seen[slot].hid || !seen[slot].name[0]) {
        return;
    }
    if (saved_name[0]) {
        if (strcmp(seen[slot].name, saved_name) != 0) {
            return;
        }
    } else if (rssi < CONFIG_TWIDDLE_FIRST_PAIR_RSSI) {
        return;
    }

    ESP_LOGI(TAG, "Found \"%s\" (%d dBm); connecting", seen[slot].name, rssi);
    if (ble_gap_disc_cancel() != 0 && ble_gap_disc_active()) {
        return;
    }
    strlcpy(s.name, seen[slot].name, sizeof s.name);
    struct ble_gap_conn_params params = {
        .scan_itvl = 0x10,
        .scan_window = 0x10,
        .itvl_min = CONN_ITVL_MIN,
        .itvl_max = CONN_ITVL_MAX,
        .latency = 0,
        .supervision_timeout = 400, // 4 s
        .min_ce_len = 0,
        .max_ce_len = 0,
    };
    int rc = ble_gap_connect(own_addr_type, addr, 5000, &params, gap_event, NULL);
    if (rc != 0) {
        ESP_LOGW(TAG, "Connect failed (%d)", rc);
        start_scan();
        return;
    }
    status_set(STATUS_CONNECTING);
}

static void start_scan(void)
{
    if (s.conn != BLE_HS_CONN_HANDLE_NONE || ble_gap_disc_active() || ble_gap_conn_active()) {
        return;
    }
    memset(seen, 0, sizeof seen);
    struct ble_gap_disc_params params = {
        .itvl = 0x60,   // 60 ms
        .window = 0x30, // 30 ms
        .filter_policy = BLE_HCI_SCAN_FILT_NO_WL,
        .limited = 0,
        .passive = 0, // active: the name may be in the scan response
        .filter_duplicates = 0,
    };
    int rc = ble_gap_disc(own_addr_type, BLE_HS_FOREVER, &params, gap_event, NULL);
    if (rc != 0) {
        ESP_LOGE(TAG, "Scan failed (%d)", rc);
        return;
    }
    status_set(STATUS_SEARCHING);
    if (saved_name[0]) {
        ESP_LOGI(TAG, "Looking for \"%s\"", saved_name);
    } else {
        ESP_LOGI(TAG, "Looking for a phone running Twiddle nearby");
    }
}

// MARK: - Discovery
//
// HID service → its characteristics → each Report's descriptors (Report
// Reference, CCCD) → read each reference → subscribe to the inputs.

static int on_subscribed(uint16_t conn, const struct ble_gatt_error *error,
                         struct ble_gatt_attr *attr, void *arg)
{
    if (error->status != 0) {
        fail("Couldn't subscribe to a report", error->status);
        return 0;
    }
    s.step++;
    subscribe_inputs();
    return 0;
}

static void subscribe_inputs(void)
{
    for (; s.step < s.chr_count; s.step++) {
        chr_t *c = &s.chrs[s.step];
        if (c->is_report && c->report_type == REPORT_TYPE_INPUT && c->cccd_handle) {
            static const uint8_t notify_on[2] = { 1, 0 };
            int rc = ble_gattc_write_flat(s.conn, c->cccd_handle, notify_on, sizeof notify_on,
                                          on_subscribed, NULL);
            if (rc != 0) {
                fail("Subscribe request failed", rc);
            }
            return;
        }
    }

    int inputs = 0;
    for (int i = 0; i < s.chr_count; i++) {
        if (s.chrs[i].is_report && s.chrs[i].report_type == REPORT_TYPE_INPUT) {
            inputs++;
        }
    }
    if (inputs == 0) {
        fail("The phone offered no input reports", 0);
        return;
    }
    s.ready = true;
    status_set(STATUS_READY);
    phone_link_send_status();
    if (strcmp(saved_name, s.name) != 0) {
        store_saved_name(s.name);
    }
    ESP_LOGI(TAG, "Ready: relaying %d reports from \"%s\"", inputs, s.name);
}

static int on_reference(uint16_t conn, const struct ble_gatt_error *error,
                        struct ble_gatt_attr *attr, void *arg)
{
    if (error->status != 0) {
        fail("Couldn't read a report reference", error->status);
        return 0;
    }
    chr_t *c = &s.chrs[s.step];
    uint8_t ref[2] = { 0, 0 };
    if (attr && os_mbuf_copydata(attr->om, 0, sizeof ref, ref) == 0) {
        c->report_id = ref[0];
        c->report_type = ref[1];
        if (c->report_type == REPORT_TYPE_OUTPUT && c->report_id == REPORT_KEYBOARD) {
            s.output_handle = c->val_handle;
        }
    }
    s.step++;
    read_references();
    return 0;
}

static void read_references(void)
{
    for (; s.step < s.chr_count; s.step++) {
        chr_t *c = &s.chrs[s.step];
        if (c->is_report && c->ref_handle) {
            int rc = ble_gattc_read(s.conn, c->ref_handle, on_reference, NULL);
            if (rc != 0) {
                fail("Read request failed", rc);
            }
            return;
        }
    }
    s.step = 0;
    subscribe_inputs();
}

static int on_descriptor(uint16_t conn, const struct ble_gatt_error *error,
                         uint16_t chr_val_handle, const struct ble_gatt_dsc *dsc, void *arg)
{
    chr_t *c = &s.chrs[s.step];
    if (error->status == 0) {
        if (uuid_is(&dsc->uuid.u, UUID_REPORT_REFERENCE)) {
            c->ref_handle = dsc->handle;
        } else if (uuid_is(&dsc->uuid.u, UUID_CCCD)) {
            c->cccd_handle = dsc->handle;
        }
        return 0;
    }
    if (error->status != BLE_HS_EDONE) {
        fail("Descriptor discovery failed", error->status);
        return 0;
    }
    s.step++;
    walk_descriptors();
    return 0;
}

static void walk_descriptors(void)
{
    for (; s.step < s.chr_count; s.step++) {
        chr_t *c = &s.chrs[s.step];
        if (c->is_report && c->end_handle > c->val_handle) {
            int rc = ble_gattc_disc_all_dscs(s.conn, c->val_handle, c->end_handle, on_descriptor, NULL);
            if (rc != 0) {
                fail("Descriptor request failed", rc);
            }
            return;
        }
    }
    s.step = 0;
    read_references();
}

static int on_characteristic(uint16_t conn, const struct ble_gatt_error *error,
                             const struct ble_gatt_chr *chr, void *arg)
{
    if (error->status == 0) {
        if (s.chr_count < MAX_CHRS) {
            chr_t *c = &s.chrs[s.chr_count++];
            c->def_handle = chr->def_handle;
            c->val_handle = chr->val_handle;
            c->is_report = uuid_is(&chr->uuid.u, UUID_REPORT);
        }
        return 0;
    }
    if (error->status != BLE_HS_EDONE) {
        fail("Characteristic discovery failed", error->status);
        return 0;
    }
    // Each characteristic ends where the next one starts.
    for (int i = 0; i < s.chr_count; i++) {
        s.chrs[i].end_handle = i + 1 < s.chr_count ? s.chrs[i + 1].def_handle - 1 : s.svc_end;
    }
    s.step = 0;
    walk_descriptors();
    return 0;
}

// MARK: - Twiddle Control
//
// Optional: an older app has no control service, and the dongle then just
// relays (USB first, else Bluetooth). Any trouble here skips it.

#define FIRST_STATUS ((void *)1)

static size_t build_status(uint8_t *buf, size_t size)
{
    size_t max = ble_att_mtu(s.conn) - 3;
    return relay_status(buf, max < size ? max : size);
}

static int on_status_written(uint16_t conn, const struct ble_gatt_error *error,
                             struct ble_gatt_attr *attr, void *arg)
{
    s.status_in_flight = false;
    if (error->status != 0) {
        ESP_LOGW(TAG, "The app didn't take the status (error %d)", error->status);
    }
    if (arg == FIRST_STATUS) {
        discover_hid(); // the reports, now that the app knows this is a dongle
    }
    if (s.status_dirty) {
        s.status_dirty = false;
        phone_link_send_status();
    }
    return 0;
}

static int on_control_subscribed(uint16_t conn, const struct ble_gatt_error *error,
                                 struct ble_gatt_attr *attr, void *arg)
{
    if (error->status != 0) {
        ESP_LOGW(TAG, "Couldn't subscribe to the app's control channel (%d)", error->status);
        discover_hid();
        return 0;
    }
    s.ctl_ready = true;
    ESP_LOGI(TAG, "Talking to the app");
    // The first status goes as a write request, so the app has it (and the
    // dongle knows it does) before the reports are set up.
    uint8_t buf[48];
    size_t len = build_status(buf, sizeof buf);
    if (len > 0 && ble_gattc_write_flat(conn, s.ctl_handle, buf, len, on_status_written, FIRST_STATUS) == 0) {
        s.status_in_flight = true;
    } else {
        discover_hid();
    }
    return 0;
}

static int on_control_descriptor(uint16_t conn, const struct ble_gatt_error *error,
                                 uint16_t chr_val_handle, const struct ble_gatt_dsc *dsc, void *arg)
{
    if (error->status == 0) {
        if (uuid_is(&dsc->uuid.u, UUID_CCCD) && s.ctl_cccd == 0) {
            s.ctl_cccd = dsc->handle;
        }
        return 0;
    }
    static const uint8_t notify_on[2] = { 1, 0 };
    if (s.ctl_cccd == 0 ||
        ble_gattc_write_flat(conn, s.ctl_cccd, notify_on, sizeof notify_on, on_control_subscribed, NULL) != 0) {
        discover_hid();
    }
    return 0;
}

static int on_control_characteristic(uint16_t conn, const struct ble_gatt_error *error,
                                     const struct ble_gatt_chr *chr, void *arg)
{
    if (error->status == 0) {
        s.ctl_handle = chr->val_handle;
        return 0;
    }
    if (s.ctl_handle == 0 ||
        ble_gattc_disc_all_dscs(conn, s.ctl_handle, s.ctl_end, on_control_descriptor, NULL) != 0) {
        discover_hid();
    }
    return 0;
}

static void discover_control(void)
{
    if (s.ctl_start == 0 ||
        ble_gattc_disc_chrs_by_uuid(s.conn, s.ctl_start, s.ctl_end, &CONTROL_CHR.u,
                                    on_control_characteristic, NULL) != 0) {
        discover_hid();
    }
}

static void handle_command(const uint8_t *cmd, uint16_t len)
{
    if (len < 1) {
        return;
    }
    switch (cmd[0]) {
    case CMD_PREFER:
        if (len >= 2) {
            relay_prefer((relay_output_t)cmd[1]);
        }
        break;
    case CMD_OPEN_PAIRING:
        host_link_open_pairing();
        break;
    case CMD_FORGET_BLUETOOTH:
        host_link_forget();
        break;
    case CMD_STATUS:
        phone_link_send_status();
        break;
    default:
        break;
    }
}

void phone_link_send_status(void)
{
    if (!s.ctl_ready || s.conn == BLE_HS_CONN_HANDLE_NONE) {
        return;
    }
    if (s.status_in_flight) {
        s.status_dirty = true;
        return;
    }
    uint8_t buf[48];
    size_t len = build_status(buf, sizeof buf);
    if (len == 0) {
        return;
    }
    int rc;
    if (!s.ready) {
        // Still setting up, with other requests under way: send it unacknowledged.
        rc = ble_gattc_write_no_rsp_flat(s.conn, s.ctl_handle, buf, len);
    } else {
        rc = ble_gattc_write_flat(s.conn, s.ctl_handle, buf, len, on_status_written, NULL);
        s.status_in_flight = rc == 0;
    }
    if (rc != 0) {
        ESP_LOGW(TAG, "Couldn't send the status (%d)", rc);
    }
}

uint16_t phone_link_conn(void)
{
    return s.conn;
}

static int on_service(uint16_t conn, const struct ble_gatt_error *error,
                      const struct ble_gatt_svc *svc, void *arg)
{
    if (error->status == 0) {
        if (uuid_is(&svc->uuid.u, UUID_HID_SERVICE) && s.svc_start == 0) {
            s.svc_start = svc->start_handle;
            s.svc_end = svc->end_handle;
        } else if (ble_uuid_cmp(&svc->uuid.u, &CONTROL_SERVICE.u) == 0) {
            s.ctl_start = svc->start_handle;
            s.ctl_end = svc->end_handle;
        }
        return 0;
    }
    if (error->status != BLE_HS_EDONE) {
        fail("Service discovery failed", error->status);
        return 0;
    }
    if (s.svc_start == 0) {
        fail("The phone has no keyboard/mouse service; is Twiddle set to Bluetooth?", 0);
        return 0;
    }
    discover_control();
    return 0;
}

static void discover_hid(void)
{
    int rc = ble_gattc_disc_all_chrs(s.conn, s.svc_start, s.svc_end, on_characteristic, NULL);
    if (rc != 0) {
        fail("Characteristic request failed", rc);
    }
}

static void start_discovery(void)
{
    char name[PHONE_NAME_MAX];
    strlcpy(name, s.name, sizeof name);
    reset_link();
    strlcpy(s.name, name, sizeof s.name);
    int rc = ble_gattc_disc_all_svcs(s.conn, on_service, NULL);
    if (rc != 0) {
        fail("Service request failed", rc);
    }
}

// MARK: - GAP events

static void log_interval(uint16_t conn)
{
    struct ble_gap_conn_desc desc;
    if (ble_gap_conn_find(conn, &desc) == 0) {
        ESP_LOGI(TAG, "Link interval %.2f ms, latency %d", desc.conn_itvl * 1.25, desc.conn_latency);
    }
}

static int gap_event(struct ble_gap_event *event, void *arg)
{
    switch (event->type) {
    case BLE_GAP_EVENT_DISC:
        consider(&event->disc.addr, event->disc.rssi, event->disc.data, event->disc.length_data);
        return 0;

    case BLE_GAP_EVENT_DISC_COMPLETE:
        if (s.conn == BLE_HS_CONN_HANDLE_NONE && !ble_gap_conn_active()) {
            start_scan();
        }
        return 0;

    case BLE_GAP_EVENT_CONNECT:
        if (event->connect.status != 0) {
            ESP_LOGW(TAG, "Couldn't connect (%d)", event->connect.status);
            start_scan();
            return 0;
        }
        s.conn = event->connect.conn_handle;
        log_interval(s.conn);
        // Twiddle's reports need an encrypted (bonded) link. The first time,
        // the iPhone asks whether to pair.
        ble_gattc_exchange_mtu(s.conn, NULL, NULL);
        ble_gap_security_initiate(s.conn);
        return 0;

    case BLE_GAP_EVENT_ENC_CHANGE:
        if (event->enc_change.status == BLE_HS_HCI_ERR(BLE_ERR_PINKEY_MISSING) && !s.retried_pairing) {
            // The phone forgot this dongle: drop the old keys and pair afresh.
            struct ble_gap_conn_desc desc;
            if (ble_gap_conn_find(event->enc_change.conn_handle, &desc) == 0) {
                ble_store_util_delete_peer(&desc.peer_id_addr);
            }
            s.retried_pairing = true;
            ESP_LOGI(TAG, "The phone has no keys for this dongle; pairing again");
            ble_gap_security_initiate(event->enc_change.conn_handle);
            return 0;
        }
        if (event->enc_change.status != 0) {
            fail("Pairing failed", event->enc_change.status);
            return 0;
        }
        ESP_LOGI(TAG, "Encrypted; discovering the phone's reports");
        start_discovery();
        return 0;

    case BLE_GAP_EVENT_REPEAT_PAIRING: {
        // The phone forgot us but we still have its old keys: drop them and pair again.
        struct ble_gap_conn_desc desc;
        if (ble_gap_conn_find(event->repeat_pairing.conn_handle, &desc) == 0) {
            ble_store_util_delete_peer(&desc.peer_id_addr);
        }
        ESP_LOGI(TAG, "Pairing again with a phone that forgot this dongle");
        return BLE_GAP_REPEAT_PAIRING_RETRY;
    }

    case BLE_GAP_EVENT_NOTIFY_RX: {
        if (s.ctl_handle && event->notify_rx.attr_handle == s.ctl_handle) {
            uint8_t cmd[8] = { 0 };
            uint16_t len = OS_MBUF_PKTLEN(event->notify_rx.om);
            if (len > sizeof cmd) {
                len = sizeof cmd;
            }
            os_mbuf_copydata(event->notify_rx.om, 0, len, cmd);
            handle_command(cmd, len);
            return 0;
        }
        if (!s.ready) {
            return 0;
        }
        for (int i = 0; i < s.chr_count; i++) {
            chr_t *c = &s.chrs[i];
            if (c->is_report && c->val_handle == event->notify_rx.attr_handle) {
                uint8_t buf[16];
                uint16_t len = OS_MBUF_PKTLEN(event->notify_rx.om);
                if (len > sizeof buf) {
                    len = sizeof buf;
                }
                os_mbuf_copydata(event->notify_rx.om, 0, len, buf);
                relay_send(c->report_id, buf, len);
                break;
            }
        }
        return 0;
    }

    case BLE_GAP_EVENT_CONN_UPDATE:
        log_interval(event->conn_update.conn_handle);
        return 0;

    case BLE_GAP_EVENT_L2CAP_UPDATE_REQ: {
        // Accept the phone's request but keep the interval as short as it allows.
        const struct ble_gap_upd_params *peer = event->conn_update_req.peer_params;
        struct ble_gap_upd_params *self = event->conn_update_req.self_params;
        *self = *peer;
        if (self->itvl_max > CONN_ITVL_MAX && self->itvl_min <= CONN_ITVL_MAX) {
            self->itvl_max = CONN_ITVL_MAX;
        }
        ESP_LOGI(TAG, "Phone asked for %.2f–%.2f ms", peer->itvl_min * 1.25, peer->itvl_max * 1.25);
        return 0;
    }

    case BLE_GAP_EVENT_DISCONNECT:
        ESP_LOGI(TAG, "Disconnected (reason 0x%x)", event->disconnect.reason);
        s.conn = BLE_HS_CONN_HANDLE_NONE;
        reset_link();
        usb_hid_release_all();
        host_link_release_all();
        start_scan();
        return 0;

    case BLE_GAP_EVENT_MTU:
        ESP_LOGI(TAG, "MTU %d", event->mtu.value);
        return 0;

    default:
        return 0;
    }
}

// MARK: - Start-up

static void on_sync(void)
{
    ble_hs_util_ensure_addr(0);
    ble_hs_id_infer_auto(0, &own_addr_type);
    host_link_on_sync();
    start_scan();
}

static void on_reset(int reason)
{
    ESP_LOGW(TAG, "Bluetooth reset (%d)", reason);
}

static void host_task(void *param)
{
    nimble_port_run();
    nimble_port_freertos_deinit();
}

void phone_link_start(void)
{
    load_saved_name();
    ESP_ERROR_CHECK(nimble_port_init());

    ble_hs_cfg.sync_cb = on_sync;
    ble_hs_cfg.reset_cb = on_reset;
    ble_hs_cfg.store_status_cb = ble_store_util_status_rr;
    ble_hs_cfg.sm_io_cap = BLE_SM_IO_CAP_NO_IO;
    ble_hs_cfg.sm_bonding = 1;
    ble_hs_cfg.sm_mitm = 0;
    ble_hs_cfg.sm_sc = 1;
    ble_hs_cfg.sm_our_key_dist = BLE_SM_PAIR_KEY_DIST_ENC | BLE_SM_PAIR_KEY_DIST_ID;
    ble_hs_cfg.sm_their_key_dist = BLE_SM_PAIR_KEY_DIST_ENC | BLE_SM_PAIR_KEY_DIST_ID;

    ble_svc_gap_init();
    ble_svc_gatt_init();
    host_link_register(); // also names the dongle "Twiddle Relay"
    relay_init_events();
    ble_store_config_init();

    nimble_port_freertos_init(host_task);
}

void phone_link_forget(void)
{
    ESP_LOGI(TAG, "Forgetting the paired phone");
    store_saved_name(NULL);
    if (s.conn != BLE_HS_CONN_HANDLE_NONE) {
        ble_gap_terminate(s.conn, BLE_ERR_REM_USER_CONN_TERM);
    }
    // Keep the Bluetooth output's paired devices.
    ble_addr_t peers[CONFIG_BT_NIMBLE_MAX_BONDS];
    int count = 0;
    if (ble_store_util_bonded_peers(peers, &count, CONFIG_BT_NIMBLE_MAX_BONDS) == 0) {
        for (int i = 0; i < count; i++) {
            if (!host_link_owns_bond(&peers[i])) {
                ble_store_util_delete_peer(&peers[i]);
            }
        }
    }
}

void phone_link_set_leds(uint8_t leds)
{
    if (s.ready && s.output_handle) {
        ble_gattc_write_no_rsp_flat(s.conn, s.output_handle, &leds, 1);
    }
}
