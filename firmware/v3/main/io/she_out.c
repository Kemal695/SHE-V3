/* =============================================================================
 * SHE V3 firmware — io/she_out.c
 * =============================================================================
 * Step 5g / M5 single relay write path + 10 ms input-scan core. See she_out.h.
 *
 * Every writer calls she_out_apply(); nothing else writes a relay. Interlock,
 * auto-off delay, bypass_feedback truth, the cmd/obs/reported contract and the
 * descending-order restore replay all live here, so the host battery asserts
 * identical outcomes for every source (§4.10, test_switch_runtime.c §10f).
 * ==========================================================================*/

#include "io/she_out.h"

#include <string.h>

static uint32_t count_mismatch(const she_out_t *o)
{
    uint32_t n = 0;
    for (uint8_t ch = 0; ch < o->relay_count; ch++)
        if (o->ch[ch].mismatch) n++;
    return n;
}

/* Map a board feedback line (bus, addr, bit) to its index in the flattened
 * in_chips[] line space, or SHE_OUT_OBS_NONE. */
static uint8_t line_for(const she_board_desc_t *b, uint8_t bus, uint8_t addr,
                        uint8_t bit)
{
    if (!b || !b->in_chips) return SHE_OUT_OBS_NONE;
    uint8_t line = 0;
    for (uint8_t c = 0; c < b->in_chip_n; c++) {
        const she_in_chip_t *ic = &b->in_chips[c];
        uint8_t bits = ic->bits ? ic->bits : 8u;
        for (uint8_t p = 0; p < bits && line < SHE_OUT_IN_MAX; p++) {
            if (!(ic->line_mask & (1u << p))) continue;
            if (ic->bus == bus && ic->addr == addr && p == bit) return line;
            line++;
        }
    }
    return SHE_OUT_OBS_NONE;
}

/* Derive the per-line switch configuration and the per-channel feedback /
 * bypass mapping from the applied config + board profile. Shared by
 * she_out_init() (boot) and she_out_apply_config() (live re-apply after a
 * config import), so both paths agree on di_direct / obs_line / bypass /
 * has_obs. Every input state machine is re-initialised: the next scan
 * captures the current level as the new baseline and emits no event. */
