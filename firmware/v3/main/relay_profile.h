/* =============================================================================
 * SHE V3 firmware — relay_profile.h
 * =============================================================================
 * Profile-driven relay layer (V3-MULTIBOARD-FIRMWARE §5.1, ADR-018 v1.4).
 *
 * The legacy relay_driver.c keeps its compile-time SKU tables for R4/R8/R16 and
 * for the DevKit baseline. The universal image instead instantiates the relay
 * layer from the resolved board descriptor:
 *   - 8-bit PCF8574 and 16-bit PCF8575 on the same code path;
 *   - per-chip capacity (12 relays on a 16-bit chip is legal);
 *   - a per-chip shadow register with a preserve mask, so relay writes never
 *     disturb the MAX31855 CS bits that live on the same chip;
 *   - one mutex per chip, shared by relay writes and CS toggles (§5.1).
 *
 * Cold boot writes every relay bit OFF explicitly (expanders hold their outputs
 * through an ESP32 reset); a warm reboot reads the registers back, re-seeds the
 * shadows and re-asserts the commanded state without a blink (§4.4 step 3).
 * ==========================================================================*/

#ifndef SHE_RELAY_PROFILE_H
#define SHE_RELAY_PROFILE_H

#include <stdbool.h>
#include <stdint.h>

#include "esp_err.h"
#include "board/she_board.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Bring up every I2C bus the profile declares (once). Called before the
 * exact-set probe so input-side buses are scanned too. */
esp_err_t relay_profile_buses_init(const she_board_desc_t *b);

/* Target adapter for she_board_probe(): a bare address probe on one bus. */
int relay_profile_i2c_probe(void *ctx, uint8_t bus, uint8_t addr, bool *present);

/* Instantiate the layer from the resolved profile. `warm` is true after a
 * software reset / OTA / watchdog (outputs held) and false after a power cut
 * (outputs physically dropped). Returns ESP_ERR_NOT_SUPPORTED when the profile
 * has no output expanders (the DevKit direct-GPIO path stays on relay_driver). */
esp_err_t relay_profile_init(const she_board_desc_t *b, bool warm);

/* True after a successful relay_profile_init(); the legacy relay_driver.c
 * public functions dispatch here when it is true. */
bool relay_profile_active(void);

esp_err_t relay_profile_set(uint8_t channel, bool on);
bool     relay_profile_get(uint8_t channel);
esp_err_t relay_profile_set_all(uint32_t bitmask);
uint32_t relay_profile_get_all(void);

/* Explicit all-off write of every relay bit (the refusal path and cold boot). */
esp_err_t relay_profile_all_off(void);

/* Refusal path: best-effort all-off on the output chips the profile names,
 * without activating the relay layer. Used when the board is refused so an
 * expander cannot hold a stale state through the refusal (§4.4 step 3). */
void relay_profile_refuse_all_off(const she_board_desc_t *b);

/* Read every present chip back and compare against its shadow. */
esp_err_t relay_profile_verify(int *first_mismatch);

/* Reconcile the shadow with the PHYSICAL state after an accepted observation
 * (Family B wall switch, on-board button). This performs NO I2C write — it
 * updates the firmware's belief so the next relay write on that chip does not
 * re-assert the stale bit and flip the bypass channel back (§5.5.2 rule 1).
 * The integration calls this on the OBSERVE event, never on every scan. */
void relay_profile_sync(uint8_t channel, bool on);

/* Drive a non-relay bit mask (MAX31855 CS lines) on one chip, under the same
 * per-chip lock as relay writes. M2 (thermocouple driver) is the consumer. */
esp_err_t relay_profile_write_bits(uint8_t chip, uint16_t mask, bool on);

/* Step 5g: read every present input expander declared by the profile's
 * in_chips[] (one I2C transaction per chip) and flatten its line_mask bits
 * into `lines[]` in chip/bit order, up to max_lines. PCF8574 inputs are
 * active-low, so true means ASSERTED (cleared bit). A missing chip leaves its
 * lines false and returns the first error — a degraded input bus never stops
 * the scan task or the outputs. */
esp_err_t relay_profile_poll_inputs(const she_board_desc_t *b,
                                    bool *lines, uint8_t max_lines);

#ifdef __cplusplus
}
#endif

#endif /* SHE_RELAY_PROFILE_H */
