/* =============================================================================
 * SHE V3 firmware — main.c
 * =============================================================================
 * Boot orchestration. V3-FIRMWARE §4 (boot flow, verbatim).
 *
 * Sequence:
 *   1. NVS init (default + fctry partitions)
 *   2. Wi-Fi subsystem init (does NOT connect yet)
 *   3. Driver init (PCF8574, CD4051, PZEM)
 *   4. Restore last relay state from NVS (persist property)
 *   5. Node init — device_profiles.c builds the RainMaker hierarchy
 *   6. If not provisioned → start factory keygen console (FW-01) + BLE provisioning (blocks)
 *   7. Wi-Fi connect (from NVS creds, 30s timeout)
 *   8. MQTT connect (mTLS, cert from fctry NVS)
 *      - Set LWT: {"status":"offline"} (JSON, P1-13)
 *      - On connect: publish {"status":"online"}
 *      - Publish node config to she/.../config (retained)
 *      - Subscribe to params/remote + ota/url + command
 *   9. Start esp_local_ctrl (mDNS + HTTPS + PoP)
 *  10. Start energy_monitor (R8/R16 only)
 *  11. Start voice_control (R16 only)
 *  12. Start OTA handler — if PENDING_VERIFY, start 5-min health check
 *  13. Main loop: publish heartbeat + telemetry every 60s
 * ==========================================================================*/

#include "nvs_keys.h"
#include "device_profiles.h"
#include "app_wifi.h"
#include "she_mqtt.h"
#include "ble_provisioning.h"
#include "factory_keygen.h"   /* FW-01: on-chip keygen console (ADR-014) */
#include "ota_handler.h"
#include "local_ctrl.h"
#include "relay_driver.h"
#include "relay_profile.h"   /* ADR-018 v1.4: profile-driven relay layer */
#include "board/she_board.h"    /* board profile table + resolver + exact-set probe */
#include "config/she_config.h" /* §5.7 function config: Step 5h load + probe note */
#include "parity/she_parity.h" /* KinCony-parity M4: Step 5i boot glue + HTTP routes */
#include "io/she_out_target.h" /* Step 5g / M5: single write path + 10 ms input scan */
#include "feedback_monitor.h"
#include "input_monitor.h"
#include "sensors.h"        /* DHT22/AM2302 + MQ-135 + soil moisture (SHE-R24) */
#include "energy_monitor.h"
#include "button_task.h"
#include "schedule_store.h"
/* Local-first kit (SHE-V3.1): LAN store API, on-device automation, clock. */
#include "local_ext.h"
#include "local_rules.h"
#include "local_scenes.h"
#include "time_keeper.h"
#include "system_service.h"

#ifdef CONFIG_SHE_R16
#include "voice_control.h"
#endif

#include "esp_log.h"
#include "esp_app_desc.h"    /* esp_app_get_description() — version reported in ota/status */
#include "esp_system.h"
#include "driver/gpio.h"       /* status-LED blink on the board-refusal path */
#include "esp_heap_caps.h"   /* heap diagnostics for TLS handshake failures */
#include "esp_timer.h"       /* uptime for the Diagnostics service */
#include "esp_wifi.h"        /* RSSI for the Diagnostics service */
#include "nvs_flash.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include <stdio.h>
#include <string.h>

static const char *TAG = "she_main";

/* ---- Compile-time SKU, used when fctry NVS has none ----
 *
 * The runtime SKU comes from the fctry partition's device_sku key, which a
 * factory-provisioned board always has. An unprovisioned board has an EMPTY
 * fctry, so `sku` reads back as "" — and passing that to
 * profile_build_for_sku() returns NULL for anything it does not recognise, so
 * app_main() logged
 *     E device_profiles: Unknown SKU:
 *     E she_main: Failed to build node profile for SKU  — halting
 * and then halted forever in vTaskDelay(portMAX_DELAY).
 *
 * The Kconfig choice already knows which SKU this image was built for. Use it
 * as the fallback so an unprovisioned board still comes up as the SKU it was
 * flashed as, instead of dying at Step 5. */
#if defined(CONFIG_SHE_R4)
#  define SHE_BUILD_SKU "SHE-R4"
#elif defined(CONFIG_SHE_R8)
#  define SHE_BUILD_SKU "SHE-R8"
#elif defined(CONFIG_SHE_R16)
#  define SHE_BUILD_SKU "SHE-R16"
#elif defined(CONFIG_SHE_R24)
#  define SHE_BUILD_SKU "SHE-R24"
#elif defined(CONFIG_SHE_DEVKIT_ESP32)
#  define SHE_BUILD_SKU "SHE-R4"   /* matches profile_build_for_sku()'s DevKit fallback */
#else
#  define SHE_BUILD_SKU "SHE-R24"   /* Kconfig choice default */
#endif

/* ---- Read SKU + MAC from fctry NVS to build the node identity ---- */
static esp_err_t read_node_identity(char *mac, size_t mac_len,
                                      char *sku, size_t sku_len,
                                      char *node_id, size_t node_id_len) {
    nvs_handle_t h;
    esp_err_t err = nvs_open_from_partition("fctry", SHE_FCTRY_NAMESPACE, NVS_READONLY, &h);
    if (err != ESP_OK) return err;

    size_t len = mac_len;
    nvs_get_str(h, SHE_FCTRY_KEY_MAC, mac, &len);
    len = sku_len;
    nvs_get_str(h, SHE_FCTRY_KEY_SKU, sku, &len);
    len = node_id_len;
    nvs_get_str(h, SHE_FCTRY_KEY_NODE_ID, node_id, &len);

    nvs_close(h);
    return ESP_OK;
}

/* ---- Board profile resolution (universal image, ADR-018 v1.4) --------------
 *
 * The universal image resolves its board profile at boot from the factory NVS
 * value (mandatory) or a diagnostics-set user override, then verifies it with an
 * exact-address-set probe. It never guesses and never scans uninvited. On a
 * refusal the relays are not driven, the reason is published on /she/info and
 * the local LED blinks when its pin is known; the diagnostics surface stays up
 * for recovery.
 */
#if CONFIG_SHE_UNIVERSAL_IMAGE
static const she_board_desc_t *s_board;
static bool s_board_refused;
static char s_boot_refusal[128];

/* Read by local_ctrl.c's /she/info so the refusal is visible on the LAN. */
const char *she_boot_refusal_reason(void)
{
    return s_boot_refusal[0] ? s_boot_refusal : NULL;
}

static esp_err_t read_fctry_str(const char *key, char *out, size_t len)
{
    nvs_handle_t h;
    if (!out || len == 0) return ESP_ERR_INVALID_ARG;
    out[0] = '\0';
    esp_err_t err = nvs_open_from_partition("fctry", SHE_FCTRY_NAMESPACE,
                                            NVS_READONLY, &h);
    if (err != ESP_OK) return err;
    size_t n = len;
    err = nvs_get_str(h, key, out, &n);
    nvs_close(h);
    return err;
}

static esp_err_t read_user_str(const char *key, char *out, size_t len)
{
    nvs_handle_t h;
    if (!out || len == 0) return ESP_ERR_INVALID_ARG;
    out[0] = '\0';
    esp_err_t err = nvs_open(SHE_NVS_NAMESPACE, NVS_READONLY, &h);
    if (err != ESP_OK) return err;
    size_t n = len;
    err = nvs_get_str(h, key, out, &n);
    nvs_close(h);
    return err;
}

/* Warm-class resets hold the expander outputs; the read-back path applies.
 * A power-on (or unknown) reset is cold: the relays physically dropped. */
