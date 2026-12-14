/* =============================================================================
 * SHE V3 firmware — local_ctrl.c
 * =============================================================================
 * V3-FIRMWARE §7. P1-1 (PoP constant-time compare).
 * ==========================================================================*/

#include "local_ctrl.h"
#include "local_ext.h"        /* local-first kit: /she/schedule*, /she/scene*, /she/rules, /she/clock */
#include "she_mqtt.h"
#include "relay_driver.h"     /* relay_set() / relay_save_state() for the offline control path */
#include "input_monitor.h"    /* V3.4 H10: absolute light set over the 2-way wall switch (SHE-R24) */
#include "nvs_keys.h"
#include "auth_backoff.h"     /* FW-07: per-source 401 backoff (ADR-015 companion) */
#include "esp_timer.h"        /* monotonic seconds for the backoff clock */
#include "lwip/sockets.h"     /* getpeername — peer address for the backoff key */
#include <inttypes.h>         /* PRIu32 — xtensa uint32_t is long unsigned */
#include "esp_log.h"
#include "esp_system.h"       /* esp_get_free_heap_size() for the OOM log */
#include "esp_http_server.h"
#include "esp_https_server.h"

/* ---- mDNS availability ----------------------------------------------------
 *
 * ⚠ This guard used to be `#ifdef CONFIG_MDNS`, which is a PHANTOM SYMBOL.
 * The `espressif/mdns` component's Kconfig defines only MDNS_* options
 * (MDNS_MAX_SERVICES, MDNS_TASK_PRIORITY, MDNS_ENABLE_BROWSE, …) and no bare
 * `MDNS` enable flag — the library is simply active when it is part of the
 * build. That is exactly how esp_local_ctrl pulls it in:
 *     idf_component_optional_requires(PRIVATE espressif__mdns mdns)
 * So `CONFIG_MDNS` was never defined, the #else branch always won, and every
 * board logged "mDNS disabled" and advertised nothing. That is the reason no
 * device was ever discoverable as _she_ctrl._tcp.local.
 *
 * Test for the header instead. It asks the honest question ("can I call the
 * API?"), needs no Kconfig cooperation, and still degrades to the stub when the
 * component has not been fetched. `__has_include` is a GCC/Clang operator, so
 * it is guarded for the (unlikely) case of a preprocessor that lacks it.
 * -------------------------------------------------------------------------*/
#if defined(__has_include)
#  if __has_include("mdns.h")
#    define SHE_HAVE_MDNS 1
#  endif
#endif

#ifdef SHE_HAVE_MDNS
#include "mdns.h"
#endif
#include "mbedtls/constant_time.h"
#include "nvs_flash.h"
#include "cJSON.h"
#include <stdio.h>            /* snprintf */
#include <stdlib.h>
#include <string.h>
#include <ctype.h>            /* tolower — for the mDNS hostname */

static const char *TAG = "she_local";
static she_node_t *g_node = NULL;

/* ---- Read PoP from fctry NVS ---- */
static esp_err_t read_pop(char *pop, size_t pop_len) {
    nvs_handle_t h;
    esp_err_t err = nvs_open_from_partition("fctry", SHE_FCTRY_NAMESPACE, NVS_READONLY, &h);
    if (err != ESP_OK) return err;
    size_t len = pop_len;
    err = nvs_get_str(h, SHE_FCTRY_KEY_POP, pop, &len);
    nvs_close(h);
    return err;
}

/* ---- Constant-time PoP verification (P1-1) ---- */
static bool verify_pop(const char *provided, size_t provided_len) {
    char stored_pop[16] = {0};
    if (read_pop(stored_pop, sizeof(stored_pop)) != ESP_OK) {
        ESP_LOGE(TAG, "Failed to read PoP from fctry NVS");
        return false;
    }
    size_t stored_len = strlen(stored_pop);
    if (provided_len != stored_len) return false;
    /* Constant-time compare via mbedtls_ct_memcmp */
    return mbedtls_ct_memcmp(provided, stored_pop, stored_len) == 0;
}

