// =============================================================================
// SHE V3 firmware — local_ext.c (LAN HTTP API: schedules + scenes + rules)
// =============================================================================
// Design notes + endpoint table in local_ext.h.
//
// PoP VERIFICATION
// ----------------
// local_ctrl.c keeps its verifier static, and duplicating SECURITY-SENSITIVE
// code is how two copies drift apart. The 9-digit PoP read + constant-time
// compare is repeated here once, deliberately, calling the SAME primitives
// (fctry NVS read + mbedtls_ct_memcmp) — the alternative (exporting
// local_ctrl's verifier) would change a file the kit tries not to touch.
// If the PoP scheme ever changes, BOTH files change; this comment is the
// tripwire, and the header of each says the same.
// =============================================================================

#include "local_ext.h"

#include <stdio.h>
#include <string.h>
#include <time.h>
#include <inttypes.h>         /* PRIu32 — xtensa uint32_t is long unsigned */

#include "lwip/sockets.h"     /* getpeername — peer address for the backoff key */

#include "cJSON.h"
#include "esp_log.h"
#include "esp_timer.h"        /* monotonic seconds for the backoff clock */
#include "mbedtls/constant_time.h"
#include "nvs_flash.h"

#include "auth_backoff.h"     /* FW-07: per-source 401 backoff (ADR-015 companion) */
#include "local_ctrl.h"       /* SHE_MDNS_PORT etc. — and the PoP key names */
#include "device_profiles.h"  /* she_node_t — for the params mirror */
#include "local_rules.h"
#include "local_scenes.h"
#include "nvs_keys.h"
#include "relay_driver.h"
#include "schedule_store.h"
#include "she_mqtt.h"         /* mirror local writes to the cloud when online */
#include "time_keeper.h"

static const char *TAG = "she_lext";

/* The node profile, latched by local_ext_set_node() — needed only to mirror
 * relay-affecting changes into params/local. NULL until main.c builds the
 * profile, in which case the mirror is simply skipped. */
static she_node_t *s_node = NULL;

void local_ext_set_node(void *node) {
    s_node = (she_node_t *)node;
}

/* ---- PoP (mirror of local_ctrl.c — see the file header) ------------------- */

static esp_err_t read_pop(char *pop, size_t pop_len) {
    nvs_handle_t h;
    esp_err_t err = nvs_open_from_partition("fctry", SHE_FCTRY_NAMESPACE,
                                            NVS_READONLY, &h);
    if (err != ESP_OK) return err;
    size_t len = pop_len;
    err = nvs_get_str(h, SHE_FCTRY_KEY_POP, pop, &len);
    nvs_close(h);
    return err;
}

static bool verify_pop(const httpd_req_t *req) {
    char provided[16] = {0};
    size_t pop_len = httpd_req_get_hdr_value_len(req, "X-SHE-PoP");
    if (pop_len > 0 && pop_len < sizeof(provided)) {
        httpd_req_get_hdr_value_str(req, "X-SHE-PoP", provided, sizeof(provided));
    }
    char stored[16] = {0};
    if (read_pop(stored, sizeof(stored)) != ESP_OK) {
        ESP_LOGE(TAG, "PoP unreadable from fctry NVS");
        return false;
    }
    if (strlen(provided) != strlen(stored)) return false;
    return mbedtls_ct_memcmp(provided, stored, strlen(stored)) == 0;
}

/* Reject helper: one shape, so every handler reads the same. */
static esp_err_t reject(httpd_req_t *req, const char *status, const char *code);

/* ---- FW-07: per-source auth gate (mirror of local_ctrl.c auth_gate) -------
 * Same order of checks: 429 for a locked source without a PoP compare, 401 +
 * failure counting for a bad PoP, state reset for a good one. Clock is
 * esp_timer seconds — monotonic, no SNTP dependency. */
/* Mirror of local_ctrl.c sockaddr_key(). lwIP is dual-stack here, so IPv4
 * clients may arrive as ::ffff:a.b.c.d; without this the whole LAN shares the
 * untracked zero key and auth_backoff never arms. Keep both copies in sync. */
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

    if (verify_pop(req)) {
        auth_backoff_clear(ip, now);
        return true;
    }
    auth_backoff_fail(ip, now);
    reject(req, "401 Unauthorized", "invalid_pop");
    return false;
}