static void derive_line_config(she_out_t *o,
                               const she_board_desc_t *board,
                               const she_cfg_t *cfg)
{
    for (uint8_t j = 0; j < SHE_OUT_IN_MAX; j++) o->obs_line[j] = SHE_OUT_OBS_NONE;
    memset(o->bypass, 0, sizeof(o->bypass));
    for (uint8_t ch = 0; ch < SHE_OUT_CH_MAX; ch++) o->ch[ch].has_obs = false;

    if (board) {
        /* Board feedback lines (Family B / AC sense) establish obs_line[] and
         * has_obs for the channels they report — BUT only for channels whose
         * wiring family actually uses feedback as truth.
         *
         * A channel driven by a latching or momentary DI switch is Family A
         * (Kincony DI): the relay is the ONLY actuator, and the switch is a
         * command/position source (§5.5.1). bench24 declares 16 AC-sense lines
         * on ACIN1/ACIN2 for its Family B wiring, so a board-level check alone
         * wrongly marks those channels has_obs=true even when the operator
         * wired DI latch switches to them. That broke two-way app control:
         *   - reported = obs (a dead AC sense line) disagreed with cmd, and
         *   - app writes took input_monitor_set_light_absolute() (lamp = wall
         *     XOR relay), which refuses OFF when the sense reads "lamp OFF".
         * Suppress has_obs on any channel with a latching/momentary DI switch;
         * such channels take the direct she_out_apply() path and report cmd.
         * bypass_feedback / 2way_mains inputs (and channels with no DI switch)
         * keep their feedback lines authoritative. */
        bool di_direct[SHE_OUT_CH_MAX] = {0};
        if (cfg) {
            for (uint8_t j = 0; j < o->input_count && j < cfg->input_n &&
                              j < SHE_OUT_IN_MAX; j++) {
                const she_sw_config_t *c = &cfg->in[j];
                if (c->target >= o->relay_count) continue;
                if (c->mode == SHE_SW_LATCHING || c->mode == SHE_SW_MOMENTARY)
                    di_direct[c->target] = true;
            }
        }
        if (board->feedback_lines) {
            for (uint8_t f = 0; f < board->feedback_line_n; f++) {
                const she_feedback_line_t *fl = &board->feedback_lines[f];
                uint8_t ln = line_for(board, fl->bus, fl->addr, fl->bit);
                if (ln == SHE_OUT_OBS_NONE || fl->channel >= o->relay_count) continue;
                if (di_direct[fl->channel]) continue;
                o->obs_line[ln] = fl->channel;
                o->ch[fl->channel].has_obs = true;
            }
        }
    }

    /* Seed the debounce state machine for every scanned line. Lines beyond
     * input_count that carry a feedback line get a bypass_feedback config so
     * she_sw_boot() reports their physical truth at boot (§5.5.2 rule 4). */
    const she_sw_config_t disabled = {
        .mode = SHE_SW_DISABLED, .inverted = false, .target = 0, .debounce_n = 3
    };
    for (uint8_t j = 0; j < o->line_n; j++) {
        const she_sw_config_t *c = &disabled;
        if (j < o->input_count && cfg && cfg->input_n > j) c = &cfg->in[j];
        if (c->mode == SHE_SW_BYPASS && c->target < o->relay_count) {
            o->bypass[c->target] = true;
            o->obs_line[j] = c->target;
            o->ch[c->target].has_obs = true;
            she_sw_input_init(&o->in[j], c);
        } else if (o->obs_line[j] != SHE_OUT_OBS_NONE) {
            she_sw_config_t fb = {
                .mode = SHE_SW_BYPASS, .inverted = false,
                .target = o->obs_line[j], .debounce_n = 3
            };
            she_sw_input_init(&o->in[j], &fb);
        } else {
            she_sw_input_init(&o->in[j], c);
        }
    }
}

void she_out_init(she_out_t *o,
                  const she_board_desc_t *board,
                  const she_cfg_t *cfg,
                  const she_settings_t *settings,
                  const she_out_io_t *io)
{
    if (!o) return;
    memset(o, 0, sizeof(*o));
    o->cfg = cfg;
    o->settings = settings;
    if (io) o->io = *io;
    for (uint8_t j = 0; j < SHE_OUT_IN_MAX; j++) o->obs_line[j] = SHE_OUT_OBS_NONE;

    if (board) {
        o->relay_count = board->relay_count > SHE_OUT_CH_MAX
                       ? SHE_OUT_CH_MAX : board->relay_count;
        o->input_count = (cfg && cfg->input_n) ? cfg->input_n : board->switch_count;
        if (o->input_count > SHE_OUT_IN_MAX) o->input_count = SHE_OUT_IN_MAX;

        /* Flatten the profile's in_chips[] bit positions into line indices. */
        if (board->in_chips) {
            for (uint8_t c = 0; c < board->in_chip_n; c++) {
                const she_in_chip_t *ic = &board->in_chips[c];
                uint8_t bits = ic->bits ? ic->bits : 8u;
                for (uint8_t p = 0; p < bits && o->line_n < SHE_OUT_IN_MAX; p++) {
                    if (ic->line_mask & (1u << p)) o->line_n++;
                }
            }
        }
    }
    if (cfg) {
        o->restore_policy = cfg->restore_policy;
        o->force_off_mask = cfg->force_off_mask;
    }

    derive_line_config(o, board, cfg);

    /* Seed cmd from the relay shadow and obs from the feedback lines. No
     * hardware write happens here — she_out_boot() does the restore replay. */
    for (uint8_t ch = 0; ch < o->relay_count; ch++) {
        bool cmd = o->io.read_relay ? o->io.read_relay(o->io.ctx, ch) : false;
        bool has_obs = o->ch[ch].has_obs;
        bool obs = false;
        if (has_obs) {
            for (uint8_t j = 0; j < o->line_n; j++) {
                if (o->obs_line[j] != ch) continue;
                obs = o->io.read_input ? o->io.read_input(o->io.ctx, j) : false;
                if (o->in[j].cfg.inverted) obs = !obs;
                break;
            }
        }
        she_ch_init(&o->ch[ch], cmd, has_obs, obs);
    }

    she_out_reload(o, settings);
}

