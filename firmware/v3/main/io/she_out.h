/* =============================================================================
 * SHE V3 firmware — io/she_out.h
 * =============================================================================
 * Step 5g / M5: the single relay write path and the 10 ms input-scan core
 * (SHE-V3-KINCONY-PARITY-DESIGN §4.4, §4.10, §5; V3-MULTIBOARD-FIRMWARE
 * §5.4/§5.5).
 *
 * ONE write path. Every relay change — POST /she/relay/{ch}, sw_ctl.cgi,
 * KinCony TCP RELAY-SET, Modbus coil writes, the rules engine, Step 5g
 * switch-mode resolution (source `switch`), group commands, schedule ticks,
 * future MQTT writes, auto-off expiry and boot restore replay — goes through
 * she_out_apply(ch, on, source). It enforces:
 *   1. bypass_feedback truth (a hardware-bypass channel is never driven,
 *      FW-SW-02);
 *   2. interlock (turning a channel on turns off every other member of its
 *      non-zero group);
 *   3. auto-off delay (delay_s > 0 arms a one-shot timer);
 *   4. the commanded state for restore_policy = last and the audit source.
 *
 * The per-channel cmd/obs/reported contract (switch_state.h) lives here too,
 * so observations never write the relay and a persistent cmd != obs raises
 * FW-SW-04 via she_ch_tick().
 *
 * Pure C behind an I/O vtable so the host battery (test_switch_runtime.c §10f)
 * exercises the EXACT source the ESP-IDF image compiles. No ESP-IDF includes,
 * no allocation, no FreeRTOS primitives — all state is in a caller-owned
 * she_out_t (a module static on target, static storage in the battery).
 * ==========================================================================*/

#ifndef SHE_OUT_H
#define SHE_OUT_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "switch_state.h"
#include "config/she_config.h"
#include "settings/she_settings.h"