/* ---- FW-07: per-source auth gate (ADR-015 companion requirement) ----------
 *
 * Every PoP-protected handler goes through here instead of checking the
 * header itself. Order of checks matters:
 *   1. locked-out source → 429 immediately, WITHOUT a PoP compare — the
 *      constant-time compare is not a rate limiter, and the throttle is the
 *      point of the patch (ADR-015 §12 rejected-alternatives note).
 *   2. bad PoP → counted per source IP, 401 as before.
 *   3. good PoP → the source's state is cleared (a real app that failed a
 *      couple of times while its PoP was being re-entered is not punished).
 *
 * The backoff clock is esp_timer seconds: monotonic, no SNTP dependency, so
 * the throttle works on a freshly booted board with no wall clock.
 * -------------------------------------------------------------------------*/
/* lwIP is built dual-stack here (CONFIG_LWIP_IPV6=y), so an IPv4 client can be
 * reported by getpeername() as an IPv4-MAPPED IPv6 address (::ffff:a.b.c.d).
 * Treating AF_INET6 as "unknown" made every LAN client collapse into the
 * untracked zero key — the 401s were counted nowhere and no lock ever fired.
 * Decode the mapped form back to the same network-order key AF_INET gives. */
static uint32_t sockaddr_key(const struct sockaddr_storage *saddr) {
    if (saddr->ss_family == AF_INET) {
        return ((const struct sockaddr_in *)saddr)->sin_addr.s_addr;
    }
    if (saddr->ss_family == AF_INET6) {
        static const uint8_t v4_mapped_prefix[12] = {
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff
        };
        const uint8_t *a =
            (const uint8_t *)&((const struct sockaddr_in6 *)saddr)->sin6_addr;
        if (memcmp(a, v4_mapped_prefix, sizeof(v4_mapped_prefix)) == 0) {
            return (uint32_t)a[12] |
                   ((uint32_t)a[13] << 8) |
                   ((uint32_t)a[14] << 16) |
                   ((uint32_t)a[15] << 24);
        }
    }
    return 0;   /* genuinely unknown/non-IPv4: shared untracked bucket */
}

static uint32_t req_src_ip(httpd_req_t *req) {
    int fd = httpd_req_to_sockfd(req);
    if (fd < 0) return 0;
    struct sockaddr_storage saddr;
    socklen_t slen = sizeof(saddr);
    if (getpeername(fd, (struct sockaddr *)&saddr, &slen) != 0) return 0;
    return sockaddr_key(&saddr);
}

static bool auth_gate(httpd_req_t *req) {
    uint32_t ip = req_src_ip(req);
    uint32_t now = (uint32_t)(esp_timer_get_time() / 1000000ULL);

    if (auth_backoff_locked(ip, now)) {
        char body[80];
        snprintf(body, sizeof(body), "{\"error\":\"auth_backoff\",\"retry_after\":%" PRIu32 "}",
                 auth_backoff_retry_after(ip, now));
        httpd_resp_set_status(req, "429 Too Many Requests");
        httpd_resp_set_type(req, "application/json");
        httpd_resp_sendstr(req, body);
        ESP_LOGW(TAG, "auth backoff: locked source rejected");
        return false;
    }

    char pop_header[16] = {0};
    size_t pop_len = httpd_req_get_hdr_value_len(req, "X-SHE-PoP");
    if (pop_len > 0 && pop_len < sizeof(pop_header)) {
        httpd_req_get_hdr_value_str(req, "X-SHE-PoP", pop_header, sizeof(pop_header));
    }
    if (!verify_pop(pop_header, strlen(pop_header))) {
        auth_backoff_fail(ip, now);
        httpd_resp_set_status(req, "401 Unauthorized");
        httpd_resp_set_type(req, "application/json");
        httpd_resp_sendstr(req, "{\"error\":\"invalid_pop\"}");
        return false;
    }
    auth_backoff_clear(ip, now);
    return true;
}