void she_out_apply_config(she_out_t *o, const she_board_desc_t *board,
                          const she_cfg_t *cfg)
{
    if (!o || !board || !cfg) return;

    /* Rebuild the derived switch/feedback mapping from the new config. The
     * relays are NOT touched: cmd, last_source and a running auto-off timer
     * are preserved; only the derived per-line / per-channel metadata moves.
     * This is what makes a mode change on the config page take effect at once
     * (latching -> momentary etc.) instead of at the next reboot. */
    o->cfg = cfg;
    o->relay_count = board->relay_count > SHE_OUT_CH_MAX
                   ? SHE_OUT_CH_MAX : board->relay_count;
    o->input_count = cfg->input_n ? cfg->input_n : board->switch_count;
    if (o->input_count > SHE_OUT_IN_MAX) o->input_count = SHE_OUT_IN_MAX;
    o->restore_policy = cfg->restore_policy;
    o->force_off_mask = cfg->force_off_mask;

    derive_line_config(o, board, cfg);

    /* Re-seed each channel: keep cmd (and the audit source / auto-off timer,
     * which live outside she_ch_state_t), take has_obs + obs from the newly
     * derived feedback mapping, reading the line now like she_out_init(). */
    for (uint8_t ch = 0; ch < o->relay_count; ch++) {
        const bool cmd = o->ch[ch].cmd;
        const bool has_obs = o->ch[ch].has_obs;
        bool obs = false;
        if (has_obs) {
            for (uint8_t j = 0; j < o->line_n; j++) {
                if (o->obs_line[j] != ch) continue;
                obs = o->io.read_input ? o->io.read_input(o->io.ctx, j) : false;
                if (o->in[j].cfg.inverted) obs = !obs;
                break;
            }
        }
        she_ch_init(&o->ch[ch], cmd, has_obs, obs);
    }
    o->mismatch_count = count_mismatch(o);
}

void she_out_reload(she_out_t *o, const she_settings_t *settings)
{
    if (!o || !settings) return;
    o->settings = settings;
    for (uint8_t ch = 0; ch < o->relay_count; ch++) {
        o->interlock[ch] = 0;
        o->delay_s[ch] = 0;
    }
    for (uint8_t i = 0; i < settings->out_n && i < SHE_OUT_MAX; i++) {
        uint8_t ch = settings->out[i].i;
        if (ch >= o->relay_count) continue;
        o->delay_s[ch] = settings->out[i].delay_s;
        o->interlock[ch] = settings->out[i].interlock;
    }
}

uint32_t she_out_mask(const she_out_t *o)
{
    uint32_t m = 0;
    if (!o) return 0;
    for (uint8_t ch = 0; ch < o->relay_count; ch++)
        if (o->ch[ch].cmd) m |= (1u << ch);
    return m;
}

bool she_out_channel_has_feedback(const she_out_t *o, uint8_t ch)
{
    return (o && ch < o->relay_count) ? o->ch[ch].has_obs : false;
}

bool she_out_relay(const she_out_t *o, uint8_t ch)
{
    return (o && ch < o->relay_count) ? she_ch_reported(&o->ch[ch]) : false;
}

bool she_out_cmd(const she_out_t *o, uint8_t ch)
{
    return (o && ch < o->relay_count) ? o->ch[ch].cmd : false;
}