/* Reject helper: one shape, so every handler reads the same. */
static esp_err_t reject(httpd_req_t *req, const char *status, const char *code) {
    httpd_resp_set_status(req, status);
    httpd_resp_set_type(req, "application/json");
    char body[96];
    snprintf(body, sizeof(body), "{\"error\":\"%s\"}", code);
    httpd_resp_sendstr(req, body);
    return ESP_OK;
}

/* Read the request body with a size cap. Returns 0 on success.
 * 768 B covers the worst legal case with headroom: a 24-action scene
 * serializes to ~609 bytes ({"name":"…","actions":[{"relay":23,"on":false},…]}),
 * and the R24 has 24 channels. Anything bigger is refused rather than
 * truncated — a half-parsed scene is a relay waiting to fire wrong. */
#define LEXT_BODY_MAX 768

static int read_body(httpd_req_t *req, char *buf, size_t buf_len) {
    if (req->content_len >= (int)buf_len) return -1;
    int got = httpd_req_recv(req, buf, buf_len - 1);
    if (got <= 0) return -1;
    buf[got] = '\0';
    return 0;
}

/* After ANY local mutation, re-publish the affected store so the cloud mirror
 * converges without waiting for the 60 s loop (no-op while disconnected —
 * exactly right offline, and the reconnect snapshot covers the gap). */
static void mirror_to_cloud(void) {
    mqtt_publish_schedules();
    mqtt_publish_scenes();
    mqtt_publish_rules();
    if (mqtt_client_is_connected() && s_node) {
        /* Params too: a scene/rule that moved relays changes reported state. */
        mqtt_publish_params_local(s_node);
    }
}

/* =====================================================================
 * SCHEDULES
 * ===================================================================== */

static esp_err_t handler_schedule_list(httpd_req_t *req) {
    if (!auth_gate(req)) return ESP_OK;

    size_t count = 0;
    const she_sched_t *list = schedule_list(&count);

    cJSON *root = cJSON_CreateObject();
    cJSON *arr = cJSON_AddArrayToObject(root, "schedules");
    for (size_t i = 0; i < count; i++) {
        const she_sched_t *s = &list[i];
        if (!s->enabled) continue;
        cJSON *e = cJSON_CreateObject();
        /* Field names mirror what LocalControlService.listSchedules() parses
         * — index/hour/minute/days_mask/relay/action — long names, not the
         * short MQTT ones, because this payload is human-debuggable too. */
        cJSON_AddNumberToObject(e, "index", (double)i);
        cJSON_AddNumberToObject(e, "hour", s->hour);
        cJSON_AddNumberToObject(e, "minute", s->minute);
        cJSON_AddNumberToObject(e, "days_mask", s->days_mask);
        cJSON_AddNumberToObject(e, "relay", s->relay);
        cJSON_AddNumberToObject(e, "action", s->action);
        cJSON_AddNumberToObject(e, "one_shot", s->days_mask == SHE_SCHED_ONE_SHOT ? 1 : 0);
        cJSON_AddItemToArray(arr, e);
    }
    cJSON_AddNumberToObject(root, "count", cJSON_GetArraySize(arr));

    char *resp = cJSON_PrintUnformatted(root);
    httpd_resp_set_type(req, "application/json");
    httpd_resp_send(req, resp, strlen(resp));
    free(resp);
    cJSON_Delete(root);
    return ESP_OK;
}

