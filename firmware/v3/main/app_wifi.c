/* =============================================================================
 * SHE V3 firmware — app_wifi.c
 * =============================================================================
 * V3-FIRMWARE §2.2.
 * ==========================================================================*/

#include "app_wifi.h"
#include "esp_log.h"
#include "esp_wifi.h"
#include "nvs_flash.h"
#include "freertos/FreeRTOS.h"
#include "freertos/event_groups.h"
#include "freertos/task.h"   /* FW-10 — the deferred-backoff reconnect task */
#include <string.h>

static const char *TAG = "she_wifi";

#define WIFI_CONNECTED_BIT  BIT0
#define WIFI_FAIL_BIT       BIT1
#define MAX_RETRY           5

static EventGroupHandle_t s_wifi_event_group;
static int s_retry_count = 0;
static bool s_connected = false;

/* FW-10: the reconnect backoff used to be a vTaskDelay() INSIDE the event
 * handler, parking the shared default event loop (sys_evt) for up to 8 s per
 * retry — ~15 s across one five-attempt failure sequence — and starving every
 * other subscriber of that loop (IP_EVENT, mDNS, provisioning events) behind
 * it. The handler now only hands the backoff to this task and returns
 * immediately; the sleep + esp_wifi_connect() happen here, off the loop. */
static TaskHandle_t s_reconnect_task = NULL;

/* Cumulative disconnects since boot — reported on the `telemetry` topic so the
 * cloud can chart link stability. Distinct from s_retry_count, which resets to 0
 * on every successful connect. */
static uint32_t s_disconnect_count = 0;

/* True while wifi_prov_mgr owns the STA connection — see app_wifi.h. */
static bool s_provisioning_active = false;

void app_wifi_set_provisioning_active(bool active) {
    s_provisioning_active = active;
}

uint32_t app_wifi_disconnect_count(void) {
    return s_disconnect_count;
}

/* Deferred reconnect worker (FW-10). Parks until the event handler requests a
 * retry — the notification VALUE is the backoff in milliseconds — then sleeps
 * and reconnects. esp_wifi_connect() is thread-safe (it posts to the Wi-Fi
 * driver task), and a redundant call after an already-successful retry simply
 * returns ESP_ERR_WIFI_CONN, exactly like the old inline path. Task-notify
 * pattern per net_discovery.c's tls_gate_task. */
static void wifi_reconnect_task(void *arg) {
    (void)arg;
    uint32_t backoff_ms = 0;
    while (true) {
        (void)xTaskNotifyWait(0, 0xFFFFFFFFUL, &backoff_ms, portMAX_DELAY);
        vTaskDelay(pdMS_TO_TICKS(backoff_ms));
        esp_wifi_connect();
    }
}

static void event_handler(void *arg, esp_event_base_t event_base,
                          int32_t event_id, void *event_data) {
    if (event_base == WIFI_EVENT && event_id == WIFI_EVENT_STA_START) {
        /* wifi_prov_mgr starts the driver itself, and at that point no SSID is
         * configured yet — esp_wifi_connect() would just fail with
         * ESP_ERR_WIFI_SSID and emit no STA_DISCONNECTED event. Let the manager
         * do the connecting while it owns the session. */
        if (!s_provisioning_active) {
            esp_wifi_connect();
        }
    } else if (event_base == WIFI_EVENT && event_id == WIFI_EVENT_STA_DISCONNECTED) {
        s_connected = false;
        s_disconnect_count++;
        if (s_provisioning_active) {
            /* The provisioning manager is driving the connection and counting the
             * failures itself. Racing it here (a second esp_wifi_connect() from
             * our deferred task) is what left the board retrying forever instead
             * of concluding that the join had failed. */
            return;
        }
        if (s_retry_count < MAX_RETRY) {
            /* F11 fix: exponential backoff — 500ms, 1s, 2s, 4s, 8s (cap 10s).
             * Gentler on the AP and on the event task than a tight retry loop.
             * FW-10: the sleep runs in s_reconnect_task, not here, so the
             * shared event loop is never blocked by the backoff. */
            int backoff_ms = 500 << s_retry_count;
            if (backoff_ms > 10000) backoff_ms = 10000;
            s_retry_count++;
            ESP_LOGI(TAG, "Retrying Wi-Fi connect (%d/%d) in %dms", s_retry_count, MAX_RETRY, backoff_ms);
            if (s_reconnect_task != NULL) {
                xTaskNotify(s_reconnect_task, (uint32_t)backoff_ms, eSetValueWithOverwrite);
            } else {
                /* Task creation failed at init (out of memory) — degrade to a
                 * retry without backoff rather than blocking the event loop. */
                esp_wifi_connect();
            }
        } else {
            xEventGroupSetBits(s_wifi_event_group, WIFI_FAIL_BIT);
        }
    } else if (event_base == WIFI_EVENT && event_id == WIFI_EVENT_STA_CONNECTED) {
        /* FW-10: association succeeded — hand the next drop a fresh retry
         * budget. Resetting only on GOT_IP left s_retry_count pinned at
         * MAX_RETRY whenever the link associated without completing DHCP (or
         * dropped again before an IP arrived), so after 5 total attempts ever
         * the handler stopped calling esp_wifi_connect() at all. */
        s_retry_count = 0;
    } else if (event_base == IP_EVENT && event_id == IP_EVENT_STA_GOT_IP) {
        ip_event_got_ip_t *event = (ip_event_got_ip_t *)event_data;
        ESP_LOGI(TAG, "Got IP: " IPSTR, IP2STR(&event->ip_info.ip));
        s_retry_count = 0;
        s_connected = true;
        xEventGroupSetBits(s_wifi_event_group, WIFI_CONNECTED_BIT);
    }
}

