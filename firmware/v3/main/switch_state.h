/* =============================================================================
 * SHE V3 firmware — switch_state.h
 * =============================================================================
 * Wall-switch state machine and per-channel state contract (§5.5, v1.4).
 *
 * Two wiring families, one contract:
 *   Family A — Kincony DI wall switches: the switch is a dry contact on a
 *     digital input and the firmware drives the relay. Modes: momentary
 *     (toggle on press), latching (toggle on EVERY accepted flip, both edges —
 *     owner decision 2027-01-02; one-time boot alignment to the rocker
 *     position), 2way_mains (physical XOR), disabled.
 *   Family B — custom-PCB wall switches: the switch is wired directly to the
 *     relay and a per-channel feedback circuit observes the result. Mode:
 *     bypass_feedback. The firmware never drives the channel from the switch;
 *     it observes and reconciles.
 *
 * The per-channel state (cmd / obs / reported) is what keeps the mobile app on
 * the physical truth in both families: an observation never writes the relay,
 * a command is a request verified against the feedback, and a race resolves to
 * the observed state.
 *
 * Pure C: no ESP-IDF, no allocation — host-tested in tests/host.
 * ==========================================================================*/

#ifndef SHE_SWITCH_STATE_H
#define SHE_SWITCH_STATE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ---- Input modes ---------------------------------------------------------*/
typedef enum {
    SHE_SW_DISABLED = 0,
    SHE_SW_MOMENTARY = 1,     /* push button on a DI: toggle on press */
    SHE_SW_LATCHING = 2,      /* rocker on a DI: toggle on every flip */
    SHE_SW_2WAY = 3,          /* wall position in a 2-way mains circuit */
    SHE_SW_BYPASS = 4         /* feedback line of a hardware-bypass channel */
} she_sw_mode_t;

/* ---- Events --------------------------------------------------------------*/
typedef enum {
    SHE_SW_EVT_NONE = 0,
    SHE_SW_EVT_TOGGLE = 1,    /* momentary press / latching flip: toggle the target channel */
    SHE_SW_EVT_SET = 2,       /* 2way: set the target to evt.level */
    SHE_SW_EVT_OBSERVE = 3    /* bypass: the observed state changed */
} she_sw_event_kind_t;

typedef struct {
    she_sw_event_kind_t kind;
    bool level;               /* SET/OBSERVE level; ignored for TOGGLE/NONE */
} she_sw_event_t;

/* ---- Per-input configuration (NVS she_sw) --------------------------------*/
typedef struct {
    she_sw_mode_t mode;
    bool          inverted;   /* true when the input is active-low */
    uint8_t       target;     /* relay channel */
    uint8_t       debounce_n; /* equal consecutive reads to accept (>= 1) */
} she_sw_config_t;

/* ---- Per-input scan state ------------------------------------------------*/
typedef struct {
    she_sw_config_t cfg;
    bool    raw_last;         /* last normalized sample */
    bool    stable;           /* last accepted level */
    uint8_t run;              /* current equal-read run */
    bool    baseline;         /* first sample captured (never an event) */
} she_sw_input_t;

/* Reset an input. The first she_sw_feed() call captures the baseline and
 * returns SHE_SW_EVT_NONE — a switch left mid-position or already held at boot
 * produces no event (§5.5.4). */
void she_sw_input_init(she_sw_input_t *in, const she_sw_config_t *cfg);

/* Feed one 10 ms sample (the caller applies polarity through cfg.inverted).
 * Returns the event produced by an accepted level change, if any. */
she_sw_event_t she_sw_feed(she_sw_input_t *in, bool raw_level);

/* Boot reconciliation (§5.5.2 rule 4). Captures the baseline, then:
 *   latching  -> SET(switch level) when it differs from the restored channel
 *                state (one-time power-up alignment to the wall plate; every
 *                later flip toggles);
 *   bypass    -> OBSERVE(switch level) so the reported state is the physical
 *                truth from the first scan;
 *   momentary -> NONE (no position truth; the restore policy applies);
 *   2way      -> NONE (the caller computes wall XOR relay from in->stable).
 * The returned event is applied by the caller, never by this module. */
she_sw_event_t she_sw_boot(she_sw_input_t *in, bool raw_level, bool channel_on);

/* ---- Per-channel state contract ------------------------------------------*/
#define SHE_CH_MISMATCH_MS 2000u   /* persistent cmd != obs before FW-SW-04 */

typedef struct {
    bool     cmd;            /* last state written to the relay */
    bool     obs;            /* last state accepted from the feedback line */
    bool     has_obs;        /* a healthy feedback line exists */
    bool     reported;       /* what the app shows: obs when has_obs, else cmd */
    bool     mismatch;       /* cmd != obs for SHE_CH_MISMATCH_MS */
    uint32_t mismatch_ms;    /* accumulated mismatch time */
} she_ch_state_t;

/* Initialise a channel. has_obs=false means the channel reports commanded
 * state (the vendor A24 has no AC-feedback expander — §5.4). */
void she_ch_init(she_ch_state_t *ch, bool cmd, bool has_obs, bool obs);

/* An app/LAN/MQTT/scene/schedule command. Writes cmd; never touches obs. */
void she_ch_set_cmd(she_ch_state_t *ch, bool on);

/* An observation (wall switch flipped, on-board button, feedback circuit).
 * Updates obs and reported, and RECONCILES cmd to the observed state: the
 * physical input is the truth, so the firmware's belief follows it. This is
 * NOT a relay write — the firmware does not fight the physical input; it stops
 * believing the stale command. The integration must also call
 * relay_profile_sync() so the relay shadow follows the same truth, otherwise
 * the next write on that chip would re-assert the old bit.
 *
 * Caller contract: call ONLY on an accepted level change (the OBSERVE event
 * from she_sw_feed/she_sw_boot), never on every scan sample. Calling it on
 * every sample would reconcile cmd on each poll and make a command/feedback
 * mismatch (FW-SW-04) unreachable. */
void she_ch_set_obs(she_ch_state_t *ch, bool on);

/* The feedback line is absent or stuck (FW-SW-05): reporting degrades to the
 * commanded state; the relay stays under command control (§5.8 ladder). */
void she_ch_obs_lost(she_ch_state_t *ch);

/* Advance the mismatch timer by delta_ms. */
void she_ch_tick(she_ch_state_t *ch, uint32_t delta_ms);

/* What the app must display. */
static inline bool she_ch_reported(const she_ch_state_t *ch)
{
    return ch->has_obs ? ch->obs : ch->cmd;
}

#ifdef __cplusplus
}
#endif

#endif /* SHE_SWITCH_STATE_H */