void she_out_adopt_cmd(she_out_t *o, uint8_t ch, bool on, she_out_source_t src)
{
    if (!o || ch >= o->relay_count || o->bypass[ch]) return;
    she_ch_set_cmd(&o->ch[ch], on);
    o->last_source[ch] = (uint8_t)src;
    o->change_seq++;
    if (o->io.on_change) o->io.on_change(o->io.ctx, ch, src);
    if (o->io.save_state) o->io.save_state(o->io.ctx, she_out_mask(o));
    o->mismatch_count = count_mismatch(o);
}

void she_out_poll_channel(she_out_t *o, uint8_t ch)
{
    if (!o || ch >= o->relay_count) return;
    for (uint8_t j = 0; j < o->line_n; j++) {
        if (o->obs_line[j] != ch) continue;
        /* read_input returns the already-normalized ASSERTED level; feedback
         * seeds use inverted=false (she_out_init), so raw IS the observation
         * — same contract as the SHE_SW_EVT_OBSERVE dispatch in scan(). */
        bool raw = o->io.read_input ? o->io.read_input(o->io.ctx, j) : false;
        if (o->in[j].cfg.inverted) raw = !raw;   /* same rule as she_out_init */
        she_out_observe(o, ch, raw);
        return;
    }
}

bool she_out_input(const she_out_t *o, uint8_t line)
{
    return (o && line < o->input_count) ? o->inputs[line] : false;
}

/* One low-level write: GPIO + cmd + audit + change event. Never calls itself,
 * so interlock fan-out cannot recurse. */
static she_out_status_t write_one(she_out_t *o, uint8_t ch, bool on,
                                  she_out_source_t src)
{
    if (o->io.write_relay && o->io.write_relay(o->io.ctx, ch, on) != 0)
        return SHE_OUT_IO_ERR;
    she_ch_set_cmd(&o->ch[ch], on);
    o->last_source[ch] = (uint8_t)src;
    o->change_seq++;
    if (o->io.on_change) o->io.on_change(o->io.ctx, ch, src);
    return SHE_OUT_OK;
}

she_out_status_t she_out_apply(she_out_t *o, uint8_t ch, bool on,
                               she_out_source_t src)
{
    if (!o || ch >= o->relay_count) return SHE_OUT_BAD_CH;
    if (o->bypass[ch]) return SHE_OUT_BYPASS;

    if (on && o->interlock[ch] != 0) {
        for (uint8_t i = 0; i < o->relay_count; i++) {
            if (i == ch || o->bypass[i]) continue;
            if (o->interlock[i] != o->interlock[ch]) continue;
            if (!o->ch[i].cmd) continue;
            she_out_status_t st = write_one(o, i, false, src);
            if (st != SHE_OUT_OK) return st;
        }
    }

    if (on && o->delay_s[ch] > 0) {
        int64_t now = o->io.now_ms ? o->io.now_ms(o->io.ctx) : 0;
        int64_t span = (int64_t)o->delay_s[ch] * 1000LL;
        if (span > SHE_OUT_DELAY_MAX_MS) span = SHE_OUT_DELAY_MAX_MS;
        o->auto_off_at[ch] = now + span;
    } else {
        o->auto_off_at[ch] = 0;
    }

    she_out_status_t st = write_one(o, ch, on, src);
    if (st != SHE_OUT_OK) return st;
    if (o->io.save_state) o->io.save_state(o->io.ctx, she_out_mask(o));
    o->mismatch_count = count_mismatch(o);
    return SHE_OUT_OK;
}

void she_out_observe(she_out_t *o, uint8_t ch, bool on)
{
    if (!o || ch >= o->relay_count) return;
    she_ch_set_obs(&o->ch[ch], on);
    if (o->io.sync_obs) o->io.sync_obs(o->io.ctx, ch, on);
    /* §5.5.4: the journal records absolute states, so a best-effort save
     * after an observation is idempotent across reboots. */
    if (o->io.save_state) o->io.save_state(o->io.ctx, she_out_mask(o));
    o->mismatch_count = count_mismatch(o);
}

