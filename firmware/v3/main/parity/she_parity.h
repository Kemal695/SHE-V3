/* =============================================================================
 * SHE V3 firmware — parity/she_parity.h
 * =============================================================================
 * Target glue for the KinCony-parity M4 milestone (design §4.2, §4.3, §4.9,
 * §4.10): builds the capability handoff for she_settings.c from the resolved
 * board descriptor + boot probe, boots the credential store and the eight
 * settings stores, and registers the M4 HTTP routes on the HTTPS server.
 *
 * Ownership:
 *   - she_parity_boot() is called from main.c Step 5i (after Step 5h config
 *     load, before Step 6 provisioning and Step 12 local_ctrl_start), so the
 *     credentials and settings are loaded before any HTTP route exists.
 *   - she_parity_register_uris() is called from local_ctrl.c register_uris()
 *     on the started server; the handlers own the §4.10 route gate.
 *   - /she/board's `caps` object comes from she_parity_add_caps() so the
 *     capability facts have a single source (profile ∧ probe).
 * ==========================================================================*/

#ifndef SHE_PARITY_H
#define SHE_PARITY_H

#include <stdbool.h>
#include "esp_err.h"
#include "esp_http_server.h"
#include "cJSON.h"
#include "board/she_board.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Boot (main.c Step 5i): resolve the capability handoff from the board
 * descriptor and probe outcome, then she_auth_boot() followed by
 * she_settings_boot(). Degradations are logged loudly (H8 discipline). */
void she_parity_boot(const she_board_desc_t *board, bool rtc_present);

/* Register M4 HTTP routes on the HTTPS server started by local_ctrl.c.
 * Returns ESP_OK on success; a failure is loud but not fatal to boot. */
esp_err_t she_parity_register_uris(httpd_handle_t server);

/* Add the `caps` object to GET /she/board (design §4.1). rtc is the
 * conjunction of the profile DS3231 bit and the probe-confirmed chip. */
void she_parity_add_caps(cJSON *root, const she_board_desc_t *board);

/* True when the request carries a valid she_session cookie. Lets the
 * existing PoP-gated handlers (local_ctrl.c auth_gate) also accept a session
 * cookie per §4.10 ("auth_gate accepts either credential"). */
bool she_parity_auth_ok(httpd_req_t *req);

#ifdef __cplusplus
}
#endif

#endif /* SHE_PARITY_H */
