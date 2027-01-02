/* =============================================================================
 * SHE V3 firmware — parity/she_parity.c
 * =============================================================================
 * Target glue for the KinCony-parity M4 milestone:
 *   - builds she_settings_profile_t from the resolved board descriptor and
 *     the boot probe (caps.rtc = profile ∧ probe), then boots she_auth and
 *     she_settings before any HTTP route exists;
 *   - registers and serves the M4 HTTP routes on the HTTPS server started by
 *     local_ctrl.c, behind the §4.10 route gate (session cookie / PoP machine
 *     credential, server-side must_change, Origin/Referer CSRF).
 *
 * Memory discipline (§8c): the httpd workers run on 4 KiB stacks, so every
 * multi-KB working set here is a heap block held for the duration of one
 * request and freed on every path. See docs/FIRMWARE-M4-PARITY-SLICE.md §5.
 * ==========================================================================*/

#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "parity/she_parity.h"
#include "auth/she_auth.h"
#include "settings/she_settings.h"
#include "local_ctrl.h"
#include "time_keeper.h"
#include "nvs_keys.h"
#include "io/she_out_target.h"
#include "relay_driver.h"
#include "input_monitor.h"   /* M6: AC-feedback light absolute semantics */
#include "sensors.h"

#include "esp_log.h"
#include "esp_system.h"
#include "esp_timer.h"
#include "esp_heap_caps.h"
#include "esp_https_server.h"
#include "nvs.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "lwip/sockets.h"
#include "lwip/inet.h"
#include <sys/time.h>

static const char *TAG = "she_parity";

static int64_t now_ms(void);
static int cookie_session(httpd_req_t *req, int64_t t_ms, uint8_t raw[32]);

/* The applied capability handoff — built once at boot from the resolved
 * descriptor, never guessed from a compile-time SKU. */
static she_settings_profile_t S_PROFILE;
static bool S_BOOTED;

/* ---- Boot (main.c Step 5i) -------------------------------------------------*/
void she_parity_boot(const she_board_desc_t *board, bool rtc_present)
{
    memset(&S_PROFILE, 0, sizeof(S_PROFILE));
    if (board) {
        S_PROFILE.relay_count = board->relay_count;
        S_PROFILE.input_count = board->switch_count;
        if (board->sensors & SHE_SENSOR_BIT_DHT22) S_PROFILE.sensors |= SHE_ST_SENS_DHT22;
        if (board->sensors & SHE_SENSOR_BIT_MQ135) S_PROFILE.sensors |= SHE_ST_SENS_MQ135;
        if (board->sensors & SHE_SENSOR_BIT_SOIL)  S_PROFILE.sensors |= SHE_ST_SENS_SOIL;
        S_PROFILE.eth  = (board->net_caps & SHE_NET_ETH) != 0;
        /* RS485 / RF / IR / Tuya UART pins land in the ADR-018 descriptor
         * annex (§4.8); until then the profile honestly reports them absent so
         * no capability-gated store accepts hardware that is not described. */
        S_PROFILE.rs485 = false;
        S_PROFILE.rf    = false;
        S_PROFILE.ir    = false;
        /* §4.1: caps.rtc = profile bit ∧ probe-confirmed chip. */
        S_PROFILE.rtc   = rtc_present && (board->sensors & SHE_SENSOR_BIT_DS3231) != 0;
        snprintf(S_PROFILE.hostname_seed, sizeof(S_PROFILE.hostname_seed),
                 "%s", board->key ? board->key : "she");
    }

    const she_auth_io_t *aio = she_auth_io_nvs();
    const she_auth_crypto_t *acr = she_auth_crypto_mbedtls();
    she_auth_status_t as = she_auth_boot(aio, acr);
    if (as == SHE_AUTH_OK) {
        ESP_LOGI(TAG, "Step 5i: credential store loaded (user '%s', must_change=%d)",
                 she_auth_user(), she_auth_must_change() ? 1 : 0);
    } else {
        ESP_LOGE(TAG, "Step 5i: credential store error %d — sign-in unavailable "
                      "until the store is readable", (int)as);
    }

    const she_settings_io_t *sio = she_settings_io_nvs();
    she_st_status_t ss = she_settings_boot(sio, &S_PROFILE);
    const she_st_report_t *rep = she_settings_boot_report();
    if (ss == SHE_ST_OK && !rep->reason[0]) {
        ESP_LOGI(TAG, "Step 5i: settings stores loaded (profile '%s')",
                 S_PROFILE.hostname_seed);
    } else {
        /* Loud, never silent: a corrupt or unreadable store degrades to that
         * section's defaults and is recorded in the boot report. */
        ESP_LOGW(TAG, "Step 5i: settings degradation (%d) — %s",
                 (int)ss, rep->reason[0] ? rep->reason : "see boot report");
    }
    S_BOOTED = true;
}