static bool board_reset_is_warm(void)
{
    switch (esp_reset_reason()) {
    case ESP_RST_SW:
    case ESP_RST_PANIC:
    case ESP_RST_INT_WDT:
    case ESP_RST_TASK_WDT:
    case ESP_RST_WDT:
    case ESP_RST_BROWNOUT:
        return true;
    case ESP_RST_POWERON:
    case ESP_RST_UNKNOWN:
    default:
        return false;
    }
}

/* Loud local refusal. The profile's status LED wins when it is known; otherwise
 * the build-time refusal LED (CONFIG_SHE_REFUSAL_LED_GPIO, -1 = none). An
 * unprovisioned board has no profile, so without a build-time pin the refusal
 * is log + /she/info only — that is the honest limit, stated in §4.4. */
static void board_refusal_blink(void)
{
    int led = CONFIG_SHE_REFUSAL_LED_GPIO;
    if (s_board != NULL && s_board->status_led < 64) led = s_board->status_led;
    if (led < 0) return;
    gpio_config_t io = {
        .pin_bit_mask = 1ULL << led,
        .mode = GPIO_MODE_OUTPUT,
    };
    gpio_config(&io);
    for (int i = 0; i < 6; i++) {
        gpio_set_level(led, i & 1);
        vTaskDelay(pdMS_TO_TICKS(150));
    }
    gpio_set_level(led, 0);
}
#endif /* CONFIG_SHE_UNIVERSAL_IMAGE */

/* ---- 5-minute OTA health check task (F6 fix) ----
 *
 * Three numbers, and the first two exist because the original version got them wrong. It
 * demanded "connected" on the very first poll — before Wi-Fi had even associated — so every
 * OTA rolled back at t=0. A health check that cannot succeed is worse than none: it reverts
 * a good image and bricks the update path.
 *
 *   CONNECT_GRACE_S   how long the image has to *get* online after a reboot. Nothing is
 *                     wrong yet during this window; the app is still starting.
 *   BREAK_TOLERANCE_S how long a drop may last once online. A single 1-second MQTT blip is
 *                     normal on real networks; zero tolerance would revert on noise.
 *   STABLE_REQUIRED_S how long it must stay online to be considered good.
 */
#define CONNECT_GRACE_S     180
#define BREAK_TOLERANCE_S    30
#define STABLE_REQUIRED_S   300

/* Set by the OTA health check when the image is valid but the success report
 * could not be sent yet; the main loop drains it (V3.4 review M14). */
static volatile bool ota_success_report_pending = false;

static bool link_is_up(void) {
    return app_wifi_is_connected() && mqtt_client_is_connected();
}

/* ---- Heap instrumentation (FW-03 diagnosis) ------------------------------
 * heap_free=2864 / largest_block=1472 at the OTA health failure did not tell
 * us whether this is a linear leak or a step drop at TLS/MQTT connect. Log all
 * three figures at boot milestones and every 5 s through the health window so
 * the shape is visible. The minimums are also persisted on failure because the
 * health check ends in esp_restart(), which erases the serial context.
 */
static void log_heap(const char *label) {
    ESP_LOGI(TAG, "HEAP %-22s free=%u min_free=%u largest=%u", label,
             (unsigned)esp_get_free_heap_size(),
             (unsigned)esp_get_minimum_free_heap_size(),
             (unsigned)heap_caps_get_largest_free_block(MALLOC_CAP_8BIT));
}

static void ota_health_persist(const char *reason,
                               uint32_t min_free,
                               uint32_t min_largest) {
    nvs_handle_t h;
    if (nvs_open("she_ota", NVS_READWRITE, &h) != ESP_OK) return;
    nvs_set_u32(h, "last_min_free", min_free);
    nvs_set_u32(h, "last_min_largest", min_largest);
    nvs_set_str(h, "last_fail_reason", reason);
    nvs_commit(h);
    nvs_close(h);
}

static void ota_health_log_last(void) {
    nvs_handle_t h;
    char reason[48] = "none";
    size_t len = sizeof(reason);
    uint32_t min_free = 0, min_largest = 0;
    if (nvs_open("she_ota", NVS_READONLY, &h) != ESP_OK) return;
    nvs_get_str(h, "last_fail_reason", reason, &len);
    nvs_get_u32(h, "last_min_free", &min_free);
    nvs_get_u32(h, "last_min_largest", &min_largest);
    nvs_close(h);
    ESP_LOGW(TAG, "Last OTA health: reason=%s min_free=%u min_largest=%u",
             reason, (unsigned)min_free, (unsigned)min_largest);
}

static void ota_health_check_task(void *arg) {
    uint32_t min_free = (uint32_t)-1;
    uint32_t min_largest = (uint32_t)-1;
    int tick = 0;

    log_heap("ota_health/start");

    /* V3.4 review M14 — the health check used to conflate "the image is
     * healthy" with "the cloud is reachable": it rolled a GOOD image back
     * after a 30 s internet blip, and at sites with the intermittent
     * connectivity this product is sold into, OTA rarely converged (rollback →
     * backend re-push → rollback). What the check is actually for is "did the
     * new image boot and stay alive". That is a LOCAL property: uptime plus a
     * heap floor. The cloud link is reported, not required.
     *
     * A boot-looping image is still caught — by the bootloader's rollback, which
     * fires when this task never gets far enough to mark the image valid. */
    int stable_seconds = 0;
    while (stable_seconds < STABLE_REQUIRED_S) {
        vTaskDelay(pdMS_TO_TICKS(1000));
        if (++tick % 30 == 0) log_heap("ota_health/window");

        uint32_t mf = esp_get_minimum_free_heap_size();
        uint32_t ml = heap_caps_get_largest_free_block(MALLOC_CAP_8BIT);
        if (mf < min_free) min_free = mf;
        if (ml < min_largest) min_largest = ml;

        /* A heap floor is the one local signal that predicts a crash before it
         * happens. Below this, the image is not viable regardless of uptime. */
        if (mf < 8192) {
            ESP_LOGE(TAG, "OTA health check FAILED: min free heap %u below floor — rolling back",
                     (unsigned)mf);
            ota_health_persist("heap_floor", min_free, min_largest);
            ota_handler_rollback();
            vTaskDelay(pdMS_TO_TICKS(2000));
            esp_restart();
            return;
        }
        stable_seconds++;
    }
    ota_health_persist("pass", min_free, min_largest);
    log_heap("ota_health/pass");
    ota_handler_mark_valid();
    ESP_LOGI(TAG, "OTA health check PASSED: %ds of local uptime — marked valid "
                  "(link %s)",
             STABLE_REQUIRED_S, link_is_up() ? "up" : "down — success report queued");

    /* Tell the backend the rollout actually succeeded (see the note below). If
     * the link is down at this moment the report is queued and the main loop
     * sends it once connectivity returns — the image is already valid, so a
     * missing report must not hold the rollout open forever. */
    if (link_is_up()) {
        mqtt_publish_ota_status("success", esp_app_get_description()->version, NULL);
    } else {
        ota_success_report_pending = true;
    }

    vTaskDelete(NULL);
}

/* ---- Update node identity in the profile (replaces placeholders) ---- */
static void update_node_identity(she_node_t *node, const char *mac, const char *sku, const char *node_id) {
    /* The profile builders use static strings with "PLACEHOLDER" — replace them.
     * (In production, use strdup + free; for firmware we use static buffers.) */
    node->node_id = node_id;
    node->mac = mac;
    node->sku = sku;
}

