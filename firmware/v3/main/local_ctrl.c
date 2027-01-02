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
#if CONFIG_SHE_UNIVERSAL_IMAGE
#include "io/she_out_target.h" /* M6 writer convergence: single relay write path */
#endif
#include "nvs_keys.h"
#include "parity/she_parity.h"   /* M4 login/session + settings stores HTTP routes */
#if CONFIG_SHE_UNIVERSAL_IMAGE
#include "board/she_board.h"
#include "relay_profile.h"
#include "config/she_config.h"
#include "settings/she_settings.h"  /* /she/board top-level net from she_net store */
/* Defined in main.c: the boot refusal reason shown on /she/info. */
extern const char *she_boot_refusal_reason(void);
/* The embedded §5.7 configuration page (main/config/web/
 * she_config_page.html, gzipped at build time by main/CMakeLists.txt —
 * ~9.1 KB of flash instead of the ~27 KB source; the ca.pem embed above is
 * the plain-text precedent for this mechanism). */
extern const char she_config_page_start[] asm("_binary_she_config_page_html_gz_start");
extern const char she_config_page_end[]   asm("_binary_she_config_page_html_gz_end");
#endif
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

/* Shared by the M4 parity handlers (local_ctrl.h). */
uint32_t local_ctrl_req_src_ip(httpd_req_t *req) { return req_src_ip(req); }
bool local_ctrl_verify_pop(const char *provided, size_t provided_len) {
    return verify_pop(provided, provided_len);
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
        /* §4.10: auth_gate accepts either a valid PoP machine credential or a
         * valid she_session cookie. No PoP backoff penalty when a session
         * cookie is present (the PoP header simply was not sent). */
        if (she_parity_auth_ok(req)) return true;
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
#if CONFIG_SHE_UNIVERSAL_IMAGE
    {
        const char *refusal = she_boot_refusal_reason();
        if (refusal) cJSON_AddStringToObject(root, "boot_refusal", refusal);
    }
#endif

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
/* M6 two-way sync: a wall-switch flip (SHE_OUT_SRC_SWITCH) calls on_change
 * from the 10 ms she_input_scan task. It must reach the phone app within the
 * §5.5.2 ≤500 ms budget, not wait for the 60 s main-loop publish — but the
 * scan task must NOT do a TLS publish itself. Record the changed channel(s)
 * in a bitmask; the main loop picks it up on its 200 ms tick and publishes a
 * delta params/local for just those channels.
 *
 * ⚠ Do NOT reintroduce a dedicated publish task here. The first version ran
 * mqtt_publish_params_local() on a 2048-byte "params_pub" task; the first
 * wall-switch flip overflowed that stack and panicked the board
 * ("***ERROR*** A stack overflow in task params_pub", reboot → MQTT LWT
 * "offline" → the app could no longer switch the light off). The main task
 * already runs the 60 s full params/local publish and has the stack for it. */
static volatile uint32_t s_params_publish_mask = 0;

/* M6 writer convergence: called from she_out's on_change hook (httpd context
 * for web/app/MQTT writes, the she_input_scan task for switch/delay writes).
 * Mirrors the channel's new state into every writable bool param of the bound
 * device so /she/info params, /she/ctrl reads and the cloud shadow match the
 * relays regardless of who wrote them. Simple struct writes — no locking. */
void local_ctrl_param_notify(uint8_t ch, bool on, she_out_source_t src) {
    if (!g_node) return;
    for (int i = 0; i < g_node->device_count; i++) {
        node_device_t *dev = &g_node->devices[i];
        if (dev->channel != ch) continue;
        for (int j = 0; j < dev->param_count; j++) {
            node_param_t *p = &dev->params[j];
            if (p->data_type != DATA_BOOL || !(p->properties & PROP_WRITE)) continue;
            p->last_value.type = DATA_BOOL;
            p->last_value.val.b = on;
            p->dirty = true;
        }
        ESP_LOGD(TAG, "param notify: %s (ch %u) -> %s",
                 dev->name, (unsigned)ch, on ? "ON" : "OFF");
    }
    /* Only switch/schedule/rule/delay writes need a deferred publish: the
     * HTTP/MQTT handlers already publish their own response. Skip restore so
     * the 24-channel boot replay does not queue a publish storm. */
    if (ch < 32 && src != SHE_OUT_SRC_RESTORE && src != SHE_OUT_SRC_APP &&
        src != SHE_OUT_SRC_MQTT)
        s_params_publish_mask |= (1u << ch);
}

uint32_t local_ctrl_take_params_publish_mask(void) {
    uint32_t m = s_params_publish_mask;
    if (m) s_params_publish_mask &= ~m;   /* a bit set meanwhile survives */
    return m;
}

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

#if CONFIG_SHE_UNIVERSAL_IMAGE
            she_out_t *out = she_out_target_get();
#endif
            esp_err_t err;
#if SHE_AC_FEEDBACK
            /* V3.4 review H10 — the MQTT, rules and scenes paths make light
             * writes ABSOLUTE (lamp = wall XOR relay on the R24/bench24), but
             * this LAN control path and the schedule tick used a plain
             * relay_set(): a blind toggle after any wall-switch change, so the
             * app's "ON" could switch a lamp OFF. Same primitive as she_mqtt.c
             * now. Profile-driven: input_monitor_ac_feedback_enabled() is true
             * only when the active board has feedback lines. */
            if (input_monitor_ac_feedback_enabled() &&
                input_monitor_is_light_channel(dev->channel)
#if CONFIG_SHE_UNIVERSAL_IMAGE
                /* Channel-level gate: a latching/momentary DI switch makes
                 * this a Family A direct-relay channel, so the AC absolute
                 * path must not swallow its OFF command. */
                && she_out_channel_has_feedback(out, dev->channel)
#endif
                ) {
                err = input_monitor_set_light_absolute(dev->channel, on) ? ESP_OK : ESP_FAIL;
#if CONFIG_SHE_UNIVERSAL_IMAGE
                /* M6 writer convergence: the absolute write pulsed the relay
                 * itself, so ADOPT the resulting shadow state into she_out —
                 * the web page's /she/io then agrees with the app. */
                if (err == ESP_OK && out)
                    she_out_adopt_cmd(out, dev->channel,
                                      relay_get(dev->channel), SHE_OUT_SRC_APP);
#endif
            } else
#endif
#if CONFIG_SHE_UNIVERSAL_IMAGE
            /* M6: the app's LAN path now goes through the SAME single write
             * path as the web page (interlock, auto-off, bypass truth, audit
             * source) instead of a bare relay_set() that she_out never saw —
             * the root cause of the app↔web desync. on_change then mirrors
             * the change back into the param store for every writer. */
            if (out) {
                she_out_status_t st = she_out_apply(out, dev->channel, on,
                                                    SHE_OUT_SRC_APP);
                err = (st == SHE_OUT_OK) ? ESP_OK : ESP_FAIL;
            } else
#endif
            {
                err = relay_set(dev->channel, on);
            }
            if (err != ESP_OK) {
                ESP_LOGW(TAG, "Local control: relay write(ch=%d, %s) failed: %s",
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

/* ---- Diagnostics surface: /she/diag/ endpoints (ADR-018 v1.5, S4.4) -------
 *
 * Board identity is settable ONLY here — never through the §5.7 function-config
 * surface. The rare, hazardous operation (profile selection) is separated from
 * the config a homeowner edits, goes through the same FW-07 auth gate as every
 * other local endpoint, and requires an explicit confirm flag. The pick must
 * pass the exact-set probe AND match the factory SKU before it is persisted;
 * it takes effect at the next boot (the profile is resolved once, at boot).
 * A clear endpoint removes the override so a wrong pick is never a dead end.
 */
#if CONFIG_SHE_UNIVERSAL_IMAGE
static esp_err_t diag_send_json(httpd_req_t *req, const char *status, cJSON *root)
{
    char *resp = cJSON_PrintUnformatted(root);
    cJSON_Delete(root);
    if (!resp) { httpd_resp_send_500(req); return ESP_FAIL; }
    httpd_resp_set_status(req, status);
    httpd_resp_set_type(req, "application/json");
    httpd_resp_send(req, resp, HTTPD_RESP_USE_STRLEN);
    free(resp);
    return ESP_OK;
}

/* Read the body and drain any remainder, so a larger JSON never leaves bytes
 * in the socket for the next request. */
static int diag_recv(httpd_req_t *req, char *buf, size_t len)
{
    int total = 0;
    while (total < (int)len - 1) {
        int rd = httpd_req_recv(req, buf + total, len - 1 - total);
        if (rd <= 0) break;
        total += rd;
    }
    buf[total] = '\0';
    /* Drain whatever did not fit. */
    int rest;
    while ((rest = httpd_req_recv(req, buf, len)) > 0) { }
    return total;
}

static esp_err_t read_fctry_sku(char *out, size_t len)
{
    nvs_handle_t h;
    if (!out || len == 0) return ESP_ERR_INVALID_ARG;
    out[0] = '\0';
    esp_err_t err = nvs_open_from_partition("fctry", SHE_FCTRY_NAMESPACE,
                                            NVS_READONLY, &h);
    if (err != ESP_OK) return err;
    size_t n = len;
    err = nvs_get_str(h, SHE_FCTRY_KEY_SKU, out, &n);
    nvs_close(h);
    return err;
}

static esp_err_t handler_diag_profiles(httpd_req_t *req)
{
    if (!auth_gate(req)) return ESP_OK;

    cJSON *root = cJSON_CreateObject();
    if (!root) { httpd_resp_send_500(req); return ESP_FAIL; }
    const she_board_desc_t *resolved = she_board_get();
    cJSON_AddStringToObject(root, "resolved", resolved ? resolved->key : "");
    const char *refusal = she_boot_refusal_reason();
    if (refusal) cJSON_AddStringToObject(root, "refusal", refusal);

    cJSON *arr = cJSON_CreateArray();
    uint8_t n = 0;
    const she_board_desc_t *const *table = she_board_table(&n);
    for (uint8_t i = 0; i < n && arr; i++) {
        cJSON *p = cJSON_CreateObject();
        if (!p) break;
        cJSON_AddStringToObject(p, "key", table[i]->key);
        cJSON_AddStringToObject(p, "sku", table[i]->sku);
        cJSON_AddStringToObject(p, "model", table[i]->model);
        cJSON_AddStringToObject(p, "provenance", table[i]->provenance);
        cJSON_AddNumberToObject(p, "relay_count", table[i]->relay_count);
        cJSON_AddItemToArray(arr, p);
    }
    cJSON_AddItemToObject(root, "profiles", arr);
    return diag_send_json(req, "200 OK", root);
}

static esp_err_t handler_diag_probe(httpd_req_t *req)
{
    if (!auth_gate(req)) return ESP_OK;
    const she_board_desc_t *b = she_board_get();
    cJSON *root = cJSON_CreateObject();
    if (!root) { httpd_resp_send_500(req); return ESP_FAIL; }
    if (!b) {
        cJSON_AddBoolToObject(root, "exact", false);
        cJSON_AddStringToObject(root, "error", "unresolved");
        return diag_send_json(req, "409 Conflict", root);
    }

    she_probe_report_t rep = {0};
    esp_err_t bi = relay_profile_buses_init(b);
    esp_err_t pv = (bi == ESP_OK)
        ? she_board_probe(b, relay_profile_i2c_probe, NULL, &rep) : bi;
    cJSON_AddBoolToObject(root, "exact", pv == ESP_OK && rep.exact);
    cJSON_AddBoolToObject(root, "degraded", rep.degraded);
    if (pv != ESP_OK) cJSON_AddStringToObject(root, "error", esp_err_to_name(pv));
    cJSON *buses = cJSON_CreateArray();
    for (uint8_t i = 0; i < rep.bus_n && buses; i++) {
        cJSON *bu = cJSON_CreateObject();
        if (!bu) break;
        cJSON_AddNumberToObject(bu, "bus", rep.bus[i].bus);
        cJSON_AddNumberToObject(bu, "expected", rep.bus[i].expected_n);
        cJSON_AddNumberToObject(bu, "found", rep.bus[i].found_n);
        cJSON *miss = cJSON_CreateArray();
        for (uint8_t k = 0; k < rep.bus[i].missing_n && miss; k++) {
            cJSON_AddItemToArray(miss, cJSON_CreateNumber(rep.bus[i].missing[k]));
        }
        cJSON_AddItemToObject(bu, "missing", miss);
        cJSON *opt = cJSON_CreateArray();
        for (uint8_t k = 0; k < rep.bus[i].missing_optional_n && opt; k++) {
            cJSON_AddItemToArray(opt, cJSON_CreateNumber(rep.bus[i].missing_optional[k]));
        }
        cJSON_AddItemToObject(bu, "missing_optional", opt);
        cJSON *extra = cJSON_CreateArray();
        for (uint8_t k = 0; k < rep.bus[i].unexpected_n && extra; k++) {
            cJSON_AddItemToArray(extra, cJSON_CreateNumber(rep.bus[i].unexpected[k]));
        }
        cJSON_AddItemToObject(bu, "unexpected", extra);
        cJSON_AddItemToArray(buses, bu);
    }
    cJSON_AddItemToObject(root, "buses", buses);
    return diag_send_json(req, "200 OK", root);
}

static esp_err_t handler_diag_select(httpd_req_t *req)
{
    if (!auth_gate(req)) return ESP_OK;

    char buf[192] = {0};
    if (diag_recv(req, buf, sizeof(buf)) <= 0) {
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
    cJSON *jkey = cJSON_GetObjectItem(root, "key");
    cJSON *jconfirm = cJSON_GetObjectItem(root, "confirm");
    if (!cJSON_IsString(jkey) || !cJSON_IsBool(jconfirm) || !cJSON_IsTrue(jconfirm)) {
        cJSON_Delete(root);
        httpd_resp_set_status(req, "400 Bad Request");
        httpd_resp_set_type(req, "application/json");
        httpd_resp_sendstr(req, "{\"error\":\"expected key and confirm:true\"}");
        return ESP_OK;
    }

    const she_board_desc_t *pick = she_board_by_key(jkey->valuestring);
    if (!pick) {
        cJSON_Delete(root);
        httpd_resp_set_status(req, "404 Not Found");
        httpd_resp_set_type(req, "application/json");
        httpd_resp_sendstr(req, "{\"error\":\"unknown_profile\"}");
        return ESP_OK;
    }

    /* The pick must match the factory SKU: an override that the resolver would
     * reject with FW-BR-01 on every boot is a dead end, not a recovery. */
    char fsku[16] = {0};
    read_fctry_sku(fsku, sizeof(fsku));
    if (fsku[0] && strcmp(fsku, pick->sku) != 0) {
        cJSON_Delete(root);
        cJSON *err = cJSON_CreateObject();
        if (!err) { httpd_resp_send_500(req); return ESP_FAIL; }
        cJSON_AddBoolToObject(err, "ok", false);
        cJSON_AddStringToObject(err, "error", "sku_mismatch");
        cJSON_AddStringToObject(err, "factory_sku", fsku);
        cJSON_AddStringToObject(err, "profile_sku", pick->sku);
        return diag_send_json(req, "409 Conflict", err);
    }

    /* The pick must pass the exact-set probe BEFORE it is persisted. */
    she_probe_report_t rep = {0};
    esp_err_t bi = relay_profile_buses_init(pick);
    esp_err_t pv = (bi == ESP_OK)
        ? she_board_probe(pick, relay_profile_i2c_probe, NULL, &rep) : bi;
    if (pv != ESP_OK || !rep.exact) {
        cJSON_Delete(root);
        cJSON *err = cJSON_CreateObject();
        if (!err) { httpd_resp_send_500(req); return ESP_FAIL; }
        cJSON_AddBoolToObject(err, "ok", false);
        cJSON_AddStringToObject(err, "error", "probe_mismatch");
        cJSON_AddStringToObject(err, "detail",
                                pv != ESP_OK ? esp_err_to_name(pv) : "address set mismatch");
        cJSON_AddNumberToObject(err, "missing", rep.bus_n ? rep.bus[0].missing_n : 0);
        cJSON_AddNumberToObject(err, "unexpected", rep.bus_n ? rep.bus[0].unexpected_n : 0);
        return diag_send_json(req, "409 Conflict", err);
    }

    nvs_handle_t h;
    esp_err_t ne = nvs_open(SHE_NVS_NAMESPACE, NVS_READWRITE, &h);
    if (ne == ESP_OK) {
        ne = nvs_set_str(h, SHE_NVS_KEY_PROFILE, pick->key);
        if (ne == ESP_OK) ne = nvs_commit(h);
        nvs_close(h);
    }
    cJSON_Delete(root);
    if (ne != ESP_OK) {
        cJSON *err = cJSON_CreateObject();
        if (!err) { httpd_resp_send_500(req); return ESP_FAIL; }
        cJSON_AddBoolToObject(err, "ok", false);
        cJSON_AddStringToObject(err, "error", esp_err_to_name(ne));
        return diag_send_json(req, "500 Internal Server Error", err);
    }

    cJSON *ok = cJSON_CreateObject();
    if (!ok) { httpd_resp_send_500(req); return ESP_FAIL; }
    cJSON_AddBoolToObject(ok, "ok", true);
    cJSON_AddStringToObject(ok, "key", pick->key);
    cJSON_AddBoolToObject(ok, "reboot_required", true);
    ESP_LOGI(TAG, "diag: profile override persisted -> %s (applies at next boot)",
             pick->key);
    return diag_send_json(req, "200 OK", ok);
}

static esp_err_t handler_diag_clear(httpd_req_t *req)
{
    if (!auth_gate(req)) return ESP_OK;
    char buf[96] = {0};
    if (diag_recv(req, buf, sizeof(buf)) <= 0) {
        httpd_resp_set_status(req, "400 Bad Request");
        httpd_resp_set_type(req, "application/json");
        httpd_resp_sendstr(req, "{\"error\":\"empty_body\"}");
        return ESP_OK;
    }
    cJSON *root = cJSON_Parse(buf);
    cJSON *jconfirm = root ? cJSON_GetObjectItem(root, "confirm") : NULL;
    if (!cJSON_IsBool(jconfirm) || !cJSON_IsTrue(jconfirm)) {
        cJSON_Delete(root);
        httpd_resp_set_status(req, "400 Bad Request");
        httpd_resp_set_type(req, "application/json");
        httpd_resp_sendstr(req, "{\"error\":\"expected confirm:true\"}");
        return ESP_OK;
    }
    cJSON_Delete(root);

    nvs_handle_t h;
    esp_err_t ne = nvs_open(SHE_NVS_NAMESPACE, NVS_READWRITE, &h);
    if (ne == ESP_OK) {
        ne = nvs_erase_key(h, SHE_NVS_KEY_PROFILE);
        if (ne == ESP_OK || ne == ESP_ERR_NVS_NOT_FOUND) {
            ne = nvs_commit(h);
            if (ne == ESP_OK) ne = ESP_OK;
        }
        nvs_close(h);
    }
    cJSON *ok = cJSON_CreateObject();
    if (!ok) { httpd_resp_send_500(req); return ESP_FAIL; }
    cJSON_AddBoolToObject(ok, "ok", ne == ESP_OK);
    if (ne != ESP_OK) cJSON_AddStringToObject(ok, "error", esp_err_to_name(ne));
    cJSON_AddBoolToObject(ok, "reboot_required", true);
    return diag_send_json(req, ne == ESP_OK ? "200 OK" : "500 Internal Server Error", ok);
}

/* ===========================================================================
 * §5.7 Function & board configuration surface (spec v1.5)
 *
 *   GET  /she/board         resolved profile + probe status + applied config
 *   GET  /she/config/ui     the embedded configuration page (static asset)
 *   GET  /she/config/export the she-config.json file (FW-CF-02: readable
 *                           even when the stored schema is unknown)
 *   POST /she/config/import validate + atomically commit a she-config.json
 *
 * LAN-only, PoP-gated on every data endpoint (FW-07 + P1-1), riding the same
 * HTTPS server as /she/info. Board identity is NOT settable here — that is
 * the diagnostics surface (/she/diag endpoints), a deliberate separation (X2).
 * ==========================================================================*/

static esp_err_t handler_config_ui(httpd_req_t *req)
{
    /* The page itself is a static asset carrying ZERO board data — it must
     * load before the browser can present the PoP prompt, the same way an
     * app serves its login screen unauthenticated. Every endpoint the page
     * then calls (/she/board, export, import) is PoP-gated. The bytes are the
     * gzip artifact embedded at build time. */
    const ssize_t page_len = (ssize_t)(she_config_page_end - she_config_page_start);
    if (page_len <= 0) {
        httpd_resp_send_500(req);
        return ESP_FAIL;
    }
    httpd_resp_set_type(req, "text/html; charset=utf-8");
    httpd_resp_set_hdr(req, "Content-Encoding", "gzip");
    httpd_resp_set_hdr(req, "Cache-Control", "no-store");
    return httpd_resp_send(req, she_config_page_start, page_len);
}

static esp_err_t handler_board(httpd_req_t *req)
{
    if (!auth_gate(req)) return ESP_OK;

    const she_board_desc_t *b = she_board_get();
    cJSON *root = cJSON_CreateObject();
    if (!root) { httpd_resp_send_500(req); return ESP_FAIL; }
    if (!b) {
        cJSON_AddBoolToObject(root, "ok", false);
        cJSON_AddStringToObject(root, "error", "unresolved");
        const char *refusal = she_boot_refusal_reason();
        if (refusal) cJSON_AddStringToObject(root, "boot_refusal", refusal);
        return diag_send_json(req, "409 Conflict", root);
    }

    /* ---- the hardware facts (read-only: pins are firmware data, §5.7) ---- */
    cJSON *prof = cJSON_CreateObject();
    cJSON_AddStringToObject(prof, "key", b->key);
    cJSON_AddStringToObject(prof, "sku", b->sku);
    cJSON_AddStringToObject(prof, "model", b->model);
    cJSON_AddStringToObject(prof, "provenance", b->provenance);
    cJSON_AddNumberToObject(prof, "relays", b->relay_count);
    cJSON_AddNumberToObject(prof, "switch_inputs", b->switch_count);
    cJSON_AddNumberToObject(prof, "feedback_lines", b->feedback_line_n);
    cJSON_AddNumberToObject(prof, "thermo", b->thermo_count);
    cJSON_AddNumberToObject(prof, "buttons", b->button_n);
    cJSON_AddNumberToObject(prof, "eth", (b->net_caps & SHE_NET_ETH) ? 1 : 0);
    /* which environmental sensors this board actually carries (enables are
     * config; existence is wiring) */
    cJSON *scaps = cJSON_CreateObject();
    cJSON_AddBoolToObject(scaps, "dht22", (b->sensors & SHE_SENSOR_BIT_DHT22) != 0);
    cJSON_AddBoolToObject(scaps, "mq135", (b->sensors & SHE_SENSOR_BIT_MQ135) != 0);
    cJSON_AddBoolToObject(scaps, "soil", (b->sensors & SHE_SENSOR_BIT_SOIL) != 0);
    cJSON_AddItemToObject(prof, "sensors", scaps);
    cJSON_AddItemToObject(root, "profile", prof);

    /* KinCony-parity caps (design §4.1): capability-driven page tabs;
     * rtc = profile bit ∧ boot probe, so a missing DS3231 is never advertised. */
    she_parity_add_caps(root, b);

    /* Boot probe outcome (main.c Step 3a note) */
    cJSON *probe = cJSON_CreateObject();
    cJSON_AddBoolToObject(probe, "exact", she_config_probe_was_exact());
    cJSON_AddBoolToObject(probe, "degraded", she_config_probe_was_degraded());
    cJSON_AddItemToObject(root, "probe", probe);
    const char *refusal = she_boot_refusal_reason();
    if (refusal) cJSON_AddStringToObject(root, "boot_refusal", refusal);

    /* ---- the applied function configuration (the editable part) ---------- */
    const she_cfg_t *cfg = she_config_get();
    const she_cfg_report_t *boot_rep = she_config_boot_report();
    cJSON *jc = cJSON_CreateObject();
    cJSON_AddStringToObject(jc, "version", SHE_CFG_SCHEMA);
    cJSON_AddStringToObject(jc, "error_code", boot_rep->error_code);
    if (boot_rep->reason[0]) cJSON_AddStringToObject(jc, "reason", boot_rep->reason);
    cJSON_AddBoolToObject(jc, "used_last_known_good", boot_rep->used_lkg);
    cJSON_AddBoolToObject(jc, "used_defaults", boot_rep->used_defaults);

    if (cfg) {
        /* channels: role + whether a measured feedback line exists */
        cJSON *chans = cJSON_CreateArray();
        uint32_t m_lights = 0, m_sockets = 0;
        for (uint8_t c = 0; c < b->relay_count; c++) {
            cJSON *ch = cJSON_CreateObject();
            cJSON_AddNumberToObject(ch, "i", c);
            const char *role = "custom";
            if (cfg->role[c] == SHE_ROLE_LIGHT)   { role = "light";  m_lights   |= (1u << c); }
            if (cfg->role[c] == SHE_ROLE_SOCKET)  { role = "socket"; m_sockets |= (1u << c); }
            cJSON_AddStringToObject(ch, "role", role);
            bool has_fb = false;
            for (uint8_t f = 0; f < b->feedback_line_n && !has_fb; f++) {
                if (b->feedback_lines[f].channel == c) has_fb = true;
            }
            cJSON_AddBoolToObject(ch, "feedback", has_fb);
            cJSON_AddBoolToObject(ch, "force_off_on_restore",
                                  (cfg->force_off_mask & (1u << c)) != 0);
            cJSON_AddItemToArray(chans, ch);
        }
        cJSON_AddItemToObject(jc, "channels", chans);

        cJSON *groups = cJSON_CreateObject();
        char mask[11];
        snprintf(mask, sizeof(mask), "0x%08" PRIX32, m_lights);
        cJSON_AddStringToObject(groups, "lights", mask);
        snprintf(mask, sizeof(mask), "0x%08" PRIX32, m_sockets);
        cJSON_AddStringToObject(groups, "sockets", mask);
        cJSON *custom = cJSON_CreateArray();
        for (unsigned g = 0; g < SHE_CFG_GROUPS_MAX; g++) {
            cJSON *gc = cJSON_CreateObject();
            cJSON_AddNumberToObject(gc, "id", g + 1);
            snprintf(mask, sizeof(mask), "0x%08" PRIX32, cfg->group_custom[g]);
            cJSON_AddStringToObject(gc, "mask", mask);
            cJSON_AddItemToArray(custom, gc);
        }
        cJSON_AddItemToObject(groups, "custom", custom);
        cJSON_AddItemToObject(jc, "groups", groups);

        cJSON *sens = cJSON_CreateObject();
        cJSON_AddBoolToObject(sens, "dht22", (cfg->sensor_en & SHE_SENSOR_BIT_DHT22) != 0);
        cJSON_AddBoolToObject(sens, "mq135", (cfg->sensor_en & SHE_SENSOR_BIT_MQ135) != 0);
        cJSON_AddBoolToObject(sens, "soil", (cfg->sensor_en & SHE_SENSOR_BIT_SOIL) != 0);
        cJSON *th = cJSON_CreateArray();
        for (uint8_t t = 0; t < SHE_MAX_THERMO; t++) {
            cJSON_AddItemToArray(th, cJSON_CreateBool((cfg->thermo_en & (1u << t)) != 0));
        }
        cJSON_AddItemToObject(sens, "thermo", th);
        cJSON_AddItemToObject(jc, "sensors", sens);

        cJSON *rest = cJSON_CreateObject();
        cJSON_AddStringToObject(rest, "policy",
                                cfg->restore_policy == SHE_RESTORE_OFF ? "off" : "last");
        cJSON_AddItemToObject(jc, "restore", rest);

        cJSON *net = cJSON_CreateObject();
        cJSON_AddBoolToObject(net, "eth_primary", cfg->net_eth_primary != 0);
        cJSON_AddItemToObject(jc, "net", net);

        /* the per-input wall-switch table (§5.5.3 {mode, polarity, target}) */
        cJSON *sws = cJSON_CreateArray();
        for (uint8_t i = 0; i < cfg->input_n; i++) {
            const she_sw_config_t *e = &cfg->in[i];
            cJSON *sw = cJSON_CreateObject();
            cJSON_AddNumberToObject(sw, "input", i);
            static const char *const modes[5] = {
                "disabled", "momentary", "latching", "2way_mains", "bypass_feedback"
            };
            cJSON_AddStringToObject(sw, "mode", modes[e->mode]);
            cJSON_AddStringToObject(sw, "polarity", e->inverted ? "inverted" : "normal");
            if (e->target == 0xFF) cJSON_AddNullToObject(sw, "target");
            else cJSON_AddNumberToObject(sw, "target", e->target);
            cJSON_AddNumberToObject(sw, "debounce", e->debounce_n);
            cJSON_AddItemToArray(sws, sw);
        }
        cJSON_AddItemToObject(jc, "switches", sws);

        /* the measured feedback-line map (capability display, §5.5.3) */
        cJSON *fbs = cJSON_CreateArray();
        for (uint8_t f = 0; f < b->feedback_line_n; f++) {
            cJSON *fb = cJSON_CreateObject();
            cJSON_AddNumberToObject(fb, "channel", b->feedback_lines[f].channel);
            cJSON_AddNumberToObject(fb, "bus", b->feedback_lines[f].bus);
            cJSON_AddNumberToObject(fb, "addr", b->feedback_lines[f].addr);
            cJSON_AddNumberToObject(fb, "bit", b->feedback_lines[f].bit);
            cJSON_AddItemToArray(fbs, fb);
        }
        cJSON_AddItemToObject(root, "feedback_lines", fbs);
    }
    cJSON_AddItemToObject(root, "config", jc);

    /* KinCony-parity §5 /she/board additions (fw, uptime_s, net) used by the
     * parity page's HOME/NETWORK cards; the existing keys above stay intact
     * so the M3 config page is unaffected. */
    cJSON_AddStringToObject(root, "fw", CONFIG_SHE_FIRMWARE_VERSION);
    cJSON_AddNumberToObject(root, "uptime_s",
                            (double)(esp_timer_get_time() / 1000000ULL));
    cJSON *bnet = cJSON_CreateObject();
    const she_settings_t *parity_set = she_settings_get();
    const char *mode = "ap", *ssid = "", *ap_ssid = "";
    bool eth_linked = false;
    if (parity_set) {
        mode = parity_set->net_mode == SHE_NET_ETH_FIRST ? "eth_first"
             : parity_set->net_mode == SHE_NET_STA ? "sta" : "ap";
        ssid = parity_set->net_ssid;
        ap_ssid = parity_set->net_ap_ssid;
        eth_linked = parity_set->net_static_en;
    }
    cJSON_AddStringToObject(bnet, "mode", mode);
    cJSON_AddStringToObject(bnet, "ssid", ssid);
    cJSON_AddStringToObject(bnet, "ap_ssid", ap_ssid);
    cJSON_AddBoolToObject(bnet, "link", true);
    cJSON_AddBoolToObject(bnet, "eth_linked", eth_linked);
    char bnet_ip[40] = "";
    int bfd = httpd_req_to_sockfd(req);
    if (bfd >= 0) {
        struct sockaddr_storage bs;
        socklen_t bl = sizeof(bs);
        if (getsockname(bfd, (struct sockaddr *)&bs, &bl) == 0) {
            uint32_t ip4 = sockaddr_key(&bs);
            if (ip4)
                snprintf(bnet_ip, sizeof(bnet_ip), "%u.%u.%u.%u",
                         (unsigned)(ip4 & 0xff), (unsigned)((ip4 >> 8) & 0xff),
                         (unsigned)((ip4 >> 16) & 0xff), (unsigned)((ip4 >> 24) & 0xff));
        }
    }
    cJSON_AddStringToObject(bnet, "ip", bnet_ip);
    cJSON_AddItemToObject(root, "net", bnet);
    return diag_send_json(req, "200 OK", root);
}

static esp_err_t handler_config_export(httpd_req_t *req)
{
    if (!auth_gate(req)) return ESP_OK;

    const she_board_desc_t *b = she_board_get();
    if (!b) {
        httpd_resp_set_status(req, "409 Conflict");
        httpd_resp_set_type(req, "application/json");
        httpd_resp_sendstr(req, "{\"error\":\"unresolved\"}");
        return ESP_OK;
    }
    const she_cfg_t *cfg = she_config_get();
    if (!cfg) {
        httpd_resp_set_status(req, "503 Service Unavailable");
        httpd_resp_set_type(req, "application/json");
        httpd_resp_sendstr(req, "{\"error\":\"config_not_loaded\"}");
        return ESP_OK;
    }

    /* Heap, not stack: the esp_http_server worker task stack is small, and
     * the file (plus the FW-CF-02 verbatim double-store case) is ~5 KB. */
    char *buf = malloc(SHE_CFG_FILE_JSON_MAX);
    if (!buf) {
        ESP_LOGE(TAG, "/she/config/export: no heap for the %u-byte file",
                 SHE_CFG_FILE_JSON_MAX);
        httpd_resp_send_500(req);
        return ESP_FAIL;
    }
    she_cfg_status_t st = she_config_export(b, she_config_io_nvs(), cfg,
                                            buf, SHE_CFG_FILE_JSON_MAX);
    if (st == SHE_CFG_STORE_ERR) {
        free(buf);
        httpd_resp_send_500(req);
        return ESP_FAIL;
    }
    /* Both OK and BAD_VERSION send the payload — the operator is never
     * locked out of their own data (FW-CF-02). */
    httpd_resp_set_type(req, "application/json");
    httpd_resp_set_hdr(req, "Content-Disposition",
                       "attachment; filename=\"she-config.json\"");
    esp_err_t e = httpd_resp_send(req, buf, HTTPD_RESP_USE_STRLEN);
    free(buf);
    return e;
}

static esp_err_t handler_config_import(httpd_req_t *req)
{
    if (!auth_gate(req)) return ESP_OK;

    const she_board_desc_t *b = she_board_get();
    if (!b) {
        httpd_resp_set_status(req, "409 Conflict");
        httpd_resp_set_type(req, "application/json");
        httpd_resp_sendstr(req, "{\"error\":\"unresolved\"}");
        return ESP_OK;
    }

    char *body = malloc(SHE_CFG_FILE_JSON_MAX + 1);
    if (!body) {
        ESP_LOGE(TAG, "/she/config/import: no heap for the %u-byte body",
                 SHE_CFG_FILE_JSON_MAX);
        httpd_resp_send_500(req);
        return ESP_FAIL;
    }
    int total = diag_recv(req, body, SHE_CFG_FILE_JSON_MAX + 1);
    if (total <= 0) {
        free(body);
        httpd_resp_set_status(req, "400 Bad Request");
        httpd_resp_set_type(req, "application/json");
        httpd_resp_sendstr(req, "{\"error\":\"empty_body\"}");
        return ESP_OK;
    }
    if ((size_t)total > SHE_CFG_FILE_JSON_MAX) {
        free(body);
        httpd_resp_set_status(req, "413 Payload Too Large");
        httpd_resp_set_type(req, "application/json");
        httpd_resp_sendstr(req, "{\"error\":\"file_exceeds_import_bound\"}");
        return ESP_OK;
    }

    she_cfg_report_t rep;
    she_cfg_status_t st = she_config_import(b, she_config_io_nvs(),
                                           body, NULL, &rep);
    free(body);

    /* Live apply: the config import updated the stored + in-RAM config, so ask
     * the scan task to re-derive the wall-switch state machines from it now.
     * Without this a mode change (latching -> momentary etc.) on the config
     * page kept running the boot-time mode until the next reboot. */
    if (st == SHE_CFG_OK) she_out_target_config_changed();

    cJSON *root = cJSON_CreateObject();
    if (!root) { httpd_resp_send_500(req); return ESP_FAIL; }
    cJSON_AddBoolToObject(root, "ok", st == SHE_CFG_OK);
    cJSON_AddStringToObject(root, "version", SHE_CFG_SCHEMA);
    if (st != SHE_CFG_OK) {
        cJSON_AddStringToObject(root, "error", rep.error_code);
        cJSON_AddStringToObject(root, "reason", rep.reason);
        if (rep.file_board[0]) cJSON_AddStringToObject(root, "file_board", rep.file_board);
    }
    const char *status = (st == SHE_CFG_OK)              ? "200 OK"
                       : (st == SHE_CFG_STORE_ERR)       ? "500 Internal Server Error"
                                                         : "422 Unprocessable Entity";
    return diag_send_json(req, status, root);
}
#endif /* CONFIG_SHE_UNIVERSAL_IMAGE */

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

#if CONFIG_SHE_UNIVERSAL_IMAGE
    /* Diagnostics surface (ADR-018 v1.4): profile list / probe / select / clear. */
    httpd_uri_t uri_diag_profiles = {
        .uri = "/she/diag/profiles", .method = HTTP_GET,
        .handler = handler_diag_profiles,
    };
    httpd_uri_t uri_diag_probe = {
        .uri = "/she/diag/probe", .method = HTTP_GET,
        .handler = handler_diag_probe,
    };
    httpd_uri_t uri_diag_select = {
        .uri = "/she/diag/select", .method = HTTP_POST,
        .handler = handler_diag_select,
    };
    httpd_uri_t uri_diag_clear = {
        .uri = "/she/diag/clear", .method = HTTP_POST,
        .handler = handler_diag_clear,
    };
    esp_err_t diag_err = httpd_register_uri_handler(server, &uri_diag_profiles);
    if (diag_err == ESP_OK) diag_err = httpd_register_uri_handler(server, &uri_diag_probe);
    if (diag_err == ESP_OK) diag_err = httpd_register_uri_handler(server, &uri_diag_select);
    if (diag_err == ESP_OK) diag_err = httpd_register_uri_handler(server, &uri_diag_clear);
    if (diag_err != ESP_OK) {
        ESP_LOGW(TAG, "Diagnostics API registration failed: %s",
                 esp_err_to_name(diag_err));
        /* NOT fatal: control and info still work; recovery then needs USB. */
    }

    /* §5.7 function & board configuration surface: the board readout, the
     * embedded page, the JSON file export/import. Every data endpoint is
     * PoP-gated inside the handler (the page is a static asset). */
    httpd_uri_t uri_board = {
        .uri = "/she/board", .method = HTTP_GET, .handler = handler_board,
    };
    httpd_uri_t uri_cfg_ui = {
        .uri = "/she/config/ui", .method = HTTP_GET, .handler = handler_config_ui,
    };
    httpd_uri_t uri_cfg_export = {
        .uri = "/she/config/export", .method = HTTP_GET,
        .handler = handler_config_export,
    };
    httpd_uri_t uri_cfg_import = {
        .uri = "/she/config/import", .method = HTTP_POST,
        .handler = handler_config_import,
    };
    esp_err_t cfg_err2 = httpd_register_uri_handler(server, &uri_board);
    if (cfg_err2 == ESP_OK) cfg_err2 = httpd_register_uri_handler(server, &uri_cfg_ui);
    if (cfg_err2 == ESP_OK) cfg_err2 = httpd_register_uri_handler(server, &uri_cfg_export);
    if (cfg_err2 == ESP_OK) cfg_err2 = httpd_register_uri_handler(server, &uri_cfg_import);
    if (cfg_err2 != ESP_OK) {
        ESP_LOGE(TAG, "§5.7 config-surface registration failed: %s — the web "
                      "config page and file import/export will 404",
                 esp_err_to_name(cfg_err2));
        /* Loud (H8 discipline) but not fatal: control/info keep working. */
    }
#endif

    /* Kit: schedules / scenes / rules / clock over the same PoP-protected
     * server. The mobile app already calls /she/schedule* — see
     * LocalControlService.listSchedules(). */
    /* KinCony-parity M4 routes (§4.2/§4.3/§4.9/§4.10): login/session,
     * settings stores + bundle export/import, system actions. Loud if any
     * route fails to register — the parity page's controls would 404. */
    esp_err_t par_err = she_parity_register_uris(server);
    if (par_err != ESP_OK) {
        ESP_LOGE(TAG, "M4 parity route registration failed: %s — login and "
                      "settings endpoints will 404", esp_err_to_name(par_err));
    }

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

        /* Memory discipline for a 24-device board (measured 2026-11-29,
         * re-diagnosed 2027-01-01).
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
         * So keep-alive stays OFF. Two distinct mechanisms were found on the
         * bench in 2027-01-01 live captures and a 40-request fresh-handshake
         * load test (36/40 pass, 4 timeouts at ~9 s):
         *
         *  1. httpd_ssl_open() runs mbedtls_ssl_handshake() INLINE in the single
         *     httpd thread. SO_RCVTIMEO/SO_SNDTIMEO default to 5 s in
         *     HTTPD_SSL_CONFIG_DEFAULT(), so a peer that opens TCP and stalls or
         *     aborts mid-handshake (the phone's /24 local-discovery sweep, seen
         *     as "mbedtls_ssl_fetch_input error=29312" every ~20 s) holds the
         *     whole server hostage for up to 5 s per stall; several queued stalls
         *     produce the 8-9 s client timeouts. Cap recv/send wait at 2 s:
         *     a healthy LAN handshake completes in ~0.1-0.3 s, so 2 s is ~8x
         *     margin while guaranteeing a stalled peer cannot starve the phone.
         *
         *  2. Each handshake allocates ~4.4 KB RX + ~4.7 KB TX dynamic mbedtls
         *     buffers on a ~37 KB heap shared with the MQTT mTLS client. When
         *     fragmented, "Dynamic Impl: alloc(4437/4770 bytes) failed" ->
         *     -0x7F00 / -0x7280 -> "esp_tls_create_server_session failed".
         *     sdkconfig.defaults halves IN/OUT content len 4096 -> 2048 (broker
         *     cert chain is ~1.7 KB DER, so 2048 still fits), halving those
         *     per-session allocations. Bounding max_open_sockets and backlog
         *     caps concurrent TLS contexts and queued pbufs without pinning
         *     buffers the way keep-alive did. */
        conf.httpd.keep_alive_enable = false;
        conf.httpd.lru_purge_enable = true;
        conf.httpd.max_open_sockets = 2;   /* one phone + one spare; default 7 wastes socket structs */
        conf.httpd.backlog_conn = 2;       /* bound queued TCP connections holding pbufs */
        conf.httpd.recv_wait_timeout = 2;  /* bound a stalled handshake in the single httpd thread */
        conf.httpd.send_wait_timeout = 2;
        /* V3.4 review H8 — the ESP-IDF default is 8 URI handlers. The v1.4
         * note said "14 (3 core + 11 kit)" and set 16; the M1 diagnostics
         * surface added 4 more WITHOUT raising the budget, so on universal
         * builds the last two kit routes (/she/rules/remove, /she/clock)
         * silently never existed — the exact failure mode this comment was
         * written to prevent. The §5.7 config surface adds 4 more.
         * 3 core + 4 diag + 11 kit + 4 config = 22; the M4 parity surface
         * adds 14 more (login/session/logout/password, settings + export/
         * import, system info/sync-time/restart/factory, / and /she/ui) =
         * 36 total, so the budget is 48. Undersizing this silently drops the
         * trailing routes — caught by bench acceptance on /she/ui. */
        conf.httpd.max_uri_handlers = 48;
        /* M4's PUT settings wildcard route needs the wildcard matcher;
         * with the default exact matcher the literal "*" never matches a
         * store name (caught on the bench). */
        conf.httpd.uri_match_fn = httpd_uri_match_wildcard;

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
    /* Same route population as the TLS path above — the H8 URI budget must
     * hold here too (the default of 8 never did on this path). */
    config.max_uri_handlers = 48;
    config.uri_match_fn = httpd_uri_match_wildcard;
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
#if CONFIG_SHE_UNIVERSAL_IMAGE
    /* M6 writer convergence: every she_out relay change mirrors into the
     * param store. Registered before the server starts so the very first
     * write is already converged. */
    she_out_target_set_change_cb(local_ctrl_param_notify);
#endif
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