/* ---- HTTP GET /she/info ---- */
static esp_err_t handler_info(httpd_req_t *req) {
    /* PoP gate: per-source backoff + constant-time compare (FW-07 + P1-1) */
    if (!auth_gate(req)) return ESP_OK;

    /* Build response: {node_id, sku, devices[], params[]} */
    cJSON *root = cJSON_CreateObject();
    cJSON_AddStringToObject(root, "node_id", g_node->node_id);
    cJSON_AddStringToObject(root, "sku", g_node->sku);

    cJSON *devices = cJSON_CreateArray();
    for (int i = 0; i < g_node->device_count; i++) {
        const node_device_t *d = &g_node->devices[i];
        if (strncmp(d->type, "esp.service.", 12) == 0) continue;   /* skip services */
        cJSON *dev = cJSON_CreateObject();
        cJSON_AddStringToObject(dev, "name", d->name);
        cJSON_AddStringToObject(dev, "type", d->type);
        cJSON_AddNumberToObject(dev, "channel", d->channel);

        cJSON *params = cJSON_CreateArray();
        for (int j = 0; j < d->param_count; j++) {
            cJSON *p = cJSON_CreateObject();
            cJSON_AddStringToObject(p, "name", d->params[j].name);
            switch (d->params[j].data_type) {
                case DATA_BOOL:   cJSON_AddBoolToObject(p, "value", d->params[j].last_value.val.b); break;
                case DATA_INT:    cJSON_AddNumberToObject(p, "value", d->params[j].last_value.val.i); break;
                case DATA_FLOAT:  cJSON_AddNumberToObject(p, "value", d->params[j].last_value.val.f); break;
                case DATA_STRING: cJSON_AddStringToObject(p, "value", d->params[j].last_value.val.s ? d->params[j].last_value.val.s : ""); break;
            }
            cJSON_AddItemToArray(params, p);
        }
        cJSON_AddItemToObject(dev, "params", params);
        cJSON_AddItemToArray(devices, dev);
    }
    cJSON_AddItemToObject(root, "devices", devices);

    char *resp = cJSON_PrintUnformatted(root);
    /* cJSON returns NULL when it cannot allocate. On a 24-channel board this
     * payload is large, and the phone's local-mode discovery sweeps the /24
     * calling /she/info — so an allocation failure here is not hypothetical.
     *
     * It used to go straight into strlen(resp), which dereferences NULL:
     *
     *   Guru Meditation Error: Core 1 panic'ed (LoadProhibited)
     *   handler_info at local_ctrl.c:123
     *
     * That panic rebooted the board. It is the real cause of the "device goes
     * silent for no reason" episodes — not power, not brownout.
     *
     * HTTPD_RESP_USE_STRLEN also removes the strlen() call entirely. */
    if (resp == NULL) {
        /* Count BEFORE deleting the tree — reading it afterwards would be a
         * use-after-free in the error path of an out-of-memory handler. */
        const int n_devices = cJSON_GetArraySize(devices);
        cJSON_Delete(root);
        ESP_LOGE(TAG, "/she/info: could not serialise %d devices (heap=%u) — "
                      "answering 500 instead of crashing",
                 n_devices, (unsigned)esp_get_free_heap_size());
        httpd_resp_send_500(req);
        return ESP_FAIL;
    }
    httpd_resp_set_type(req, "application/json");
    httpd_resp_send(req, resp, HTTPD_RESP_USE_STRLEN);
    free(resp);
    cJSON_Delete(root);
    return ESP_OK;
}

