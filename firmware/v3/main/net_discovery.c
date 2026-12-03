/* =============================================================================
 * SHE V3 firmware — net_discovery.c
 * =============================================================================
 * Find the SHE backend on the device's own /24.
 *
 * Strategy, cheapest first:
 *   1. TCP-connect probe :8080 across the /24, six at a time, 120 ms each.
 *      A host that is not there never answers, so the probe is bounded by the
 *      timeout rather than by the network — 254 hosts ≈ 5 s worst case.
 *   2. Only the few hosts that accepted a connection get an HTTP GET
 *      /actuator/health, and only one that returns `"status":"UP"` survives.
 *   3. The survivor must then pass the mTLS gate (FW-08): a full TLS
 *      handshake on the broker port against the embedded SHE CA bundle,
 *      with this device's certificate, valid for the exact address being
 *      adopted. The health probe is plaintext and proves nothing about WHO
 *      answered — before the gate, any host on the subnet serving the right
 *      string was adopted and persisted to NVS.
 *
 * Deliberately /24, not the real netmask: a /16 would mean 65 000 probes, and
 * every network this product is deployed on is /24 or smaller.
 *
 * This runs only when the configured broker is unreachable, so the normal boot
 * path pays nothing for it.
 * ==========================================================================*/
#include "net_discovery.h"

#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <errno.h>
#include <fcntl.h>

#include "esp_log.h"
#include "esp_netif.h"
#include "esp_tls.h"
#include "esp_heap_caps.h"   /* heap diagnostics — the handshake is the memory-critical step */
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "lwip/sockets.h"
#include "lwip/inet.h"

static const char *TAG = "she_disc";

/* Kept well below CONFIG_LWIP_MAX_SOCKETS (12) with room for the MQTT/TLS
 * sockets and the local HTTP server that are already open when this runs.
 *
 * History worth keeping: at 6 concurrent probes with a limit of 10, a real run
 * reported "248 probes skipped: no socket" — the scan never reached the hosts it
 * was meant to test. Raising the limit to 16 fixed the scan but let it hold
 * enough buffers to starve the TLS client that must reconnect afterwards
 * (heap=24 at publish time, device never coming back). 12/3 is the middle ground;
 * the real fix for the starvation is the scan cooldown in she_mqtt.c. */
#define PROBE_CONCURRENCY    3
/* 400 ms, not 120. A host that is present still has to be resolved by ARP
 * before its SYN can be answered, and on Wi-Fi that is routinely 100-300 ms
 * for an address the device has never talked to. At 120 ms the scan walked the
 * whole /24 and reported "no host" while the backend was up and reachable on
 * that very subnet — a false negative that reads exactly like a missing
 * backend. The cost is bounded: 254/6 x 400 ms ~= 17 s, and this only runs when
 * the configured broker is already dead. */
#define PROBE_TIMEOUT_MS     400
#define HTTP_TIMEOUT_S       2
#define HEALTH_PATH          "/actuator/health"
/* Spring Boot sends ~774 bytes of headers before the body on this endpoint
 * (Strict-Transport-Security, CSP, X-Frame-Options, Permissions-Policy, ...).
 *
 * At 512 the buffer filled with headers, the read loop hit its limit and exited
 * before a single byte of the body arrived — so `strstr(buf, "\"status\":\"UP\"")`
 * never matched and a perfectly healthy backend was rejected as "not the SHE
 * backend" while answering HTTP 200. That is the whole reason a device whose
 * server address had moved could not find the new one and sat dialling a dead
 * host until someone reflashed it.
 *
 * Measured, not guessed: `curl -D - -o /dev/null .../actuator/health | wc -c`
 * reports 774 for headers alone; the body adds 246 more. */
#define HEALTH_MAX_BYTES     2048

/* ---------------------------------------------------------------------------
 * Non-blocking connect, left pending. Caller waits on the fd.
 * Returns fd >= 0, or -1.
 * ------------------------------------------------------------------------- */