/* ---- /she/board caps (design §4.1) -----------------------------------------*/
void she_parity_add_caps(cJSON *root, const she_board_desc_t *board)
{
    if (!root) return;
    cJSON *caps = cJSON_CreateObject();
    if (!caps) return;
    cJSON_AddBoolToObject(caps, "eth", S_BOOTED ? S_PROFILE.eth
                                      : (board && (board->net_caps & SHE_NET_ETH)));
    cJSON_AddBoolToObject(caps, "rs485", S_BOOTED ? S_PROFILE.rs485 : false);
    cJSON_AddBoolToObject(caps, "rf", S_BOOTED ? S_PROFILE.rf : false);
    cJSON_AddBoolToObject(caps, "ir", S_BOOTED ? S_PROFILE.ir : false);
    cJSON_AddBoolToObject(caps, "rtc", S_BOOTED ? S_PROFILE.rtc : false);
    cJSON_AddBoolToObject(caps, "sd", false);
    cJSON_AddBoolToObject(caps, "dac", false);
    cJSON_AddBoolToObject(caps, "thermo", board && board->thermo_count > 0);
    cJSON_AddBoolToObject(caps, "feedback", board && board->feedback_line_n > 0);
    cJSON_AddItemToObject(root, "caps", caps);
}

bool she_parity_auth_ok(httpd_req_t *req)
{
    uint8_t raw[32];
    return cookie_session(req, now_ms(), raw) >= 0;
}

/* ---- HTTP helpers ----------------------------------------------------------*/
#define SHE_COOKIE_NAME "she_session"
#define SHE_BODY_MAX    16384u      /* heap ceiling for one request body      */

static int64_t now_ms(void) { return (int64_t)(esp_timer_get_time() / 1000ULL); }

