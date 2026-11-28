// =============================================================================
// SHE V3 firmware — time_keeper.c (implementation)
// =============================================================================
// Design notes in time_keeper.h. Kept dependency-light on purpose: NVS, a
// timer, and <time.h>. It must work in the first seconds of boot, before
// Wi-Fi, before the profile, before anything that might log a timestamp.
// =============================================================================

#include "time_keeper.h"

#include <inttypes.h>
#include <string.h>
#include <sys/time.h>
#include <time.h>

#include "esp_log.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "nvs.h"
#include "nvs_flash.h"

#include "nvs_keys.h"
#include "ds3231.h"   /* kit pass 6: battery-backed RTC (absent-tolerant) */

static const char *TAG = "she_time";

/* Same floor as schedule_store.c — anything below this is "never set". */
#define TK_TIME_FLOOR 1700000000L

/* Save at most this often (seconds). See the wear note in the header. */
#define TK_SAVE_INTERVAL_S 600

/* NOTE on "how stale is too stale": unanswerable in software. The saved epoch
 * IS the last known time; measuring its age needs a second clock, which is
 * exactly what the board lacks. The hardware RTC (DS3231) is the fix; until
 * then consumers gate on time_keeper_is_coarse(). */

static bool s_coarse = true;      /* until a real source says otherwise */
static int64_t s_saved_epoch_s = 0;   /* last value persisted to NVS */

/* Clock-health bookkeeping for the local-status report (see the struct in
 * time_keeper.h). s_restore_drift_s is measured ONCE, at the moment SNTP
 * corrects a restored clock — that is the only instant the board can ever
 * know how long it was unpowered. */
static bool    s_synced = false;         /* a real source set the clock this boot */
static bool    s_rtc_source = false;     /* the DS3231 supplied the boot clock (pass 6) */
static int64_t s_synced_at_s = 0;
static int64_t s_restore_epoch_s = 0;    /* 0 = no restore happened this boot */
static int64_t s_restore_drift_s = -1;   /* -1 = not measurable (yet) */

/* ---- Persistence ---------------------------------------------------------- */

static bool read_saved(int64_t *out_epoch) {
    nvs_handle_t h;
    if (nvs_open(SHE_NVS_NAMESPACE, NVS_READONLY, &h) != ESP_OK) return false;
    int64_t v = 0;
    esp_err_t err = nvs_get_i64(h, SHE_NVS_KEY_TIME_EPOCH, &v);
    nvs_close(h);
    if (err != ESP_OK || v < TK_TIME_FLOOR) return false;
    *out_epoch = v;
    return true;
}

esp_err_t time_keeper_save(void) {
    const time_t now = time(NULL);
    if (now < TK_TIME_FLOOR) return ESP_ERR_INVALID_STATE;   /* nothing true to save */

    /* Skip no-op writes: the periodic task calls every 10 min, but OTA and
     * system_service also call opportunistically — those should not burn an
     * erase cycle when the value moved by seconds. */
    if ((int64_t)now == s_saved_epoch_s) return ESP_OK;

    nvs_handle_t h;
    esp_err_t err = nvs_open(SHE_NVS_NAMESPACE, NVS_READWRITE, &h);
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "save: nvs_open failed: %s", esp_err_to_name(err));
        return err;
    }
    err = nvs_set_i64(h, SHE_NVS_KEY_TIME_EPOCH, (int64_t)now);
    if (err == ESP_OK) {
        err = nvs_commit(h);
        s_saved_epoch_s = (int64_t)now;
    }
    nvs_close(h);
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "save failed: %s", esp_err_to_name(err));
    }
    return err;
}

/* ---- Boot restore --------------------------------------------------------- */