/* ---- HTTP POST /she/ctrl ---- */
static esp_err_t handler_ctrl(httpd_req_t *req) {
    /* PoP gate: per-source backoff + constant-time compare (FW-07 + P1-1) */
    if (!auth_gate(req)) return ESP_OK;

    /* Parse body: {"device_name":"Relay 1","params":{"Power":true}} */
    char buf[512] = {0};
    int read = httpd_req_recv(req, buf, sizeof(buf) - 1);
    if (read <= 0) {
        httpd_resp_set_status(req, "400 Bad Request");
        return ESP_OK;
    }

    cJSON *root = cJSON_Parse(buf);
    if (!root) {
        httpd_resp_set_status(req, "400 Bad Request");
        httpd_resp_set_type(req, "application/json");
        httpd_resp_sendstr(req, "{\"error\":\"malformed_json\"}");
        return ESP_OK;
    }

    cJSON *dev_name = cJSON_GetObjectItem(root, "device_name");
    cJSON *params = cJSON_GetObjectItem(root, "params");

    if (!cJSON_IsString(dev_name) || !cJSON_IsObject(params)) {
        cJSON_Delete(root);
        httpd_resp_set_status(req, "400 Bad Request");
        httpd_resp_set_type(req, "application/json");
        httpd_resp_sendstr(req, "{\"error\":\"expected device_name:string, params:object\"}");
        return ESP_OK;
    }

    if (!g_node) {
        cJSON_Delete(root);
        httpd_resp_set_status(req, "503 Service Unavailable");
        httpd_resp_set_type(req, "application/json");
        httpd_resp_sendstr(req, "{\"error\":\"node_profile_not_ready\"}");
        return ESP_OK;
    }

    /* Resolve the device by name and apply every writable bool param it declares.
     *
     * This mirrors handle_params_remote() in she_mqtt.c, but for the single-device
     * shape the local API uses. It is the offline path: when the broker is
     * unreachable this is the ONLY way to operate a relay, so it must actually
     * drive the hardware — and it must report failure honestly rather than
     * returning accepted:true for a request it ignored. */
    node_device_t *dev = NULL;
    for (int i = 0; i < g_node->device_count; i++) {
        if (strcmp(g_node->devices[i].name, dev_name->valuestring) == 0) {
            dev = &g_node->devices[i];
            break;
        }
    }

    if (!dev) {
        ESP_LOGW(TAG, "Local control: unknown device '%s'", dev_name->valuestring);
        cJSON_Delete(root);
        httpd_resp_set_status(req, "404 Not Found");
        httpd_resp_set_type(req, "application/json");
        httpd_resp_sendstr(req, "{\"error\":\"unknown_device\"}");
        return ESP_OK;
    }

    int applied = 0;
    for (int j = 0; j < dev->param_count; j++) {
        node_param_t *p = &dev->params[j];
        if (!(p->properties & PROP_WRITE)) {
            continue;                      /* read-only params are not commands */
        }
        cJSON *v = cJSON_GetObjectItem(params, p->name);
        if (!v) {
            continue;
        }
        if (p->data_type == DATA_BOOL && cJSON_IsBool(v)) {
            const bool on = cJSON_IsTrue(v);
            p->last_value.type = DATA_BOOL;
            p->last_value.val.b = on;
            p->dirty = true;

            esp_err_t err;
#if defined(CONFIG_SHE_R24) && SHE_AC_FEEDBACK
            /* V3.4 review H10 — the MQTT, rules and scenes paths make light
             * writes ABSOLUTE (lamp = wall XOR relay on the R24), but this LAN
             * control path and the schedule tick used a plain relay_set(): a
             * blind toggle after any wall-switch change, so the app's "ON"
             * could switch a lamp OFF. Same primitive as she_mqtt.c now. */
            if (input_monitor_is_light_channel(dev->channel)) {
                err = input_monitor_set_light_absolute(dev->channel, on) ? ESP_OK : ESP_FAIL;
            } else
#endif
            {
                err = relay_set(dev->channel, on);
            }
            if (err != ESP_OK) {
                ESP_LOGW(TAG, "Local control: relay_set(ch=%d, %s) failed: %s",
                         dev->channel, on ? "ON" : "OFF", esp_err_to_name(err));
            } else {
                ESP_LOGI(TAG, "Local control: %s (ch %d) -> %s",
                         dev->name, dev->channel, on ? "ON" : "OFF");
                applied++;
            }
        }
    }

    if (applied == 0) {
        cJSON_Delete(root);
        httpd_resp_set_status(req, "400 Bad Request");
        httpd_resp_set_type(req, "application/json");
        httpd_resp_sendstr(req, "{\"error\":\"no_writable_param_applied\"}");
        return ESP_OK;
    }

    /* Persist so the state survives a reboot, and mirror it to the cloud shadow.
     * mqtt_publish_params_local() is a no-op while disconnected, which is exactly
     * what we want offline. */
    relay_save_state();
    mqtt_publish_params_local(g_node);

    char resp[160];
    snprintf(resp, sizeof(resp),
             "{\"accepted\":true,\"device\":\"%s\",\"applied\":%d}",
             dev->name, applied);
    cJSON_Delete(root);
    httpd_resp_set_type(req, "application/json");
    httpd_resp_sendstr(req, resp);
    return ESP_OK;
}