static int connect_pending(uint32_t ip_be, uint16_t port)
{
    int fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (fd < 0) return -1;

    int flags = fcntl(fd, F_GETFL, 0);
    if (flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0) {
        close(fd);
        return -1;
    }

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(port);
    addr.sin_addr.s_addr = ip_be;

    int rc = connect(fd, (struct sockaddr *)&addr, sizeof(addr));
    if (rc == 0) return fd;                 /* connected immediately */
    if (errno == EINPROGRESS) return fd;    /* pending — caller selects */
    close(fd);
    return -1;
}

/* Did a pending connect succeed? Consumes nothing; caller closes the fd. */
static bool connect_completed(int fd)
{
    int so_err = 0;
    socklen_t len = sizeof(so_err);
    if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &so_err, &len) != 0) return false;
    return so_err == 0;
}

/* Blocking single-host probe, used to check the configured broker is alive. */
static bool probe_blocking(uint32_t ip_be, uint16_t port, int timeout_ms)
{
    int fd = connect_pending(ip_be, port);
    if (fd < 0) return false;

    fd_set wfds;
    FD_ZERO(&wfds);
    FD_SET(fd, &wfds);
    struct timeval tv;
    tv.tv_sec  = timeout_ms / 1000;
    tv.tv_usec = (timeout_ms % 1000) * 1000;

    bool ok = false;
    if (select(fd + 1, NULL, &wfds, NULL, &tv) > 0 && FD_ISSET(fd, &wfds)) {
        ok = connect_completed(fd);
    }
    close(fd);
    return ok;
}

/* ---------------------------------------------------------------------------
 * Ask a candidate whether it really is the SHE backend.
 *
 * `why` receives a short human-readable reason when the answer is "no". Without
 * it this function's only output was a single line — "1 host(s) answered but
 * none looked like the SHE backend" — which named neither the host nor the
 * response, so a live backend could be rejected and there was nothing to go on.
 * That exact message cost hours.
 * ------------------------------------------------------------------------- */
static bool http_is_backend(uint32_t ip_be, uint16_t port, char *why, size_t why_len)
{
    /* Callers may not care about the reason; keep the snprintf() calls below
     * safe rather than sprinkling NULL checks through every branch. */
    char sink[1];
    if (why == NULL || why_len == 0) {
        why = sink;
        why_len = sizeof(sink);
    }
    why[0] = '\0';

    int fd = connect_pending(ip_be, port);
    if (fd < 0) {
        snprintf(why, why_len, "connect could not be started");
        return false;
    }

    /* The host answered a TCP probe a moment ago, so give connect the same
     * bounded wait rather than trusting a blocking connect to return. */
    fd_set wfds;
    FD_ZERO(&wfds);
    FD_SET(fd, &wfds);
    struct timeval tv = { .tv_sec = HTTP_TIMEOUT_S, .tv_usec = 0 };
    if (select(fd + 1, NULL, &wfds, NULL, &tv) <= 0 || !connect_completed(fd)) {
        close(fd);
        snprintf(why, why_len, "connect did not complete within %ds", HTTP_TIMEOUT_S);
        return false;
    }

    /* Back to blocking for the request/response exchange. */
    int flags = fcntl(fd, F_GETFL, 0);
    fcntl(fd, F_SETFL, flags & ~O_NONBLOCK);
    struct timeval rcv = { .tv_sec = HTTP_TIMEOUT_S, .tv_usec = 0 };
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &rcv, sizeof(rcv));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &rcv, sizeof(rcv));

    static const char req[] =
        "GET " HEALTH_PATH " HTTP/1.0\r\n"
        "Host: she\r\n"
        "Connection: close\r\n"
        "\r\n";

    if (send(fd, req, sizeof(req) - 1, 0) < 0) {
        close(fd);
        snprintf(why, why_len, "request could not be sent");
        return false;
    }

    /* Static, not automatic: this runs on the main task, which has only
     * CONFIG_ESP_MAIN_TASK_STACK_SIZE (3584 B) and is already holding the MQTT
     * client config. A 512-byte local here is how you turn "broker discovery"
     * into a stack-overflow panic. The function is only ever called
     * sequentially from one task, so a single static buffer is safe. */
    static char buf[HEALTH_MAX_BYTES];
    int total = 0;
    bool matched = false;
    while (total < (int)sizeof(buf) - 1) {
        int n = recv(fd, buf + total, sizeof(buf) - 1 - total, 0);
        if (n <= 0) break;
        total += n;
        buf[total] = '\0';
        /* Spring Boot's health payload: {"status":"UP","components":{...}}.
         *
         * Match only inside the BODY. Searching the whole buffer would also
         * match a header that happened to contain the string, and it is what
         * made a 774-byte header block look like a complete response. */
        const char *body = strstr(buf, "\r\n\r\n");
        const char *haystack = (body != NULL) ? body + 4 : buf;
        if (strstr(haystack, "\"status\":\"UP\"") != NULL) {
            matched = true;
            break;
        }
    }
    close(fd);

    if (!matched) {
        if (total == 0) {
            snprintf(why, why_len, "no HTTP response");
        } else {
            /* Report the status line and the first few body bytes, with control
             * characters stripped so the log stays one line. */
            char snippet[64];
            size_t j = 0;
            for (int i = 0; i < total && j < sizeof(snippet) - 1; i++) {
                char c = buf[i];
                snippet[j++] = (c == '\r' || c == '\n' || c == '\t') ? ' ' : c;
            }
            snippet[j] = '\0';
            snprintf(why, why_len, "HTTP response did not contain \"status\":\"UP\" — %s", snippet);
        }
    }
    return matched;
}

