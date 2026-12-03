/* =============================================================================
 * SHE V3 firmware — net_discovery.h
 * =============================================================================
 * Locate the SHE backend on the local subnet.
 *
 * WHY THIS EXISTS
 * ---------------
 * Provisioning only ever wrote Wi-Fi credentials. The broker and API base live
 * in the `fctry` partition, written once at manufacturing, and nothing updated
 * them afterwards. So when the router changed, the board joined the new network
 * and then dialled a host that no longer existed — silently, forever, with no
 * symptom beyond "the device never appears in the app".
 *
 * The device therefore has to be able to answer one question by itself: "where
 * is the backend on THIS network?" It does that by looking for it.
 * ==========================================================================*/
#ifndef SHE_NET_DISCOVERY_H
#define SHE_NET_DISCOVERY_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "esp_err.h"

/* Default port the backend listens on (Spring Boot, application.yml server.port). */
#define NET_DISCOVERY_API_PORT   8080

/* Material for the TLS gate (FW-08). The caller owns the device identity and
 * the CA bundle — discovery only borrows them for the handshake. */
typedef struct {
    const char *client_cert;   /*!< device certificate PEM (fctry NVS) */
    const char *client_key;    /*!< device private key PEM (fctry NVS) */
    const char *ca_pem;        /*!< embedded SHE CA bundle (root + intermediate) */
    size_t      ca_pem_len;    /*!< bundle size in bytes (binary end - start symbol) */
    uint16_t    tls_port;      /*!< broker mTLS port the gate probes (8883) */
} net_discovery_gate_cfg_t;

/**
 * Probe the device's own /24 for the SHE backend.
 *
 * A host counts as the backend only if it passes BOTH checks:
 *   1. GET /actuator/health on `api_port` returns a body containing
 *      `"status":"UP"` — the cheap plaintext filter;
 *   2. the TLS gate (FW-08): a full mTLS handshake on `gate->tls_port` that
 *      presents a server certificate chaining to `gate->ca_pem`, valid for
 *      the exact address being adopted, and accepts `gate->client_cert`.
 * The health probe alone proves nothing about who answered — before the
 * gate existed, any host on the subnet serving the right string was adopted
 * and persisted. There is deliberately no ungated mode: `gate` must carry
 * the certificate material, or the call refuses with ESP_ERR_INVALID_ARG.
 *
 * @param host_out   Receives the dotted-quad address, e.g. "192.168.1.21".
 * @param host_len   Size of host_out; needs at least 16 bytes.
 * @param api_port   Backend HTTP port, normally NET_DISCOVERY_API_PORT.
 * @param gate       TLS-gate material (device cert/key, CA bundle, broker
 *                   port). Borrowed for the duration of the call only.
 *
 * @return ESP_OK when a backend was found and host_out is filled.
 *         ESP_ERR_NOT_FOUND when the scan completed with no match.
 *         ESP_ERR_INVALID_STATE when the station has no IP yet.
 *         ESP_ERR_INVALID_ARG when host_out/gate are unusable.
 *
 * Blocking budget: ~17 s for the /24 TCP sweep in the worst case, plus one
 * mTLS handshake (bounded by TLS_GATE_WAIT_MS) per candidate that passes the
 * health probe. Call it only when the configured broker is already known to
 * be unreachable — never on the normal boot path.
 */
esp_err_t net_discovery_find_backend(char *host_out, size_t host_len, uint16_t api_port,
                                     const net_discovery_gate_cfg_t *gate);

/**
 * Is `host` accepting TCP connections on `port`?
 *
 * Used to decide whether the configured broker is still there before paying for
 * a subnet scan. Only dotted-quad addresses are accepted; anything else (a DNS
 * name, an empty string) returns false.
 *
 * @return true when the TCP handshake completed inside timeout_ms.
 */
bool net_discovery_probe_host(const char *host, uint16_t port, int timeout_ms);

#endif /* SHE_NET_DISCOVERY_H */