/* ---- Write one connectivity key into BOTH NVS partitions ----
 *
 * she_mqtt reads she_nvs first and falls back to fctry, and fctry holds the
 * factory-reset-proof copy (see nvs_keys.h). Writing only she_nvs would leave the
 * two disagreeing, so a later factory reset would silently revert the device to a
 * stale broker address. Keep them in step.
 */
static esp_err_t write_conn_key(const char *key, const char *value) {
    esp_err_t result = ESP_OK;

    nvs_handle_t h;
    if (nvs_open(SHE_NVS_NAMESPACE, NVS_READWRITE, &h) == ESP_OK) {
        esp_err_t e = nvs_set_str(h, key, value);
        if (e == ESP_OK) e = nvs_commit(h);
        nvs_close(h);
        if (e != ESP_OK) {
            ESP_LOGW(TAG, "Failed to write %s to %s: %s", key, SHE_NVS_NAMESPACE,
                     esp_err_to_name(e));
            result = e;
        }
    } else {
        ESP_LOGW(TAG, "Could not open %s for write", SHE_NVS_NAMESPACE);
        result = ESP_FAIL;
    }

    nvs_handle_t fh;
    if (nvs_open_from_partition("fctry", SHE_FCTRY_NAMESPACE, NVS_READWRITE, &fh) == ESP_OK) {
        esp_err_t e = nvs_set_str(fh, key, value);
        if (e == ESP_OK) e = nvs_commit(fh);
        nvs_close(fh);
        if (e != ESP_OK) {
            ESP_LOGW(TAG, "Failed to write %s to fctry: %s", key, esp_err_to_name(e));
        }
    }
    return result;
}

/* ---- HTTP POST /she/config ----
 *
 * Re-point the device at a different broker/API without a reflash and without
 * losing the Wi-Fi credentials that live in she_nvs. This exists because the
 * broker address is baked into NVS at provisioning time, so a DHCP change used to
 * mean re-provisioning the whole device.
 *
 * Body (both keys optional):
 *   {"mqtt_broker":"mqtts://192.168.1.7:8883","api_base_url":"http://192.168.1.7:8080"}
 */
static esp_err_t handler_config(httpd_req_t *req) {
    /* PoP gate: per-source backoff + constant-time compare (FW-07 + P1-1) */
    if (!auth_gate(req)) return ESP_OK;

    char buf[320] = {0};
    int read = httpd_req_recv(req, buf, sizeof(buf) - 1);
    if (read <= 0) {
        httpd_resp_set_status(req, "400 Bad Request");
        httpd_resp_set_type(req, "application/json");
        httpd_resp_sendstr(req, "{\"error\":\"empty_body\"}");
        return ESP_OK;
    }

    cJSON *root = cJSON_Parse(buf);
    if (!root) {
        httpd_resp_set_status(req, "400 Bad Request");
        httpd_resp_set_type(req, "application/json");
        httpd_resp_sendstr(req, "{\"error\":\"malformed_json\"}");
        return ESP_OK;
    }

    cJSON *broker = cJSON_GetObjectItem(root, "mqtt_broker");
    cJSON *api = cJSON_GetObjectItem(root, "api_base_url");

    if (!cJSON_IsString(broker) && !cJSON_IsString(api)) {
        cJSON_Delete(root);
        httpd_resp_set_status(req, "400 Bad Request");
        httpd_resp_set_type(req, "application/json");
        httpd_resp_sendstr(req, "{\"error\":\"expected mqtt_broker and/or api_base_url\"}");
        return ESP_OK;
    }

    char new_broker[80] = {0};
    char new_api[80] = {0};

    if (cJSON_IsString(broker)) {
        snprintf(new_broker, sizeof(new_broker), "%s", broker->valuestring);
        write_conn_key(SHE_NVS_KEY_MQTT_BROKER, new_broker);
        ESP_LOGI(TAG, "Config: mqtt_broker -> %s", new_broker);
    }
    if (cJSON_IsString(api)) {
        snprintf(new_api, sizeof(new_api), "%s", api->valuestring);
        write_conn_key(SHE_NVS_KEY_API_BASE_URL, new_api);
        ESP_LOGI(TAG, "Config: api_base_url -> %s", new_api);
    }
    cJSON_Delete(root);

    /* Reconnect MQTT so the new address takes effect now rather than at the next
     * reboot — we cannot reboot from here, the board has no working reset line. */
    if (new_broker[0] != '\0' && g_node) {
        mqtt_client_stop();
        esp_err_t e = mqtt_client_start(g_node);
        ESP_LOGI(TAG, "Config: MQTT restarted on new broker: %s", esp_err_to_name(e));
    }

    /* Sized so the compiler can prove no truncation: 42 fixed chars + two
     * 79-char values + NUL = 201, comfortably inside 256. -Werror=format-truncation
     * rejects anything it cannot bound. */
    char resp[256];
    snprintf(resp, sizeof(resp),
             "{\"accepted\":true,\"mqtt_broker\":\"%s\",\"api_base_url\":\"%s\"}",
             new_broker, new_api);
    httpd_resp_set_type(req, "application/json");
    httpd_resp_sendstr(req, resp);
    return ESP_OK;
}