#ifdef __cplusplus
extern "C" {
#endif

#define SHE_OUT_CH_MAX         SHE_MAX_RELAYS      /* 32 */
#define SHE_OUT_IN_MAX         SHE_CFG_INPUTS_MAX  /* 32 input-line slots */
#define SHE_OUT_OBS_NONE       0xFFu
#define SHE_OUT_DELAY_MAX_MS   ((int64_t)SHE_ST_DELAY_MAX * 1000LL)

/* Audit source of every relay write (§4.10). */
typedef enum {
    SHE_OUT_SRC_APP = 0,      /* POST /she/relay/{ch}                  */
    SHE_OUT_SRC_SW_HTTP = 1,  /* GET /sw_ctl.cgi                       */
    SHE_OUT_SRC_SW_TCP = 2,   /* TCP RELAY-SET                         */
    SHE_OUT_SRC_MODBUS = 3,   /* Modbus FC 05 / 0F                     */
    SHE_OUT_SRC_RULES = 4,    /* local rules engine                    */
    SHE_OUT_SRC_SWITCH = 5,   /* Step 5g she_input_scan (`switch`)     */
    SHE_OUT_SRC_GROUP = 6,    /* relay_apply_group / group absolute    */
    SHE_OUT_SRC_SCHEDULE = 7, /* schedule ticks                        */
    SHE_OUT_SRC_MQTT = 8,     /* future MQTT / remote parameter writes */
    SHE_OUT_SRC_DELAY = 9,    /* auto-off timer expiry                 */
    SHE_OUT_SRC_RESTORE = 10, /* boot restore replay                   */
    SHE_OUT_SRC_COUNT
} she_out_source_t;

typedef enum {
    SHE_OUT_OK = 0,
    SHE_OUT_BAD_CH = 1,      /* FW-SW-03: channel out of range          */
    SHE_OUT_BYPASS = 2,      /* FW-SW-02: bypass_feedback, never driven */
    SHE_OUT_IO_ERR = 3,      /* GPIO / expander write failed            */
} she_out_status_t;

/* Hardware vtable. read_input() returns the ASSERTED level with the electrical
 * active-low already normalized (a cleared PCF8574 bit means asserted), so
 * cfg.inverted in she_sw_feed() is the only polarity transform in the core. */
typedef struct {
    int     (*write_relay)(void *ctx, uint8_t ch, bool on); /* 0 = ok */
    bool    (*read_relay)(void *ctx, uint8_t ch);
    bool    (*read_input)(void *ctx, uint8_t line);
    int64_t (*now_ms)(void *ctx);
    void    (*sync_obs)(void *ctx, uint8_t ch, bool on);   /* shadow only, NO I2C write */
    void    (*on_change)(void *ctx, uint8_t ch, she_out_source_t src);
    void    (*save_state)(void *ctx, uint32_t mask);       /* persist commanded mask */
    void   *ctx;
} she_out_io_t;

typedef struct {
    uint8_t        relay_count;
    uint8_t        input_count;        /* configurable DI lines (board->switch_count) */
    uint8_t        line_n;             /* total scanned input lines (in_chips bits) */
    uint8_t        restore_policy;     /* she_restore_t */
    uint32_t       force_off_mask;
    bool           bypass[SHE_OUT_CH_MAX];      /* hardware-bypass, never driven */
    uint8_t        interlock[SHE_OUT_CH_MAX];   /* 0 = none, else group 1..15 */
    uint32_t       delay_s[SHE_OUT_CH_MAX];     /* 0 = no auto-off */
    int64_t        auto_off_at[SHE_OUT_CH_MAX]; /* 0 = inactive; ms epoch */
    uint8_t        obs_line[SHE_OUT_IN_MAX];    /* line that observes each channel, or NONE */
    she_ch_state_t ch[SHE_OUT_CH_MAX];          /* cmd / obs / reported / mismatch */
    bool           inputs[SHE_OUT_IN_MAX];      /* normalized live input levels */
    she_sw_input_t in[SHE_OUT_IN_MAX];          /* debounce state per line */
    uint8_t        last_source[SHE_OUT_CH_MAX]; /* audit trail */
    uint32_t       change_seq;
    uint32_t       mismatch_count;              /* FW-SW-04: channels with mismatch */
    const she_cfg_t       *cfg;                 /* borrowed, from Step 5h */
    const she_settings_t  *settings;            /* borrowed, from Step 5i */
    she_out_io_t   io;
} she_out_t;

/* Initialise from the resolved board descriptor, the applied function config
 * (Step 5h) and the applied settings (Step 5i). Captures no baseline: call
 * she_out_boot() before starting the scan task. */
void she_out_init(she_out_t *o,
                  const she_board_desc_t *board,
                  const she_cfg_t *cfg,
                  const she_settings_t *settings,
                  const she_out_io_t *io);

/* Re-read delay_s / interlock from the applied settings after a settings
 * PUT or import; active auto-off timers are left untouched. */
void she_out_reload(she_out_t *o, const she_settings_t *settings);

/* Re-apply the wall-switch configuration after a live config import: rebuilds
 * every per-line switch state machine, the di_direct / feedback mapping, the
 * bypass flags and the restore policy from the new cfg — WITHOUT touching the
 * relays (cmd, audit source and running auto-off timers are kept). Each input
 * re-baselines on the next scan (no spurious event), so a mode change on the
 * config page (e.g. latching -> momentary) takes effect at once instead of at
 * the next reboot. Call from the scan-task context (see
 * she_out_target_config_changed()), never concurrently with she_out_scan(). */
void she_out_apply_config(she_out_t *o, const she_board_desc_t *board,
                          const she_cfg_t *cfg);

/* THE single relay write path (§4.10). */
she_out_status_t she_out_apply(she_out_t *o, uint8_t ch, bool on,
                               she_out_source_t src);

/* Advance mismatch timers by delta_ms and fire any expired auto-off delays
 * through she_out_apply(..., SHE_OUT_SRC_DELAY). Call on every scan tick. */
void she_out_tick(she_out_t *o, uint32_t delta_ms);

/* One 10 ms scan of every input line: debounce, then resolve each accepted
 * event through she_out_apply(..., SHE_OUT_SRC_SWITCH) or she_out_observe(). */
void she_out_scan(she_out_t *o);

/* Boot reconciliation: descending-order restore replay (§4.10) followed by
 * the per-mode switch reconciliation (§5.5.2 rule 4), so the observed state
 * wins over a stale command. */
void she_out_boot(she_out_t *o, uint32_t restore_mask);

/* Record an accepted observation (never writes the relay). */
void she_out_observe(she_out_t *o, uint8_t ch, bool on);

/* Adopt a relay state that was driven OUTSIDE she_out (e.g. the AC-feedback
 * absolute lamp write input_monitor_set_light_absolute(), which pulses the
 * relay itself and must NOT go through she_out_apply's interlock/delay
 * machinery). Updates cmd/last_source/change_seq, fires io.on_change so the
 * device param store mirrors the change, and persists. Never writes hardware.
 * A bypass_feedback channel is refused silently (state stays untouched). */
void she_out_adopt_cmd(she_out_t *o, uint8_t ch, bool on, she_out_source_t src);

/* Fresh observation of ONE channel: if a feedback line observes it, read the
 * line now and run she_out_observe(). No-op for channels without feedback
 * (the 10 ms scan owns those). Lets a request handler answer with the state
 * AFTER the write instead of one scan period stale. */
void she_out_poll_channel(she_out_t *o, uint8_t ch);

/* The COMMANDED state (contrasted with she_out_relay(), the reported truth).
 * Toggle writers that must alternate the relay on every press — including
 * when a feedback line is dead or no lamp is wired — flip from this. */
bool she_out_cmd(const she_out_t *o, uint8_t ch);

/* /she/io view helpers. she_out_relay() returns the REPORTED state (obs when
 * a healthy feedback line exists, else cmd). */
bool she_out_relay(const she_out_t *o, uint8_t ch);
bool she_out_input(const she_out_t *o, uint8_t line);
uint32_t she_out_mask(const she_out_t *o);

/* True when channel ch is wired to the AC-feedback / 2-way-mains absolute
 * model (lamp = wall XOR relay), i.e. it has an active feedback line after
 * switch-mode reconciliation in she_out_init(). A channel driven by a
 * latching/momentary DI switch is Family A direct-relay and returns false:
 * app writes must go through she_out_apply(), NOT the AC sense absolute path. */
bool she_out_channel_has_feedback(const she_out_t *o, uint8_t ch);

#ifdef __cplusplus
}
#endif

#endif /* SHE_OUT_H */
