/* =============================================================================
 * SHE V3 firmware — relay_profile.c
 * =============================================================================
 * Profile-driven relay layer (§5.1, ADR-018 v1.4). See relay_profile.h.
 * ==========================================================================*/

#include "relay_profile.h"

#include <string.h>

#include "driver/i2c.h"
#include "driver/gpio.h"
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"

static const char *TAG = "relay_profile";

#define RP_MAX_CHIPS        4u
#define RP_I2C_TIMEOUT_MS  100

typedef struct {
    const she_out_chip_t *oc;
    uint16_t           shadow;      /* last value written (all bits) */
    bool               present;
    SemaphoreHandle_t  lock;
} rp_chip_t;

static rp_chip_t s_chip[RP_MAX_CHIPS];
static uint8_t   s_chip_n;
static uint8_t   s_relay_count;
static uint8_t   s_polarity;
static bool      s_active;

/* ---- low-level I2C -------------------------------------------------------*/
static esp_err_t rp_write(const she_out_chip_t *oc, uint16_t value)
{
    uint8_t buf[2];
    size_t  n;
    if (oc->bits == 16) {
        buf[0] = (uint8_t)(value & 0xFFu);       /* port 0 (P00-P07) */
        buf[1] = (uint8_t)(value >> 8);          /* port 1 (P10-P17) */
        n = 2;
    } else {
        buf[0] = (uint8_t)(value & 0xFFu);
        n = 1;
    }
    return i2c_master_write_to_device((i2c_port_t)oc->bus, oc->addr, buf, n,
                                     pdMS_TO_TICKS(RP_I2C_TIMEOUT_MS));
}

static esp_err_t rp_read(const she_out_chip_t *oc, uint16_t *value)
{
    uint8_t buf[2] = { 0, 0 };
    size_t  n = (oc->bits == 16) ? 2 : 1;
    esp_err_t err = i2c_master_read_from_device((i2c_port_t)oc->bus, oc->addr,
                                                buf, n,
                                                pdMS_TO_TICKS(RP_I2C_TIMEOUT_MS));
    if (err == ESP_OK) {
        *value = (oc->bits == 16) ? (uint16_t)(buf[0] | ((uint16_t)buf[1] << 8))
                                  : (uint16_t)buf[0];
    }
    return err;
}

/* A bare address probe: START, address, STOP. Works on every IDF 5.x, unlike
 * i2c_master_probe() which only appeared in later releases. */
static esp_err_t rp_probe(const she_out_chip_t *oc)
{
    i2c_cmd_handle_t cmd = i2c_cmd_link_create();
    i2c_master_start(cmd);
    i2c_master_write_byte(cmd, (uint8_t)((oc->addr << 1) | I2C_MASTER_WRITE), true);
    i2c_master_stop(cmd);
    esp_err_t err = i2c_master_cmd_begin((i2c_port_t)oc->bus, cmd,
                                         pdMS_TO_TICKS(RP_I2C_TIMEOUT_MS));
    i2c_cmd_link_delete(cmd);
    return err;
}

/* ---- bit helpers ---------------------------------------------------------*/
static unsigned popcount16(uint16_t v)
{
    unsigned n = 0;
    while (v) { n += (unsigned)(v & 1u); v >>= 1; }
    return n;
}

/* The n-th set bit of mask (0-based). Returns 16 when out of range. */
static unsigned nth_set_bit(uint16_t mask, unsigned n)
{
    unsigned seen = 0;
    for (unsigned bit = 0; bit < 16; bit++) {
        if (mask & (1u << bit)) {
            if (seen == n) return bit;
            seen++;
        }
    }
    return 16;
}

/* All relay bits OFF, with every preserve bit left idle-HIGH. On the A24 the
 * MAX31855 CS lines (bits 13-15) and the idle bit 12 must never be driven low
 * by a cold-boot all-off or a read-back failure (§5.1). */
static uint16_t all_relay_off_value(const she_out_chip_t *oc)
{
    if (s_polarity == SHE_OUT_ACTIVE_HIGH) {
        return oc->preserve_mask;                       /* relays 0, CS high */
    }
    return (uint16_t)(oc->preserve_mask | oc->relay_slots);  /* relays 1, CS high */
}

static bool chip_present(const rp_chip_t *c)
{
    return c->present;
}

