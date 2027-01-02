/* =============================================================================
 * SHE V3 firmware — io/she_out_target.h
 * =============================================================================
 * ESP-IDF target glue for the Step 5g / M5 single relay write path and the
 * 10 ms she_input_scan task. main.c Step 5j calls she_out_target_boot() once
 * after Step 5h (function config) and Step 5i (settings + credentials); the
 * M5 HTTP handlers call she_out_target_get() / she_out_target_refresh().
 * ==========================================================================*/

#ifndef SHE_OUT_TARGET_H
#define SHE_OUT_TARGET_H

#include <stdbool.h>
#include <stdint.h>

#include "io/she_out.h"
#include "board/she_board.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Boot the single write path, read the saved relay mask from NVS, replay it
 * in descending order through she_out_apply(), reconcile every configured
 * switch / feedback line, and start the 10 ms she_input_scan task. Called only
 * on the universal image (CONFIG_SHE_UNIVERSAL_IMAGE); the legacy SKU path
 * keeps relay_restore_state() unchanged. */
void she_out_target_boot(const she_board_desc_t *board);

/* The applied singleton (NULL before she_out_target_boot). */
she_out_t *she_out_target_get(void);

/* True once the 10 ms scan task has been created. */
bool she_out_target_running(void);

/* Re-read delay_s / interlock from the applied settings after a settings PUT
 * or import. */
void she_out_target_refresh(void);

/* Request a live re-apply of the wall-switch configuration after a config
 * import (mode / polarity / target / debounce changed on the config page):
 * the 10 ms scan task runs she_out_apply_config() on its next tick, so the new
 * mode takes effect without a reboot. Safe to call from the httpd task. */
void she_out_target_config_changed(void);

/* Register the writer-convergence callback: invoked from she_out's on_change
 * hook for EVERY relay change (web, app, MQTT, switch, delay, interlock,
 * boot restore) with the channel, the new state and the audit source.
 * Registered by local_ctrl before the HTTPS server starts. */
void she_out_target_set_change_cb(void (*cb)(uint8_t ch, bool on,
                                             she_out_source_t src));

#ifdef __cplusplus
}
#endif

#endif /* SHE_OUT_TARGET_H */