static esp_err_t handler_schedule_add(httpd_req_t *req) {
    if (!auth_gate(req)) return ESP_OK;

    char buf[LEXT_BODY_MAX] = {0};
    if (read_body(req, buf, sizeof(buf)) != 0) {
        return reject(req, "400 Bad Request", "body_too_large_or_empty");
    }

    cJSON *root = cJSON_Parse(buf);
    if (!root) return reject(req, "400 Bad Request", "malformed_json");

    /* Strict, same as the MQTT path: a missing hour/minute must NOT default
     * to 00:00 — that silently creates a midnight schedule. */
    const cJSON *j_hour = cJSON_GetObjectItem(root, "hour");
    const cJSON *j_min = cJSON_GetObjectItem(root, "minute");
    if (!cJSON_IsNumber(j_hour) || !cJSON_IsNumber(j_min)) {
        cJSON_Delete(root);
        return reject(req, "400 Bad Request", "hour_and_minute_required");
    }

    she_sched_t s;
    memset(&s, 0, sizeof(s));
    s.hour = (uint8_t)j_hour->valuedouble;
    s.minute = (uint8_t)j_min->valuedouble;

    const cJSON *j_mask = cJSON_GetObjectItem(root, "days_mask");
    s.days_mask = cJSON_IsNumber(j_mask) ? (uint8_t)j_mask->valuedouble
                                         : SHE_SCHED_EVERY_DAY;

    const cJSON *j_relay = cJSON_GetObjectItem(root, "relay");
    s.relay = cJSON_IsNumber(j_relay) ? (uint8_t)j_relay->valuedouble : 0;

    const cJSON *j_action = cJSON_GetObjectItem(root, "action");
    s.action = (!cJSON_IsNumber(j_action) || j_action->valuedouble != 0)
                   ? SHE_SCHED_ACTION_ON : SHE_SCHED_ACTION_OFF;

    if (s.hour > 23 || s.minute > 59) {
        cJSON_Delete(root);
        return reject(req, "400 Bad Request", "time_out_of_range");
    }

    int idx = -1;
    esp_err_t err = schedule_add(&s, &idx);
    cJSON_Delete(root);

    if (err != ESP_OK) {
        return reject(req, "507 Insufficient Storage", "schedule_store_full");
    }
    mirror_to_cloud();

    char resp[96];
    snprintf(resp, sizeof(resp), "{\"accepted\":true,\"index\":%d}", idx);
    httpd_resp_set_type(req, "application/json");
    httpd_resp_sendstr(req, resp);
    return ESP_OK;
}

static esp_err_t handler_schedule_remove(httpd_req_t *req) {
    if (!auth_gate(req)) return ESP_OK;

    char buf[64] = {0};
    if (read_body(req, buf, sizeof(buf)) != 0) {
        return reject(req, "400 Bad Request", "body_too_large_or_empty");
    }
    cJSON *root = cJSON_Parse(buf);
    if (!root) return reject(req, "400 Bad Request", "malformed_json");

    const cJSON *j_idx = cJSON_GetObjectItem(root, "index");
    if (!cJSON_IsNumber(j_idx)) {
        cJSON_Delete(root);
        return reject(req, "400 Bad Request", "index_required");
    }
    const int idx = (int)j_idx->valuedouble;
    cJSON_Delete(root);

    if (idx < 0 || idx >= SHE_SCHED_MAX) {
        return reject(req, "400 Bad Request", "index_out_of_range");
    }
    esp_err_t err = schedule_remove(idx);
    if (err != ESP_OK) {
        return reject(req, "404 Not Found", "slot_empty");
    }
    mirror_to_cloud();

    httpd_resp_set_type(req, "application/json");
    httpd_resp_sendstr(req, "{\"removed\":true}");
    return ESP_OK;
}

/* =====================================================================
 * SCENES
 * ===================================================================== */

static void scene_to_json(const she_scene_t *s, int index, cJSON *out) {
    cJSON *e = cJSON_CreateObject();
    cJSON_AddNumberToObject(e, "index", index);
    cJSON_AddStringToObject(e, "name", s->name);
    cJSON *acts = cJSON_AddArrayToObject(e, "actions");
    for (int i = 0; i < s->action_count; i++) {
        cJSON *a = cJSON_CreateObject();
        cJSON_AddNumberToObject(a, "relay", s->actions[i].relay);
        cJSON_AddBoolToObject(a, "on", s->actions[i].on != 0);
        cJSON_AddItemToArray(acts, a);
    }
    cJSON_AddItemToArray(out, e);
}

static esp_err_t handler_scene_list(httpd_req_t *req) {
    if (!auth_gate(req)) return ESP_OK;

    size_t count = 0;
    const she_scene_t *list = local_scenes_list(&count);

    cJSON *root = cJSON_CreateObject();
    cJSON *arr = cJSON_AddArrayToObject(root, "scenes");
    for (size_t i = 0; i < count; i++) {
        if (list[i].enabled) scene_to_json(&list[i], (int)i, arr);
    }
    cJSON_AddNumberToObject(root, "count", cJSON_GetArraySize(arr));

    char *resp = cJSON_PrintUnformatted(root);
    httpd_resp_set_type(req, "application/json");
    httpd_resp_send(req, resp, strlen(resp));
    free(resp);
    cJSON_Delete(root);
    return ESP_OK;
}