/* ---- init ----------------------------------------------------------------*/
/* Per-port state so rp_bus_init() is idempotent. The boot path brings every
 * bus up once in relay_profile_buses_init() (for the exact-set probe) and then
 * relay_profile_init() asks for the output bus again; the diagnostics surface
 * and the refusal path call it too. Re-running the legacy driver install on an
 * already-installed port returns ESP_FAIL ("i2c driver install error") — not
 * ESP_ERR_INVALID_STATE — which used to fail Step 3a on real hardware with
 * "bus 0 init failed: ESP_FAIL". */
static bool    s_bus_ready[SHE_MAX_I2C_BUSES];
static uint8_t s_bus_sda[SHE_MAX_I2C_BUSES];
static uint8_t s_bus_scl[SHE_MAX_I2C_BUSES];

static esp_err_t rp_bus_init(const she_i2c_bus_t *bus, uint8_t port)
{
    if (port >= SHE_MAX_I2C_BUSES) return ESP_ERR_INVALID_ARG;
    if (s_bus_ready[port] && s_bus_sda[port] == bus->sda &&
        s_bus_scl[port] == bus->scl) {
        return ESP_OK;   /* already up with this pin-out */
    }

    i2c_config_t conf = {
        .mode = I2C_MODE_MASTER,
        .sda_io_num = bus->sda,
        .scl_io_num = bus->scl,
        .sda_pullup_en = GPIO_PULLUP_ENABLE,
        .scl_pullup_en = GPIO_PULLUP_ENABLE,
        .master.clk_speed = bus->freq_hz,
    };
    esp_err_t err = i2c_param_config((i2c_port_t)port, &conf);
    if (err == ESP_ERR_INVALID_STATE) {
        /* The port is already installed and the pins differ (the diagnostics
         * surface selecting a profile with another bus pin-out). Delete and
         * reconfigure — the operator-initiated path owns the bus at this moment. */
        i2c_driver_delete((i2c_port_t)port);
        err = i2c_param_config((i2c_port_t)port, &conf);
    }
    if (err != ESP_OK) return err;
    /* Install once per port. The legacy driver returns ESP_FAIL ("i2c driver
     * install error") when the port is already installed — another module
     * (input_monitor, time_keeper, legacy relay_driver) may own it, or the
     * first call from relay_profile_buses_init() did. param_config above has
     * just (re)applied this profile's pin-out, so an installed port is usable;
     * treat that as success. ESP_ERR_INVALID_STATE is tolerated for the same
     * reason on newer drivers. */
    err = i2c_driver_install((i2c_port_t)port, I2C_MODE_MASTER, 0, 0, 0);
    if (err == ESP_FAIL) {
        ESP_LOGD(TAG, "bus %u already installed — reusing", port);
    } else if (err != ESP_OK && err != ESP_ERR_INVALID_STATE) {
        return err;
    }
    s_bus_ready[port] = true;
    s_bus_sda[port]   = bus->sda;
    s_bus_scl[port]   = bus->scl;
    return ESP_OK;
}

esp_err_t relay_profile_buses_init(const she_board_desc_t *b)
{
    if (!b) return ESP_ERR_INVALID_ARG;
    for (uint8_t i = 0; i < b->i2c_bus_n; i++) {
        esp_err_t err = rp_bus_init(&b->i2c_buses[i], i);
        if (err != ESP_OK) return err;
    }
    return ESP_OK;
}

int relay_profile_i2c_probe(void *ctx, uint8_t bus, uint8_t addr, bool *present)
{
    (void)ctx;
    if (!present || bus >= SHE_MAX_I2C_BUSES) return -1;
    i2c_cmd_handle_t cmd = i2c_cmd_link_create();
    i2c_master_start(cmd);
    i2c_master_write_byte(cmd, (uint8_t)((addr << 1) | I2C_MASTER_WRITE), true);
    i2c_master_stop(cmd);
    esp_err_t err = i2c_master_cmd_begin((i2c_port_t)bus, cmd,
                                         pdMS_TO_TICKS(RP_I2C_TIMEOUT_MS));
    i2c_cmd_link_delete(cmd);
    *present = (err == ESP_OK);
    return 0;
}