esp_err_t app_wifi_init(void) {
    s_wifi_event_group = xEventGroupCreate();

    ESP_ERROR_CHECK(esp_netif_init());
    ESP_ERROR_CHECK(esp_event_loop_create_default());
    esp_netif_create_default_wifi_sta();

    wifi_init_config_t cfg = WIFI_INIT_CONFIG_DEFAULT();
    ESP_ERROR_CHECK(esp_wifi_init(&cfg));

    /* FW-10: start the deferred-backoff reconnect worker before any event can
     * request a retry. Same shape as the other she_* helper tasks (3072-byte
     * stack, like local_rules.c's she_rules). */
    if (xTaskCreate(wifi_reconnect_task, "she_wifi_retry", 3072, NULL, 5,
                    &s_reconnect_task) != pdPASS) {
        /* Not fatal: the handler falls back to a backoff-less retry. Flag it —
         * silent task-creation failure is how dead subsystems are born. */
        s_reconnect_task = NULL;
        ESP_LOGE(TAG, "Reconnect task not created (OOM?) — retries lose their backoff");
    }

    esp_event_handler_instance_t instance_any_id;
    esp_event_handler_instance_t instance_got_ip;
    ESP_ERROR_CHECK(esp_event_handler_instance_register(WIFI_EVENT, ESP_EVENT_ANY_ID,
                                                         &event_handler, NULL, &instance_any_id));
    ESP_ERROR_CHECK(esp_event_handler_instance_register(IP_EVENT, IP_EVENT_STA_GOT_IP,
                                                         &event_handler, NULL, &instance_got_ip));

    ESP_ERROR_CHECK(esp_wifi_set_mode(WIFI_MODE_STA));

    ESP_LOGI(TAG, "Wi-Fi subsystem initialized (STA mode)");
    return ESP_OK;
}

esp_err_t app_wifi_connect(void) {
    ESP_ERROR_CHECK(esp_wifi_start());

    /* Distinguish "no SSID stored at all" from "SSID stored, association
     * failed". The two need opposite handling in main.c: the first means the
     * device is not really provisioned, the second means the AP is down or the
     * password is wrong.
     *
     * The previous check — nvs_open("nvs.net80211") — could not tell them
     * apart. The Wi-Fi driver creates that namespace during esp_wifi_init(),
     * so it opens successfully even on a board that has never been
     * provisioned. The connect then fails inside the STA_START handler
     * (esp_wifi_connect() -> ESP_ERR_WIFI_SSID, logged as "invalid ssid"), and
     * that failure emits no STA_DISCONNECTED event, so WIFI_FAIL_BIT is never
     * set and the caller eats the full 30s timeout with no idea why.
     *
     * esp_wifi_get_config() reports what the driver actually loaded, which is
     * the honest answer. esp_wifi_start() has already re-applied the stored
     * config synchronously by the time it returns. */
    wifi_config_t conf = {0};
    if (esp_wifi_get_config(WIFI_IF_STA, &conf) == ESP_OK && conf.sta.ssid[0] == '\0') {
        ESP_LOGE(TAG, "No SSID configured — this device has no Wi-Fi credentials");
        return ESP_ERR_INVALID_STATE;
    }

    /* Wait for connection or timeout (30s) */
    EventBits_t bits = xEventGroupWaitBits(s_wifi_event_group,
        WIFI_CONNECTED_BIT | WIFI_FAIL_BIT,
        pdFALSE, pdFALSE,
        pdMS_TO_TICKS(30000));

    if (bits & WIFI_CONNECTED_BIT) {
        ESP_LOGI(TAG, "Connected to Wi-Fi");
        return ESP_OK;
    } else {
        ESP_LOGE(TAG, "Failed to connect to Wi-Fi within 30s");
        return ESP_FAIL;
    }
}

bool app_wifi_is_connected(void) {
    return s_connected;
}