static esp_err_t handler_scene_add(httpd_req_t *req) {
    if (!auth_gate(req)) return ESP_OK;

    char buf[LEXT_BODY_MAX] = {0};
    if (read_body(req, buf, sizeof(buf)) != 0) {
        return reject(req, "400 Bad Request", "body_too_large_or_empty");
    }
    cJSON *root = cJSON_Parse(buf);
    if (!root) return reject(req, "400 Bad Request", "malformed_json");

    const cJSON *j_name = cJSON_GetObjectItem(root, "name");
    const cJSON *j_actions = cJSON_GetObjectItem(root, "actions");
    if (!cJSON_IsString(j_name) || !cJSON_IsArray(j_actions)) {
        cJSON_Delete(root);
        return reject(req, "400 Bad Request", "name_and_actions_required");
    }

    she_scene_t sc;
    memset(&sc, 0, sizeof(sc));
    snprintf(sc.name, sizeof(sc.name), "%s", j_name->valuestring);

    int n = cJSON_GetArraySize(j_actions);
    if (n <= 0 || n > SHE_SCENE_MAX_ACTIONS) {
        cJSON_Delete(root);
        return reject(req, "400 Bad Request", "action_count_out_of_range");
    }
    sc.action_count = (uint8_t)n;
    for (int i = 0; i < n; i++) {
        const cJSON *a = cJSON_GetArrayItem(j_actions, i);
        const cJSON *j_relay = cJSON_GetObjectItem(a, "relay");
        const cJSON *j_on = cJSON_GetObjectItem(a, "on");
        if (!cJSON_IsNumber(j_relay) || !cJSON_IsBool(j_on)) {
            cJSON_Delete(root);
            return reject(req, "400 Bad Request", "action_needs_relay_and_on");
        }
        sc.actions[i].relay = (uint8_t)j_relay->valuedouble;
        sc.actions[i].on = cJSON_IsTrue(j_on) ? 1 : 0;
    }
    cJSON_Delete(root);

    int idx = -1;
    esp_err_t err = local_scene_add(&sc, &idx);
    if (err == ESP_ERR_NO_MEM) {
        return reject(req, "507 Insufficient Storage", "scene_store_full");
    }
    if (err != ESP_OK) {
        return reject(req, "400 Bad Request", "invalid_scene");
    }
    mirror_to_cloud();

    char resp[96];
    snprintf(resp, sizeof(resp), "{\"accepted\":true,\"index\":%d}", idx);
    httpd_resp_set_type(req, "application/json");
    httpd_resp_sendstr(req, resp);
    return ESP_OK;
}

static esp_err_t handler_scene_apply(httpd_req_t *req) {
    if (!auth_gate(req)) return ESP_OK;

    char buf[64] = {0};
    if (read_body(req, buf, sizeof(buf)) != 0) {
        return reject(req, "400 Bad Request", "body_too_large_or_empty");
    }
    cJSON *root = cJSON_Parse(buf);
    if (!root) return reject(req, "400 Bad Request", "malformed_json");

    const cJSON *j_idx = cJSON_GetObjectItem(root, "index");
    if (!cJSON_IsNumber(j_idx)) {
        cJSON_Delete(root);
        return reject(req, "400 Bad Request", "index_required");
    }
    const int idx = (int)j_idx->valuedouble;
    cJSON_Delete(root);

    const int driven = local_scene_apply(idx);
    if (driven < 0) {
        return reject(req, "404 Not Found", "slot_empty");
    }
    /* Params mirror: the app's switch states must follow the scene even when
     * the change did not come from the app. */
    mirror_to_cloud();

    char resp[96];
    snprintf(resp, sizeof(resp), "{\"applied\":true,\"driven\":%d}", driven);
    httpd_resp_set_type(req, "application/json");
    httpd_resp_sendstr(req, resp);
    return ESP_OK;
}