esp_err_t relay_profile_init(const she_board_desc_t *b, bool warm)
{
    if (!b) return ESP_ERR_INVALID_ARG;
    if (b->out_chip_n == 0 || b->out_chip_n > RP_MAX_CHIPS) {
        return ESP_ERR_NOT_SUPPORTED;   /* DevKit direct-GPIO path */
    }

    memset(s_chip, 0, sizeof(s_chip));
    s_chip_n      = 0;
    s_relay_count = b->relay_count;
    s_polarity    = b->out_polarity;
    s_active      = false;

    /* Every out chip's bus must be up. The profile table guarantees the bus
     * index is valid (host-validated); init each distinct port once. */
    bool bus_done[SHE_MAX_I2C_BUSES] = { false };
    for (uint8_t c = 0; c < b->out_chip_n; c++) {
        const uint8_t port = b->out_chips[c].bus;
        if (port >= SHE_MAX_I2C_BUSES || bus_done[port]) continue;
        esp_err_t err = rp_bus_init(&b->i2c_buses[port], port);
        if (err != ESP_OK) {
            ESP_LOGE(TAG, "bus %u init failed: %s", port, esp_err_to_name(err));
            return err;
        }
        bus_done[port] = true;
    }

    for (uint8_t c = 0; c < b->out_chip_n; c++) {
        rp_chip_t *rc = &s_chip[s_chip_n++];
        rc->oc = &b->out_chips[c];
        rc->lock = xSemaphoreCreateMutex();
        if (!rc->lock) {
            ESP_LOGE(TAG, "chip %u: mutex allocation failed", c);
            return ESP_ERR_NO_MEM;
        }
        rc->present = (rp_probe(rc->oc) == ESP_OK);
        if (!rc->present) {
            /* The exact-set probe already refused a board with a missing output
             * chip; this is the runtime-death path. Keep the shadow at all-off
             * so a later write cannot energize a phantom channel. */
            rc->shadow = all_relay_off_value(rc->oc);
            ESP_LOGE(TAG, "chip %u @0x%02X not answering", c, rc->oc->addr);
            continue;
        }

        uint16_t actual = 0;
        esp_err_t err = rp_read(rc->oc, &actual);
        if (err == ESP_OK) {
            rc->shadow = actual;
            ESP_LOGI(TAG, "chip %u @0x%02X read-back 0x%04X", c, rc->oc->addr,
                     actual);
        } else {
            rc->shadow = all_relay_off_value(rc->oc);
            ESP_LOGW(TAG, "chip %u @0x%02X read-back failed (%s); starting all-off",
                     c, rc->oc->addr, esp_err_to_name(err));
        }
    }

    if (warm) {
        /* Outputs held through the reset: re-assert the read-back value so the
         * installation does not blink. Writing the same value is a no-op on the
         * relays but proves the registers are still writable. */
        for (uint8_t c = 0; c < s_chip_n; c++) {
            if (!chip_present(&s_chip[c])) continue;
            esp_err_t err = rp_write(s_chip[c].oc, s_chip[c].shadow);
            if (err != ESP_OK) {
                ESP_LOGW(TAG, "warm re-assert chip %u failed: %s", c,
                         esp_err_to_name(err));
            }
        }
        ESP_LOGI(TAG, "warm reboot: %u chip(s) re-seeded from read-back, no blink",
                 s_chip_n);
    } else {
        /* Cold boot: the relays physically dropped at the power cut. Write every
         * relay bit OFF deliberately — an expander can hold its output through
         * an ESP32 reset, and the refusal path must de-energize, not imply. */
        esp_err_t err = relay_profile_all_off();
        if (err != ESP_OK) {
            ESP_LOGE(TAG, "cold-boot all-off write failed: %s", esp_err_to_name(err));
            return err;
        }
        ESP_LOGI(TAG, "cold boot: all %u relay bit(s) written OFF", s_relay_count);
    }

    s_active = true;
    return ESP_OK;
}

bool relay_profile_active(void)
{
    return s_active;
}

/* ---- channel -> chip/bit -------------------------------------------------*/
static rp_chip_t *chip_for_channel(uint8_t channel, uint16_t *bit)
{
    for (uint8_t c = 0; c < s_chip_n; c++) {
        const she_out_chip_t *oc = s_chip[c].oc;
        unsigned slots = popcount16(oc->relay_slots);
        if (channel >= oc->first_ch && channel < oc->first_ch + slots) {
            unsigned n = nth_set_bit(oc->relay_slots, channel - oc->first_ch);
            if (n < 16) {
                *bit = (uint16_t)(1u << n);
                return &s_chip[c];
            }
        }
    }
    return NULL;
}

