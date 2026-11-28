// =============================================================================
// SHE V3 firmware — ds3231.h (battery-backed RTC: the EXACT clock fix)
// =============================================================================
// WHY THIS EXISTS
// ---------------
// time_keeper's NVS restore is honest but COARSE: it is stale by exactly the
// duration the board was unpowered, and that duration is unknowable without a
// second clock. A DS3231 (~$0.60, I2C address 0x68, coin cell) IS that second
// clock: it ticks through any outage, so the boot restore becomes EXACT and
// schedules fire correctly no matter how long the power was out.
//
// This module is deliberately shaped the way time_keeper.h promised: the RTC
// is ANOTHER TIME SOURCE feeding the same keeper, not a rewrite. When the
// chip is absent (today's boards) every function degrades to "not there" and
// the firmware behaves byte-for-byte like the RTC-less build.
//
// BUS
// ---
// The DS3231 goes on I2C bus 1 — the input-expander bus (see time_keeper.h's
// hardware note): address 0x68 collides with nothing already on it. The
// legacy `driver/i2c.h` master API is used so this file works on ESP-IDF
// v5.1.x (the repo's LTS) and shares the bus handle with input_monitor: we
// only issue device transactions, we never install or remove the driver.
//
// WHAT THE BOARD GETS FROM IT
// ---------------------------
//   * boot: an EXACT clock (±2 ppm, ~1 min/year) instead of a coarse restore
//   * time_keeper_is_coarse() == false right after boot → schedules run
//     through outages with the DEFAULT Kconfig (no SHE_SCHED_ALLOW_COARSE
//     hazard trade-off needed)
//   * SNTP corrections are written BACK to the chip (mark_synced), so the
//     RTC never drifts far enough to matter between internet windows
//   * the local-status report (P2-6) gains source "rtc" and an rtc_present
//     flag, so the console can tell a board with the hardware from one
//     without — and can spot a dead coin cell (OSF set).
// =============================================================================
#ifndef SHE_DS3231_H
#define SHE_DS3231_H

#include <stdbool.h>
#include <stdint.h>
#include "esp_err.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Probe the bus once and cache the answer. Safe to call from app_main after
 * the I2C bus is up; calling it before simply reports "absent". Idempotent.
 * When CONFIG_SHE_DS3231_ENABLE is off, this is a no-op and every getter
 * below reports absence — the RTC-less build is unchanged. */
esp_err_t ds3231_init(void);

/* True when a DS3231 answered on the bus (cached from ds3231_init). */
bool ds3231_present(void);

/* Present AND the chip's Oscillator Stop Flag is clear AND its time is above
 * the sane floor — i.e. the battery kept the clock through the outage and the
 * value can be trusted. A chip that lost power (dead/absent coin cell) has
 * OSF set and must be treated like no RTC at all. */
bool ds3231_time_valid(void);

/* The chip's time as a UTC epoch. Returns -1 when absent or unreadable. */
int64_t ds3231_read_epoch(void);

/* Set the chip to [epoch] and clear its Oscillator Stop Flag. Called when
 * SNTP corrects the board (time_keeper_mark_synced) so the NEXT outage
 * restores from a freshly-trued value. Returns ESP_ERR_NOT_SUPPORTED when
 * the chip is absent (callers treat that as "nothing to do"). */
esp_err_t ds3231_set_epoch(int64_t epoch);

#ifdef __cplusplus
}
#endif

#endif /* SHE_DS3231_H */