static esp_err_t handler_scene_remove(httpd_req_t *req) {
    if (!auth_gate(req)) return ESP_OK;

    char buf[64] = {0};
    if (read_body(req, buf, sizeof(buf)) != 0) {
        return reject(req, "400 Bad Request", "body_too_large_or_empty");
    }
    cJSON *root = cJSON_Parse(buf);
    if (!root) return reject(req, "400 Bad Request", "malformed_json");

    const cJSON *j_idx = cJSON_GetObjectItem(root, "index");
    if (!cJSON_IsNumber(j_idx)) {
        cJSON_Delete(root);
        return reject(req, "400 Bad Request", "index_required");
    }
    const int idx = (int)j_idx->valuedouble;
    cJSON_Delete(root);

    if (idx < 0 || idx >= SHE_SCENE_MAX) {
        return reject(req, "400 Bad Request", "index_out_of_range");
    }
    esp_err_t err = local_scene_remove(idx);
    if (err != ESP_OK) {
        return reject(req, "404 Not Found", "slot_empty");
    }
    mirror_to_cloud();

    httpd_resp_set_type(req, "application/json");
    httpd_resp_sendstr(req, "{\"removed\":true}");
    return ESP_OK;
}

/* =====================================================================
 * RULES
 * ===================================================================== */

static const char *trig_type_name(uint8_t t) {
    switch (t) {
    case SHE_RULE_TRIG_INPUT: return "input";
    case SHE_RULE_TRIG_SENSOR: return "sensor";
    default: return "?";
    }
}

static esp_err_t handler_rule_list(httpd_req_t *req) {
    if (!auth_gate(req)) return ESP_OK;

    size_t count = 0;
    const she_rule_t *list = local_rules_list(&count);

    cJSON *root = cJSON_CreateObject();
    cJSON *arr = cJSON_AddArrayToObject(root, "rules");
    for (size_t i = 0; i < count; i++) {
        const she_rule_t *r = &list[i];
        if (!r->enabled) continue;
        cJSON *e = cJSON_CreateObject();
        cJSON_AddNumberToObject(e, "index", (double)i);
        cJSON_AddStringToObject(e, "name", r->name);

        cJSON *trig = cJSON_CreateObject();
        cJSON_AddStringToObject(trig, "type", trig_type_name(r->trig.type));
        if (r->trig.type == SHE_RULE_TRIG_INPUT) {
            cJSON_AddNumberToObject(trig, "input_channel", r->trig.input_ch);
            cJSON_AddBoolToObject(trig, "input_level", r->trig.input_level != 0);
        } else {
            cJSON_AddNumberToObject(trig, "sensor_kind", r->trig.sensor_kind);
            cJSON_AddStringToObject(trig, "comparator",
                                     r->trig.comparator == SHE_RULE_CMP_ABOVE
                                         ? "above" : "below");
            cJSON_AddNumberToObject(trig, "threshold", r->trig.threshold);
            cJSON_AddNumberToObject(trig, "hysteresis", r->trig.hysteresis);
        }
        cJSON_AddItemToObject(e, "trigger", trig);

        cJSON *act = cJSON_CreateObject();
        if (r->act.type == SHE_RULE_ACT_RELAY) {
            cJSON_AddStringToObject(act, "type", "relay");
            cJSON_AddNumberToObject(act, "relay", r->act.relay);
            cJSON_AddBoolToObject(act, "on", r->act.on != 0);
        } else {
            cJSON_AddStringToObject(act, "type", "scene");
            cJSON_AddNumberToObject(act, "scene_index", r->act.scene_index);
        }
        cJSON_AddItemToObject(e, "action", act);
        cJSON_AddItemToArray(arr, e);
    }
    cJSON_AddNumberToObject(root, "count", cJSON_GetArraySize(arr));

    char *resp = cJSON_PrintUnformatted(root);
    httpd_resp_set_type(req, "application/json");
    httpd_resp_send(req, resp, strlen(resp));
    free(resp);
    cJSON_Delete(root);
    return ESP_OK;
}