/* ---- Start mDNS advertisement ----
 *
 * Best-effort by design. app_main treats local control as optional (Step 9 logs
 * a warning and carries on when it fails), and wrapping these calls in
 * ESP_ERROR_CHECK defeated that: a failure here aborted the whole application
 * instead of returning, so a board whose mDNS could not start would boot-loop
 * even though the HTTPS server — the part that actually accepts commands —
 * would have been fine.
 *
 * Every step therefore logs and returns. mDNS is discovery sugar; losing it
 * means the app has to be told the device's address instead of finding it by
 * name, which is not worth a reboot. */
static void start_mdns(she_node_t *node) {
#ifdef SHE_HAVE_MDNS
    esp_err_t err = mdns_init();
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "mDNS init failed (%s) — not advertising %s.%s",
                 esp_err_to_name(err), SHE_MDNS_SERVICE_TYPE, SHE_MDNS_PROTO);
        return;
    }

    /* Hostname = node_id, lowercased: "SHE-R24-AABBCC" -> "she-r24-aabbcc.local" */
    char hostname[32];
    int n = snprintf(hostname, sizeof(hostname), "%s",
                     node->node_id ? node->node_id : "she-node");
    if (n < 0 || (size_t)n >= sizeof(hostname)) {
        ESP_LOGW(TAG, "node_id too long for an mDNS hostname — skipping advertisement");
        return;
    }
    for (char *p = hostname; *p; p++) *p = (char)tolower((unsigned char)*p);

    err = mdns_hostname_set(hostname);
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "mdns_hostname_set('%s') failed: %s", hostname, esp_err_to_name(err));
        return;
    }

    err = mdns_service_add(hostname, SHE_MDNS_SERVICE_TYPE, SHE_MDNS_PROTO, SHE_MDNS_PORT, NULL, 0);
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "mdns_service_add(%s.%s) failed: %s",
                 SHE_MDNS_SERVICE_TYPE, SHE_MDNS_PROTO, esp_err_to_name(err));
        return;
    }

    /* Kit P11: carry the node id in the TXT record so a resolver can enumerate
     * every board on the LAN WITHOUT probing each one's /she/info. The hostname
     * above is already per-board (derived from node_id), which is what stops two
     * boards collapsing into one mDNS instance. */
    mdns_txt_item_t txt[] = {
        { "node_id", (char *)(node->node_id ? node->node_id : "") },
        { "sku",     (char *)(node->sku ? node->sku : "") },
    };
    err = mdns_service_txt_set(SHE_MDNS_SERVICE_TYPE, SHE_MDNS_PROTO, txt,
                               sizeof(txt) / sizeof(txt[0]));
    if (err != ESP_OK) {
        /* Not fatal: discovery still works via the service type + /she/info. */
        ESP_LOGW(TAG, "mdns_service_txt_set failed: %s", esp_err_to_name(err));
    }

    ESP_LOGI(TAG, "mDNS: %s.%s.%s.local. -> :%d",
             hostname, SHE_MDNS_SERVICE_TYPE, SHE_MDNS_PROTO, SHE_MDNS_PORT);
