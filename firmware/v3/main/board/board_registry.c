/* =============================================================================
 * SHE V3 firmware — board/board_registry.c
 * =============================================================================
 * The profile table, the resolver and the exact-set probe.
 *
 * Lock scope (ADR-018 v1.4): this file is part of the architecture/module
 * contracts that become immutable on lock. Board VALUES (the board_<x>.c files)
 * are the revisable annex layer — a measured pin correction is a dated annex
 * revision, not an ADR.
 * ==========================================================================*/

#include "she_board.h"

#include <stdarg.h>
#include <stdio.h>
#include <string.h>

/* The five profiles of the esp32 family. board_devkit.c is compiled into
 * measurement builds only; the production table omits it so a field controller
 * cannot resolve as DevKit (§4.3). */
extern const she_board_desc_t SHE_PROFILE_BENCH24;
extern const she_board_desc_t SHE_PROFILE_A24;
extern const she_board_desc_t SHE_PROFILE_A16S;
extern const she_board_desc_t SHE_PROFILE_KC868A8;
extern const she_board_desc_t SHE_PROFILE_DEVKIT;

/* The DevKit profile is a development profile: the GA artifact excludes it
 * from the table so a field controller cannot resolve as DevKit (§4.3). The
 * host battery and the measurement builds define it explicitly. */
#if defined(CONFIG_SHE_BOARD_INCLUDE_DEVKIT) && CONFIG_SHE_BOARD_INCLUDE_DEVKIT
#ifndef SHE_BOARD_INCLUDE_DEVKIT
#define SHE_BOARD_INCLUDE_DEVKIT 1
#endif
#endif
#ifndef SHE_BOARD_INCLUDE_DEVKIT
#define SHE_BOARD_INCLUDE_DEVKIT 0
#endif

static const she_board_desc_t *const s_table[] = {
    &SHE_PROFILE_BENCH24,
    &SHE_PROFILE_A24,
    &SHE_PROFILE_A16S,
    &SHE_PROFILE_KC868A8,
#if SHE_BOARD_INCLUDE_DEVKIT
    &SHE_PROFILE_DEVKIT,
#endif
};

#define SHE_TABLE_N (sizeof(s_table) / sizeof(s_table[0]))

/* ---- small helpers -------------------------------------------------------*/
static unsigned popcount16(uint16_t v)
{
    unsigned n = 0;
    while (v) {
        n += (unsigned)(v & 1u);
        v >>= 1;
    }
    return n;
}

static bool addr_in_range(uint8_t addr)
{
    return addr >= SHE_I2C_SCAN_FIRST && addr <= SHE_I2C_SCAN_LAST;
}

static void reasonf(char *buf, unsigned len, const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, len, fmt, ap);
    va_end(ap);
}

/* ---- Table access --------------------------------------------------------*/
const she_board_desc_t *const *she_board_table(uint8_t *count)
{
    if (count) *count = (uint8_t)SHE_TABLE_N;
    return s_table;
}

const she_board_desc_t *she_board_by_id(uint8_t profile_id)
{
    for (unsigned i = 0; i < SHE_TABLE_N; i++) {
        if (s_table[i]->profile_id == profile_id) return s_table[i];
    }
    return NULL;
}

const she_board_desc_t *she_board_by_key(const char *key)
{
    if (!key || !key[0]) return NULL;
    for (unsigned i = 0; i < SHE_TABLE_N; i++) {
        if (strcmp(s_table[i]->key, key) == 0) return s_table[i];
    }
    return NULL;
}

const she_board_desc_t *she_board_by_sku(const char *sku)
{
    if (!sku || !sku[0]) return NULL;
    for (unsigned i = 0; i < SHE_TABLE_N; i++) {
        if (strcmp(s_table[i]->sku, sku) == 0) return s_table[i];
    }
    return NULL;
}

/* ---- Resolved profile ----------------------------------------------------*/
static const she_board_desc_t *s_resolved;

const she_board_desc_t *she_board_get(void)
{
    return s_resolved;
}

void she_board_set_resolved(const she_board_desc_t *desc)
{
    s_resolved = desc;
}