/* ---------------------------------------------------------------------------
 * TLS gate (FW-08): the mTLS proof that a healthy host really is the SHE broker.
 *
 * A spoofed plaintext `{"status":"UP"}` on the subnet was all it took to have
 * a host adopted as the backend, persisted to NVS, and then dialled by the
 * MQTT client forever. Adoption now additionally requires the same handshake
 * the MQTT client will perform against the adopted address: a server
 * certificate chaining to the embedded SHE CA bundle, valid for this exact
 * address (SAN), and acceptance of our device certificate on the broker's
 * mTLS listener. A host that passes the gate is a host the MQTT client can
 * actually connect to; a host that cannot, is not adopted.
 *
 * The handshake runs on a dedicated task, not the caller's: mbedTLS verifying
 * the RSA-4096 CA chain needs more stack than either caller has (the main
 * task runs the boot-time discovery with 3584 B, the heartbeat task the
 * runtime re-discovery with 4096 B), and the MQTT client runs this very
 * handshake on a 6144-byte task — that is the size the gate mirrors.
 *
 * Lifetime rule: the gate task owns its own copies of the device cert/key,
 * so a timed-out caller may free its buffers the moment this function
 * returns even if a straggler handshake is still running. ca_pem is
 * borrowed and must outlive the call — the embedded bundle always does.
 * ------------------------------------------------------------------------- */
#define TLS_GATE_TASK_STACK   6144   /* bytes — same as the MQTT client task */
#define TLS_GATE_TASK_PRIO    5      /* same as the MQTT client task */
/* Per-socket timeout inside the handshake (esp-tls cfg.timeout_ms). */
#define TLS_GATE_SOCK_MS      6000
/* Wall-clock budget for the whole gate. The handshake is a chain of socket
 * operations, each individually bounded by TLS_GATE_SOCK_MS; a hostile or
 * dying peer can stretch the total, and the caller must stay bounded. On
 * timeout the verdict is "not adopted" (fail closed); the straggler task
 * self-deletes whenever its own handshake ends. */
#define TLS_GATE_WAIT_MS      25000

typedef struct {
    TaskHandle_t caller;      /* notified with the verdict when the task ends */
    char        host[16];
    uint16_t    port;
    char       *client_cert;  /* OWNED copy — freed by the task (see tls_gate) */
    char       *client_key;   /* OWNED copy — freed by the task */
    const char *ca_pem;       /* borrowed: must outlive the call (embedded bundle) */
    size_t      ca_pem_len;
} tls_gate_ctx_t;

