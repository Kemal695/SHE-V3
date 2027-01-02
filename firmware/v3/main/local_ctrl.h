/* =============================================================================
 * SHE V3 firmware — local_ctrl.h
 * =============================================================================
 * Local control: mDNS + HTTPS server + PoP-protected endpoints.
 * V3-FIRMWARE §7. P1-1 (PoP = 9-digit CSPRNG). V3-DEVICE-MODEL §7.
 * Works on same Wi-Fi even when internet is down.
 * ==========================================================================*/

#ifndef SHE_LOCAL_CTRL_H
#define SHE_LOCAL_CTRL_H

#include <stddef.h>
#include <stdint.h>
#include "esp_err.h"
#include "esp_http_server.h"
#include "device_profiles.h"
#include "io/she_out.h"       /* she_out_source_t — change-callback signature */

#ifdef __cplusplus
extern "C" {
#endif

/* mDNS service name — V3-FIRMWARE §7.1 */
#define SHE_MDNS_SERVICE_TYPE    "_she_ctrl"
#define SHE_MDNS_PROTO           "_tcp"
#define SHE_MDNS_PORT            443

/**
 * Start local control: mDNS advertisement + HTTPS server on port 443.
 *
 * V3-FIRMWARE §7 — flow:
 *   1. mDNS advertisement: _she_ctrl._tcp.local. → ESP32 IP
 *   2. Flutter app on same Wi-Fi: mDNS scan → discovers ESP32 IP
 *   3. HTTPS GET /she/info → {node_id, sku, devices[], params[]}
 *   4. HTTPS POST /she/ctrl → {"device_name":"Relay 1","params":{"Power":true}}
 *   5. ESP32 toggles relay directly (no cloud round-trip)
 *
 * Security:
 *   - Self-signed cert per device (generated on first boot)
 *   - PoP (9-digit from fctry NVS) verified on every request (constant-time compare)
 *   - ChaCha20-Poly1305 encryption after handshake (key from PoP via HKDF)
 */
esp_err_t local_ctrl_start(she_node_t *node);

/* Shared PoP / source-address helpers for the M4 parity handlers (§4.10:
 * X-SHE-PoP remains a machine credential alongside session cookies). */
bool local_ctrl_verify_pop(const char *provided, size_t provided_len);
uint32_t local_ctrl_req_src_ip(httpd_req_t *req);

/* M6 writer convergence: mirror a relay-channel change into the device param
 * store (last_value + dirty) so /she/info, /she/ctrl reads and the cloud
 * shadow reflect the relays no matter WHO wrote them — web page, mobile app,
 * wall switch, auto-off delay, interlock or MQTT. Registered as the
 * she_out_target change callback by local_ctrl_start(). */
void local_ctrl_param_notify(uint8_t ch, bool on, she_out_source_t src);

/* M6 two-way sync: take (and clear) the bitmask of relay channels changed by a
 * non-cloud writer (wall switch, schedule, rule, auto-off delay) since the
 * last call. Bit N = channel N. The main loop polls this on its 200 ms tick
 * and publishes a delta params/local for those channels — see
 * mqtt_publish_params_local_channels(). */
uint32_t local_ctrl_take_params_publish_mask(void);

#ifdef __cplusplus
}
#endif

#endif /* SHE_LOCAL_CTRL_H */
