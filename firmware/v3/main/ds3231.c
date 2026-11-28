// =============================================================================
// SHE V3 firmware — ds3231.c (implementation)
// =============================================================================
// Dependency-light by design: legacy I2C master API only (no bus ownership),
// BCD conversion by hand, one status-register read for the health bit. Every
// path is absent-tolerant — a board without the chip must behave exactly like
// the RTC-less build, which is why every public function has a stub branch
// under !CONFIG_SHE_DS3231_ENABLE.
// =============================================================================

#include "ds3231.h"

#include <string.h>
#include <sys/time.h>
#include <time.h>

#include "esp_log.h"

#if CONFIG_SHE_DS3231_ENABLE
#include "driver/i2c.h"
#endif

static const char *TAG = "she_ds3231";

/* Same floor as time_keeper.c — a DS3231 still holding factory defaults
 * (2000-01-01) or a garbage read must not be mistaken for a real clock. */
#define DS_FLOOR_EPOCH 1700000000L

#if CONFIG_SHE_DS3231_ENABLE

#define DS_PORT     CONFIG_SHE_DS3231_I2C_PORT
#define DS_ADDR     CONFIG_SHE_DS3231_I2C_ADDR
#define DS_TIMEOUT_MS 50

/* Register map (only the time block + status are used):
 *   0x00 sec · 0x01 min · 0x02 hour · 0x03 dow · 0x04 date
 *   0x05 month (bit7 = century) · 0x06 year (00-99 from 2000)
 *   0x0E control · 0x0F status (bit7 = OSF)                       */
#define DS_REG_TIME    0x00
#define DS_REG_STATUS  0x0F

static bool s_present = false;

/* ---- BCD ---------------------------------------------------------------- */

static inline uint8_t bcd_read(uint8_t v) { return (uint8_t)((v >> 4) * 10 + (v & 0x0F)); }
static inline uint8_t bcd_write(uint8_t v) {
    return (uint8_t)(((v / 10) << 4) | (v % 10));
}

/* ---- Raw register I/O (legacy master API — shares the bus, never owns it) - */

static esp_err_t ds_read(uint8_t reg, uint8_t *buf, size_t len) {
    return i2c_master_write_read_device(DS_PORT, DS_ADDR, &reg, 1, buf, len,
                                        pdMS_TO_TICKS(DS_TIMEOUT_MS));
}

static esp_err_t ds_write(uint8_t reg, const uint8_t *buf, size_t len) {
    uint8_t tmp[8];
    if (len + 1 > sizeof(tmp)) return ESP_ERR_INVALID_SIZE;
    tmp[0] = reg;
    memcpy(&tmp[1], buf, len);
    return i2c_master_write_to_device(DS_PORT, DS_ADDR, tmp, len + 1,
                                      pdMS_TO_TICKS(DS_TIMEOUT_MS));
}

/* ---- Public API ---------------------------------------------------------- */

esp_err_t ds3231_init(void) {
    /* Probe = a zero-length register read at the device address. The input
     * expander's driver already installed the port; if it has not (board
     * bring-up order), the probe fails and we report absent — time_keeper
     * falls back to the NVS coarse restore, nothing breaks. */
    uint8_t st = 0;
    const esp_err_t err = ds_read(DS_REG_STATUS, &st, 1);
    s_present = (err == ESP_OK);
    if (s_present) {
        ESP_LOGI(TAG, "DS3231 present on I2C port %d addr 0x%02X (OSF=%d)",
                 (int)DS_PORT, (unsigned)DS_ADDR, (st & 0x80) ? 1 : 0);
    } else {
        ESP_LOGI(TAG, "No DS3231 — coarse NVS restore stays in charge (normal for current SKUs)");
    }
    return err;
}

bool ds3231_present(void) { return s_present; }

bool ds3231_time_valid(void) {
    if (!s_present) return false;
    uint8_t st = 0;
    if (ds_read(DS_REG_STATUS, &st, 1) != ESP_OK) return false;
    if (st & 0x80) {                       /* Oscillator Stop Flag: battery died */
        ESP_LOGW(TAG, "DS3231 oscillator stopped (coin cell dead/never set) — not trusted");
        return false;
    }
    return ds3231_read_epoch() >= DS_FLOOR_EPOCH;
}

int64_t ds3231_read_epoch(void) {
    if (!s_present) return -1;
    uint8_t t[7];
    if (ds_read(DS_REG_TIME, t, sizeof(t)) != ESP_OK) return -1;

    struct tm tm = {0};
    tm.tm_sec  = bcd_read(t[0]) & 0x7F;
    tm.tm_min  = bcd_read(t[1]) & 0x7F;
    tm.tm_hour = bcd_read(t[2]) & 0x3F;              /* 24h mode assumed */
    tm.tm_mday = bcd_read(t[4]) & 0x3F;
    tm.tm_mon  = (bcd_read(t[5]) & 0x1F) - 1;
    tm.tm_year = (bcd_read(t[6]) & 0xFF) + 100;      /* 2000 + reg, tm 1900-based */
    if (t[5] & 0x80) tm.tm_year += 100;              /* century bit */

    const time_t epoch = timegm(&tm);                /* DS3231 runs UTC */
    return epoch < 0 ? -1 : (int64_t)epoch;
}

esp_err_t ds3231_set_epoch(int64_t epoch) {
    if (!s_present) return ESP_ERR_NOT_SUPPORTED;

    time_t t = (time_t)epoch;
    struct tm tm;
    gmtime_r(&t, &tm);

    uint8_t buf[7];
    buf[0] = bcd_write((uint8_t)tm.tm_sec);
    buf[1] = bcd_write((uint8_t)tm.tm_min);
    buf[2] = bcd_write((uint8_t)tm.tm_hour);
    buf[3] = 1;                                      /* day-of-week: unused */
    buf[4] = bcd_write((uint8_t)tm.tm_mday);
    buf[5] = bcd_write((uint8_t)(tm.tm_mon + 1));
    buf[6] = bcd_write((uint8_t)(tm.tm_year % 100)); /* 2000-based register */
    /* Century bit: irrelevant before 2100; left clear. */

    esp_err_t err = ds_write(DS_REG_TIME, buf, sizeof(buf));
    if (err != ESP_OK) return err;

    /* Clear OSF so the next boot trusts the chip. Preserve the other status
     * bits (read-modify-write, mask only bit 7). */
    uint8_t st = 0;
    if (ds_read(DS_REG_STATUS, &st, 1) == ESP_OK && (st & 0x80)) {
        st &= (uint8_t)~0x80;
        err = ds_write(DS_REG_STATUS, &st, 1);
    }
    return err;
}

#else /* !CONFIG_SHE_DS3231_ENABLE — stubs: the RTC-less build, unchanged */

esp_err_t ds3231_init(void)            { return ESP_ERR_NOT_SUPPORTED; }
bool      ds3231_present(void)         { return false; }
bool      ds3231_time_valid(void)      { return false; }
int64_t   ds3231_read_epoch(void)      { return -1; }
esp_err_t ds3231_set_epoch(int64_t e)  { (void)e; return ESP_ERR_NOT_SUPPORTED; }

#endif /* CONFIG_SHE_DS3231_ENABLE */
