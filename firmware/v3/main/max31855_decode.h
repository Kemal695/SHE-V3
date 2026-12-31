/* =============================================================================
 * SHE V3 firmware — main/max31855_decode.h
 * =============================================================================
 * MAX31855 K-type thermocouple frame decode and fault state (§5.3, §9.1).
 *
 * Pure C: no ESP-IDF, no allocation — the same source compiles into the
 * ESP-IDF image (M2) and into the host battery (tests/host), so the frame
 * vectors and fault semantics are proven without bench hardware.
 *
 * 32-bit frame, MSB first (MAX31855 datasheet):
 *   D31..D18  14-bit signed thermocouple temperature, 0.25 °C / LSB
 *   D16       fault flag
 *   D15..D4   12-bit signed cold-junction temperature, 0.0625 °C / LSB
 *   D2        SCV (short to VCC)
 *   D1        SCG (short to GND)
 *   D0        OC  (open circuit)
 * Fault bits corrected in v1.1 (review B4b): D0 = open, D1 = short_gnd,
 * D2 = short_vcc. v1.0 had open on D2.
 * ==========================================================================*/

#ifndef SHE_MAX31855_DECODE_H
#define SHE_MAX31855_DECODE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Fault kind from the three fault bits. NONE when D16 == 0. */
typedef enum {
    SHE_TH_FAULT_NONE = 0,
    SHE_TH_FAULT_OPEN,       /* D0 */
    SHE_TH_FAULT_SHORT_GND,  /* D1 */
    SHE_TH_FAULT_SHORT_VCC,  /* D2 */
    SHE_TH_FAULT_GENERIC     /* D16 set, none of D0/D1/D2 */
} she_th_fault_t;

/* One decoded frame. temp_c is valid only when fault == NONE. */
typedef struct {
    float          temp_c;    /* thermocouple temperature, °C */
    float          cj_c;      /* internal cold-junction temperature, °C (diagnostics) */
    she_th_fault_t fault;
    bool           fault_flag;/* raw D16 */
} she_th_frame_t;

/* Per-channel state: three-strike persistence and open-circuit latching. */
typedef struct {
    uint8_t        fault_streak;  /* consecutive faulted polls (saturates at 255) */
    bool           persistent;    /* true once fault_streak >= SHE_TH_STRIKES */
    she_th_fault_t latched_open;  /* remembers an open circuit until a clean poll */
} she_th_state_t;

#define SHE_TH_STRIKES 3u

/* Decode a 32-bit frame (already assembled MSB-first from the 4 bytes). */
she_th_frame_t she_th_decode(uint32_t frame);

/* Fault string for params/local Fault (matches FW-TH-03 vocabulary). */
const char *she_th_fault_str(she_th_fault_t fault);

/* Feed one decoded frame into the per-channel state. Returns true when the
 * channel is faulted-persistent (FW-TH-03) after this poll. A clean poll
 * clears the streak, persistence and the open-circuit latch (self-clearing on
 * field repair). */
bool she_th_feed(she_th_state_t *st, const she_th_frame_t *f);

/* Initialise per-channel state (call once at boot / channel creation). */
void she_th_state_init(she_th_state_t *st);

#ifdef __cplusplus
}
#endif

#endif /* SHE_MAX31855_DECODE_H */
