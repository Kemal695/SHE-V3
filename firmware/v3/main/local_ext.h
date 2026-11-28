// =============================================================================
// SHE V3 firmware — local_ext.h (LAN HTTP API: schedules + scenes + rules)
// =============================================================================
// WHY THIS EXISTS
// ---------------
// The mobile app's LocalControlService already calls these endpoints:
//
//   GET  /she/schedule          → {"schedules":[{"index":0,"hour":6,...}]}
//   POST /she/schedule          {"hour":6,"minute":0,"days_mask":127,"relay":0,"action":1}
//                               → {"accepted":true,"index":2}
//   POST /she/schedule/remove   {"index":2} → {"removed":true}
//
// …but local_ctrl.c never registered them — schedules were manageable only
// over MQTT (cloud), so "add a schedule while offline" was impossible. This
// module registers the schedule endpoints the app already speaks, plus the
// matching scene and rule endpoints, on the SAME PoP-protected HTTPS server.
//
// ENDPOINTS (all behind X-SHE-PoP, same as /she/ctrl)
// ---------------------------------------------------
//   GET  /she/schedule          list device-local schedules
//   POST /she/schedule          add one            → {"accepted":true,"index":N}
//   POST /she/schedule/remove   free a slot        → {"removed":true}
//   GET  /she/scene             list device-local scenes
//   POST /she/scene             add one            → {"accepted":true,"index":N}
//   POST /she/scene/apply       run one now        → {"applied":true,"driven":N}
//   POST /she/scene/remove      free a slot        → {"removed":true}
//   GET  /she/rules             list device-local rules
//   POST /she/rules             add one            → {"accepted":true,"index":N}
//   POST /she/rules/remove      free a slot        → {"removed":true}
//   GET  /she/clock             {"coarse":bool,"epoch":...,"iso":"..."} — lets
//                               the app warn "board clock is not synced yet"
//
// STYLE NOTE
// ----------
// This is a separate file rather than more handlers inside local_ctrl.c so
// the kit is additive: the integration is one #include + one register call in
// local_ctrl.c's register_uris(), and nothing else in that file moves.
// =============================================================================

#ifndef SHE_LOCAL_EXT_H
#define SHE_LOCAL_EXT_H

#include "esp_err.h"
#include "esp_http_server.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Latch the node profile (main.c, after it is built) so relay-affecting
 * handlers can mirror changes into params/local. Safe to call once. */
void local_ext_set_node(void *node);

/* Register every /she/… route above on an ALREADY-STARTED server.
 * Call from local_ctrl.c's register_uris(). Returns the first failure. */
esp_err_t local_ext_register(httpd_handle_t server);

#ifdef __cplusplus
}
#endif

#endif /* SHE_LOCAL_EXT_H */