#else
    ESP_LOGW(TAG, "mDNS unavailable (mdns.h not found) — %s.%s not advertised. Local control is "
                  "still reachable by IP on :%d; add espressif/mdns to the build to restore discovery.",
             SHE_MDNS_SERVICE_TYPE, SHE_MDNS_PROTO, SHE_MDNS_PORT);
    (void)node;
#endif
}

/* ---- Read a PEM string from fctry NVS (malloc'd, caller frees) ---- */
static esp_err_t read_fctry_pem(const char *key, char **out) {
    nvs_handle_t h;
    esp_err_t err = nvs_open_from_partition("fctry", SHE_FCTRY_NAMESPACE, NVS_READONLY, &h);
    if (err != ESP_OK) return err;
    size_t len = 0;
    err = nvs_get_str(h, key, NULL, &len);
    if (err != ESP_OK || len == 0) {
        nvs_close(h);
        return ESP_FAIL;
    }
    *out = malloc(len);
    if (!*out) {
        nvs_close(h);
        return ESP_ERR_NO_MEM;
    }
    err = nvs_get_str(h, key, *out, &len);
    nvs_close(h);
    return err;
}

/* ---- Register /she/info + /she/ctrl on a started server ---- */
static esp_err_t register_uris(httpd_handle_t server) {
    httpd_uri_t uri_info = {
        .uri = "/she/info", .method = HTTP_GET, .handler = handler_info,
    };
    ESP_ERROR_CHECK(httpd_register_uri_handler(server, &uri_info));

    httpd_uri_t uri_ctrl = {
        .uri = "/she/ctrl", .method = HTTP_POST, .handler = handler_ctrl,
    };
    ESP_ERROR_CHECK(httpd_register_uri_handler(server, &uri_ctrl));

    httpd_uri_t uri_config = {
        .uri = "/she/config", .method = HTTP_POST, .handler = handler_config,
    };
    esp_err_t cfg_err = httpd_register_uri_handler(server, &uri_config);
    if (cfg_err != ESP_OK) return cfg_err;

    /* Kit: schedules / scenes / rules / clock over the same PoP-protected
     * server. The mobile app already calls /she/schedule* — see
     * LocalControlService.listSchedules(). */
    esp_err_t ext_err = local_ext_register(server);
    if (ext_err != ESP_OK) {
        /* V3.4 review H8 — loud, not quiet: a missing kit route means the
         * app's offline scenes/rules/clock features 404 against this board. */
        ESP_LOGE(TAG, "Local ext API registration failed: %s — offline scenes/rules/clock "
                       "will 404 on this board", esp_err_to_name(ext_err));
        /* Still not fatal: /she/info and /she/ctrl keep working. */
    }
    return ESP_OK;
}

/* ---- Start HTTPS server (F1 fix: real TLS via esp_https_server) ----
 * Uses the factory-issued device cert + key from fctry NVS (same identity
 * as MQTT mTLS). Plain HTTP is only allowed on DevKit bring-up builds. */