esp_err_t relay_profile_set(uint8_t channel, bool on)
{
    if (!s_active || channel >= s_relay_count) return ESP_ERR_INVALID_ARG;
    uint16_t bit = 0;
    rp_chip_t *rc = chip_for_channel(channel, &bit);
    if (!rc) return ESP_ERR_INVALID_ARG;
    if (!chip_present(rc)) return ESP_ERR_NOT_FOUND;

    xSemaphoreTake(rc->lock, portMAX_DELAY);
    uint16_t next = rc->shadow;
    if (s_polarity == SHE_OUT_ACTIVE_HIGH) {
        if (on) next |= bit;
        else    next &= (uint16_t)~bit;
    } else {
        if (on) next &= (uint16_t)~bit;
        else    next |= bit;
    }
    esp_err_t err = rp_write(rc->oc, next);
    /* Commit the shadow only when the hardware accepted the write; a failed
     * write must not leave the shadow claiming a state the chip does not hold
     * (the 60 s read-back would otherwise be the only correction). */
    if (err == ESP_OK) rc->shadow = next;
    xSemaphoreGive(rc->lock);

    if (err != ESP_OK) {
        ESP_LOGW(TAG, "write ch=%u chip@0x%02X failed: %s", channel, rc->oc->addr,
                 esp_err_to_name(err));
    }
    return err;
}

bool relay_profile_get(uint8_t channel)
{
    if (!s_active || channel >= s_relay_count) return false;
    uint16_t bit = 0;
    rp_chip_t *rc = chip_for_channel(channel, &bit);
    if (!rc) return false;
    if (s_polarity == SHE_OUT_ACTIVE_HIGH) return (rc->shadow & bit) != 0;
    return (rc->shadow & bit) == 0;
}

esp_err_t relay_profile_set_all(uint32_t bitmask)
{
    if (!s_active) return ESP_ERR_INVALID_STATE;
    for (uint8_t c = 0; c < s_chip_n; c++) {
        rp_chip_t *rc = &s_chip[c];
        if (!chip_present(rc)) continue;
        xSemaphoreTake(rc->lock, portMAX_DELAY);
        uint16_t relay_bits = 0;
        for (uint8_t ch = 0; ch < s_relay_count; ch++) {
            uint16_t bit = 0;
            rp_chip_t *owner = chip_for_channel(ch, &bit);
            if (owner != rc) continue;
            if (bitmask & (1u << ch)) relay_bits |= bit;
        }
        /* Clear every relay bit, then set the ON ones. Preserve bits untouched.
         * Polarity is applied here, in one place (ADR-015). */
        if (s_polarity == SHE_OUT_ACTIVE_HIGH) {
            rc->shadow = (uint16_t)((rc->shadow & ~rc->oc->relay_slots) | relay_bits);
        } else {
            rc->shadow = (uint16_t)((rc->shadow & ~rc->oc->relay_slots) |
                                    (rc->oc->relay_slots & ~relay_bits));
        }
        esp_err_t err = rp_write(rc->oc, rc->shadow);
        xSemaphoreGive(rc->lock);
        if (err != ESP_OK) return err;
    }
    return ESP_OK;
}

uint32_t relay_profile_get_all(void)
{
    if (!s_active) return 0;
    uint32_t mask = 0;
    for (uint8_t ch = 0; ch < s_relay_count; ch++) {
        if (relay_profile_get(ch)) mask |= (1u << ch);
    }
    return mask;
}

esp_err_t relay_profile_all_off(void)
{
    if (s_chip_n == 0) return ESP_ERR_INVALID_STATE;
    for (uint8_t c = 0; c < s_chip_n; c++) {
        rp_chip_t *rc = &s_chip[c];
        if (!chip_present(rc)) continue;
        xSemaphoreTake(rc->lock, portMAX_DELAY);
        rc->shadow = (uint16_t)((rc->shadow & ~rc->oc->relay_slots) |
                                all_relay_off_value(rc->oc));
        esp_err_t err = rp_write(rc->oc, rc->shadow);
        xSemaphoreGive(rc->lock);
        if (err != ESP_OK) {
            ESP_LOGE(TAG, "all-off write chip %u failed: %s", c, esp_err_to_name(err));
            return err;
        }
    }
    return ESP_OK;
}

void relay_profile_refuse_all_off(const she_board_desc_t *b)
{
    if (!b || b->out_chip_n == 0 || b->out_chip_n > RP_MAX_CHIPS) return;
    s_polarity = b->out_polarity;      /* refusal may run before relay_profile_init */
    (void)relay_profile_buses_init(b);
    for (uint8_t c = 0; c < b->out_chip_n; c++) {
        const she_out_chip_t *oc = &b->out_chips[c];
        if (rp_probe(oc) != ESP_OK) continue;      /* only chips that answer */
        const uint16_t all_bits = (oc->bits == 16) ? 0xFFFFu : 0x00FFu;
        const uint16_t value = (uint16_t)((all_bits & ~oc->relay_slots) |
                                          ((s_polarity == SHE_OUT_ACTIVE_HIGH)
                                           ? 0u : oc->relay_slots));
        if (rp_write(oc, value) != ESP_OK) {
            ESP_LOGW(TAG, "refusal all-off chip %u @0x%02X failed", c, oc->addr);
        }
    }
    ESP_LOGW(TAG, "refusal path: best-effort all-off written to answering output chips");
}