static esp_err_t handler_rule_add(httpd_req_t *req) {
    if (!auth_gate(req)) return ESP_OK;

    char buf[LEXT_BODY_MAX] = {0};
    if (read_body(req, buf, sizeof(buf)) != 0) {
        return reject(req, "400 Bad Request", "body_too_large_or_empty");
    }
    cJSON *root = cJSON_Parse(buf);
    if (!root) return reject(req, "400 Bad Request", "malformed_json");

    const cJSON *j_name = cJSON_GetObjectItem(root, "name");
    const cJSON *j_trig = cJSON_GetObjectItem(root, "trigger");
    const cJSON *j_act = cJSON_GetObjectItem(root, "action");
    if (!cJSON_IsString(j_name) || !cJSON_IsObject(j_trig) ||
        !cJSON_IsObject(j_act)) {
        cJSON_Delete(root);
        return reject(req, "400 Bad Request", "name_trigger_action_required");
    }

    she_rule_t r;
    memset(&r, 0, sizeof(r));
    snprintf(r.name, sizeof(r.name), "%s", j_name->valuestring);

    const char *ttype = cJSON_GetObjectItem(j_trig, "type")
                            ? cJSON_GetObjectItem(j_trig, "type")->valuestring
                            : NULL;
    if (ttype && strcmp(ttype, "input") == 0) {
        r.trig.type = SHE_RULE_TRIG_INPUT;
        const cJSON *j_ch = cJSON_GetObjectItem(j_trig, "input_channel");
        const cJSON *j_lvl = cJSON_GetObjectItem(j_trig, "input_level");
        if (!cJSON_IsNumber(j_ch)) {
            cJSON_Delete(root);
            return reject(req, "400 Bad Request", "input_channel_required");
        }
        r.trig.input_ch = (uint8_t)j_ch->valuedouble;
        r.trig.input_level = (cJSON_IsBool(j_lvl) && cJSON_IsTrue(j_lvl)) ? 1 : 0;
    } else if (ttype && strcmp(ttype, "sensor") == 0) {
        r.trig.type = SHE_RULE_TRIG_SENSOR;
        const cJSON *j_kind = cJSON_GetObjectItem(j_trig, "sensor_kind");
        const cJSON *j_th = cJSON_GetObjectItem(j_trig, "threshold");
        const cJSON *j_cmp = cJSON_GetObjectItem(j_trig, "comparator");
        const cJSON *j_hyst = cJSON_GetObjectItem(j_trig, "hysteresis");
        if (!cJSON_IsNumber(j_kind) || !cJSON_IsNumber(j_th)) {
            cJSON_Delete(root);
            return reject(req, "400 Bad Request", "sensor_kind_and_threshold_required");
        }
        r.trig.sensor_kind = (uint8_t)j_kind->valuedouble;
        r.trig.threshold = (float)j_th->valuedouble;
        r.trig.comparator = (j_cmp && cJSON_IsString(j_cmp) &&
                            strcmp(j_cmp->valuestring, "below") == 0)
                                ? SHE_RULE_CMP_BELOW : SHE_RULE_CMP_ABOVE;
        r.trig.hysteresis = cJSON_IsNumber(j_hyst) ? (float)j_hyst->valuedouble
                                                   : 0.0f;
        /* V3.4 review M15 — a zero dead-band makes a noisy sensor chatter: the
         * rule fires and re-arms on consecutive 5 s ticks, driving the relay
         * coil and rewriting the whole NVS blob on every threshold crossing.
         * Enforce a minimum dead-band per sensor kind. */
        if (r.trig.hysteresis < local_rules_min_hysteresis(r.trig.sensor_kind)) {
            r.trig.hysteresis = local_rules_min_hysteresis(r.trig.sensor_kind);
        }
    } else {
        cJSON_Delete(root);
        return reject(req, "400 Bad Request", "unknown_trigger_type");
    }

    const char *atype = cJSON_GetObjectItem(j_act, "type")
                            ? cJSON_GetObjectItem(j_act, "type")->valuestring
                            : NULL;
    if (atype && strcmp(atype, "relay") == 0) {
        r.act.type = SHE_RULE_ACT_RELAY;
        const cJSON *j_relay = cJSON_GetObjectItem(j_act, "relay");
        const cJSON *j_on = cJSON_GetObjectItem(j_act, "on");
        if (!cJSON_IsNumber(j_relay)) {
            cJSON_Delete(root);
            return reject(req, "400 Bad Request", "relay_required");
        }
        r.act.relay = (uint8_t)j_relay->valuedouble;
        r.act.on = (cJSON_IsBool(j_on) && cJSON_IsTrue(j_on)) ? 1 : 0;
    } else if (atype && strcmp(atype, "scene") == 0) {
        r.act.type = SHE_RULE_ACT_SCENE;
        const cJSON *j_si = cJSON_GetObjectItem(j_act, "scene_index");
        if (!cJSON_IsNumber(j_si)) {
            cJSON_Delete(root);
            return reject(req, "400 Bad Request", "scene_index_required");
        }
        r.act.scene_index = (uint8_t)j_si->valuedouble;
    } else {
        cJSON_Delete(root);
        return reject(req, "400 Bad Request", "unknown_action_type");
    }
    cJSON_Delete(root);

    int idx = -1;
    esp_err_t err = local_rule_add(&r, &idx);
    if (err == ESP_ERR_NO_MEM) {
        return reject(req, "507 Insufficient Storage", "rule_store_full");
    }
    if (err != ESP_OK) {
        return reject(req, "400 Bad Request", "invalid_rule");
    }
    mirror_to_cloud();

    char resp[96];
    snprintf(resp, sizeof(resp), "{\"accepted\":true,\"index\":%d}", idx);
    httpd_resp_set_type(req, "application/json");
    httpd_resp_sendstr(req, resp);
    return ESP_OK;
}

