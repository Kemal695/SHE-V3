// =============================================================================
// SHE V3 firmware — time_keeper.h (coarse clock across offline reboots)
// =============================================================================
// THE PROBLEM
// -----------
// schedule_tick() refuses to fire until time(NULL) passes SCHED_TIME_SET_FLOOR
// — i.e. until SNTP has set the clock. SNTP needs the INTERNET. So today, in
// the exact scenario this platform is built for (power cut + internet down),
// a rebooting board loses the clock and its schedules sit dead until the link
// returns. The relay states survive (NVS), the schedules survive (NVS), but
// the CLOCK does not — there is no battery-backed RTC on any current SKU.
//
// THE HONEST FIX (software) AND THE REAL FIX (hardware)
// -----------------------------------------------------
// Software: while the board runs, remember the wall time in NVS every 10
// minutes. On boot, before SNTP, restore it as a COARSE clock. The restore is
// stale by exactly the duration the board was unpowered — unknowable without
// an RTC — so it is marked coarse and consumers can decide what that means
// for them:
//
//   * timestamps / logs / the local HTTP API: good enough, use it.
//   * schedules: by default still require a REAL sync (a stale-by-hours clock
//     firing "06:00 geyser ON" at real 09:00 is a hazard, the same reasoning
//     behind SHE_SCHED_CATCHUP_MINUTES being 10 and not 24h). Boards where the
//     user accepts the drift can set SHE_SCHED_ALLOW_COARSE=1 in Kconfig.
//
// Hardware (kit pass 6 — NOW IMPLEMENTED, ds3231.c/.h + patch P10): a
// DS3231 on I2C bus 1 (the input expander bus — address 0x68 collides with
// nothing) is wired in as ANOTHER time source, exactly the shape this header
// always promised:
//
//   * boot: if the chip is present and its oscillator never stopped, its
//     time is installed EXACT (not coarse) — is_coarse() is false, so
//     schedules fire through any outage with the DEFAULT Kconfig (no
//     SHE_SCHED_ALLOW_COARSE hazard trade-off needed).
//   * every SNTP correction is written BACK to the chip, so the RTC stays
//     trued between internet windows and the next outage restores exact.
//   * absent chip (all current SKUs): the build behaves byte-for-byte like
//     before — coarse NVS restore in charge.
//
// NVS WEAR
// --------
// One write per 10 minutes = 52,560/year. NVS wear-levels across its sectors
// (~100k erase cycles each), so this is comfortably inside spec for a 10-year
// device. Do NOT lower the interval to seconds "for accuracy" — the accuracy
// of a restore that lost the whole off-duration is unaffected.
// =============================================================================

#ifndef SHE_TIME_KEEPER_H
#define SHE_TIME_KEEPER_H

#include <stdbool.h>
#include <stdint.h>
#include "esp_err.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Load the last saved epoch from NVS and, if it is sane, install it as the
 * system time (coarse). Call after NVS init, before anything timestamps.
 * Logs loudly either way — a silently wrong clock is worse than none. */
void time_keeper_boot_restore(void);

/* Feed the keeper: call whenever a REAL time source (SNTP callback in
 * system_service) has set the clock. Marks time as trusted and saves. */
void time_keeper_mark_synced(void);

/* Persist the current wall time to NVS (cheap; skips when unchanged by less
 * than the save interval). Called from the keeper's own periodic task and
 * opportunistically before a planned reboot (OTA). */
esp_err_t time_keeper_save(void);

/* True when the clock came from the NVS restore and SNTP has not yet
 * corrected it in this boot. Consumers gate accuracy-sensitive work on this.
 * A valid DS3231 restore clears it at boot (exact, not coarse). */
bool time_keeper_is_coarse(void);

/* PASS 6: re-probe the DS3231 once the I2C bus is up. The boot restore runs
 * at Step 1b, right after NVS — possibly BEFORE the input-expander bus is
 * initialized, in which case the probe honestly reports "absent" and the
 * NVS coarse restore takes charge. Call this once after the board's I2C
 * bring-up: if a valid RTC now answers while the clock is still coarse, the
 * RTC's exact time takes over (and the report's source becomes "rtc").
 * Idempotent; a no-op when the clock is already real or no chip answers.
 * Returns true when the RTC took over. */
bool time_keeper_rtc_recheck(void);

/* Current wall time as a 64-bit epoch MILLISECONDS counter — wall clock
 * where available, uptime-derived where it is still 1970, so ordering
 * still works. Useful for sequencing events across coarse-clock boots. */
int64_t time_keeper_epoch_ms(void);

/* ---- Clock health snapshot (local-status report, kit P9) ------------------
 *
 * Everything the operator's "local status" page (P2-6) needs to know about
 * the clock, in one struct:
 *
 *   synced           a real source (SNTP) set the clock this boot
 *   rtc_source       the DS3231 supplied the boot clock — EXACT, the chip
 *                    ticked through the outage (pass 6)
 *   rtc_present      a DS3231 answered on the bus (false = RTC-less SKU,
 *                    or the probe ran before the bus was up)
 *   synced_at_s      wall time of that correction (0 = never this boot)
 *   restore_epoch_s  the coarse value installed at boot (0 = no restore)
 *   restore_drift_s  how stale that restore turned out to be, measured when
 *                    SNTP corrected it (= the power-off duration, -1 = not
 *                    measurable this boot: no restore, or not yet corrected)
 *
 * Derived source for reports: "sntp" when synced, else "rtc" when the chip
 * supplied the boot clock, else "restored" when restore_epoch_s > 0, else
 * "none" (clock still 1970 — every time-gated consumer, schedules included,
 * is paused). */
typedef struct {
    bool    synced;
    bool    rtc_source;
    bool    rtc_present;
    int64_t synced_at_s;
    int64_t restore_epoch_s;
    int64_t restore_drift_s;
} time_keeper_status_t;

/* Fill *out with the current snapshot. Never fails; NULL is ignored. */
void time_keeper_get_status(time_keeper_status_t *out);

/* Starts the periodic save task (every 10 minutes). */
esp_err_t time_keeper_task_start(void);

#ifdef __cplusplus
}
#endif

#endif /* SHE_TIME_KEEPER_H */