/* ---- Sample the Diagnostics service params ----
 *
 * mqtt_publish_params_local() publishes whatever sits in each param's last_value,
 * and nothing ever wrote the Diagnostics ones — so the cloud stored Uptime=0,
 * RSSI=0, Free_Heap=0 and Reset_Reason="" forever and the app's Diagnostics card
 * was dead. Fill them from the live system just before each publish.
 *
 * V3-DEVICE-MODEL §1.4 — these are PROP_READ | PROP_TIME_SERIES.
 */
static void sample_diagnostics(she_node_t *node) {
    /* Reset_Reason is fixed for the life of this boot, so resolve it once. The
     * value is handed to cJSON as a borrowed pointer, so it must stay alive —
     * a function-local buffer would dangle. */
    static char reset_reason[24];
    if (reset_reason[0] == '\0') {
        const char *r;
        switch (esp_reset_reason()) {
            case ESP_RST_POWERON:   r = "power_on";   break;
            case ESP_RST_EXT:       r = "ext_pin";    break;
            case ESP_RST_SW:        r = "software";   break;
            case ESP_RST_PANIC:     r = "panic";      break;
            case ESP_RST_INT_WDT:   r = "int_wdt";    break;
            case ESP_RST_TASK_WDT:  r = "task_wdt";   break;
            case ESP_RST_WDT:       r = "wdt";        break;
            case ESP_RST_DEEPSLEEP: r = "deep_sleep"; break;
            case ESP_RST_BROWNOUT:  r = "brownout";   break;
            case ESP_RST_SDIO:      r = "sdio";       break;
            default:                r = "unknown";    break;
        }
        strncpy(reset_reason, r, sizeof(reset_reason) - 1);
        reset_reason[sizeof(reset_reason) - 1] = '\0';
    }

    int rssi = 0;
    wifi_ap_record_t ap;
    if (esp_wifi_sta_get_ap_info(&ap) == ESP_OK) {
        rssi = ap.rssi;
    }

    const int uptime_s = (int)(esp_timer_get_time() / 1000000LL);
    const int free_heap = (int)esp_get_free_heap_size();

    for (int i = 0; i < node->device_count; i++) {
        node_device_t *d = &node->devices[i];
        if (strcmp(d->name, "Diagnostics") != 0) {
            continue;
        }
        for (int j = 0; j < d->param_count; j++) {
            node_param_t *p = &d->params[j];
            if (strcmp(p->name, "Uptime") == 0) {
                p->last_value = param_int(uptime_s);
            } else if (strcmp(p->name, "RSSI") == 0) {
                p->last_value = param_int(rssi);
            } else if (strcmp(p->name, "Free_Heap") == 0) {
                p->last_value = param_int(free_heap);
            } else if (strcmp(p->name, "Min_Free_Heap") == 0) {
                p->last_value = param_int((int)esp_get_minimum_free_heap_size());
            } else if (strcmp(p->name, "Largest_Block") == 0) {
                p->last_value = param_int(
                        (int)heap_caps_get_largest_free_block(MALLOC_CAP_8BIT));
            } else if (strcmp(p->name, "Reset_Reason") == 0) {
                p->last_value.type  = DATA_STRING;
                p->last_value.val.s = reset_reason;
            }
        }
    }

    /* Also publish the time series.
     *
     * params/local carries only a single current value per param; `telemetry` is
     * what feeds the device_telemetry hypertable and the app's trend chart. The
     * two are separate channels and are easy to conflate — the firmware used to
     * publish only the former, so the telemetry screen stayed empty forever.
     *
     * The environmental readings ride along in the same payload. Only the blocks
     * that are actually valid are appended (see mqtt_publish_telemetry), so a
     * board with no DHT never reports a temperature of 0.0 — which is a
     * plausible reading and would look like real data on the chart. */
    sensor_sample_t sample;
    const sensor_sample_t *sample_ptr = sensors_get_latest(&sample) ? &sample : NULL;
    mqtt_publish_telemetry(uptime_s, rssi, (uint32_t)free_heap,
                           (uint32_t)esp_get_minimum_free_heap_size(), reset_reason,
                           sample_ptr);
}