static void tls_gate_task(void *arg)
{
    tls_gate_ctx_t *ctx = (tls_gate_ctx_t *)arg;
    const TaskHandle_t caller = ctx->caller;

    esp_tls_cfg_t cfg = {
        .cacert_buf       = (const unsigned char *)ctx->ca_pem,
        .cacert_bytes     = (unsigned int)ctx->ca_pem_len,
        .clientcert_buf   = (const unsigned char *)ctx->client_cert,
        .clientcert_bytes = (unsigned int)(strlen(ctx->client_cert) + 1),
        .clientkey_buf    = (const unsigned char *)ctx->client_key,
        .clientkey_bytes  = (unsigned int)(strlen(ctx->client_key) + 1),
        .timeout_ms       = TLS_GATE_SOCK_MS,
        /* common_name left NULL and skip_common_name left false: the server
         * certificate must be valid for the exact address we dial — the same
         * rule the MQTT client applies moments later, so a gate pass predicts
         * a connectable broker. bootstrap-ca.sh puts every LAN address the
         * broker is reachable on into the SAN list; a broker that moved to
         * an uncovered address needs scripts/reissue-server-cert.py — without
         * it neither the gate nor the MQTT client can use that address. */
    };

    bool ok = false;
    esp_tls_t *tls = esp_tls_init();
    if (tls != NULL) {
        const int rc = esp_tls_conn_new_sync(ctx->host, (int)strlen(ctx->host),
                                             (int)ctx->port, &cfg, tls);
        esp_tls_conn_destroy(tls);
        ok = (rc == 1);
    }

    /* Ownership of ctx AND its cert/key copies ends here — the verdict
     * travels in the notification value, so there is no shared state to
     * race on after the frees. */
    free(ctx->client_cert);
    free(ctx->client_key);
    free(ctx);
    xTaskNotify(caller, ok ? 1u : 0u, eSetValueWithOverwrite);
    vTaskDelete(NULL);
}

static bool tls_gate(const char *host, uint16_t port, const net_discovery_gate_cfg_t *gate)
{
    if (host == NULL || host[0] == '\0' || gate == NULL || gate->client_cert == NULL ||
        gate->client_key == NULL || gate->ca_pem == NULL || gate->ca_pem_len == 0) {
        return false;
    }

    tls_gate_ctx_t *ctx = malloc(sizeof(*ctx));
    if (ctx == NULL) {
        ESP_LOGE(TAG, "TLS gate: out of memory for the handshake context (heap=%u)",
                 (unsigned)heap_caps_get_free_heap_size(MALLOC_CAP_8BIT));
        return false;
    }
    snprintf(ctx->host, sizeof(ctx->host), "%s", host);
    ctx->caller     = xTaskGetCurrentHandle();
    ctx->port       = port;
    ctx->ca_pem     = gate->ca_pem;
    ctx->ca_pem_len = gate->ca_pem_len;

    /* The task gets its OWN copies of the certificate material. If the caller
     * times out (TLS_GATE_WAIT_MS) and returns, a straggler handshake may
     * still be running — with caller-owned buffers that would be a
     * use-after-free the moment the caller frees them. Owned copies make the
     * straggler self-contained: after this function returns, nothing on any
     * path references the caller's memory again. */
    ctx->client_cert = strdup(gate->client_cert);
    ctx->client_key  = strdup(gate->client_key);
    if (ctx->client_cert == NULL || ctx->client_key == NULL) {
        ESP_LOGE(TAG, "TLS gate: out of memory copying the device identity (heap=%u)",
                 (unsigned)heap_caps_get_free_heap_size(MALLOC_CAP_8BIT));
        free(ctx->client_cert);
        free(ctx->client_key);
        free(ctx);
        return false;
    }

    /* Drain any stale verdict left by a previous (timed-out) gate before
     * starting this one — nothing else in either caller task uses task
     * notifications, so the value is exclusively ours. */
    uint32_t stale = 0;
    (void)xTaskNotifyWait(0, 0xFFFFFFFFUL, &stale, 0);

    if (xTaskCreate(tls_gate_task, "tls_gate",
                    TLS_GATE_TASK_STACK / sizeof(StackType_t), ctx,
                    TLS_GATE_TASK_PRIO, NULL) != pdPASS) {
        ESP_LOGE(TAG, "TLS gate: could not create the handshake task (heap=%u)",
                 (unsigned)heap_caps_get_free_heap_size(MALLOC_CAP_8BIT));
        free(ctx->client_cert);
        free(ctx->client_key);
        free(ctx);
        return false;
    }

    uint32_t verdict = 0;
    if (xTaskNotifyWait(0, 0xFFFFFFFFUL, &verdict, pdMS_TO_TICKS(TLS_GATE_WAIT_MS)) != pdTRUE) {
        ESP_LOGW(TAG, "TLS gate: %s:%u handshake did not finish within %d ms — not adopted",
                 host, (unsigned)port, (int)TLS_GATE_WAIT_MS);
        return false;
    }
    return verdict == 1u;
}