/* ---- Resolver ------------------------------------------------------------*/
she_resolve_result_t she_board_resolve(const she_resolve_input_t *in,
                                       she_resolve_report_t *out)
{
    if (!out) return SHE_RESOLVE_UNPROVISIONED;
    out->profile = NULL;
    out->reason[0] = '\0';

    if (!in) {
        out->result = SHE_RESOLVE_UNPROVISIONED;
        reasonf(out->reason, sizeof(out->reason),
                "FW-BR-04: no provisioning input (resolver called with NULL)");
        return out->result;
    }

    /* Precedence, stated once (X1): a diagnostics-set user override beats the
     * factory value, and either dies below if it is wrong. There is no third
     * source and no scan. */
    const char *key    = in->user_profile ? in->user_profile : in->factory_profile;
    const char *source = in->user_profile ? "user override" : "factory value";

    if (!key || !key[0]) {
        out->result = SHE_RESOLVE_UNPROVISIONED;
        reasonf(out->reason, sizeof(out->reason),
                "FW-BR-04: no factory profile and no user override — "
                "refusing to guess; provision the board or select a profile on "
                "the diagnostics surface");
        return out->result;
    }

    const she_board_desc_t *p = she_board_by_key(key);
    if (!p) {
        out->result = SHE_RESOLVE_UNKNOWN_KEY;
        reasonf(out->reason, sizeof(out->reason),
                "FW-BR-04: %s profile key '%s' is not in this image",
                source, key);
        return out->result;
    }

    /* Label check: the factory device_sku must agree with the resolved
     * profile's SKU (§4.4 step 1). A missing label is treated as a mismatch:
     * an unprovisioned label is not a pass. */
    if (!in->factory_sku || !in->factory_sku[0]) {
        out->result = SHE_RESOLVE_LABEL_MISMATCH;
        reasonf(out->reason, sizeof(out->reason),
                "FW-BR-01: no factory device_sku (fctry:device_sku) — "
                "cannot confirm profile '%s'", p->key);
        return out->result;
    }
    if (strcmp(in->factory_sku, p->sku) != 0) {
        out->result = SHE_RESOLVE_LABEL_MISMATCH;
        reasonf(out->reason, sizeof(out->reason),
                "FW-BR-01: factory device_sku '%s' does not match profile '%s' "
                "(expected '%s')", in->factory_sku, p->key, p->sku);
        return out->result;
    }

    out->profile = p;
    out->result  = SHE_RESOLVE_OK;
    reasonf(out->reason, sizeof(out->reason),
            "resolved profile '%s' (%s) from %s", p->key, p->model, source);
    return out->result;
}