/* ---- app_main — boot orchestration per V3-FIRMWARE §4 ---- */
void app_main(void) {
    ESP_LOGI(TAG, "========================================");
    ESP_LOGI(TAG, "  SHE V3 firmware starting...");
    ESP_LOGI(TAG, "  Firmware version: %s", CONFIG_SHE_FIRMWARE_VERSION);
    ESP_LOGI(TAG, "  Secure version: %d", CONFIG_SHE_SECURE_VERSION);
    ESP_LOGI(TAG, "  Compiled at: %s %s", __DATE__, __TIME__);
    ESP_LOGI(TAG, "========================================");

    /* 1. NVS init (default + fctry partitions) */
    ESP_ERROR_CHECK(nvs_flash_init());
    ESP_ERROR_CHECK(nvs_flash_init_partition("fctry"));
    ESP_LOGI(TAG, "Step 1: NVS initialized (default + fctry)");
    ota_health_log_last();
    log_heap("boot/step1");

    /* Step 1b: restore the coarse clock from NVS. Before this, every
     * timestamp after an offline reboot reads 1970 — including the TLS
     * layer's view of cert validity and the schedule floor. SNTP will
     * replace it (time_keeper_mark_synced from system_service) when the
     * internet returns; until then time_keeper_is_coarse() is true. */
    time_keeper_boot_restore();
    ESP_LOGI(TAG, "Step 1b: clock %s",
             time_keeper_is_coarse() ? "COARSE (NVS restore)" : "real");

#if CONFIG_SHE_UNIVERSAL_IMAGE
    /* Step 1c: profile resolution (§4.4). No hardware here — the exact-set
     * probe runs at Step 3a, after the buses are up. */
    {
        char fsku[16] = {0}, fprof[24] = {0}, uprof[24] = {0};
        read_fctry_str(SHE_FCTRY_KEY_SKU, fsku, sizeof(fsku));
        read_fctry_str(SHE_FCTRY_KEY_PROFILE, fprof, sizeof(fprof));
        read_user_str(SHE_NVS_KEY_PROFILE, uprof, sizeof(uprof));

        she_resolve_input_t rin = {
            .factory_sku     = fsku,
            .factory_profile = fprof,
            .user_profile    = uprof[0] ? uprof : NULL,
        };
        she_resolve_report_t rr;
        she_resolve_result_t res = she_board_resolve(&rin, &rr);
        if (res != SHE_RESOLVE_OK) {
            s_board_refused = true;
            snprintf(s_boot_refusal, sizeof(s_boot_refusal), "%s", rr.reason);
            ESP_LOGE(TAG, "Step 1c: REFUSAL — %s", rr.reason);
            board_refusal_blink();
        } else {
            s_board = rr.profile;
            she_board_set_resolved(s_board);
            ESP_LOGI(TAG, "Step 1c: profile %s (%s) — %s",
                     s_board->key, s_board->model, rr.reason);
        }
    }
#endif

    /* 2. Wi-Fi subsystem init (does NOT connect yet) */
    ESP_ERROR_CHECK(app_wifi_init());
    ESP_LOGI(TAG, "Step 2: Wi-Fi subsystem initialized");

    /* The device clock is otherwise never set, and payloads stamp themselves with it
     * ("published_at", status "ts"). SNTP retries on its own, so it is safe to start here
     * before Wi-Fi has actually associated. */
    system_service_time_sync_start();

    /* 3. Driver init */
    /* Read SKU from fctry NVS to determine relay count */
    char mac[18] = {0}, sku[8] = {0}, node_id[32] = {0};
    read_node_identity(mac, sizeof(mac), sku, sizeof(sku), node_id, sizeof(node_id));

    /* An unprovisioned board has an empty fctry partition, so `sku` is "".
     * Fall back to the SKU this image was compiled for. Without this, two
     * things go wrong at once: relay_count silently stays at the 8 default
     * (so a 24-relay board refuses to drive channels 8-23), and Step 5 halts
     * on profile_build_for_sku("") == NULL. */
    if (sku[0] == '\0') {
        strncpy(sku, SHE_BUILD_SKU, sizeof(sku) - 1);
        sku[sizeof(sku) - 1] = '\0';
        ESP_LOGW(TAG, "fctry NVS has no device_sku — using build-time SKU %s", sku);
    }

    /* SKU → channel count. Every SKU the profile builder knows MUST be listed
     * here, because this is what relay_driver_init() is told, and the driver
     * rejects any channel >= that count with ESP_ERR_INVALID_ARG.
     *
     * SHE-R24 was missing from this chain, so a 24-relay board fell through to
     * the `8` default below: the driver probed all three expanders (they are
     * probed unconditionally) and then refused to drive channels 8-23. The R24
     * profile built 24 relay devices the driver would not operate, and the
     * masters fanning out over RELAY_GROUP_* silently lost two thirds of their
     * mask. Whether a profile exists is not what gates the channels — this is.
     *
     * Keep this in step with profile_build_for_sku(). */
    uint8_t relay_count = 8;   /* default */
#ifdef CONFIG_SHE_DEVKIT_ESP32
    relay_count = 4;           /* DevKit falls back to the SHE-R4 profile */
#endif
    if (strcmp(sku, "SHE-R4") == 0)  relay_count = 4;
    else if (strcmp(sku, "SHE-R8") == 0)  relay_count = 8;
    else if (strcmp(sku, "SHE-R16") == 0) relay_count = 16;
    else if (strcmp(sku, "SHE-R24") == 0) relay_count = 24;

#if CONFIG_SHE_UNIVERSAL_IMAGE
    if (s_board_refused) {
        /* Refusal path: the relays are never driven. Best-effort all-off on the
         * output chips the profile names, so an expander cannot hold a stale
         * state through the refusal; nothing is trusted for control. */
        relay_count = 0;
        if (s_board != NULL) relay_profile_refuse_all_off(s_board);
        ESP_LOGE(TAG, "Step 3a: relay driver NOT initialized — board refusal "
                      "(relays stay undriven; FW-BR-*)");
    } else if (s_board != NULL && s_board->out_chip_n > 0) {
        /* Bring up every bus, then verify the exact address set before any
         * output is driven (§4.4 step 2). Required devices (output chips) must
         * answer; optional ones (input expanders, RTC) may degrade without
         * disabling the outputs (§4.4 step 6, §5.8). */
        she_probe_report_t probe = {0};
        esp_err_t pv = relay_profile_buses_init(s_board);
        if (pv == ESP_OK) {
            pv = she_board_probe(s_board, relay_profile_i2c_probe, NULL, &probe);
        }
        if (pv != ESP_OK || !probe.exact) {
            s_board_refused = true;
            snprintf(s_boot_refusal, sizeof(s_boot_refusal),
                     "FW-BR-02: board presence probe failed (%s)",
                     pv != ESP_OK ? esp_err_to_name(pv) : "address set mismatch");
            ESP_LOGE(TAG, "Step 3a: REFUSAL — presence probe failed (%s)",
                     pv != ESP_OK ? esp_err_to_name(pv) : "address set mismatch");
            for (uint8_t i = 0; i < probe.bus_n; i++) {
                ESP_LOGE(TAG, "  bus %u: expected %u, found %u, missing %u, unexpected %u",
                         probe.bus[i].bus, probe.bus[i].expected_n,
                         probe.bus[i].found_n, probe.bus[i].missing_n,
                         probe.bus[i].unexpected_n);
            }
            /* De-energize what the profile names: a refused board with live
             * expanders must not keep a stale relay state (§4.4 step 3). */
            relay_profile_refuse_all_off(s_board);
            board_refusal_blink();
            relay_count = 0;
        } else {
            /* the probe ran clean — /she/board reports the outcome (§5.7) */
            she_config_note_probe(true, probe.degraded);
            if (probe.degraded) {
                ESP_LOGW(TAG, "Step 3a: optional device(s) absent — input/clock "
                              "features degrade (FW-SW-01/FW-TM-01); outputs stay on");
                for (uint8_t i = 0; i < probe.bus_n; i++) {
                    for (uint8_t k = 0; k < probe.bus[i].missing_optional_n; k++) {
                        ESP_LOGW(TAG, "  bus %u optional 0x%02X absent",
                                 probe.bus[i].bus, probe.bus[i].missing_optional[k]);
                    }
                }
            }
            const bool warm = board_reset_is_warm();
            esp_err_t rp = relay_profile_init(s_board, warm);
            if (rp != ESP_OK) {
                s_board_refused = true;
                snprintf(s_boot_refusal, sizeof(s_boot_refusal),
                         "FW-BR-02: relay layer init failed (%s)", esp_err_to_name(rp));
                ESP_LOGE(TAG, "Step 3a: REFUSAL — relay layer init failed: %s",
                         esp_err_to_name(rp));
                relay_profile_refuse_all_off(s_board);
                board_refusal_blink();
                relay_count = 0;
            } else {
                relay_count = s_board->relay_count;
                ESP_LOGI(TAG, "Step 3a: profile relay layer initialized (%d relays, %s)",
                         relay_count, warm ? "warm reboot — read-back, no blink"
                                           : "cold boot — all-off written");
            }
        }
    } else
#endif
    {
        ESP_ERROR_CHECK(relay_driver_init(relay_count));
        /* The driver caps itself to the 4 physically wired pins in direct-GPIO mode;
         * keep the local count in step so the logs below aren't misleading. */
        if (relay_driver_is_direct_gpio()) {
            relay_count = 4;
        }
        ESP_LOGI(TAG, "Step 3a: relay driver initialized (%d relays)", relay_count);
    }

    /* Profile-driven feedback/sensor selection (Steps 3b/3d/5b/5c/12).
     * Legacy builds keep their compile-time SKU behaviour; the universal image
     * reads the resolved descriptor instead of CONFIG_SHE_R24 (spec §6 table).
     * A refused/unprovisioned universal board has no verified profile, so
     * neither the CD4051 mux pins nor the input bus are driven. */
#if CONFIG_SHE_UNIVERSAL_IMAGE
    const bool board_uses_input_expanders =
        (s_board != NULL) && !s_board_refused &&
        (s_board->in_chip_n > 0) && (s_board->feedback_line_n > 0);
    const bool board_uses_cd4051 =
        (s_board != NULL) && !s_board_refused &&
        (s_board->in_chip_n == 0) && !relay_driver_is_direct_gpio();
    const bool board_has_sensors =
        (s_board != NULL) && !s_board_refused &&
        ((s_board->sensors & ~SHE_SENSOR_BIT_DS3231) != 0);
#elif defined(CONFIG_SHE_R24)
    const bool board_uses_input_expanders = true;
    const bool board_uses_cd4051 = false;
    const bool board_has_sensors = true;
#else
    const bool board_uses_input_expanders = false;
    const bool board_uses_cd4051 = !relay_driver_is_direct_gpio();
    const bool board_has_sensors = false;
#endif

    /* The feedback monitor drives GPIO 18 as its CD4051 mux-select C. In direct
     * GPIO relay mode that pin is a relay output instead, so the two would fight
     * over it — skip the monitor rather than have it stomp relay state.
     *
     * SHE-R24 / bench24 are skipped for a DIFFERENT reason (BUILD-R24.md §1 /
     * ADR-017): this board does not use the CD4051 at all. Its contact feedback
     * comes from four PCF8574 INPUT expanders on I2C bus 1 (SDA=4 / SCL=5,
     * addresses 0x20-0x23), and the mux's own pins are unusable anyway — GPIO
     * 4/5 are that input bus and GPIO 10-12 are the classic-ESP32 SPI-flash
     * group. Running the mux here would drive GPIO 4/5 as outputs and fight the
     * input bus. */
    if (board_uses_input_expanders) {
        ESP_LOGI(TAG, "Step 3b: CD4051 feedback monitor not used on this board — "
                      "contact feedback comes from the bus-1 PCF8574 input expanders");
        /* Feedback is DIGITAL, not analog: four PCF8574 input expanders on
         * I2C bus 1 (SDA=4 / SCL=5, 0x20-0x23), fed by the custom feedback PCB —
         * one AC sense line per light, taken from the switched live at the lamp.
         * Bring that bus up here; the poll task starts once the node profile
         * exists (Step 5). Tolerate a missing expander: relay control must still
         * work. */
        if (input_monitor_init() != ESP_OK) {
            ESP_LOGW(TAG, "Step 3b: input expander bus unavailable — relay feedback "
                          "disabled (relay control is unaffected)");
        }
    } else if (board_uses_cd4051) {
        ESP_ERROR_CHECK(feedback_monitor_init(relay_count));
        ESP_LOGI(TAG, "Step 3b: CD4051 feedback monitor initialized");
    } else if (relay_driver_is_direct_gpio()) {
        ESP_LOGW(TAG, "Step 3b: feedback monitor SKIPPED — GPIO 18 is a direct relay output");
    } else {
        ESP_LOGW(TAG, "Step 3b: feedback monitor SKIPPED — no active board profile");
    }

    /* Step 4d (kit P10): the I2C bus is now up — if the Step-1b RTC probe
     * ran too early and a valid DS3231 answers now, the clock becomes EXACT
     * (no-op when the chip is absent or the clock is already real). */
    if (time_keeper_rtc_recheck()) {
        ESP_LOGI(TAG, "Step 4d: clock EXACT (DS3231)");
    }
/* No boot-time relay sweep: relay_selftest() energises every channel in turn,
     * so it must never run on a normal power cycle. It remains available on demand
     * via the RELAY_TEST command. */

#ifdef CONFIG_SHE_HAS_PZEM
    ESP_ERROR_CHECK(energy_monitor_init());
    ESP_LOGI(TAG, "Step 3c: PZEM-004T energy monitor initialized");
#endif

    if (board_has_sensors) {
        /* 3d. Environmental sensors — ported from the RainMaker-era firmware.
     *
     * ADC1 is free here: the CD4051 feedback monitor is the only other ADC user
     * on this board and it is deliberately not started on SHE-R24 (see Step 3b).
     * Both sensors must be on ADC1 — ADC2 is unusable while Wi-Fi is up on a
     * classic ESP32, so an ADC2 sensor would read garbage once the board
     * associates.
     *
     * Non-fatal by design: the relays are the board's primary function and a
     * missing or miswired sensor must not stop it booting or connecting. */
        if (sensors_init() != ESP_OK) {
            ESP_LOGW(TAG, "Step 3d: sensors unavailable — no temperature, humidity, "
                          "air quality or soil moisture (relay control is unaffected)");
        } else {
            ESP_LOGI(TAG, "Step 3d: environmental sensors initialized");
        }
    }

    /* 4. Restore last relay state from NVS (persist property).
     * On the universal image the restore replay is relocated to Step 5j so it
     * runs through the single config-aware write path she_out_apply() AFTER
     * the function-config and settings loads (§4.10); the cold-boot all-off
     * write still happened first at Step 3a. The legacy SKU path is unchanged. */
#if !CONFIG_SHE_UNIVERSAL_IMAGE
    relay_restore_state();
    ESP_LOGI(TAG, "Step 4: Relay state restored from NVS");
#endif

    /* 4b. Load device-local schedules from NVS (does not need Wi-Fi or SNTP —
     * the watcher simply no-ops until the clock is set). */
    if (schedule_store_init() != ESP_OK) {
        ESP_LOGW(TAG, "Step 4b: Schedule store unavailable — device-local "
                      "scheduling disabled (cloud schedules unaffected)");
    } else {
        ESP_LOGI(TAG, "Step 4b: Device-local schedules loaded from NVS");

    /* Step 4c: device-local scenes + rules. Both are NVS-backed stores that
     * must exist before the LAN API (Step 9) and the MQTT commands can touch
     * them. Failures are non-fatal for the same reason schedules are: an
     * unreadable store degrades to "empty", not to a dead board. */
    if (local_scenes_init() != ESP_OK) {
        ESP_LOGW(TAG, "Step 4c: scene store unavailable — continuing empty");
    }
    if (local_rules_init() != ESP_OK) {
        ESP_LOGW(TAG, "Step 4c: rule store unavailable — continuing empty");
    }
    ESP_LOGI(TAG, "Step 4c: device-local scenes + rules loaded from NVS");
    }

    /* 5. Node init — build the RainMaker hierarchy.
     *
     * In direct-GPIO mode only 4 channels physically exist, so advertise the R4
     * profile even when fctry says SHE-R8 — otherwise the app shows eight relay
     * switches of which four are inert, and toggling them logs
     * "relay_set(ch=4, ON) failed: ESP_ERR_INVALID_ARG".
     *
     * Self-correcting: fitting a real PCF8574 makes direct mode inactive, so the
     * fctry SKU is used again and all channels come back with no code change.
     */
    const char *profile_sku = sku;
    if (relay_driver_is_direct_gpio()) {
        profile_sku = "SHE-R4";
        ESP_LOGW(TAG, "Direct GPIO mode: advertising SHE-R4 (4 relays) instead of %s", sku);
    }
    she_node_t *node = profile_build_for_sku(profile_sku);
    if (!node) {
        ESP_LOGE(TAG, "Failed to build node profile for SKU %s — halting", profile_sku);
        vTaskDelay(portMAX_DELAY);
    }
    update_node_identity(node, mac, profile_sku, node_id);
    ESP_LOGI(TAG, "Step 5: Node profile built — node_id=%s mac=%s sku=%s (%d devices)",
             node->node_id, node->mac, node->sku, node->device_count);

    /* Step 5a: the scene/rule stores validate channels against the live
     * relay count — only knowable now that the profile exists. */
    local_scenes_set_relay_count((uint8_t)relay_count);
    local_rules_set_relay_count((uint8_t)relay_count);
    local_ext_set_node(node);

    if (board_uses_input_expanders) {
        /* Start the AC-feedback poll task now that the profile exists. It reads
         * the lamp-side AC sense lines and, when one disagrees with the cached
         * Power value, updates that param and republishes params/local — so the
         * app shows what is ACTUALLY energised (e.g. after a wall-switch flip)
         * rather than what was last commanded. It deliberately does NOT drive
         * the relay: reporting the divergence is the point, and silently
         * re-asserting the command would hide a real fault. */
        if (input_monitor_start(node) != ESP_OK) {
            ESP_LOGW(TAG, "Step 5b: input feedback task not started");
        } else {
            ESP_LOGI(TAG, "Step 5b: AC feedback task started (Light 1-16, 1 s poll)");
        }
    }

    if (board_has_sensors) {
        /* 5c. Start the sensor task — after the profile exists, because it writes
         * readings into the Sensors device's params and publishes params/local when
         * one moves. The MQ-135's ~5 s clean-air calibration happens inside this
         * task, deliberately NOT at boot: stalling app_main for 5 s before
         * app_wifi_connect() eats into the 30 s association window. */
        if (sensors_is_running()) {
            ESP_LOGI(TAG, "Step 5c: sensor task already running");
        } else if (sensors_start(node) != ESP_OK) {
            ESP_LOGW(TAG, "Step 5c: sensor task not started — sensors are initialised "
                          "but will never be sampled");
        } else {
            ESP_LOGI(TAG, "Step 5c: sensor task started (DHT22 + MQ-135 + soil)");
        }
    }

    /* Re-sync the profile's cached param values against the hardware.
     *
     * relay_restore_state() runs in Step 4 — before this node exists — so it drives
     * the pins correctly but cannot touch the param cache. The profile is built with
     * every Power = false, so the first params/local publish told the cloud that all
     * relays were OFF even when a relay was physically energised: after every reboot
     * the app showed all switches off while the hardware was in the opposite state.
     * Read the real pin levels back so the shadow matches reality from the first publish.
     */
    for (int i = 0; i < node->device_count; i++) {
        node_device_t *d = &node->devices[i];
        for (int j = 0; j < d->param_count; j++) {
            node_param_t *p = &d->params[j];
            if (p->data_type == DATA_BOOL && (p->properties & PROP_WRITE)) {
#if SHE_AC_FEEDBACK
                /* Lights: the toggle mirrors the lamp-side AC feedback, not the
                 * relay. Seeding it from the relay made an unlit lamp read ON at
                 * boot (relay restored ON, no bulb), and the feedback never
                 * "changed" from OFF to correct it. */
                if (board_uses_input_expanders &&
                    input_monitor_is_light_channel(d->channel)) {
                    p->last_value = param_bool(input_monitor_ac_channel(d->channel));
                } else
#endif
                {
                    p->last_value = param_bool(relay_get(d->channel));
                }
            }
        }
    }
    ESP_LOGI(TAG, "Relay state synced from hardware: mask=0x%06lX",
             (unsigned long)relay_get_all());

    /* 5d. Start the button task BEFORE any path that parks app_main.
     *
     * This used to be the very last thing app_main did (Step 13), which meant it
     * never ran on an unprovisioned board at all: Step 6 starts BLE provisioning
     * and app_main then waits there until the device reboots into normal
     * operation, so execution never reached the late call. The physical button
     * was therefore dead in exactly the state where it is the only way out —
     * provisioning running, the Wi-Fi join failing, and no cloud link to send a
     * factory_reset command over. A 5 s hold is the documented recovery
     * (button_task.c -> SHE_CMD_FACTORY_RESET).
     *
     * Safe here: the task needs only NVS (Step 1) and the relay driver (Step 3a),
     * both already initialised. There is exactly one button task — the late call
     * that used to create it is gone.
     */
    if (button_task_start() != ESP_OK) {
        ESP_LOGW(TAG, "Button task NOT started — the physical button will do nothing");
    }

    /* 5e. Start the device-local automation stack BEFORE any network step.
     *
     * V3.4 review H9 — these three tasks are network-independent by design, but
     * they used to start at Step 12b, AFTER Wi-Fi (Step 7) and MQTT (Step 8) —
     * both of which rebooted the board on failure. Any router or ISP outage,
     * the exact scenario local-first exists for, put the board in a ~60 s reboot
     * loop with no rules, no schedules and no LAN control: the "06:00 geyser ON"
     * schedule did not run. Everything they need (NVS, relay driver, the scene/
     * rule/schedule stores) is ready by Step 4c. */
    if (schedule_task_start() != ESP_OK) {
        ESP_LOGW(TAG, "Step 5e: Schedule watcher NOT started — device-local schedules inert");
    } else {
        ESP_LOGI(TAG, "Step 5e: Schedule watcher started (device-local schedules)");
    }
    if (local_rules_task_start() != ESP_OK) {
        ESP_LOGW(TAG, "Step 5e: Device-local rule engine not started");
    } else {
        ESP_LOGI(TAG, "Step 5e: Device-local rule engine started");
    }
    if (time_keeper_task_start() != ESP_OK) {
        ESP_LOGW(TAG, "Step 5e: Time keeper not started — clock snapshots paused");
    } else {
        ESP_LOGI(TAG, "Step 5e: Time keeper started");
    }

#if CONFIG_SHE_UNIVERSAL_IMAGE
    /* Step 5h (§5.7): function-config load — roles/groups/sensor enables/
     * restore policy (she_func) and the per-input wall-switch table (she_sw),
     * both validated against the RESOLVED profile before anything applies.
     * The ladder is loud, never silent: corrupt -> FW-CF-01, unknown schema ->
     * FW-CF-02, capability/mode the board cannot support -> FW-SW-02 — each
     * falls back to the last-known-good snapshot, defaults only when none
     * exists (the X3 policy). /she/board carries the outcome for the web
     * config surface. */
    if (!s_board_refused && s_board != NULL) {
        she_cfg_status_t cfs = she_config_boot(s_board, she_config_io_nvs());
        const she_cfg_report_t *cr = she_config_boot_report();
        if (cfs == SHE_CFG_OK && !cr->used_defaults) {
            ESP_LOGI(TAG, "Step 5h: function config loaded (schema %s)",
                     SHE_CFG_SCHEMA);
        } else if (cfs == SHE_CFG_OK) {
            /* fresh board — the loud defaults line below is the
             * whole story; "loaded" would misreport an absent store */
        } else {
            ESP_LOGE(TAG, "Step 5h: %s — %s", cr->error_code, cr->reason);
        }
        if (cr->used_lkg) {
            ESP_LOGW(TAG, "Step 5h: last-known-good snapshot applied");
        }
        if (cr->used_defaults) {
            ESP_LOGW(TAG, "Step 5h: no valid snapshot — profile defaults applied");
        }
    }
#endif

#if CONFIG_SHE_UNIVERSAL_IMAGE
    /* Step 5i (KinCony-parity M4): load the credential store and the eight
     * settings stores BEFORE provisioning or the HTTPS server exists, so no
     * route can race an unloaded store. The capability handoff is built from
     * the resolved descriptor and the Step 3a probe (rtc = profile ∧ probe);
     * degradations are logged loudly, never silently. */
    {
        time_keeper_status_t tk_par;
        time_keeper_get_status(&tk_par);
        she_parity_boot(s_board, tk_par.rtc_present);
    }
#endif

#if CONFIG_SHE_UNIVERSAL_IMAGE
    /* Step 5j (Step 5g / M5): boot the single relay write path and start the
     * 10 ms she_input_scan task. Runs after Step 5h (restore policy, force-off
     * mask, per-input switch modes) and Step 5i (output delay / interlock), so
     * the saved relay mask is replayed in descending order through
     * she_out_apply() with interlock, delay and bypass_feedback truth enforced
     * by construction (design §4.10). A refused board never reaches here. */
    if (!s_board_refused && s_board != NULL) {
        she_out_target_boot(s_board);
    }
#endif

    /* 6. If not provisioned → start BLE provisioning, then park here.
     *
     * ble_provisioning_start() returns as soon as the manager is advertising; it
     * is THIS block's job to hold app_main until the reboot that
     * prov_event_handler() triggers on GOT_IP.
     *
     * The return value MUST be checked. ble_provisioning_start() returns ESP_FAIL
     * when the fctry partition holds no PoP, which is the normal state of a board
     * that was never factory-provisioned. The old code discarded that error and
     * fell straight through to Step 7, where app_wifi_connect() had no
     * credentials to use: every boot ended in esp_restart() 30 s later, so the
     * board advertised nothing, accepted no provisioner, and printed the same
     * failure forever. Hold here instead — a device waiting for its factory PoP
     * is in a defined, diagnosable state, not an error rebooting can clear.
     */
    if (!ble_provisioning_is_provisioned()) {
        ESP_LOGI(TAG, "Step 6: Device not provisioned — starting BLE provisioning");

        /* 6a. FW-01 (ADR-014, D4): while the board is in its factory state, the
         * on-chip keygen console serves the SHE-KEYGEN line protocol on the
         * boot UART, so the factory workstation can drive keygen -> CSR ->
         * signed-cert without the private key ever leaving the device
         * (scripts/factory-csr-flow.py is the workstation half). Started
         * BEFORE BLE provisioning so the console is alive even on a board
         * whose fctry image has no PoP yet. Non-fatal by design: a board
         * without the console still boots and advertises normally. */
        esp_err_t fk_err = factory_keygen_start();
        if (fk_err != ESP_OK) {
            ESP_LOGW(TAG, "Step 6a: factory keygen console not started (%s) — "
                         "on-chip CSR flow unavailable, legacy flash still works",
                     esp_err_to_name(fk_err));
        }

        esp_err_t prov_err = ble_provisioning_start(node);

        if (prov_err != ESP_OK) {
            ESP_LOGE(TAG, "Step 6: BLE provisioning did not start: %s", esp_err_to_name(prov_err));
            ESP_LOGE(TAG, "  The fctry partition has no usable PoP, so this board is not");
            ESP_LOGE(TAG, "  factory-provisioned. Provision it on-chip (FW-01, ADR-014):");
            ESP_LOGE(TAG, "    python scripts/factory-csr-flow.py --port <PORT>");
            ESP_LOGE(TAG, "  (keygen + CSR + signed cert over the console; the private");
            ESP_LOGE(TAG, "   key is generated on-chip and never leaves the device).");
            ESP_LOGE(TAG, "  Legacy workstation flow (key generated on the PC — keep only");
            ESP_LOGE(TAG, "  for re-provisioning boards already flashed that way):");
            ESP_LOGE(TAG, "    python scripts/issue-device-cert.py <MAC> --api http://<host>:8080");
            ESP_LOGE(TAG, "    python scripts/build-device-nvs.py --mac <MAC> --sku SHE-R24 \\");
            ESP_LOGE(TAG, "        --cert scripts/device-certs/<cn>.cert.pem \\");
            ESP_LOGE(TAG, "        --key  scripts/device-certs/<cn>.key.pem");
            ESP_LOGE(TAG, "  Holding here (no reboot) so this console stays readable.");
        } else {
            ESP_LOGI(TAG, "Step 6: BLE provisioning is running — waiting for the app");
        }

        /* Park either way. Falling through would reach Step 7, where
         * app_wifi_connect() finds no credentials and reboots the board — tearing
         * down the BLE session the phone is provisioning over. This is not an
         * exit that has to be taken: a successful provisioning reboots from the
         * prov event handler. */
        const char *wait_msg = (prov_err != ESP_OK)
            ? "Still waiting for factory provisioning (fctry PoP missing)"
            : (button_task_available()
               ? "Waiting for provisioning — hold the button 5 s to factory-reset and re-pair"
               : "Waiting for provisioning — complete pairing in the app (no local service button on this build)");
        while (true) {
            vTaskDelay(pdMS_TO_TICKS(30000));
            ESP_LOGW(TAG, "%s", wait_msg);
        }
    }
    ESP_LOGI(TAG, "Step 6: Device already provisioned — skipping BLE");

    /* 7. Wi-Fi connect (from NVS creds, 30s timeout) */
    ESP_LOGI(TAG, "Step 7: Connecting to Wi-Fi...");
    esp_err_t wifi_err = app_wifi_connect();
    if (wifi_err == ESP_ERR_INVALID_STATE) {
        /* No SSID is configured at all (app_wifi_connect() reads this back from
         * the driver with esp_wifi_get_config()). The credentials are gone even
         * though fctry still says provisioned=1: the two live in separate
         * partitions, so erasing or re-flashing one leaves the other untouched.
         * A factory reset clears this flag, but `idf.py erase-flash` followed by
         * an app-only re-flash does not — which is exactly how a board ends up
         * flagged provisioned with nothing to connect to. Clear the flag so the
         * next boot takes the BLE path instead of looping here. */
        ESP_LOGW(TAG, "No Wi-Fi credentials in NVS — clearing provisioned flag, "
                      "rebooting into BLE provisioning");
        nvs_handle_t fh;
        if (nvs_open_from_partition("fctry", SHE_FCTRY_NAMESPACE, NVS_READWRITE, &fh) == ESP_OK) {
            nvs_set_u8(fh, SHE_FCTRY_KEY_PROVISIONED, 0);
            nvs_commit(fh);
            nvs_close(fh);
        }
        vTaskDelay(pdMS_TO_TICKS(2000));
        esp_restart();
    } else if (wifi_err != ESP_OK) {
        /* V3.4 review H9 — an AP outage is the exact scenario local-first exists
         * for. This path used to delay 30 s and esp_restart(), tearing down the
         * running rule engine and schedule watcher every minute, so local
         * automation never survived a router outage. Retry with capped backoff
         * inside the running system instead; the board keeps executing schedules
         * and rules, and the LAN API stays available. Only a missing-credential
         * state still reboots (into BLE provisioning — see above). */
        ESP_LOGW(TAG, "Wi-Fi connect failed (%s) — local automation keeps running, "
                      "retrying with backoff", esp_err_to_name(wifi_err));
        int backoff_s = 10;
        esp_err_t retry = wifi_err;
        while (retry != ESP_OK) {
            vTaskDelay(pdMS_TO_TICKS(backoff_s * 1000));
            if (backoff_s < 300) backoff_s *= 2;
            retry = app_wifi_connect();
            if (retry == ESP_ERR_INVALID_STATE) {
                /* Credentials vanished mid-run — fall back to provisioning. */
                nvs_handle_t fh;
                if (nvs_open_from_partition("fctry", SHE_FCTRY_NAMESPACE, NVS_READWRITE, &fh) == ESP_OK) {
                    nvs_set_u8(fh, SHE_FCTRY_KEY_PROVISIONED, 0);
                    nvs_commit(fh);
                    nvs_close(fh);
                }
                vTaskDelay(pdMS_TO_TICKS(2000));
                esp_restart();
            }
        }
        ESP_LOGI(TAG, "Wi-Fi connected after retry");
    }

    /* 8. MQTT connect (mTLS, cert from fctry NVS) */
    ESP_LOGI(TAG, "Step 8: Starting MQTT client (mTLS)...");
    /* Diagnostic: mbedtls returns MBEDTLS_ERR_SSL_INTERNAL_ERROR (-0x6C00) when an
     * internal allocation fails, which is indistinguishable from a protocol error
     * in the esp-tls logs. Report heap so a TLS handshake failure can be told apart
     * from a memory exhaustion. */
    ESP_LOGI(TAG, "Heap before MQTT: free=%u min_free=%u largest_block=%u",
             (unsigned)esp_get_free_heap_size(),
             (unsigned)esp_get_minimum_free_heap_size(),
             (unsigned)heap_caps_get_largest_free_block(MALLOC_CAP_8BIT));
    /* F7 fix: bounded retry with backoff, then reboot to a clean state
     * instead of running headless forever without cloud connectivity. */
    int mqtt_attempts = 0;
    esp_err_t mqtt_err = mqtt_client_start(node);
    while (mqtt_err != ESP_OK && mqtt_attempts < 3) {
        mqtt_attempts++;
        ESP_LOGW(TAG, "MQTT start failed (attempt %d/3) — retrying in 10s", mqtt_attempts);
        vTaskDelay(pdMS_TO_TICKS(10000));
        mqtt_err = mqtt_client_start(node);
    }
    if (mqtt_err != ESP_OK) {
        /* V3.4 review H9 — no reboot. The broker being unreachable is a cloud
         * problem, not a board problem: the old path restarted the board 30 s
         * later, which also killed the local automation that had just been
         * started. Keep retrying with capped backoff; esp-mqtt also reconnects
         * on its own once the client exists. */
        ESP_LOGE(TAG, "MQTT start failed after %d attempts — local automation stays "
                      "running, retrying with backoff", mqtt_attempts);
        int backoff_s = 10;
        while (mqtt_err != ESP_OK) {
            vTaskDelay(pdMS_TO_TICKS(backoff_s * 1000));
            if (backoff_s < 300) backoff_s *= 2;
            mqtt_err = mqtt_client_start(node);
        }
        ESP_LOGI(TAG, "MQTT client started after retry");
    }
    /* NOTE: the actual broker connection completes async (MQTT_EVENT_CONNECTED).
     * Runtime drops are handled by the OTA health check (step 12) + esp-mqtt
     * reconnect, not here. */

    /* 9. Start esp_local_ctrl (mDNS + HTTPS + PoP)
     *
     * NOT fatal. local_ctrl_start() returns ESP_FAIL when fctry NVS holds no
     * device cert — which is the CORRECT behaviour on a production board, since
     * it must refuse plain HTTP rather than silently downgrade. But wrapping
     * that in ESP_ERROR_CHECK turned an optional LAN convenience into a boot
     * loop: the board aborted here, rebooted, and aborted again ~24 s later,
     * forever — never reaching Step 13, never accepting an OTA, and flooding the
     * console so the real cause (unprovisioned fctry) was hard to see.
     *
     * Nothing downstream depends on the local-control server, so degrade and
     * carry on. A board with no factory cert still runs the relay driver, the
     * schedule watcher and OTA — it just has no LAN HTTPS endpoint. */
    esp_err_t lc_err = local_ctrl_start(node);
    if (lc_err != ESP_OK) {
        ESP_LOGW(TAG, "Step 9: local control unavailable (%s) — continuing without it",
                 esp_err_to_name(lc_err));
        ESP_LOGW(TAG, "  Local HTTPS needs a device cert in fctry NVS. Provision with");
        ESP_LOGW(TAG, "  scripts/issue-device-cert.py -> build-device-nvs.py -> flash-fctry.py");
        ESP_LOGW(TAG, "  (the full command list is logged at Step 6).");
    } else {
        ESP_LOGI(TAG, "Step 9: Local control started (mDNS _she_ctrl._tcp + HTTPS :443)");
    }

    /* 10. Start energy_monitor (R8/R16 only) */
#ifdef CONFIG_SHE_HAS_PZEM
    energy_monitor_start();
    ESP_LOGI(TAG, "Step 10: Energy monitor started (5s poll)");
#else
    ESP_LOGI(TAG, "Step 10: Energy monitor disabled (no PZEM on this SKU)");
    log_heap("boot/step10");
#endif

    /* 11. Start voice_control (R16 only) */
#ifdef CONFIG_SHE_R16
    voice_control_init();
    voice_control_start();
    ESP_LOGI(TAG, "Step 11: Voice control started (Picovoice 'Hey Sheba')");
#else
    ESP_LOGI(TAG, "Step 11: Voice control disabled (R16 only)");
    log_heap("boot/step11");
#endif

    /* 12. Start OTA handler — if PENDING_VERIFY, start 5-min health check */
    log_heap("boot/step12");
    if (ota_handler_is_pending_verify()) {
        ESP_LOGW(TAG, "Step 12: OTA PENDING_VERIFY — starting 5-min health check task");
        xTaskCreate(ota_health_check_task, "ota_health_check", 4096, NULL, 3, NULL);
    } else {
        ESP_LOGI(TAG, "Step 12: No OTA pending — skipping health check");
    }

    /* Start feedback monitor task (after Wi-Fi + MQTT so it can publish).
     * Skipped in direct-GPIO relay mode: the task drives GPIO 18 as the CD4051
     * mux-select C, which is a relay output in that mode. Guarding only the
     * init() was not enough — the task is started separately here and was still
     * clobbering the pin. */
    if (board_uses_input_expanders) {
        /* No CD4051 on this board — see the Step 3b note above. Do not start
         * its task either; it would drive GPIO 4/5 and fight the bus-1 input
         * expanders. */
        ESP_LOGI(TAG, "Feedback monitor task not started (board uses bus-1 input expanders)");
    } else if (board_uses_cd4051) {
        feedback_monitor_start();
        ESP_LOGI(TAG, "Feedback monitor task started");
    } else if (relay_driver_is_direct_gpio()) {
        ESP_LOGW(TAG, "Feedback monitor task SKIPPED — GPIO 18 is a direct relay output");
    } else {
        ESP_LOGW(TAG, "Feedback monitor task SKIPPED — no active board profile");
    }

    /* The button task was already started before Step 6, so that it also exists
     * on the provisioning path — see the note there. Starting it again here would
     * create a second task polling GPIO0 alongside the first. */

    /* The schedule watcher, rule engine and time keeper were moved to Step 5e
     * (V3.4 review H9) so they run even when the cloud never comes up. */

    /* 13. Main loop: publish heartbeat + telemetry every 60s */
    ESP_LOGI(TAG, "========================================");
    ESP_LOGI(TAG, "  Boot complete — entering main loop");
    ESP_LOGI(TAG, "========================================");

    int64_t next_publish_ms = 0;   /* publish immediately on first pass */
    while (true) {
        /* M6 two-way sync: a wall-switch flip must reach the app within the
         * §5.5.2 ≤500 ms budget. The switch ISR/task only sets a channel
         * bitmask (local_ctrl_take_params_publish_mask); we publish the delta
         * here on the main task. A dedicated 2 KB "params_pub" task was tried
         * first and stack-overflowed on the very first flip, panicking the
         * board — see the note in local_ctrl.c. The delta payload is ~200 B
         * (only the flipped relay), so it fits the heap even when the full
         * ~8 KB node snapshot would not.
         *
         * The heap guard keeps a publish from running while a TLS handshake
         * has eaten the heap: the delta stays pending (the take is skipped)
         * and goes out on a later tick once the heap recovers. */
        const bool heap_ok = esp_get_free_heap_size() > 10000 &&
                             heap_caps_get_largest_free_block(MALLOC_CAP_8BIT) > 2800;
        if (heap_ok) {
            uint32_t mask = local_ctrl_take_params_publish_mask();
            if (mask != 0) mqtt_publish_params_local_channels(node, mask);
        }

        /* Sample diagnostics first, then publish params/local (V3-FIRMWARE §4 step 13).
         * Order matters — publishing first would ship the previous sample. */
        const int64_t now_ms = esp_timer_get_time() / 1000;
        if (now_ms >= next_publish_ms) {
            if (heap_ok) {
                sample_diagnostics(node);
                mqtt_publish_params_local(node);
                next_publish_ms = now_ms + 60000;
            } else {
                next_publish_ms = now_ms + 2000;   /* heap busy — retry soon */
            }
        }

        /* Drain a queued OTA success report once the link is back (M14). */
        if (ota_success_report_pending && link_is_up()) {
            mqtt_publish_ota_status("success", esp_app_get_description()->version, NULL);
            ota_success_report_pending = false;
        }

        vTaskDelay(pdMS_TO_TICKS(200));
    }
}