/* ---------------------------------------------------------------------------
 * Public API
 * ------------------------------------------------------------------------- */
esp_err_t net_discovery_find_backend(char *host_out, size_t host_len, uint16_t api_port,
                                     const net_discovery_gate_cfg_t *gate)
{
    if (host_out == NULL || host_len < 16) return ESP_ERR_INVALID_ARG;

    /* No ungated discovery, on purpose: without the TLS proof this function
     * would return whoever served the right plaintext string — exactly the
     * hole FW-08 closes. */
    if (gate == NULL || gate->client_cert == NULL || gate->client_key == NULL ||
        gate->ca_pem == NULL || gate->ca_pem_len == 0 || gate->tls_port == 0) {
        ESP_LOGE(TAG, "find_backend called without TLS-gate material — refusing");
        return ESP_ERR_INVALID_ARG;
    }

    esp_netif_t *netif = esp_netif_get_handle_from_ifkey("WIFI_STA_DEF");
    if (netif == NULL) {
        ESP_LOGW(TAG, "No station netif — cannot scan");
        return ESP_ERR_INVALID_STATE;
    }

    esp_netif_ip_info_t info;
    if (esp_netif_get_ip_info(netif, &info) != ESP_OK || info.ip.addr == 0) {
        ESP_LOGW(TAG, "No IP yet — cannot scan");
        return ESP_ERR_INVALID_STATE;
    }

    const uint32_t own_h  = ntohl(info.ip.addr);
    const uint32_t net24  = own_h & 0xFFFFFF00u;   /* our own /24, whatever the mask */
    const uint32_t own_be = info.ip.addr;

    ESP_LOGW(TAG, "Broker unreachable — scanning %u.%u.%u.0/24 for the backend",
             (unsigned)((net24 >> 24) & 0xFF), (unsigned)((net24 >> 16) & 0xFF),
             (unsigned)((net24 >> 8) & 0xFF));

    uint32_t candidates[8];
    int n_candidates = 0;
    int socket_fails = 0;      /* probes skipped because no socket was available */

    /* ---- Phase 1: who has :8080 open? ---- */
    for (uint32_t host = 1; host <= 254 && n_candidates < (int)(sizeof(candidates) / sizeof(candidates[0])); ) {
        int fds[PROBE_CONCURRENCY];
        uint32_t ips[PROBE_CONCURRENCY];
        int n = 0;

        while (n < PROBE_CONCURRENCY && host <= 254) {
            uint32_t ip_be = htonl(net24 + host);
            host++;
            if (ip_be == own_be) continue;          /* never probe ourselves */

            int fd = connect_pending(ip_be, api_port);
            if (fd < 0) { socket_fails++; continue; }   /* out of sockets */
            fds[n] = fd;
            ips[n] = ip_be;
            n++;
        }
        if (n == 0) break;

        fd_set wfds;
        FD_ZERO(&wfds);
        int maxfd = -1;
        for (int k = 0; k < n; k++) {
            FD_SET(fds[k], &wfds);
            if (fds[k] > maxfd) maxfd = fds[k];
        }
        struct timeval tv;
        tv.tv_sec  = PROBE_TIMEOUT_MS / 1000;
        tv.tv_usec = (PROBE_TIMEOUT_MS % 1000) * 1000;

        if (select(maxfd + 1, NULL, &wfds, NULL, &tv) > 0) {
            for (int k = 0; k < n; k++) {
                if (FD_ISSET(fds[k], &wfds) && connect_completed(fds[k])) {
                    if (n_candidates < (int)(sizeof(candidates) / sizeof(candidates[0]))) {
                        candidates[n_candidates++] = ips[k];
                    }
                }
            }
        }
        for (int k = 0; k < n; k++) close(fds[k]);
    }

    if (n_candidates == 0) {
        ESP_LOGW(TAG, "No host on the /24 accepted TCP %u "
                      "(%d probes skipped: no socket)",
                 (unsigned)api_port, socket_fails);
        return ESP_ERR_NOT_FOUND;
    }

    /* Name the hosts that answered. Without this, "none looked like the SHE
     * backend" cannot be told apart from "the backend was never even a
     * candidate" — which is the difference between a health-check bug and a
     * probing bug, and both look identical from the outside. */
    for (int k = 0; k < n_candidates; k++) {
        struct in_addr c = { .s_addr = candidates[k] };
        ESP_LOGW(TAG, "  candidate %s:%u answered TCP",
                 inet_ntoa(c), (unsigned)api_port);
    }

    /* ---- Phase 2: which of them is actually the SHE backend? ---- */
    int n_gate_rejected = 0;
    for (int k = 0; k < n_candidates; k++) {
        char why[96];
        if (!http_is_backend(candidates[k], api_port, why, sizeof(why))) {
            struct in_addr bad = { .s_addr = candidates[k] };
            ESP_LOGW(TAG, "  %s:%u answered TCP but was rejected — %s",
                     inet_ntoa(bad), (unsigned)api_port, why);
            continue;
        }

        /* Passed the cheap plaintext filter — now the proof (FW-08). */
        struct in_addr cand = { .s_addr = candidates[k] };
        const char *ip = inet_ntoa(cand);
        if (!tls_gate(ip, gate->tls_port, gate)) {
            n_gate_rejected++;
            ESP_LOGW(TAG, "  %s:%u served a healthy payload but failed the mTLS gate — "
                          "not the SHE broker, or its cert does not cover this address "
                          "(heap=%u largest=%u)",
                     ip, (unsigned)gate->tls_port,
                     (unsigned)heap_caps_get_free_heap_size(MALLOC_CAP_8BIT),
                     (unsigned)heap_caps_get_largest_free_block(MALLOC_CAP_8BIT));
            continue;
        }

        snprintf(host_out, host_len, "%s", ip);
        ESP_LOGW(TAG, "Backend found at %s:%u — health probe + mTLS gate both passed",
                 host_out, (unsigned)api_port);
        return ESP_OK;
    }

    if (n_gate_rejected > 0) {
        ESP_LOGW(TAG, "%d host(s) served a healthy payload on :%u but NONE passed the "
                      "mTLS gate on :%u — see the per-host reasons above. A broker that "
                      "moved to an address outside its certificate's SAN list needs "
                      "scripts/reissue-server-cert.py before devices can adopt it.",
                 n_gate_rejected, (unsigned)api_port, (unsigned)gate->tls_port);
        return ESP_ERR_NOT_FOUND;
    }

    ESP_LOGW(TAG, "%d host(s) answered TCP %u but none served %s with a healthy "
                  "payload — see the per-host reasons above",
             n_candidates, (unsigned)api_port, HEALTH_PATH);
    return ESP_ERR_NOT_FOUND;
}

bool net_discovery_probe_host(const char *host, uint16_t port, int timeout_ms)
{
    if (host == NULL || host[0] == '\0') return false;

    /* inet_addr returns INADDR_NONE for anything that is not a dotted quad.
     * Hostnames are out of scope: the stored broker is always an IP here. */
    struct in_addr a;
    a.s_addr = inet_addr(host);
    if (a.s_addr == INADDR_NONE) return false;
    return probe_blocking(a.s_addr, port, timeout_ms);
}