/* ---- Exact-set probe -----------------------------------------------------*/
int she_board_probe(const she_board_desc_t *b, she_i2c_probe_fn_t probe_fn,
                    void *ctx, she_probe_report_t *report)
{
    if (!b || !probe_fn || !report) return -1;   /* ESP_ERR_INVALID_ARG */

    memset(report, 0, sizeof(*report));
    report->exact = true;

    for (uint8_t i = 0; i < b->i2c_bus_n && i < SHE_PROBE_MAX_BUSES; i++) {
        she_bus_probe_t *bp = &report->bus[report->bus_n++];
        bp->bus = i;

        /* Expected set for this bus, split into the two classes the spec
         * distinguishes (§4.4 step 2 vs step 6):
         *   required = output chips. Absent -> refusal (the board identity or
         *              its output path is wrong; FW-BR-02).
         *   optional = input expanders and the RTC. Absent -> the feature
         *              degrades (FW-SW-01 / FW-TM-01), the outputs keep working.
         * 0x80-entry masks are 128 bytes of stack each — fine on target (the
         * probe runs once at boot) and in the host battery. */
        bool required[0x80];
        bool optional[0x80];
        memset(required, 0, sizeof(required));
        memset(optional, 0, sizeof(optional));
        for (uint8_t d = 0; d < b->i2c_device_n; d++) {
            const she_i2c_device_t *dev = &b->i2c_devices[d];
            if (dev->bus != i || dev->addr >= 0x80) continue;
            if (dev->required) required[dev->addr] = true;
            else               optional[dev->addr] = true;
            bp->expected_n++;
        }

        for (uint8_t addr = SHE_I2C_SCAN_FIRST; addr <= SHE_I2C_SCAN_LAST; addr++) {
            bool present = false;
            int rc = probe_fn(ctx, i, addr, &present);
            if (rc != 0) return rc;
            if (!present) continue;
            bp->found_n++;
            if (required[addr]) {
                required[addr] = false;          /* expected and present */
            } else if (optional[addr]) {
                optional[addr] = false;          /* expected and present */
            } else if (bp->unexpected_n < SHE_PROBE_MAX_EVENTS) {
                bp->unexpected[bp->unexpected_n++] = addr;
            } else {
                bp->unexpected_n = SHE_PROBE_MAX_EVENTS; /* saturated */
            }
        }

        for (uint8_t addr = SHE_I2C_SCAN_FIRST; addr <= SHE_I2C_SCAN_LAST; addr++) {
            if (required[addr]) {
                if (bp->missing_n < SHE_PROBE_MAX_EVENTS) {
                    bp->missing[bp->missing_n++] = addr;
                } else {
                    bp->missing_n = SHE_PROBE_MAX_EVENTS; /* saturated */
                }
            }
            if (optional[addr]) {
                if (bp->missing_optional_n < SHE_PROBE_MAX_EVENTS) {
                    bp->missing_optional[bp->missing_optional_n++] = addr;
                } else {
                    bp->missing_optional_n = SHE_PROBE_MAX_EVENTS; /* saturated */
                }
            }
        }

        /* Identity is confirmed when every REQUIRED device answered and nothing
         * unexpected did. An absent optional device degrades, it does not
         * refuse: an input-side or clock fault must never disable the outputs
         * (§4.4 step 6, §5.8). */
        bp->exact = (bp->missing_n == 0) && (bp->unexpected_n == 0);
        bp->degraded = (bp->missing_optional_n > 0);
        if (!bp->exact) report->exact = false;
        if (bp->degraded) report->degraded = true;
    }

    return 0;   /* ESP_OK */
}