void time_keeper_boot_restore(void) {
    /* PASS 6 — probe the RTC first (bus may not be up yet at Step 1b; the
     * recheck after I2C init covers that case). When the chip answers with
     * valid time it wins outright: the coin cell ticked through the outage,
     * so the restore is EXACT. Not coarse. is_coarse() stays false, which is
     * what lets schedules fire through any outage with the default Kconfig —
     * the entire reason the hardware exists. */
    (void)ds3231_init();
    if (ds3231_time_valid()) {
        const int64_t rtc = ds3231_read_epoch();
        if (rtc > 0) {
            struct timeval tv = { .tv_sec = (time_t)rtc, .tv_usec = 0 };
            settimeofday(&tv, NULL);
            s_coarse = false;          /* EXACT — not the NVS coarse guess */
            s_rtc_source = true;
            s_saved_epoch_s = 0;       /* NVS value is stale; do not "skip" the next save */

            struct tm t;
            localtime_r(&rtc, &t);
            ESP_LOGI(TAG,
                     "RTC clock restored EXACT: %04d-%02d-%02d %02d:%02d "
                     "(DS3231 ticked through the outage — schedules may fire)",
                     t.tm_year + 1900, t.tm_mon + 1, t.tm_mday, t.tm_hour, t.tm_min);
            return;
        }
    }
    /* Chip absent, unreadable, or its oscillator stopped (dead coin cell):
     * fall through to the coarse NVS restore — today's behavior, unchanged. */

    int64_t saved = 0;
    if (!read_saved(&saved)) {
        ESP_LOGI(TAG, "No saved clock — waiting for SNTP");
        return;
    }

    /* The saved value is stale by the unpowered interval, which we cannot
     * know. All we can honestly do is install it, mark it coarse, and let
     * each consumer decide (see the header). */
    struct timeval tv = { .tv_sec = (time_t)saved, .tv_usec = 0 };
    settimeofday(&tv, NULL);
    s_saved_epoch_s = saved;
    s_coarse = true;
    s_restore_epoch_s = saved;   /* remembered so mark_synced can measure the drift */

    struct tm t;
    localtime_r(&saved, &t);
    ESP_LOGW(TAG,
             "Coarse clock restored: %04d-%02d-%02d %02d:%02d (stale by the "
             "unpowered interval — SNTP will correct it; schedules%s fire on it)",
             t.tm_year + 1900, t.tm_mon + 1, t.tm_mday, t.tm_hour, t.tm_min,
#ifdef CONFIG_SHE_SCHED_ALLOW_COARSE
             " WILL"
#else
             " will NOT"
#endif
             );
}

void time_keeper_mark_synced(void) {
    /* PASS 6: the gate is "first REAL sync this boot" (s_synced), NOT
     * !s_coarse — an RTC boot restore already cleared the coarse flag, and
     * returning early there would skip the DS3231 write-back below, leaving
     * the chip to drift (~1 min/year) with the internet up. The chip must be
     * trued on the first sync of EVERY boot, whichever path restored the
     * clock. */
    const bool first_real_sync = !s_synced;
    if (!first_real_sync) {
        return;                     /* already synced — nothing to announce */
    }

    /* One-shot drift measurement (local-status report): the coarse clock
     * ticks forward from the restored value, so the time it WOULD show right
     * now is restore + elapsed uptime. The difference against the real time
     * SNTP just installed is exactly how long the board was unpowered (plus
     * crystal error) — the number the operator wants on the status page, and
     * measurable at no other instant than this one. Skipped on an RTC boot
     * (no NVS restore happened — there is nothing to measure). */
    if (s_coarse && s_restore_epoch_s > 0 && s_restore_drift_s < 0) {
        const int64_t coarse_now = s_restore_epoch_s + esp_timer_get_time() / 1000000;
        const int64_t real_now   = (int64_t)time(NULL);
        if (real_now >= TK_TIME_FLOOR) {
            s_restore_drift_s = real_now - coarse_now;
            ESP_LOGW(TAG, "Coarse restore was stale by %lld s (power-off duration)",
                     (long long)s_restore_drift_s);
        }
    }

    s_coarse = false;
    s_synced = true;
    s_synced_at_s = (int64_t)time(NULL);
    ESP_LOGI(TAG, "Clock is now REAL (SNTP) — coarse flag cleared");

    /* PASS 6: true the DS3231 to the freshly-corrected time so the NEXT
     * outage restores exact instead of coarse. Best-effort — an absent chip
     * (all current SKUs) simply reports NOT_SUPPORTED and is ignored. If the
     * probe at Step 1b ran before the bus was up, try once more here: this
     * path fires at most once per boot (the first_real_sync gate). */
    if (!ds3231_present()) {
        (void)ds3231_init();
    }
    if (ds3231_present()) {
        const esp_err_t err = ds3231_set_epoch((int64_t)time(NULL));
        if (err == ESP_OK) {
            ESP_LOGI(TAG, "DS3231 trued to SNTP time");
        } else {
            ESP_LOGW(TAG, "DS3231 retrue failed: %s (next outage restores coarse)",
                     esp_err_to_name(err));
        }
    }

    time_keeper_save();             /* snapshot the trusted time immediately */
}