static esp_err_t start_https_server(void) {
    char *cert_pem = NULL, *key_pem = NULL;
    bool have_tls = (read_fctry_pem(SHE_FCTRY_KEY_CERT, &cert_pem) == ESP_OK)
                 && (read_fctry_pem(SHE_FCTRY_KEY_KEY, &key_pem) == ESP_OK);

    if (have_tls) {
        httpd_ssl_config_t conf = HTTPD_SSL_CONFIG_DEFAULT();
        conf.httpd.server_port = SHE_MDNS_PORT;
        conf.httpd.ctrl_port = 32768;

        /* Memory discipline for a 24-device board (measured 2026-11-29).
         *
         * HISTORY — do not re-enable keep-alive without reading this.
         *
         * Symptom: after ~50 min of uptime the LAN server stops completing TLS
         * handshakes. TCP still accepts (port 443 open) and then nothing is sent,
         * so curl says "failed to receive handshake" and the app reports the
         * board unreachable while it is perfectly healthy over MQTT. Free heap
         * measured 45 KB after a reboot and 14 KB when it broke.
         *
         * First hypothesis was handshake churn: the app polls every 20 s and
         * keep-alive is off by default, so every poll is a fresh mbedtls
         * alloc/free — ~180 an hour. That hypothesis was WRONG. Enabling
         * keep_alive_enable made the failure *sharper*, not better: the heap sat
         * flat at 48.6 KB for 34 minutes and then dropped 35 KB in a single
         * sample and never recovered. A keep-alive session holds its TLS buffers
         * for the whole life of the connection, so the churn was replaced by one
         * ~32 KB allocation that is never released.
         *
         * So keep-alive stays OFF. What remains here addresses socket
         * exhaustion only, without pinning buffers:
         *   lru_purge      reclaim a stale socket instead of refusing the phone
         *   max_open_sockets bounded, because exactly one phone talks to this
         *                  server (default 7 wastes ~7 KB of socket structs)
         *
         * The 35 KB allocation is still unidentified. she_mqtt.c logs free heap
         * on every publish cycle so the next occurrence names its own cause. */
        conf.httpd.keep_alive_enable = false;
        conf.httpd.lru_purge_enable = true;
        conf.httpd.max_open_sockets = 4;   /* one phone + spare; default is 7 */
        /* V3.4 review H8 — the ESP-IDF default is 8 URI handlers. This server
         * registers 14 (3 core + 11 kit routes), so the 9th registration failed
         * with ESP_ERR_HTTPD_HANDLERS_FULL and six routes — scene apply/remove,
         * rules get/post/remove and clock — never existed on any board. The
         * bench log showed "no slots left" at boot and it was dismissed as
         * cosmetic; it is not. */
        conf.httpd.max_uri_handlers = 16;

        conf.servercert = (const uint8_t *)cert_pem;
        conf.servercert_len = strlen(cert_pem) + 1;
        conf.prvtkey_pem = (const uint8_t *)key_pem;
        conf.prvtkey_len = strlen(key_pem) + 1;

        httpd_handle_t server = NULL;
        esp_err_t err = httpd_ssl_start(&server, &conf);
        /* Buffers are copied by httpd_ssl_start — free our copies */
        free(cert_pem);
        free(key_pem);
        if (err == ESP_OK) {
            ESP_ERROR_CHECK(register_uris(server));
            ESP_LOGI(TAG, "HTTPS server started on port %d (mDNS _she_ctrl._tcp)", SHE_MDNS_PORT);
            return ESP_OK;
        }
        ESP_LOGE(TAG, "httpd_ssl_start failed: %s", esp_err_to_name(err));
        return err;
    }

    free(cert_pem);
    free(key_pem);
#ifdef CONFIG_SHE_DEVKIT_ESP32
    ESP_LOGW(TAG, "No device cert in fctry NVS — DevKit fallback to PLAIN HTTP on :%d", SHE_MDNS_PORT);
    httpd_handle_t server = NULL;
    httpd_config_t config = HTTPD_DEFAULT_CONFIG();
    config.server_port = SHE_MDNS_PORT;
    config.ctrl_port = 32768;
    if (httpd_start(&server, &config) == ESP_OK) {
        ESP_ERROR_CHECK(register_uris(server));
        return ESP_OK;
    }
    return ESP_FAIL;
#else
    ESP_LOGE(TAG, "No device cert in fctry NVS — refusing plain HTTP (factory provisioning incomplete)");
    return ESP_FAIL;
#endif
}

/* ---- Start local control ---- */
esp_err_t local_ctrl_start(she_node_t *node) {
    g_node = node;
    /* Server first, THEN advertise. The old order advertised a service before
     * anything was listening, so a board that failed to start the HTTPS server
     * (no device cert in fctry NVS) still left an mDNS record behind pointing at
     * a closed port — the app would discover the device and then time out. */
    esp_err_t err = start_https_server();
    if (err != ESP_OK) {
        return err;
    }
    start_mdns(node);
    return ESP_OK;
}