void relay_profile_sync(uint8_t channel, bool on)
{
    if (!s_active || channel >= s_relay_count) return;
    uint16_t bit = 0;
    rp_chip_t *rc = chip_for_channel(channel, &bit);
    if (!rc || !chip_present(rc)) return;
    xSemaphoreTake(rc->lock, portMAX_DELAY);
    if (s_polarity == SHE_OUT_ACTIVE_HIGH) {
        if (on) rc->shadow |= bit;
        else    rc->shadow &= (uint16_t)~bit;
    } else {
        if (on) rc->shadow &= (uint16_t)~bit;
        else    rc->shadow |= bit;
    }
    xSemaphoreGive(rc->lock);
}

esp_err_t relay_profile_verify(int *first_mismatch)
{
    if (first_mismatch) *first_mismatch = -1;
    if (!s_active) return ESP_ERR_INVALID_STATE;
    for (uint8_t c = 0; c < s_chip_n; c++) {
        rp_chip_t *rc = &s_chip[c];
        if (!chip_present(rc)) continue;
        uint16_t actual = 0;
        esp_err_t err = rp_read(rc->oc, &actual);
        if (err != ESP_OK) return err;
        if (actual != rc->shadow) {
            ESP_LOGE(TAG, "chip %u @0x%02X mismatch: shadow 0x%04X reads 0x%04X",
                     c, rc->oc->addr, rc->shadow, actual);
            if (first_mismatch) *first_mismatch = (int)c;
            return ESP_ERR_INVALID_STATE;
        }
    }
    return ESP_OK;
}

esp_err_t relay_profile_write_bits(uint8_t chip, uint16_t mask, bool on)
{
    if (!s_active || chip >= s_chip_n) return ESP_ERR_INVALID_ARG;
    rp_chip_t *rc = &s_chip[chip];
    if (!chip_present(rc)) return ESP_ERR_NOT_FOUND;
    if (mask & rc->oc->relay_slots) {
        /* CS lines must never collide with relay bits — the host battery
         * asserts this on the table; refuse at runtime too. */
        return ESP_ERR_INVALID_ARG;
    }
    xSemaphoreTake(rc->lock, portMAX_DELAY);
    if (on) rc->shadow |= mask;
    else    rc->shadow &= (uint16_t)~mask;
    esp_err_t err = rp_write(rc->oc, rc->shadow);
    xSemaphoreGive(rc->lock);
    return err;
}

esp_err_t relay_profile_poll_inputs(const she_board_desc_t *b,
                                    bool *lines, uint8_t max_lines)
{
    if (!b || !lines || !b->in_chips) return ESP_ERR_INVALID_ARG;
    uint8_t line = 0;
    esp_err_t first_err = ESP_OK;
    for (uint8_t c = 0; c < b->in_chip_n && c < SHE_MAX_IN_CHIPS; c++) {
        const she_in_chip_t *ic = &b->in_chips[c];
        uint8_t bits = ic->bits ? ic->bits : 8u;
        uint8_t buf[2] = { 0, 0 };
        size_t n = (bits == 16) ? 2 : 1;
        esp_err_t err = i2c_master_read_from_device((i2c_port_t)ic->bus, ic->addr,
                                                    buf, n,
                                                    pdMS_TO_TICKS(RP_I2C_TIMEOUT_MS));
        if (err != ESP_OK) {
            if (first_err == ESP_OK) first_err = err;
            for (uint8_t p = 0; p < bits && line < max_lines; p++)
                if (ic->line_mask & (1u << p)) lines[line++] = false;
            continue;
        }
        uint16_t raw = (bits == 16) ? (uint16_t)(buf[0] | ((uint16_t)buf[1] << 8))
                                    : (uint16_t)buf[0];
        for (uint8_t p = 0; p < bits && line < max_lines; p++) {
            if (!(ic->line_mask & (1u << p))) continue;
            /* PCF8574 / PCF8575 inputs are active-low: a cleared bit means
             * the contact is asserted. Polarity inversion beyond this
             * electrical normalization belongs to cfg.inverted in the core. */
            lines[line++] = (raw & (1u << p)) == 0;
        }
    }
    return first_err;
}