static esp_err_t handler_rule_remove(httpd_req_t *req) {
    if (!auth_gate(req)) return ESP_OK;

    char buf[64] = {0};
    if (read_body(req, buf, sizeof(buf)) != 0) {
        return reject(req, "400 Bad Request", "body_too_large_or_empty");
    }
    cJSON *root = cJSON_Parse(buf);
    if (!root) return reject(req, "400 Bad Request", "malformed_json");

    const cJSON *j_idx = cJSON_GetObjectItem(root, "index");
    if (!cJSON_IsNumber(j_idx)) {
        cJSON_Delete(root);
        return reject(req, "400 Bad Request", "index_required");
    }
    const int idx = (int)j_idx->valuedouble;
    cJSON_Delete(root);

    if (idx < 0 || idx >= SHE_RULES_MAX) {
        return reject(req, "400 Bad Request", "index_out_of_range");
    }
    esp_err_t err = local_rule_remove(idx);
    if (err != ESP_OK) {
        return reject(req, "404 Not Found", "slot_empty");
    }
    mirror_to_cloud();

    httpd_resp_set_type(req, "application/json");
    httpd_resp_sendstr(req, "{\"removed\":true}");
    return ESP_OK;
}

/* =====================================================================
 * CLOCK (lets the app warn "board clock not synced — schedules paused")
 * ===================================================================== */

static esp_err_t handler_clock(httpd_req_t *req) {
    if (!auth_gate(req)) return ESP_OK;

    const time_t now = time(NULL);
    char iso[40] = "unset";
    if (now >= 1700000000L) {
        struct tm t;
        gmtime_r(&now, &t);
        strftime(iso, sizeof(iso), "%Y-%m-%dT%H:%M:%SZ", &t);
    }

    char resp[128];
    snprintf(resp, sizeof(resp),
             "{\"coarse\":%s,\"epoch\":%lld,\"iso\":\"%s\"}",
             time_keeper_is_coarse() ? "true" : "false",
             (long long)now, iso);
    httpd_resp_set_type(req, "application/json");
    httpd_resp_sendstr(req, resp);
    return ESP_OK;
}

/* =====================================================================
 * Registration
 * ===================================================================== */

#define REG(server, uri_, method_, handler_)                                        \
    do {                                                                            \
        httpd_uri_t u = {.uri = uri_, .method = method_, .handler = handler_};      \
        esp_err_t e_ = httpd_register_uri_handler(server, &u);                      \
        if (e_ != ESP_OK) {                                                         \
            ESP_LOGE(TAG, "register %s failed: %s", uri_, esp_err_to_name(e_));     \
            return e_;                                                              \
        }                                                                           \
    } while (0)

esp_err_t local_ext_register(httpd_handle_t server) {
    REG(server, "/she/schedule",         HTTP_GET,  handler_schedule_list);
    REG(server, "/she/schedule",         HTTP_POST, handler_schedule_add);
    REG(server, "/she/schedule/remove",  HTTP_POST, handler_schedule_remove);
    REG(server, "/she/scene",            HTTP_GET,  handler_scene_list);
    REG(server, "/she/scene",            HTTP_POST, handler_scene_add);
    REG(server, "/she/scene/apply",      HTTP_POST, handler_scene_apply);
    REG(server, "/she/scene/remove",     HTTP_POST, handler_scene_remove);
    REG(server, "/she/rules",            HTTP_GET,  handler_rule_list);
    REG(server, "/she/rules",            HTTP_POST, handler_rule_add);
    REG(server, "/she/rules/remove",     HTTP_POST, handler_rule_remove);
    REG(server, "/she/clock",            HTTP_GET,  handler_clock);
    ESP_LOGI(TAG, "Local ext API registered: schedules/scenes/rules/clock");
    return ESP_OK;
}