static int hex_nibble(char c)
{
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

/* Extract the she_session cookie, decode the 64-hex token and look it up in
 * the session table. Returns the session index or -1. */
static int cookie_session(httpd_req_t *req, int64_t t_ms, uint8_t raw[32])
{
    size_t n = httpd_req_get_hdr_value_len(req, "Cookie");
    if (n == 0 || n > 512) return -1;
    char *buf = malloc(n + 1);
    if (!buf) return -1;
    if (httpd_req_get_hdr_value_str(req, "Cookie", buf, n + 1) != ESP_OK) {
        free(buf);
        return -1;
    }
    int idx = -1;
    const char *p = strstr(buf, SHE_COOKIE_NAME "=");
    if (p) {
        p += strlen(SHE_COOKIE_NAME) + 1;
        size_t len = 0;
        while (len < 64 && p[len] && p[len] != ';' && p[len] != ' ') {
            int v = hex_nibble(p[len]);
            if (v < 0) break;
            if ((len & 1) == 0) raw[len / 2] = (uint8_t)(v << 4);
            else raw[len / 2] |= (uint8_t)v;
            len++;
        }
        if (len == 2 * SHE_AUTH_TOKEN_LEN)
            idx = she_auth_session_find(raw, SHE_AUTH_TOKEN_LEN, t_ms);
    }
    free(buf);
    return idx;
}

static bool has_pop_header(httpd_req_t *req)
{
    char pop[16] = { 0 };
    size_t len = httpd_req_get_hdr_value_len(req, "X-SHE-PoP");
    if (len == 0 || len >= sizeof(pop)) return false;
    if (httpd_req_get_hdr_value_str(req, "X-SHE-PoP", pop, sizeof(pop)) != ESP_OK)
        return false;
    return local_ctrl_verify_pop(pop, strlen(pop));
}

/* §4.2 CSRF defence: a session-authenticated non-idempotent request must
 * carry a matching Origin/Referer host (a device with no DNS name). PoP
 * machine requests and public routes are exempt per §4.10. */
static bool csrf_ok(httpd_req_t *req)
{
    size_t hlen = httpd_req_get_hdr_value_len(req, "Host");
    if (hlen == 0 || hlen > 128) return false;
    char host[129];
    if (httpd_req_get_hdr_value_str(req, "Host", host, sizeof(host)) != ESP_OK)
        return false;

    const char *hdr = NULL;
    char origin[160];
    size_t olen = httpd_req_get_hdr_value_len(req, "Origin");
    if (olen > 0 && olen < sizeof(origin)) {
        if (httpd_req_get_hdr_value_str(req, "Origin", origin, sizeof(origin)) == ESP_OK)
            hdr = origin;
    }
    if (!hdr) {
        olen = httpd_req_get_hdr_value_len(req, "Referer");
        if (olen > 0 && olen < sizeof(origin)) {
            if (httpd_req_get_hdr_value_str(req, "Referer", origin, sizeof(origin)) == ESP_OK)
                hdr = origin;
        }
    }
    if (!hdr) return false;
    const char *s = strstr(hdr, "://");
    if (s) s += 3;
    else s = hdr;
    size_t n = 0;
    while (s[n] && s[n] != '/' && s[n] != '?' && s[n] != '#' && n < sizeof(origin)) n++;
    /* strip an explicit :443 to match the Host header (curl often omits it) */
    if (n > 4 && !strncmp(s + n - 4, ":443", 4)) n -= 4;
    return n == strlen(host) && !strncasecmp(s, host, n);
}

static esp_err_t send_json(httpd_req_t *req, const char *status, cJSON *root)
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

static esp_err_t send_error(httpd_req_t *req, const char *status, const char *code,
                            const char *reason, int retry_after, bool must_change)
{
    cJSON *r = cJSON_CreateObject();
    if (!r) { httpd_resp_send_500(req); return ESP_FAIL; }
    cJSON_AddBoolToObject(r, "ok", false);
    cJSON_AddStringToObject(r, "error", code);
    if (reason && reason[0]) cJSON_AddStringToObject(r, "reason", reason);
    if (retry_after > 0) cJSON_AddNumberToObject(r, "retry_after", retry_after);
    if (must_change) cJSON_AddBoolToObject(r, "must_change", true);
    return send_json(req, status, r);
}

/* Read the request body into a heap block (NUL-terminated), cap SHE_BODY_MAX. */
static char *read_body(httpd_req_t *req)
{
    size_t len = req->content_len;
    if (len == 0 || len >= SHE_BODY_MAX) return NULL;
    char *b = malloc(len + 1);
    if (!b) return NULL;
    size_t got = 0;
    while (got < len) {
        int r = httpd_req_recv(req, b + got, len - got);
        if (r <= 0) { free(b); return NULL; }
        got += (size_t)r;
    }
    b[got] = '\0';
    return b;
}

typedef struct {
    bool     has_session;
    bool     has_pop;
    int      session_idx;
    uint32_t src_addr;
    int64_t  t_ms;
    uint8_t  token[32];
} parity_ctx_t;

static bool parity_gate(httpd_req_t *req, she_route_class_t cls, parity_ctx_t *c)
{
    memset(c, 0, sizeof(*c));
    c->src_addr = local_ctrl_req_src_ip(req);
    c->t_ms = now_ms();
    c->has_pop = has_pop_header(req);
    c->session_idx = cookie_session(req, c->t_ms, c->token);
    c->has_session = c->session_idx >= 0;

    she_gate_result_t g = she_auth_gate(cls, c->has_session, c->has_pop);
    if (g == SHE_GATE_NO_SESSION)
        return send_error(req, "401 Unauthorized", "FW-AU-03",
                          "sign-in required", 0, false), false;
    if (g == SHE_GATE_MUST_CHANGE)
        return send_error(req, "403 Forbidden", "FW-AU-03",
                          "password change required", 0, true), false;

    if (req->method != HTTP_GET && c->has_session && !c->has_pop && !csrf_ok(req))
        return send_error(req, "403 Forbidden", "FW-AU-03",
                          "Origin/Referer mismatch", 0, false), false;
    return true;
}

/* httpd_resp_set_hdr() stores the VALUE POINTER, not a copy — a stack buffer
 * here would be overwritten before httpd_resp_send() formats the response
 * (caught on the bench: "Set-Cookie: \x01"). The caller owns the returned
 * heap block, sets the header, sends the response, then frees it. */
static char *make_cookie(const char *hex, int max_age)
{
    char *hdr = malloc(160);
    if (!hdr) return NULL;
    snprintf(hdr, 160,
             "%s=%s; HttpOnly; SameSite=Strict; Path=/; Max-Age=%d",
             SHE_COOKIE_NAME, hex, max_age);
    return hdr;
}

/* ---- POST /she/login -------------------------------------------------------*/
static esp_err_t handler_login(httpd_req_t *req)
{
    char *body = read_body(req);
    if (!body) return send_error(req, "400 Bad Request", "FW-AU-03", "bad body", 0, false);
    cJSON *j = cJSON_Parse(body);
    free(body);
    if (!j) return send_error(req, "400 Bad Request", "FW-AU-03", "malformed JSON", 0, false);
    cJSON *ju = cJSON_GetObjectItem(j, "user");
    cJSON *jp = cJSON_GetObjectItem(j, "pass");
    const char *user = (ju && cJSON_IsString(ju)) ? ju->valuestring : "";
    const char *pass = (jp && cJSON_IsString(jp)) ? jp->valuestring : "";

    she_auth_login_t L;
    she_auth_status_t st = she_auth_login(she_auth_io_nvs(), she_auth_crypto_mbedtls(),
                                          user, pass, local_ctrl_req_src_ip(req), now_ms(), &L);
    cJSON_Delete(j);

    switch (st) {
    case SHE_AUTH_OK: {
        cJSON *r = cJSON_CreateObject();
        cJSON_AddBoolToObject(r, "ok", true);
        cJSON_AddStringToObject(r, "user", she_auth_user());
        cJSON_AddBoolToObject(r, "must_change", L.must_change);
        char *ck = make_cookie(L.token_hex, 30 * 60);
        if (ck) httpd_resp_set_hdr(req, "Set-Cookie", ck);
        esp_err_t e = send_json(req, "200 OK", r);
        free(ck);
        return e;
    }
    case SHE_AUTH_LOCKED:
        return send_error(req, "429 Too Many Requests", "FW-AU-02",
                          "too many attempts", L.retry_after_s, false);
    case SHE_AUTH_CAP:
        return send_error(req, "429 Too Many Requests", "FW-AU-06",
                          "session limit reached", 0, false);
    case SHE_AUTH_STORE:
        return send_error(req, "500 Internal Server Error", "FW-AU-08",
                          "credential store unavailable", 0, false);
    default:
        return send_error(req, "401 Unauthorized", "FW-AU-01",
                          "invalid credentials", L.retry_after_s, false);
    }
}

/* ---- GET /she/session (public) ---------------------------------------------*/
static esp_err_t handler_session(httpd_req_t *req)
{
    uint8_t raw[32];
    int idx = cookie_session(req, now_ms(), raw);
    cJSON *r = cJSON_CreateObject();
    cJSON_AddBoolToObject(r, "logged_in", idx >= 0);
    cJSON_AddBoolToObject(r, "must_change", she_auth_must_change());
    if (idx >= 0) cJSON_AddStringToObject(r, "user", she_auth_user());
    return send_json(req, "200 OK", r);
}

/* ---- POST /she/logout ------------------------------------------------------*/
static esp_err_t handler_logout(httpd_req_t *req)
{
    parity_ctx_t c;
    if (!parity_gate(req, SHE_ROUTE_LOGOUT, &c)) return ESP_OK;
    if (c.has_session) she_auth_logout(c.token, sizeof(c.token));
    char *ck = make_cookie("", 0);
    if (ck) httpd_resp_set_hdr(req, "Set-Cookie", ck);
    cJSON *r = cJSON_CreateObject();
    cJSON_AddBoolToObject(r, "ok", true);
    esp_err_t e = send_json(req, "200 OK", r);
    free(ck);
    return e;
}

/* ---- POST /she/auth/password -----------------------------------------------*/
static esp_err_t handler_password(httpd_req_t *req)
{
    parity_ctx_t c;
    if (!parity_gate(req, SHE_ROUTE_PASSWORD, &c)) return ESP_OK;
    char *body = read_body(req);
    if (!body) return send_error(req, "400 Bad Request", "FW-AU-03", "bad body", 0, false);
    cJSON *j = cJSON_Parse(body);
    free(body);
    if (!j) return send_error(req, "400 Bad Request", "FW-AU-03", "malformed JSON", 0, false);
    cJSON *jcur = cJSON_GetObjectItem(j, "current");
    cJSON *jnew = cJSON_GetObjectItem(j, "new");
    const char *cur = (jcur && cJSON_IsString(jcur)) ? jcur->valuestring : "";
    const char *nw  = (jnew && cJSON_IsString(jnew)) ? jnew->valuestring : "";
    she_auth_status_t st = she_auth_password(she_auth_io_nvs(), she_auth_crypto_mbedtls(),
                                              cur, nw, c.src_addr, c.t_ms);
    if (st == SHE_AUTH_OK) {
        /* The core revoked every session; issue a fresh cookie to the client
         * that performed the rotation so the page need not log in again. */
        she_auth_login_t L;
        char *ck = NULL;
        if (she_auth_login(she_auth_io_nvs(), she_auth_crypto_mbedtls(),
                           she_auth_user(), nw, c.src_addr, now_ms(), &L) == SHE_AUTH_OK) {
            ck = make_cookie(L.token_hex, 30 * 60);
            if (ck) httpd_resp_set_hdr(req, "Set-Cookie", ck);
        }
        cJSON_Delete(j);
        cJSON *r = cJSON_CreateObject();
        cJSON_AddBoolToObject(r, "ok", true);
        esp_err_t e = send_json(req, "200 OK", r);
        free(ck);
        return e;
    }
    cJSON_Delete(j);
    if (st == SHE_AUTH_BAD_CURRENT)
        return send_error(req, "403 Forbidden", "FW-AU-04", "current password wrong", 0, false);
    if (st == SHE_AUTH_TOO_SHORT)
        return send_error(req, "422 Unprocessable Entity", "FW-AU-05",
                          "new password too short (min 8)", 0, false);
    if (st == SHE_AUTH_LOCKED)
        return send_error(req, "429 Too Many Requests", "FW-AU-02",
                          "too many attempts", 30, false);
    return send_error(req, "500 Internal Server Error", "FW-AU-08",
                      "credential store unavailable", 0, false);
}

/* ---- GET /she/settings + /she/settings/export ------------------------------*/
static esp_err_t handler_settings_view(httpd_req_t *req)
{
    parity_ctx_t c;
    if (!parity_gate(req, SHE_ROUTE_SESSION_API, &c)) return ESP_OK;
    const she_settings_t *s = she_settings_get();
    if (!s) return send_error(req, "503 Service Unavailable", "FW-ST-03",
                              "settings not loaded", 0, false);
    char *buf = malloc(SHE_ST_EXPORT_MAX);
    if (!buf) { httpd_resp_send_500(req); return ESP_FAIL; }
    she_st_status_t st = she_settings_view(&S_PROFILE, s, buf, SHE_ST_EXPORT_MAX);
    if (st != SHE_ST_OK) {
        free(buf);
        return send_error(req, "500 Internal Server Error", "FW-ST-03",
                          "view emitter failed", 0, false);
    }
    httpd_resp_set_status(req, "200 OK");
    httpd_resp_set_type(req, "application/json");
    if (strstr(req->uri, "/export"))
        httpd_resp_set_hdr(req, "Content-Disposition",
                           "attachment; filename=\"she_settings_v1.json\"");
    httpd_resp_send(req, buf, HTTPD_RESP_USE_STRLEN);
    free(buf);
    return ESP_OK;
}

/* ---- PUT /she/settings/{store} ---------------------------------------------*/
static esp_err_t handler_settings_put(httpd_req_t *req)
{
    parity_ctx_t c;
    if (!parity_gate(req, SHE_ROUTE_SESSION_API, &c)) return ESP_OK;
    const char *store = strstr(req->uri, "/she/settings/");
    store = store ? store + strlen("/she/settings/") : "";
    char *body = read_body(req);
    if (!body) return send_error(req, "400 Bad Request", "FW-ST-01", "bad body", 0, false);
    she_st_report_t rep;
    she_st_status_t st = she_settings_put(she_settings_io_nvs(), &S_PROFILE,
                                          store, body, &rep);
    free(body);
    if (st == SHE_ST_OK) {
        she_out_target_refresh();   /* M5: delay_s / interlock apply live */
        cJSON *r = cJSON_CreateObject();
        cJSON_AddBoolToObject(r, "ok", true);
        return send_json(req, "200 OK", r);
    }
    if (st == SHE_ST_UNKNOWN)
        return send_error(req, "404 Not Found", "FW-ST-02", "unknown store", 0, false);
    if (st == SHE_ST_STORE)
        return send_error(req, "500 Internal Server Error", "FW-ST-03",
                          "store write failed", 0, false);
    return send_error(req, "422 Unprocessable Entity", "FW-ST-01", rep.reason, 0, false);
}

/* ---- POST /she/settings/import ---------------------------------------------*/
static esp_err_t handler_settings_import(httpd_req_t *req)
{
    parity_ctx_t c;
    if (!parity_gate(req, SHE_ROUTE_SESSION_API, &c)) return ESP_OK;
    char *body = read_body(req);
    if (!body) return send_error(req, "400 Bad Request", "FW-ST-01", "bad body", 0, false);
    she_st_report_t rep;
    she_st_status_t st = she_settings_import(she_settings_io_nvs(), &S_PROFILE,
                                             body, &rep);
    free(body);
    if (st == SHE_ST_OK) {
        she_out_target_refresh();   /* M5: delay_s / interlock apply live */
        cJSON *r = cJSON_CreateObject();
        cJSON_AddBoolToObject(r, "ok", true);
        cJSON *ap = cJSON_CreateArray();
        for (int i = 0; i < rep.applied_n; i++)
            cJSON_AddItemToArray(ap, cJSON_CreateString(rep.applied[i]));
        cJSON_AddItemToObject(r, "applied", ap);
        return send_json(req, "200 OK", r);
    }
    if (st == SHE_ST_STORE)
        return send_error(req, "500 Internal Server Error", "FW-ST-03",
                          rep.reason[0] ? rep.reason : "store write failed", 0, false);
    return send_error(req, "422 Unprocessable Entity", "FW-ST-01", rep.reason, 0, false);
}

/* ---- GET /she/io (M5: live I/O, §4.4 / §5) ---------------------------------*/
static esp_err_t handler_io(httpd_req_t *req)
{
    parity_ctx_t c;
    if (!parity_gate(req, SHE_ROUTE_SESSION_API, &c)) return ESP_OK;
    /* FW-AU-07: 2 req/s per session; PoP machine requests are exempt. */
    if (c.has_session && !she_auth_io_allow(c.session_idx, c.t_ms))
        return send_error(req, "429 Too Many Requests", "FW-AU-07",
                          "poll rate exceeded", 0, false);

    she_out_t *o = she_out_target_get();
    uint8_t rn = o ? o->relay_count : S_PROFILE.relay_count;
    uint8_t inn = o ? o->input_count : S_PROFILE.input_count;

    cJSON *r = cJSON_CreateObject();
    cJSON_AddNumberToObject(r, "ts", (double)(c.t_ms / 1000));
    cJSON *rels = cJSON_CreateArray();
    cJSON *cmds = cJSON_CreateArray();
    cJSON *ins = cJSON_CreateArray();
    for (uint8_t i = 0; i < rn; i++) {
        cJSON_AddItemToArray(rels, cJSON_CreateBool(o ? she_out_relay(o, i)
                                                      : relay_get(i)));
        cJSON_AddItemToArray(cmds, cJSON_CreateBool(o ? she_out_cmd(o, i)
                                                      : relay_get(i)));
    }
    for (uint8_t i = 0; i < inn; i++)
        cJSON_AddItemToArray(ins, cJSON_CreateBool(o ? she_out_input(o, i) : false));
    cJSON_AddItemToObject(r, "relays", rels);
    /* cmd vs relays lets the UI show a command-vs-feedback mismatch. */
    cJSON_AddItemToObject(r, "cmd", cmds);
    cJSON_AddItemToObject(r, "inputs", ins);

    cJSON *sens = cJSON_CreateObject();
    sensor_sample_t sm;
    if (sensors_get_latest(&sm)) {
        if (S_PROFILE.sensors & SHE_ST_SENS_DHT22) {
            cJSON *d = cJSON_CreateObject();
            cJSON_AddNumberToObject(d, "t", sm.temperature_c);
            cJSON_AddNumberToObject(d, "h", sm.humidity_pct);
            cJSON_AddItemToObject(sens, "dht22", d);
        }
        if (S_PROFILE.sensors & SHE_ST_SENS_MQ135)
            cJSON_AddNumberToObject(sens, "mq135", sm.co2_ppm);
        if (S_PROFILE.sensors & SHE_ST_SENS_SOIL)
            cJSON_AddNumberToObject(sens, "soil", sm.soil_pct);
    }
    cJSON_AddItemToObject(r, "sensors", sens);
    return send_json(req, "200 OK", r);
}

/* ---- POST /she/relay/{ch} (M5: the LAN relay writer, §4.4 / §4.10) ---------*/
static esp_err_t handler_relay(httpd_req_t *req)
{
    parity_ctx_t c;
    if (!parity_gate(req, SHE_ROUTE_SESSION_API, &c)) return ESP_OK;
    const char *p = strstr(req->uri, "/she/relay/");
    p = p ? p + strlen("/she/relay/") : "";
    size_t plen = strlen(p);
    if (plen == 0 || plen > 3) return send_error(req, "404 Not Found", "FW-SW-03",
                                                 "no such channel", 0, false);
    for (size_t i = 0; i < plen; i++)
        if (p[i] < '0' || p[i] > '9')
            return send_error(req, "404 Not Found", "FW-SW-03",
                              "no such channel", 0, false);
    int ch = atoi(p);
    she_out_t *o = she_out_target_get();
    if (!o || ch >= o->relay_count)
        return send_error(req, "404 Not Found", "FW-SW-03",
                          "no such channel", 0, false);

    char *body = read_body(req);
    cJSON *j = body ? cJSON_Parse(body) : NULL;
    free(body);
    cJSON *jon = j ? cJSON_GetObjectItem(j, "on") : NULL;
    bool want = false, toggle = false;
    if (cJSON_IsString(jon) && !strcmp(jon->valuestring, "toggle")) toggle = true;
    else if (cJSON_IsBool(jon)) want = cJSON_IsTrue(jon);
    else {
        if (j) cJSON_Delete(j);
        return send_error(req, "422 Unprocessable Entity", "FW-SW-03",
                          "on must be true, false or toggle", 0, false);
    }
    cJSON_Delete(j);   /* nothing below reads j — free it before any exit */
#if SHE_AC_FEEDBACK
    /* Gate on the channel's feedback wiring, not just the board's AC sense
     * lines: a latching/momentary DI switch makes the channel Family A
     * direct-relay (she_out_channel_has_feedback false), so app writes must
     * go through she_out_apply() instead of the lamp-XOR absolute path. */
    bool is_ac_light = input_monitor_ac_feedback_enabled() &&
                       input_monitor_is_light_channel((uint8_t)ch) &&
                       she_out_channel_has_feedback(o, (uint8_t)ch);
#else
    bool is_ac_light = false;
#endif
    if (is_ac_light) {
        /* M6: on AC-feedback boards the LAMP is the truth and lamp =
         * wall XOR relay, so a blind relay toggle could switch a lamp OFF.
         * toggle = flip the lamp; explicit on/off = absolute lamp. The
         * absolute write pulses the relay itself, so ADOPT its shadow state
         * into she_out afterwards (web, app and params stay converged). */
        bool lamp = toggle ? !she_out_relay(o, (uint8_t)ch) : want;
        if (!input_monitor_set_light_absolute((uint8_t)ch, lamp))
            return send_error(req, "500 Internal Server Error", "FW-SW-06",
                              "relay write failed", 0, false);
        she_out_adopt_cmd(o, (uint8_t)ch, relay_get((uint8_t)ch),
                          SHE_OUT_SRC_APP);
    } else {
        /* M6: toggle flips the COMMANDED state, not the reported one — with
         * a dead/unwired feedback line the reported state never moves and
         * !reported would repeat "ensure ON" forever (the page's light tile
         * worked once and then went silent). */
        if (toggle) want = !she_out_cmd(o, (uint8_t)ch);
        she_out_status_t st = she_out_apply(o, (uint8_t)ch, want, SHE_OUT_SRC_APP);
        if (st == SHE_OUT_BYPASS)
            return send_error(req, "403 Forbidden", "FW-SW-02",
                              "bypass_feedback channel cannot be driven", 0, false);
        if (st == SHE_OUT_IO_ERR)
            return send_error(req, "500 Internal Server Error", "FW-SW-06",
                              "relay write failed", 0, false);
    }
    /* Answer with the state AFTER the write: re-read this channel's feedback
     * line now instead of letting the response lag one 10 ms scan period. */
    she_out_poll_channel(o, (uint8_t)ch);

    cJSON *r = cJSON_CreateObject();
    cJSON_AddBoolToObject(r, "ok", true);
    cJSON *arr = cJSON_CreateArray();
    cJSON *cmds = cJSON_CreateArray();
    for (uint8_t i = 0; i < o->relay_count; i++) {
        cJSON_AddItemToArray(arr, cJSON_CreateBool(she_out_relay(o, i)));
        cJSON_AddItemToArray(cmds, cJSON_CreateBool(she_out_cmd(o, i)));
    }
    cJSON_AddItemToObject(r, "relays", arr);
    /* cmd lets the UI show a command-vs-feedback mismatch (dead ACIN line,
     * missing lamp) instead of silently ignoring the press. */
    cJSON_AddItemToObject(r, "cmd", cmds);
    return send_json(req, "200 OK", r);
}

/* ---- GET /she/system/info --------------------------------------------------*/
static esp_err_t handler_system_info(httpd_req_t *req)
{
    parity_ctx_t c;
    if (!parity_gate(req, SHE_ROUTE_SESSION_API, &c)) return ESP_OK;
    time_keeper_status_t tk;
    time_keeper_get_status(&tk);
    const char *src = tk.synced ? "sntp"
                    : tk.rtc_source ? "rtc"
                    : tk.restore_epoch_s > 0 ? "restored" : "none";
    cJSON *r = cJSON_CreateObject();
    cJSON_AddStringToObject(r, "fw", CONFIG_SHE_FIRMWARE_VERSION);
    cJSON_AddNumberToObject(r, "uptime_s", (double)(esp_timer_get_time() / 1000000ULL));
    cJSON_AddNumberToObject(r, "heap_free", (double)heap_caps_get_free_size(MALLOC_CAP_8BIT));
    cJSON_AddNumberToObject(r, "heap_min", (double)esp_get_minimum_free_heap_size());
    cJSON_AddNumberToObject(r, "heap_largest",
                            (double)heap_caps_get_largest_free_block(MALLOC_CAP_8BIT));
    cJSON_AddNumberToObject(r, "time", (double)time_keeper_epoch_ms() / 1000.0);
    cJSON_AddStringToObject(r, "time_src", src);
    /* The address the client actually reached us on (no netif guesswork). */
    char ip[40] = "";
    int fd = httpd_req_to_sockfd(req);
    if (fd >= 0) {
        struct sockaddr_storage saddr;
        socklen_t slen = sizeof(saddr);
        if (getsockname(fd, (struct sockaddr *)&saddr, &slen) == 0) {
            if (saddr.ss_family == AF_INET) {
                inet_ntop(AF_INET, &((const struct sockaddr_in *)&saddr)->sin_addr,
                          ip, sizeof(ip));
            } else if (saddr.ss_family == AF_INET6) {
                static const uint8_t v4map[12] = {
                    0,0,0,0,0,0,0,0,0,0,0xff,0xff
                };
                const uint8_t *a =
                    (const uint8_t *)&((const struct sockaddr_in6 *)&saddr)->sin6_addr;
                if (!memcmp(a, v4map, sizeof(v4map)))
                    snprintf(ip, sizeof(ip), "%u.%u.%u.%u",
                             a[12], a[13], a[14], a[15]);
            }
        }
    }
    cJSON_AddStringToObject(r, "ip", ip);
    cJSON_AddStringToObject(r, "mode", S_PROFILE.eth ? "eth_first" : "ap");
    cJSON_AddBoolToObject(r, "must_change", she_auth_must_change());
    return send_json(req, "200 OK", r);
}

/* ---- POST /she/system/sync-time --------------------------------------------*/
static esp_err_t handler_system_sync_time(httpd_req_t *req)
{
    parity_ctx_t c;
    if (!parity_gate(req, SHE_ROUTE_SESSION_API, &c)) return ESP_OK;
    char *body = read_body(req);
    if (!body) return send_error(req, "400 Bad Request", "FW-ST-01", "bad body", 0, false);
    cJSON *j = cJSON_Parse(body);
    free(body);
    if (!j) return send_error(req, "400 Bad Request", "FW-ST-01", "malformed JSON", 0, false);
    cJSON *je = cJSON_GetObjectItem(j, "epoch");
    if (!cJSON_IsNumber(je)) {
        cJSON_Delete(j);
        return send_error(req, "422 Unprocessable Entity", "FW-ST-01", "epoch required", 0, false);
    }
    int64_t epoch = (int64_t)je->valuedouble;
    cJSON_Delete(j);
    if (she_settings_note_time(she_settings_io_nvs(), epoch, S_PROFILE.rtc) != SHE_ST_OK)
        return send_error(req, "500 Internal Server Error", "FW-ST-03",
                          "store write failed", 0, false);
    struct timeval tv = { .tv_sec = (time_t)epoch, .tv_usec = 0 };
    settimeofday(&tv, NULL);
    time_keeper_mark_synced();
    cJSON *r = cJSON_CreateObject();
    cJSON_AddBoolToObject(r, "ok", true);
    cJSON_AddNumberToObject(r, "time", (double)epoch);
    return send_json(req, "200 OK", r);
}

/* ---- POST /she/system/restart ----------------------------------------------*/
static esp_err_t handler_system_restart(httpd_req_t *req)
{
    parity_ctx_t c;
    if (!parity_gate(req, SHE_ROUTE_SESSION_API, &c)) return ESP_OK;
    cJSON *r = cJSON_CreateObject();
    cJSON_AddBoolToObject(r, "ok", true);
    esp_err_t e = send_json(req, "200 OK", r);
    vTaskDelay(pdMS_TO_TICKS(150));   /* let the response flush before reboot */
    esp_restart();
    return e;
}

/* ---- POST /she/system/factory ----------------------------------------------*/
static esp_err_t handler_system_factory(httpd_req_t *req)
{
    parity_ctx_t c;
    if (!parity_gate(req, SHE_ROUTE_SESSION_API, &c)) return ESP_OK;
    /* Web factory is deliberately narrower than the hardware reset: it clears
     * functions, settings, codes and rules, restores the default sign-in and
     * returns the network to AP — board identity and calibration are untouched
     * (design §4.9). */
    she_settings_factory(she_settings_io_nvs(), &S_PROFILE);
    she_auth_factory(she_auth_io_nvs(), she_auth_crypto_mbedtls());
    nvs_handle_t h;
    if (nvs_open(SHE_NVS_NAMESPACE, NVS_READWRITE, &h) == ESP_OK) {
        nvs_erase_key(h, SHE_NVS_KEY_FUNC);
        nvs_erase_key(h, SHE_NVS_KEY_FUNC_LKG);
        nvs_erase_key(h, SHE_NVS_KEY_SW);
        nvs_erase_key(h, SHE_NVS_KEY_SW_LKG);
        nvs_commit(h);
        nvs_close(h);
    }
    cJSON *r = cJSON_CreateObject();
    cJSON_AddBoolToObject(r, "ok", true);
    esp_err_t e = send_json(req, "200 OK", r);
    vTaskDelay(pdMS_TO_TICKS(150));
    esp_restart();
    return e;
}

/* ---- GET / and /she/ui: the embedded parity page (public login screen) ------*/
extern const char parity_page_start[] asm("_binary_parity_page_html_gz_start");
extern const char parity_page_end[]   asm("_binary_parity_page_html_gz_end");

static esp_err_t handler_page(httpd_req_t *req)
{
    ssize_t len = (ssize_t)(parity_page_end - parity_page_start);
    if (len <= 0) { httpd_resp_send_500(req); return ESP_FAIL; }
    httpd_resp_set_type(req, "text/html; charset=utf-8");
    httpd_resp_set_hdr(req, "Content-Encoding", "gzip");
    httpd_resp_set_hdr(req, "Cache-Control", "no-store");
    return httpd_resp_send(req, parity_page_start, len);
}

/* ---- Registration ----------------------------------------------------------*/
esp_err_t she_parity_register_uris(httpd_handle_t server)
{
    static const struct {
        const char *uri;
        httpd_method_t method;
        esp_err_t (*handler)(httpd_req_t *);
    } routes[] = {
        { "/she/login",              HTTP_POST, handler_login },
        { "/she/session",            HTTP_GET,  handler_session },
        { "/she/logout",             HTTP_POST, handler_logout },
        { "/she/auth/password",      HTTP_POST, handler_password },
        { "/she/settings",           HTTP_GET,  handler_settings_view },
        { "/she/settings/export",    HTTP_GET,  handler_settings_view },
        { "/she/settings/*",         HTTP_PUT,  handler_settings_put },
        { "/she/settings/import",    HTTP_POST, handler_settings_import },
        { "/she/io",                 HTTP_GET,  handler_io },
        { "/she/relay/*",            HTTP_POST, handler_relay },
        { "/she/system/info",        HTTP_GET,  handler_system_info },
        { "/she/system/sync-time",   HTTP_POST, handler_system_sync_time },
        { "/she/system/restart",     HTTP_POST, handler_system_restart },
        { "/she/system/factory",     HTTP_POST, handler_system_factory },
        { "/",                       HTTP_GET,  handler_page },
        { "/she/ui",                 HTTP_GET,  handler_page },
    };
    for (size_t i = 0; i < sizeof(routes) / sizeof(routes[0]); i++) {
        httpd_uri_t u = {
            .uri = routes[i].uri, .method = routes[i].method,
            .handler = routes[i].handler,
        };
        esp_err_t e = httpd_register_uri_handler(server, &u);
        if (e != ESP_OK) {
            ESP_LOGE(TAG, "register %s %s failed: %s",
                     routes[i].method == HTTP_GET ? "GET" :
                     routes[i].method == HTTP_PUT ? "PUT" : "POST",
                     routes[i].uri, esp_err_to_name(e));
            return e;
        }
    }
    ESP_LOGI(TAG, "M4 parity routes registered (%u)",
             (unsigned)(sizeof(routes) / sizeof(routes[0])));
    return ESP_OK;
}
