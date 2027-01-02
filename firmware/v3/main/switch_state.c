/* =============================================================================
 * SHE V3 firmware — switch_state.c
 * =============================================================================
 * Wall-switch state machine and per-channel state contract (§5.5, v1.4).
 * See switch_state.h for the two wiring families and the contract.
 * ==========================================================================*/

#include "switch_state.h"

static bool normalize(const she_sw_config_t *cfg, bool raw)
{
    return cfg->inverted ? !raw : raw;
}

void she_sw_input_init(she_sw_input_t *in, const she_sw_config_t *cfg)
{
    if (!in || !cfg) return;
    in->cfg      = *cfg;
    in->raw_last = false;
    in->stable   = false;
    in->run      = 0;
    in->baseline = false;
    if (in->cfg.debounce_n == 0) in->cfg.debounce_n = 1;
}

static she_sw_event_t event_for(she_sw_mode_t mode, bool level)
{
    she_sw_event_t e = { .kind = SHE_SW_EVT_NONE, .level = level };
    switch (mode) {
    case SHE_SW_MOMENTARY:
        /* Toggle on the accepted PRESS only; release is ignored. A held button
         * toggles once because no further level change is accepted. */
        if (level) e.kind = SHE_SW_EVT_TOGGLE;
        break;
    case SHE_SW_LATCHING:
        /* Toggle on every accepted flip (both edges). Owner decision
         * 2027-01-02: close the rocker → ON, app OFF, press the rocker again
         * (it opens) → the light must come back ON. The v1.4 level-follow
         * instead SET(off) on the open edge, so the wall plate could not turn
         * the light back on after an app command while the rocker stayed
         * closed. The app stays in sync because every relay write (including
         * SHE_OUT_SRC_SWITCH) now converges the param store and publishes a
         * params/local delta — the v1.4 desync argument no longer applies. */
        e.kind = SHE_SW_EVT_TOGGLE;
        break;
    case SHE_SW_2WAY:
        /* Level-follow for the 2-way mains circuit: the caller inverts the
         * relay (lamp = wall XOR relay, §5.5.1). */
        e.kind = SHE_SW_EVT_SET;
        break;
    case SHE_SW_BYPASS:
        /* The feedback line is the truth; the caller reconciles. */
        e.kind = SHE_SW_EVT_OBSERVE;
        break;
    case SHE_SW_DISABLED:
    default:
        e.kind = SHE_SW_EVT_NONE;
        break;
    }
    return e;
}

she_sw_event_t she_sw_feed(she_sw_input_t *in, bool raw_level)
{
    she_sw_event_t none = { .kind = SHE_SW_EVT_NONE, .level = false };
    if (!in) return none;

    const bool level = normalize(&in->cfg, raw_level);

    if (!in->baseline) {
        /* Baseline rule: the first reading is never a press. */
        in->baseline = true;
        in->raw_last = level;
        in->stable   = level;
        in->run      = 1;
        return none;
    }

    if (level != in->raw_last) {
        /* A new level restarts the equal-read run. */
        in->raw_last = level;
        in->run      = 1;
        return none;
    }

    if (in->run < in->cfg.debounce_n) {
        in->run++;
        if (in->run < in->cfg.debounce_n) return none;
    }

    /* The level has now been stable for debounce_n reads. Emit only on a
     * CHANGE of the accepted level — a held switch produces one event. */
    if (level == in->stable) return none;
    in->stable = level;
    return event_for(in->cfg.mode, level);
}

she_sw_event_t she_sw_boot(she_sw_input_t *in, bool raw_level, bool channel_on)
{
    she_sw_event_t none = { .kind = SHE_SW_EVT_NONE, .level = false };
    if (!in) return none;

    const bool level = normalize(&in->cfg, raw_level);

    /* Capture the baseline exactly like the first feed. */
    in->baseline = true;
    in->raw_last = level;
    in->stable   = level;
    in->run      = 1;

    switch (in->cfg.mode) {
    case SHE_SW_LATCHING:
        /* One-time power-up alignment: the physical position is the wall's
         * stated intent, so a closed rocker means the light is ON after a
         * power cut. From then on every accepted flip TOGGLES the channel
         * (see event_for) — the rocker is an event source, not an absolute
         * state, so the app can turn the light off and the next flip brings
         * it back on. */
        if (level != channel_on) {
            she_sw_event_t e = { .kind = SHE_SW_EVT_SET, .level = level };
            return e;
        }
        return none;
    case SHE_SW_BYPASS:
        /* Report the physical truth from the first scan. */
        {
            she_sw_event_t e = { .kind = SHE_SW_EVT_OBSERVE, .level = level };
            return e;
        }
    case SHE_SW_MOMENTARY:
    case SHE_SW_2WAY:
    case SHE_SW_DISABLED:
    default:
        return none;
    }
}

/* ---- Per-channel state contract ------------------------------------------*/
void she_ch_init(she_ch_state_t *ch, bool cmd, bool has_obs, bool obs)
{
    if (!ch) return;
    ch->cmd         = cmd;
    ch->obs         = obs;
    ch->has_obs     = has_obs;
    ch->reported    = has_obs ? obs : cmd;
    /* A boot disagreement is reported immediately (reported = obs) but the
     * FW-SW-04 flag waits for the 2 s window, exactly like a command. */
    ch->mismatch    = false;
    ch->mismatch_ms = 0u;
}

void she_ch_set_cmd(she_ch_state_t *ch, bool on)
{
    if (!ch) return;
    ch->cmd = on;
    if (!ch->has_obs) ch->reported = on;
    /* A new command restarts the settle/mismatch window; FW-SW-04 is only
     * raised after 2 s of persistent cmd != obs (she_ch_tick), never on the
     * command itself (she_ch_init's comment states the same contract). */
    ch->mismatch    = false;
    ch->mismatch_ms = 0u;
}

void she_ch_set_obs(she_ch_state_t *ch, bool on)
{
    if (!ch) return;
    ch->obs      = on;
    ch->has_obs  = true;
    ch->reported = on;              /* the app shows the physical truth */
    /* Reconcile the shadow: an observation is the physical truth, so the
     * firmware's belief of the relay state follows it. This is NOT a relay
     * write — it is the "never fight the physical input" rule. A mismatch can
     * therefore only arise from a command the wiring did not let through. */
    ch->cmd         = on;
    ch->mismatch    = false;
    ch->mismatch_ms = 0u;
}

void she_ch_obs_lost(she_ch_state_t *ch)
{
    if (!ch) return;
    ch->has_obs  = false;
    ch->obs      = ch->cmd;
    ch->reported = ch->cmd;
    ch->mismatch = false;
    ch->mismatch_ms = 0u;
}

void she_ch_tick(she_ch_state_t *ch, uint32_t delta_ms)
{
    if (!ch) return;
    if (!ch->has_obs || ch->cmd == ch->obs) {
        ch->mismatch    = false;
        ch->mismatch_ms = 0u;
        return;
    }
    /* Saturating add — a uint32 ms counter at 1 ms ticks overflows in 49 days,
     * which is far beyond the 2 s window, but saturation keeps the comparison
     * honest if delta_ms is ever large. */
    if (ch->mismatch_ms > UINT32_MAX - delta_ms) {
        ch->mismatch_ms = UINT32_MAX;
    } else {
        ch->mismatch_ms += delta_ms;
    }
    ch->mismatch = ch->mismatch_ms >= SHE_CH_MISMATCH_MS;
}