bool time_keeper_is_coarse(void) {
    return s_coarse;
}

bool time_keeper_rtc_recheck(void) {
    /* Nothing to do when the clock is already real — RTC at Step 1b or SNTP. */
    if (!s_coarse) return false;

    /* First probe may have run before the I2C bus was up (Step 1b). Probe
     * again now that the caller says the bus is alive. */
    (void)ds3231_init();
    if (!ds3231_time_valid()) return false;

    const int64_t rtc = ds3231_read_epoch();
    if (rtc <= 0) return false;

    struct timeval tv = { .tv_sec = (time_t)rtc, .tv_usec = 0 };
    settimeofday(&tv, NULL);
    s_coarse = false;              /* EXACT — the chip ticked through it */
    s_rtc_source = true;
    /* The NVS restore is superseded before anything accuracy-sensitive ran:
    * the report tells the CURRENT truth (source "rtc"), not the boot-time
    * guess. */
    s_restore_epoch_s = 0;
    s_restore_drift_s = -1;

    struct tm t;
    localtime_r(&rtc, &t);
    ESP_LOGW(TAG,
             "Clock upgraded to EXACT from DS3231 (bus came up after boot "
             "restore): %04d-%02d-%02d %02d:%02d — schedules may fire",
             t.tm_year + 1900, t.tm_mon + 1, t.tm_mday, t.tm_hour, t.tm_min);
    time_keeper_save();           /* persist the trusted time right away */
    return true;
}

int64_t time_keeper_epoch_ms(void) {
    /* Wall clock where available; where it is still 1970 (no restore, no
     * SNTP), degrade to uptime so ordering still works. */
    const time_t now = time(NULL);
    if (now >= TK_TIME_FLOOR) {
        return (int64_t)now * 1000;
    }
    return esp_timer_get_time() / 1000;
}

void time_keeper_get_status(time_keeper_status_t *out) {
    if (out == NULL) return;
    out->synced          = s_synced;
    out->rtc_source      = s_rtc_source;
    out->rtc_present     = ds3231_present();
    out->synced_at_s     = s_synced_at_s;
    out->restore_epoch_s = s_restore_epoch_s;
    out->restore_drift_s = s_restore_drift_s;
}

/* ---- Periodic task -------------------------------------------------------- */

static void time_task_fn(void *arg) {
    (void)arg;
    time_t last_save = 0;
    while (1) {
        const time_t now = time(NULL);
        if (now >= TK_TIME_FLOOR &&
            (last_save == 0 || now - last_save >= TK_SAVE_INTERVAL_S)) {
            if (time_keeper_save() == ESP_OK) {
                last_save = now;
            }
        }
        vTaskDelay(pdMS_TO_TICKS(60 * 1000));   /* check once a minute */
    }
}

esp_err_t time_keeper_task_start(void) {
    BaseType_t ok = xTaskCreate(time_task_fn, "she_time", 2048, NULL, 3, NULL);
    if (ok != pdPASS) {
        ESP_LOGE(TAG, "Failed to create time keeper task");
        return ESP_FAIL;
    }
    ESP_LOGI(TAG, "Time keeper started (saves every %d s)", TK_SAVE_INTERVAL_S);
    return ESP_OK;
}