void she_out_tick(she_out_t *o, uint32_t delta_ms)
{
    if (!o) return;
    int64_t now = o->io.now_ms ? o->io.now_ms(o->io.ctx) : 0;
    for (uint8_t ch = 0; ch < o->relay_count; ch++)
        she_ch_tick(&o->ch[ch], delta_ms);
    for (uint8_t ch = 0; ch < o->relay_count; ch++) {
        if (o->auto_off_at[ch] == 0 || now < o->auto_off_at[ch]) continue;
        o->auto_off_at[ch] = 0;
        she_out_apply(o, ch, false, SHE_OUT_SRC_DELAY);
    }
    o->mismatch_count = count_mismatch(o);
}

void she_out_scan(she_out_t *o)
{
    if (!o) return;
    for (uint8_t j = 0; j < o->line_n; j++) {
        bool raw = o->io.read_input ? o->io.read_input(o->io.ctx, j) : false;
        she_sw_event_t e = she_sw_feed(&o->in[j], raw);
        if (j < o->input_count) o->inputs[j] = o->in[j].stable;
        if (e.kind == SHE_SW_EVT_NONE) continue;

        if (e.kind == SHE_SW_EVT_OBSERVE) {
            uint8_t ch = o->obs_line[j];
            if (ch < o->relay_count) she_out_observe(o, ch, e.level);
            continue;
        }
        uint8_t target = o->in[j].cfg.target;
        if (target >= o->relay_count) continue;

        if (e.kind == SHE_SW_EVT_TOGGLE) {
            she_out_apply(o, target, !she_out_relay(o, target), SHE_OUT_SRC_SWITCH);
        } else if (e.kind == SHE_SW_EVT_SET) {
            /* 2way_mains: lamp = wall XOR relay, so an accepted wall flip
             * inverts the relay to hold the lamp's state (§5.5.1). */
            bool want = (o->in[j].cfg.mode == SHE_SW_2WAY)
                      ? !she_out_relay(o, target) : e.level;
            she_out_apply(o, target, want, SHE_OUT_SRC_SWITCH);
        }
    }
    o->mismatch_count = count_mismatch(o);
}

void she_out_boot(she_out_t *o, uint32_t restore_mask)
{
    if (!o) return;

    /* §4.10: replay the saved mask in DESCENDING channel order so every
     * interlock group ends with its lowest-numbered member on. */
    for (int ch = (int)o->relay_count - 1; ch >= 0; ch--) {
        bool want = ((restore_mask >> ch) & 1u) != 0;
        if (o->restore_policy == SHE_RESTORE_OFF ||
            (o->force_off_mask & (1u << ch))) want = false;
        she_out_apply(o, (uint8_t)ch, want, SHE_OUT_SRC_RESTORE);
    }

    /* §5.5.2 rule 4: per-mode boot reconciliation — observations (and
     * latching switch positions) are applied AFTER the restore replay, so
     * physical truth wins over a stale command. */
    for (uint8_t j = 0; j < o->line_n; j++) {
        bool raw = o->io.read_input ? o->io.read_input(o->io.ctx, j) : false;
        uint8_t ch = (o->in[j].cfg.mode == SHE_SW_BYPASS)
                   ? o->in[j].cfg.target : o->obs_line[j];
        bool channel_on = ch < o->relay_count ? she_out_relay(o, ch) : false;
        she_sw_event_t e = she_sw_boot(&o->in[j], raw, channel_on);
        if (e.kind == SHE_SW_EVT_OBSERVE) {
            if (ch < o->relay_count) she_out_observe(o, ch, e.level);
        } else if (e.kind == SHE_SW_EVT_SET) {
            uint8_t target = o->in[j].cfg.target;
            if (target < o->relay_count)
                she_out_apply(o, target, e.level, SHE_OUT_SRC_SWITCH);
        }
        if (j < o->input_count) o->inputs[j] = o->in[j].stable;
    }
    o->mismatch_count = count_mismatch(o);
}
