/* =============================================================================
 * SHE V3 firmware — main/max31855_decode.c
 * =============================================================================
 * MAX31855 frame decode and fault state (§5.3, §9.1). See max31855_decode.h.
 * ==========================================================================*/

#include "max31855_decode.h"

/* Sign-extend an n-bit two's-complement field. */
static int32_t sign_extend(uint32_t v, unsigned bits)
{
    uint32_t sign = 1u << (bits - 1u);
    uint32_t mask = (1u << bits) - 1u;
    v &= mask;
    if (v & sign) v |= ~mask;
    return (int32_t)v;
}

she_th_frame_t she_th_decode(uint32_t frame)
{
    she_th_frame_t f;
    f.fault_flag = ((frame >> 16) & 1u) != 0u;

    /* 14-bit signed thermocouple reading, 0.25 °C / LSB (D31..D18). */
    f.temp_c = (float)sign_extend(frame >> 18, 14) * 0.25f;
    /* 12-bit signed cold junction, 0.0625 °C / LSB (D15..D4). */
    f.cj_c = (float)sign_extend(frame >> 4, 12) * 0.0625f;

    /* Fault bits corrected per datasheet (v1.1 B4b): D0 open, D1 short_gnd,
     * D2 short_vcc. Priority when several are set follows the datasheet's
     * SCV/SCG/OC order only for reporting; the raw flag is preserved. */
    if (!f.fault_flag) {
        f.fault = SHE_TH_FAULT_NONE;
    } else if (frame & (1u << 0)) {
        f.fault = SHE_TH_FAULT_OPEN;
    } else if (frame & (1u << 1)) {
        f.fault = SHE_TH_FAULT_SHORT_GND;
    } else if (frame & (1u << 2)) {
        f.fault = SHE_TH_FAULT_SHORT_VCC;
    } else {
        f.fault = SHE_TH_FAULT_GENERIC;
    }
    return f;
}

const char *she_th_fault_str(she_th_fault_t fault)
{
    switch (fault) {
    case SHE_TH_FAULT_OPEN:      return "open";
    case SHE_TH_FAULT_SHORT_GND: return "short_gnd";
    case SHE_TH_FAULT_SHORT_VCC: return "short_vcc";
    case SHE_TH_FAULT_GENERIC:   return "fault";
    case SHE_TH_FAULT_NONE:
    default:                     return "";
    }
}

void she_th_state_init(she_th_state_t *st)
{
    if (!st) return;
    st->fault_streak = 0;
    st->persistent   = false;
    st->latched_open = SHE_TH_FAULT_NONE;
}

bool she_th_feed(she_th_state_t *st, const she_th_frame_t *f)
{
    if (!st || !f) return false;
    bool faulted = (f->fault != SHE_TH_FAULT_NONE);
    if (!faulted) {
        st->fault_streak = 0;
        st->persistent   = false;
        st->latched_open = SHE_TH_FAULT_NONE;
        return false;
    }
    if (st->fault_streak < 255u) st->fault_streak++;
    st->persistent = (st->fault_streak >= SHE_TH_STRIKES);
    /* Open-circuit latching: once an open circuit is seen, keep reporting open
     * until a clean poll — the wiring fault is field-serviceable (§5.3). */
    if (f->fault == SHE_TH_FAULT_OPEN) {
        st->latched_open = SHE_TH_FAULT_OPEN;
    }
    return st->persistent;
}