/* ---- Descriptor validation (host battery + diagnostics) ------------------*/
bool she_board_desc_validate(const she_board_desc_t *b, char *err, unsigned err_len)
{
    if (err && err_len) err[0] = '\0';
    if (!b) { reasonf(err, err_len, "descriptor is NULL"); return false; }
    if (!b->key || !b->sku || !b->model) {
        reasonf(err, err_len, "key/sku/model must be non-NULL");
        return false;
    }
    if (b->profile_id >= SHE_PROF_COUNT) {
        reasonf(err, err_len, "profile_id %u out of range", b->profile_id);
        return false;
    }
    if (b->chip_target != SHE_CHIP_ESP32 && b->chip_target != SHE_CHIP_ESP32S3) {
        reasonf(err, err_len, "bad chip_target %u", b->chip_target);
        return false;
    }
    if (b->relay_count == 0 || b->relay_count > SHE_MAX_RELAYS) {
        reasonf(err, err_len, "relay_count %u out of range", b->relay_count);
        return false;
    }
    const uint32_t ch_mask = (b->relay_count >= 32)
                             ? 0xFFFFFFFFu : ((1u << b->relay_count) - 1u);
    if ((b->group_lights & ~ch_mask) || (b->group_sockets & ~ch_mask) ||
        (b->group_all & ~ch_mask)) {
        reasonf(err, err_len, "group mask outside relay_count");
        return false;
    }
    if (b->out_chip_n > SHE_MAX_OUT_CHIPS || b->in_chip_n > SHE_MAX_IN_CHIPS ||
        b->i2c_bus_n > SHE_MAX_I2C_BUSES || b->i2c_device_n > SHE_MAX_I2C_DEVICES ||
        b->thermo_count > SHE_MAX_THERMO || b->button_n > SHE_MAX_BUTTONS ||
        b->sensor_pin_n > SHE_MAX_SENSOR_PINS) {
        reasonf(err, err_len, "table length exceeds a family limit");
        return false;
    }
    for (uint8_t i = 0; i < b->i2c_bus_n; i++) {
        if (b->i2c_buses[i].sda >= 64 || b->i2c_buses[i].scl >= 64) {
            reasonf(err, err_len, "bus %u pin out of range", i);
            return false;
        }
    }

    /* Output chips: per-chip capacity, preserve disjointness, coverage. */
    unsigned covered = 0;
    for (uint8_t c = 0; c < b->out_chip_n; c++) {
        const she_out_chip_t *oc = &b->out_chips[c];
        if (oc->bus >= b->i2c_bus_n) {
            reasonf(err, err_len, "out chip %u bus out of range", c);
            return false;
        }
        if (!addr_in_range(oc->addr)) {
            reasonf(err, err_len, "out chip %u address 0x%02X out of range", c, oc->addr);
            return false;
        }
        if (oc->bits != 8 && oc->bits != 16) {
            reasonf(err, err_len, "out chip %u bits=%u (must be 8 or 16)", c, oc->bits);
            return false;
        }
        const uint16_t all_bits = (oc->bits == 16) ? 0xFFFFu : 0x00FFu;
        if (oc->relay_slots & ~all_bits) {
            reasonf(err, err_len, "out chip %u relay_slots exceed %u bits", c, oc->bits);
            return false;
        }
        if (oc->preserve_mask & ~all_bits) {
            reasonf(err, err_len, "out chip %u preserve_mask exceed %u bits", c, oc->bits);
            return false;
        }
        if (oc->relay_slots & oc->preserve_mask) {
            reasonf(err, err_len, "out chip %u relay_slots and preserve_mask overlap", c);
            return false;
        }
        const unsigned slots = popcount16(oc->relay_slots);
        if (oc->first_ch + slots > b->relay_count) {
            reasonf(err, err_len, "out chip %u channels exceed relay_count", c);
            return false;
        }
        covered += slots;
    }
    if (b->out_chip_n > 0 && covered != b->relay_count) {
        reasonf(err, err_len, "relay coverage %u != relay_count %u", covered, b->relay_count);
        return false;
    }

    /* Input chips. */
    for (uint8_t c = 0; c < b->in_chip_n; c++) {
        const she_in_chip_t *ic = &b->in_chips[c];
        if (ic->bus >= b->i2c_bus_n) {
            reasonf(err, err_len, "in chip %u bus out of range", c);
            return false;
        }
        if (!addr_in_range(ic->addr)) {
            reasonf(err, err_len, "in chip %u address 0x%02X out of range", c, ic->addr);
            return false;
        }
        if (ic->bits != 8 && ic->bits != 16) {
            reasonf(err, err_len, "in chip %u bits=%u", c, ic->bits);
            return false;
        }
    }

    /* Every chip address must be in the fingerprint table (the probe walks the
     * fingerprint, not the chip tables), with the right class: an output chip
     * must be required (absent -> refusal), an input chip must be optional
     * (absent -> degrade, never disable the outputs). */
    for (uint8_t c = 0; c < b->out_chip_n; c++) {
        bool found = false;
        for (uint8_t d = 0; d < b->i2c_device_n && !found; d++) {
            if (b->i2c_devices[d].bus == b->out_chips[c].bus &&
                b->i2c_devices[d].addr == b->out_chips[c].addr) {
                found = true;
                if (!b->i2c_devices[d].required) {
                    reasonf(err, err_len,
                            "out chip %u (0x%02X) is not marked required",
                            c, b->out_chips[c].addr);
                    return false;
                }
            }
        }
        if (!found) {
            reasonf(err, err_len, "out chip %u (0x%02X) missing from i2c_devices",
                    c, b->out_chips[c].addr);
            return false;
        }
    }
    for (uint8_t c = 0; c < b->in_chip_n; c++) {
        bool found = false;
        for (uint8_t d = 0; d < b->i2c_device_n && !found; d++) {
            if (b->i2c_devices[d].bus == b->in_chips[c].bus &&
                b->i2c_devices[d].addr == b->in_chips[c].addr) {
                found = true;
                if (b->i2c_devices[d].required) {
                    reasonf(err, err_len,
                            "in chip %u (0x%02X) must be optional, not required",
                            c, b->in_chips[c].addr);
                    return false;
                }
            }
        }
        if (!found) {
            reasonf(err, err_len, "in chip %u (0x%02X) missing from i2c_devices",
                    c, b->in_chips[c].addr);
            return false;
        }
    }

    /* Thermocouple CS resources: distinct, and an expander CS bit must be in
     * that chip's preserve_mask (CS bits ∩ relay bits = ∅ — review R1). */
    for (uint8_t t = 0; t < b->thermo_count; t++) {
        const she_thermo_cs_t *cs = &b->thermo[t].cs;
        for (uint8_t u = t + 1; u < b->thermo_count; u++) {
            const she_thermo_cs_t *other = &b->thermo[u].cs;
            if (cs->kind == other->kind) {
                if (cs->kind == SHE_CS_GPIO && cs->gpio == other->gpio) {
                    reasonf(err, err_len, "thermo %u and %u share CS GPIO %u",
                            t, u, cs->gpio);
                    return false;
                }
                if (cs->kind == SHE_CS_EXPANDER &&
                    cs->exp.bus == other->exp.bus &&
                    cs->exp.addr == other->exp.addr &&
                    cs->exp.bit == other->exp.bit) {
                    reasonf(err, err_len, "thermo %u and %u share CS expander bit",
                            t, u);
                    return false;
                }
            }
        }
        if (cs->kind == SHE_CS_EXPANDER) {
            bool chip_found = false;
            bool preserved  = false;
            for (uint8_t c = 0; c < b->out_chip_n; c++) {
                const she_out_chip_t *oc = &b->out_chips[c];
                if (oc->bus == cs->exp.bus && oc->addr == cs->exp.addr) {
                    chip_found = true;
                    if (oc->bits == 16 && cs->exp.bit < 16 &&
                        (oc->preserve_mask & (1u << cs->exp.bit))) {
                        preserved = true;
                    }
                    break;
                }
            }
            if (!chip_found) {
                reasonf(err, err_len, "thermo %u CS expander 0x%02X is not an output chip",
                        t, cs->exp.addr);
                return false;
            }
            if (!preserved) {
                reasonf(err, err_len,
                        "thermo %u CS bit %u is not in the chip preserve_mask "
                        "(a relay write would toggle it)", t, cs->exp.bit);
                return false;
            }
        }
    }

    /* Buttons must point at real channels (0xFF = unmapped). */
    for (uint8_t i = 0; i < b->button_n; i++) {
        if (b->buttons[i].channel != 0xFF && b->buttons[i].channel >= b->relay_count) {
            reasonf(err, err_len, "button %u channel out of range", i);
            return false;
        }
    }

    /* Feedback lines (Family B, §5.5): each must name a declared input chip
     * and bit, target a real channel, and appear at most once per channel —
     * "exactly one feedback line per bypass channel" is a mapping rule, so two
     * entries for one channel is a descriptor bug, not a config choice. */
    if (b->feedback_line_n > 0 && b->feedback_lines == NULL) {
        reasonf(err, err_len, "feedback_line_n > 0 with NULL table");
        return false;
    }
    for (uint8_t f = 0; f < b->feedback_line_n; f++) {
        const she_feedback_line_t *fl = &b->feedback_lines[f];
        if (fl->channel >= b->relay_count) {
            reasonf(err, err_len, "feedback line %u channel out of range", (unsigned)f);
            return false;
        }
        bool chip_found = false;
        for (uint8_t c = 0; c < b->in_chip_n && !chip_found; c++) {
            const she_in_chip_t *ic = &b->in_chips[c];
            if (ic->bus == fl->bus && ic->addr == fl->addr) {
                chip_found = true;
                const uint16_t bit = (uint16_t)(1u << fl->bit);
                if (fl->bit >= ic->bits || !(ic->line_mask & bit)) {
                    reasonf(err, err_len,
                            "feedback line %u bit %u not on input chip 0x%02X",
                            (unsigned)f, (unsigned)fl->bit, (unsigned)fl->addr);
                    return false;
                }
            }
        }
        if (!chip_found) {
            reasonf(err, err_len,
                    "feedback line %u (0x%02X) not a declared input chip", (unsigned)f, (unsigned)fl->addr);
            return false;
        }
        for (uint8_t u = f + 1; u < b->feedback_line_n; u++) {
            if (b->feedback_lines[u].channel == fl->channel) {
                reasonf(err, err_len,
                        "feedback lines %u and %u both report channel %u",
                        (unsigned)f, (unsigned)u, (unsigned)fl->channel);
                return false;
            }
        }
    }

    return true;
}
