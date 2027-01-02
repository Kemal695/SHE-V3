/* =============================================================================
 * SHE V3 firmware — host-verify/test_switch_runtime.c
 * =============================================================================
 * Step 5g / M5 host battery (§10f of the 5g slice; design §4.10):
 *   "the host battery gets one test per writer asserting that interlock and
 *    delay outcomes are identical"
 *
 * Drives the REAL io/she_out.c source (the same file compiled into the
 * ESP-IDF image) behind a fake hardware vtable — no ESP-IDF, no allocation —
 * and asserts:
 *   §10c one test per writer (all 11 she_out_source_t values) for interlock,
 *         auto-off delay, writes and audit source;
 *   §10d bypass_feedback truth (FW-SW-02) and observations never writing;
 *   §10e descending-order restore replay, restore policy, force_off_mask;
 *   §10f per-mode boot reconciliation (§5.5.2 rule 4);
 *   §10g 10 ms scan, 3-read debounce, momentary / latching / 2way_mains;
 *   §10h FW-SW-04 mismatch timer, observe reconciliation, obs_lost;
 *   §10i settings reload, bounds and I/O error propagation;
 *   §10k latching/momentary DI suppresses a board feedback line on its channel;
 *   §10l latching rocker toggles on every flip (app OFF then flip -> ON);
 *   §10m live switch-config re-apply (config import without reboot: latching
 *         -> momentary takes effect at once, no relay write, no spurious event,
 *         cmd / auto-off timer preserved, feedback mapping flips both ways).
 * ==========================================================================*/

#include <stdio.h>
#include <string.h>

#include "she_test.h"
#include "io/she_out.h"

/* ---- Fake hardware --------------------------------------------------------*/
typedef struct {
    uint32_t relays;          /* commanded relay bits */
    bool     lines[SHE_OUT_IN_MAX]; /* asserted input levels */
    int64_t  now_ms;
    uint32_t saved_mask;
    uint32_t writes;
    uint32_t sync_calls;
    uint32_t save_calls;
    uint8_t  last_ch;
    bool     last_on;
    bool     fail_write;
    uint32_t change_calls;
    uint8_t  last_change_ch;
    bool     last_change_on;
} fake_hw_t;

static fake_hw_t HW;

static int fake_write(void *ctx, uint8_t ch, bool on)
{
    fake_hw_t *h = (fake_hw_t *)ctx;
    if (h->fail_write) return -1;
    if (on) h->relays |= (1u << ch);
    else    h->relays &= ~(1u << ch);
    h->writes++;
    h->last_ch = ch;
    h->last_on = on;
    return 0;
}

static bool fake_read_relay(void *ctx, uint8_t ch)
{
    return (((fake_hw_t *)ctx)->relays & (1u << ch)) != 0;
}

static bool fake_read_input(void *ctx, uint8_t line)
{
    fake_hw_t *h = (fake_hw_t *)ctx;
    return (line < SHE_OUT_IN_MAX) ? h->lines[line] : false;
}

static int64_t fake_now(void *ctx) { return ((fake_hw_t *)ctx)->now_ms; }

static void fake_sync(void *ctx, uint8_t ch, bool on)
{
    (void)ch; (void)on;
    ((fake_hw_t *)ctx)->sync_calls++;
}

static void fake_save(void *ctx, uint32_t mask)
{
    fake_hw_t *h = (fake_hw_t *)ctx;
    h->saved_mask = mask;
    h->save_calls++;
}

static void fake_on_change(void *ctx, uint8_t ch, she_out_source_t src)
{
    fake_hw_t *h = (fake_hw_t *)ctx;
    (void)src;
    h->change_calls++;
    h->last_change_ch = ch;
    h->last_change_on = h->relays & (1u << ch) ? true : false;
}

static she_out_io_t fake_io(void)
{
    she_out_io_t io = {
        .write_relay = fake_write, .read_relay = fake_read_relay,
        .read_input = fake_read_input, .now_ms = fake_now,
        .sync_obs = fake_sync, .on_change = fake_on_change,
        .save_state = fake_save, .ctx = &HW,
    };
    return io;
}

/* ---- Fixtures: 4-relay, 4-line board -------------------------------------*/
static const she_in_chip_t F_IN_CHIPS[] = {
    { .bus = 1, .addr = 0x22, .kind = SHE_EXP_PCF8574, .bits = 8, .line_mask = 0x0F },
};
static const she_feedback_line_t F_FEEDBACK[] = {
    { .bus = 1, .addr = 0x22, .bit = 3, .channel = 3 },
};
static const she_board_desc_t F_BOARD = {
    .key = "test4", .relay_count = 4, .switch_count = 4,
    .in_chips = F_IN_CHIPS, .in_chip_n = 1,
    .feedback_lines = F_FEEDBACK, .feedback_line_n = 1,
};

static she_cfg_t F_CFG;
static she_settings_t F_ST;
static she_out_t O;

static void reset_all(void)
{
    memset(&HW, 0, sizeof(HW));
    HW.now_ms = 1000;
    memset(&F_CFG, 0, sizeof(F_CFG));
    memset(&F_ST, 0, sizeof(F_ST));
    F_CFG.input_n = 4;
    F_CFG.restore_policy = SHE_RESTORE_LAST;
    F_CFG.in[0].mode = SHE_SW_MOMENTARY; F_CFG.in[0].target = 0; F_CFG.in[0].debounce_n = 3;
    F_CFG.in[1].mode = SHE_SW_LATCHING;  F_CFG.in[1].target = 1; F_CFG.in[1].debounce_n = 3;
    F_CFG.in[2].mode = SHE_SW_2WAY;      F_CFG.in[2].target = 2; F_CFG.in[2].debounce_n = 3;
    F_CFG.in[3].mode = SHE_SW_DISABLED;  F_CFG.in[3].debounce_n = 3;
    F_ST.out_n = 4;
    F_ST.out[0].i = 0; F_ST.out[0].interlock = 1;
    F_ST.out[1].i = 1; F_ST.out[1].interlock = 1;
    F_ST.out[2].i = 2; F_ST.out[2].delay_s = 5;
    F_ST.out[3].i = 3;
    she_out_io_t io = fake_io();
    she_out_init(&O, &F_BOARD, &F_CFG, &F_ST, &io);
}

/* Feed one debounced line transition (3 equal reads). */
static void scan_line(uint8_t line, bool level)
{
    HW.lines[line] = level;
    she_out_scan(&O);
    she_out_scan(&O);
    she_out_scan(&O);
}

int main(void)
{
    /* §10c — ONE TEST PER WRITER (§4.10): interlock + delay outcomes must be
     * identical no matter which source calls she_out_apply(). */
    printf("== 10c. one test per writer: interlock + delay identical ==\n");
    uint32_t baseline_writes = 0;
    for (int src = 0; src < SHE_OUT_SRC_COUNT; src++) {
        reset_all();
        she_out_status_t st;

        /* ch 0 on (interlock group 1), then ch 1 on -> ch 0 forced off. */
        st = she_out_apply(&O, 0, true, (she_out_source_t)src);
        SHE_TEST_ASSERT_INT_EQ(st, SHE_OUT_OK);
        SHE_TEST_ASSERT_INT_EQ(HW.relays, 0x01u);
        SHE_TEST_ASSERT(she_out_relay(&O, 0));
        SHE_TEST_ASSERT_INT_EQ(O.last_source[0], src);

        st = she_out_apply(&O, 1, true, (she_out_source_t)src);
        SHE_TEST_ASSERT_INT_EQ(st, SHE_OUT_OK);
        SHE_TEST_ASSERT_INT_EQ(HW.relays, 0x02u);
        SHE_TEST_ASSERT(!she_out_relay(&O, 0));
        SHE_TEST_ASSERT(she_out_relay(&O, 1));
        SHE_TEST_ASSERT_INT_EQ(O.last_source[0], src);
        SHE_TEST_ASSERT_INT_EQ(O.last_source[1], src);

        /* ch 2 has delay_s=5 -> auto-off armed at 1000+5000=6000 ms. */
        st = she_out_apply(&O, 2, true, (she_out_source_t)src);
        SHE_TEST_ASSERT_INT_EQ(st, SHE_OUT_OK);
        SHE_TEST_ASSERT_INT_EQ(O.auto_off_at[2], 6000);
        SHE_TEST_ASSERT_INT_EQ(HW.relays, 0x06u);

        HW.now_ms = 2000;
        she_out_tick(&O, 1000);
        SHE_TEST_ASSERT(she_out_relay(&O, 2));        /* not yet expired */

        HW.now_ms = 6000;
        she_out_tick(&O, 1000);
        SHE_TEST_ASSERT(!she_out_relay(&O, 2));       /* auto-off fired */
        SHE_TEST_ASSERT_INT_EQ(O.last_source[2], SHE_OUT_SRC_DELAY);
        SHE_TEST_ASSERT_INT_EQ(HW.relays, 0x02u);
        SHE_TEST_ASSERT_INT_EQ(HW.saved_mask, 0x02u);

        if (src == 0) baseline_writes = HW.writes;
        SHE_TEST_ASSERT_INT_EQ(HW.writes, baseline_writes);
    }

    /* §10d — bypass_feedback truth (FW-SW-02) and observations never write. */
    printf("== 10d. bypass_feedback truth + observations never write ==\n");
    reset_all();
    F_CFG.in[3].mode = SHE_SW_BYPASS;
    F_CFG.in[3].target = 3;
    she_out_io_t io = fake_io();
    she_out_init(&O, &F_BOARD, &F_CFG, &F_ST, &io);
    SHE_TEST_ASSERT(O.bypass[3]);
    SHE_TEST_ASSERT_INT_EQ(she_out_apply(&O, 3, true, SHE_OUT_SRC_APP), SHE_OUT_BYPASS);
    SHE_TEST_ASSERT_INT_EQ(HW.relays, 0u);
    SHE_TEST_ASSERT_INT_EQ(HW.writes, 0u);
    HW.lines[3] = true;
    she_out_scan(&O);
    she_out_boot(&O, 0);      /* OBSERVE at boot reports physical truth */
    SHE_TEST_ASSERT(she_out_relay(&O, 3));
    SHE_TEST_ASSERT_INT_EQ(HW.relays, 0u);
    SHE_TEST_ASSERT(HW.sync_calls > 0);
    she_out_observe(&O, 3, false);
    SHE_TEST_ASSERT(!she_out_relay(&O, 3));
    SHE_TEST_ASSERT_INT_EQ(HW.relays, 0u);

    /* §10e — descending-order restore replay + restore policy + force_off. */
    printf("== 10e. descending restore replay, policy, force_off ==\n");
    reset_all();
    F_ST.out[0].interlock = 2;
    F_ST.out[1].interlock = 2;
    she_out_init(&O, &F_BOARD, &F_CFG, &F_ST, &io);
    she_out_boot(&O, 0x03u);  /* both in group 2 -> lowest channel wins */
    SHE_TEST_ASSERT_INT_EQ(HW.relays, 0x01u);
    SHE_TEST_ASSERT(she_out_relay(&O, 0));
    SHE_TEST_ASSERT(!she_out_relay(&O, 1));

    reset_all();
    F_CFG.restore_policy = SHE_RESTORE_OFF;
    she_out_init(&O, &F_BOARD, &F_CFG, &F_ST, &io);
    she_out_boot(&O, 0x0Fu);
    SHE_TEST_ASSERT_INT_EQ(HW.relays, 0u);

    reset_all();
    F_CFG.force_off_mask = 0x01u;
    she_out_init(&O, &F_BOARD, &F_CFG, &F_ST, &io);
    she_out_boot(&O, 0x0Fu);
    SHE_TEST_ASSERT_INT_EQ(HW.relays & 0x01u, 0u);
    SHE_TEST_ASSERT_INT_EQ(HW.relays, 0x0Eu);

    /* §10f — per-mode boot reconciliation (§5.5.2 rule 4). */
    printf("== 10f. per-mode boot reconciliation ==\n");
    reset_all();
    HW.lines[1] = true;       /* latching wall plate closed at boot */
    HW.lines[3] = true;       /* feedback line asserted at boot */
    she_out_init(&O, &F_BOARD, &F_CFG, &F_ST, &io);
    she_out_boot(&O, 0x00u);  /* restore all off, then reconcile */
    SHE_TEST_ASSERT(she_out_relay(&O, 1));  /* latching takes switch level */
    SHE_TEST_ASSERT(she_out_relay(&O, 3));  /* bypass reports physical truth */
    SHE_TEST_ASSERT(!she_out_relay(&O, 0)); /* momentary held -> no event */
    SHE_TEST_ASSERT_INT_EQ(HW.relays & 0x08u, 0u); /* feedback never driven */

    /* §10g — 10 ms scan, 3-read debounce, momentary/latching/2way. */
    printf("== 10g. 10 ms scan + debounce + switch modes ==\n");
    reset_all();
    scan_line(0, false);      /* baseline */
    SHE_TEST_ASSERT_INT_EQ(HW.relays, 0u);
    HW.lines[0] = true;
    she_out_scan(&O);         /* run 1 */
    SHE_TEST_ASSERT_INT_EQ(HW.relays, 0u);
    she_out_scan(&O);         /* run 2 */
    SHE_TEST_ASSERT_INT_EQ(HW.relays, 0u);
    she_out_scan(&O);         /* run 3 -> TOGGLE */
    SHE_TEST_ASSERT(she_out_relay(&O, 0));
    SHE_TEST_ASSERT_INT_EQ(O.last_source[0], SHE_OUT_SRC_SWITCH);
    SHE_TEST_ASSERT(she_out_input(&O, 0));
    scan_line(0, false);      /* release is ignored for momentary */
    SHE_TEST_ASSERT(she_out_relay(&O, 0));

    scan_line(1, true);       /* latching flip 1: closed -> TOGGLE ON */
    SHE_TEST_ASSERT(she_out_relay(&O, 1));
    scan_line(1, false);      /* latching flip 2: open -> TOGGLE OFF */
    SHE_TEST_ASSERT(!she_out_relay(&O, 1));

    scan_line(2, true);       /* 2way_mains: wall flip toggles relay ON */
    SHE_TEST_ASSERT(she_out_relay(&O, 2));
    scan_line(2, false);      /* wall flip toggles relay OFF */
    SHE_TEST_ASSERT(!she_out_relay(&O, 2));

    /* §10h — FW-SW-04 mismatch timer, observe reconciliation, obs_lost. */
    printf("== 10h. FW-SW-04 mismatch + observe reconciliation ==\n");
    reset_all();              /* ch 3 has a feedback line (has_obs=true) */
    SHE_TEST_ASSERT(O.ch[3].has_obs);
    SHE_TEST_ASSERT_INT_EQ(she_out_apply(&O, 3, true, SHE_OUT_SRC_APP), SHE_OUT_OK);
    SHE_TEST_ASSERT(!O.ch[3].mismatch);
    SHE_TEST_ASSERT_INT_EQ(O.ch[3].mismatch_ms, 0u);
    she_out_tick(&O, 1000);
    SHE_TEST_ASSERT(!O.ch[3].mismatch);
    SHE_TEST_ASSERT_INT_EQ(O.ch[3].mismatch_ms, 1000u);
    she_out_tick(&O, 1000);
    SHE_TEST_ASSERT(O.ch[3].mismatch);
    SHE_TEST_ASSERT_INT_EQ(O.mismatch_count, 1u);
    SHE_TEST_ASSERT(!she_out_relay(&O, 3)); /* reported = obs (physical truth) */
    she_out_observe(&O, 3, true);
    SHE_TEST_ASSERT(!O.ch[3].mismatch);
    SHE_TEST_ASSERT_INT_EQ(O.mismatch_count, 0u);
    SHE_TEST_ASSERT(she_out_relay(&O, 3));
    she_ch_obs_lost(&O.ch[3]);
    SHE_TEST_ASSERT(!O.ch[3].has_obs);
    SHE_TEST_ASSERT(she_out_relay(&O, 3));  /* degrades to cmd */

    /* §10i — reload, bounds, I/O error. */
    printf("== 10i. settings reload + bounds + I/O error ==\n");
    reset_all();
    F_ST.out[0].delay_s = 12;
    F_ST.out[0].interlock = 0;
    she_out_reload(&O, &F_ST);
    SHE_TEST_ASSERT_INT_EQ(O.delay_s[0], 12u);
    SHE_TEST_ASSERT_INT_EQ(O.interlock[0], 0u);
    SHE_TEST_ASSERT_INT_EQ(she_out_apply(&O, 99, true, SHE_OUT_SRC_APP), SHE_OUT_BAD_CH);
    HW.fail_write = true;
    SHE_TEST_ASSERT_INT_EQ(she_out_apply(&O, 0, true, SHE_OUT_SRC_APP), SHE_OUT_IO_ERR);
    HW.fail_write = false;
    SHE_TEST_ASSERT_INT_EQ(she_out_apply(&O, 0, true, SHE_OUT_SRC_APP), SHE_OUT_OK);

    /* §10j — M6 writer convergence helpers: she_out_cmd, she_out_adopt_cmd,
     * she_out_poll_channel. adopt_cmd = external writer (AC-feedback absolute
     * lamp write) adopting its state WITHOUT a hardware write but WITH the
     * on_change param-mirror hook and a persisted mask. */
    printf("== 10j. adopt_cmd / poll_channel / cmd ==\n");
    reset_all();
    SHE_TEST_ASSERT(!she_out_cmd(&O, 0));

    /* adopt_cmd on a plain channel: cmd + audit + hook + save, NO hw write.
     * Model the real adopt flow first: the external writer (absolute lamp
     * primitive) pulsed the relay itself, so the fake shadow already holds
     * the new state before she_out adopts it. */
    uint32_t w0 = HW.writes;
    uint32_t cc0 = HW.change_calls;
    HW.relays |= 0x01u;                    /* external pulse */
    she_out_adopt_cmd(&O, 0, true, SHE_OUT_SRC_MQTT);
    SHE_TEST_ASSERT(she_out_cmd(&O, 0));
    SHE_TEST_ASSERT_INT_EQ(O.last_source[0], SHE_OUT_SRC_MQTT);
    SHE_TEST_ASSERT_INT_EQ(HW.relays, 0x01u);         /* only the external pulse */
    SHE_TEST_ASSERT_INT_EQ(HW.writes, w0);
    SHE_TEST_ASSERT_INT_EQ(HW.change_calls, cc0 + 1); /* param mirror fired */
    SHE_TEST_ASSERT_INT_EQ(HW.last_change_ch, 0u);
    SHE_TEST_ASSERT(HW.last_change_on);
    SHE_TEST_ASSERT_INT_EQ(HW.saved_mask, 0x01u);     /* persisted */

    /* reported for a no-feedback channel follows cmd after adoption. */
    SHE_TEST_ASSERT(she_out_relay(&O, 0));

    /* adopt_cmd refuses bypass channels silently. */
    F_CFG.in[3].mode = SHE_SW_BYPASS;
    F_CFG.in[3].target = 3;
    she_out_io_t io2 = fake_io();
    she_out_init(&O, &F_BOARD, &F_CFG, &F_ST, &io2);
    w0 = HW.writes;
    cc0 = HW.change_calls;
    she_out_adopt_cmd(&O, 3, true, SHE_OUT_SRC_MQTT);
    SHE_TEST_ASSERT(!she_out_cmd(&O, 3));
    SHE_TEST_ASSERT_INT_EQ(HW.writes, w0);
    SHE_TEST_ASSERT_INT_EQ(HW.change_calls, cc0);

    /* poll_channel: fresh observation of ch3's feedback line (line 3). */
    reset_all();
    SHE_TEST_ASSERT(O.ch[3].has_obs);
    HW.lines[3] = true;
    she_out_poll_channel(&O, 3);
    SHE_TEST_ASSERT(she_out_relay(&O, 3));   /* obs true immediately */
    she_out_poll_channel(&O, 3);
    SHE_TEST_ASSERT(she_out_relay(&O, 3));
    HW.lines[3] = false;
    she_out_poll_channel(&O, 3);
    SHE_TEST_ASSERT(!she_out_relay(&O, 3));
    /* channels without feedback: poll is a no-op (cmd unchanged). */
    she_out_adopt_cmd(&O, 1, true, SHE_OUT_SRC_APP);
    she_out_poll_channel(&O, 1);
    SHE_TEST_ASSERT(she_out_relay(&O, 1));   /* no obs line -> stays at cmd */
    /* out-of-range: harmless */
    she_out_poll_channel(&O, 99);
    she_out_adopt_cmd(&O, 99, true, SHE_OUT_SRC_APP);

    /* §10k — Family A DI switch suppresses a board feedback line on its
     * channel (bench24 latch switches + AC sense lines). The channel must
     * report cmd and accept app writes through she_out_apply, not the AC
     * absolute path that reads a dead sense line. */
    printf("== 10k. latching DI suppresses board feedback line ==\n");
    reset_all();
    F_CFG.in[3].mode = SHE_SW_LATCHING;   /* ch 3 also has F_FEEDBACK line */
    F_CFG.in[3].target = 3;
    she_out_io_t io3 = fake_io();
    she_out_init(&O, &F_BOARD, &F_CFG, &F_ST, &io3);
    SHE_TEST_ASSERT(!O.ch[3].has_obs);
    SHE_TEST_ASSERT(!she_out_channel_has_feedback(&O, 3));
    SHE_TEST_ASSERT_INT_EQ(she_out_apply(&O, 3, true, SHE_OUT_SRC_APP), SHE_OUT_OK);
    SHE_TEST_ASSERT(HW.relays & 0x08u);            /* relay driven */
    SHE_TEST_ASSERT(she_out_relay(&O, 3));         /* reported = cmd */
    SHE_TEST_ASSERT_INT_EQ(she_out_apply(&O, 3, false, SHE_OUT_SRC_APP), SHE_OUT_OK);
    SHE_TEST_ASSERT(!(HW.relays & 0x08u));
    SHE_TEST_ASSERT(!she_out_relay(&O, 3));        /* OFF accepted */
    /* A channel with NO DI switch keeps its board feedback line. */
    reset_all();                                   /* in[3] = DISABLED */
    SHE_TEST_ASSERT(O.ch[3].has_obs);
    SHE_TEST_ASSERT(she_out_channel_has_feedback(&O, 3));

    /* §10l — latching rocker toggles on every flip (owner requirement
     * 2027-01-02): close rocker -> ON; app OFF -> OFF; press the rocker again
     * (it OPENS) -> the light must come back ON. The v1.4 level-follow set
     * OFF on that open edge, so the wall could not restore the light after an
     * app command while the rocker stayed closed. */
    printf("== 10l. latching flip after app OFF turns light ON ==\n");
    reset_all();
    F_ST.out[0].interlock = 0;      /* isolate ch 1 so it toggles alone */
    F_ST.out[1].interlock = 0;
    {
        she_out_io_t io4 = fake_io();
        she_out_init(&O, &F_BOARD, &F_CFG, &F_ST, &io4);
    }
    scan_line(1, false);            /* baseline: rocker open */
    SHE_TEST_ASSERT(!she_out_relay(&O, 1));
    scan_line(1, true);             /* close the rocker -> ON */
    SHE_TEST_ASSERT(she_out_relay(&O, 1));
    SHE_TEST_ASSERT(HW.relays & 0x02u);
    SHE_TEST_ASSERT_INT_EQ(O.last_source[1], SHE_OUT_SRC_SWITCH);
    SHE_TEST_ASSERT_INT_EQ(she_out_apply(&O, 1, false, SHE_OUT_SRC_MQTT), SHE_OUT_OK); /* app OFF */
    SHE_TEST_ASSERT(!she_out_relay(&O, 1));
    SHE_TEST_ASSERT(!(HW.relays & 0x02u));
    scan_line(1, false);            /* rocker opens: must TOGGLE back ON */
    SHE_TEST_ASSERT(she_out_relay(&O, 1));
    SHE_TEST_ASSERT(HW.relays & 0x02u);
    SHE_TEST_ASSERT_INT_EQ(O.last_source[1], SHE_OUT_SRC_SWITCH);
    SHE_TEST_ASSERT_INT_EQ(she_out_apply(&O, 1, false, SHE_OUT_SRC_APP), SHE_OUT_OK); /* app OFF again */
    SHE_TEST_ASSERT(!she_out_relay(&O, 1));
    scan_line(1, true);             /* close again -> TOGGLE ON */
    SHE_TEST_ASSERT(she_out_relay(&O, 1));
    scan_line(1, false);            /* open again -> TOGGLE OFF */
    SHE_TEST_ASSERT(!she_out_relay(&O, 1));
    SHE_TEST_ASSERT_INT_EQ(she_out_apply(&O, 1, true, SHE_OUT_SRC_MQTT), SHE_OUT_OK); /* app ON */
    SHE_TEST_ASSERT(she_out_relay(&O, 1));
    scan_line(1, true);             /* rocker closes -> TOGGLE OFF */
    SHE_TEST_ASSERT(!she_out_relay(&O, 1));

    /* §10m — live switch-config re-apply (config import without reboot):
     * changing an input from latching to momentary must take effect at once.
     * The re-config writes no relay, keeps cmd / audit source / a running
     * auto-off timer, and re-baselines every input so no spurious event fires. */
    printf("== 10m. live switch-config re-apply (latching -> momentary) ==\n");
    reset_all();
    F_ST.out[0].interlock = 0;      /* isolate ch 1 so it toggles alone */
    F_ST.out[1].interlock = 0;
    {
        she_out_io_t io5 = fake_io();
        she_out_init(&O, &F_BOARD, &F_CFG, &F_ST, &io5);
    }
    scan_line(1, false);            /* baseline: rocker open */
    scan_line(1, true);             /* latching: close -> ON */
    SHE_TEST_ASSERT(she_out_relay(&O, 1));
    scan_line(1, false);            /* latching: open -> OFF */
    SHE_TEST_ASSERT(!she_out_relay(&O, 1));

    /* arm an auto-off timer on ch 2 (delay_s = 5) to prove re-config keeps it */
    SHE_TEST_ASSERT_INT_EQ(she_out_apply(&O, 2, true, SHE_OUT_SRC_APP), SHE_OUT_OK);
    SHE_TEST_ASSERT_INT_EQ(O.auto_off_at[2], 6000);

    /* the operator edits input 1 to momentary on the config page */
    F_CFG.in[1].mode = SHE_SW_MOMENTARY;
    {
        uint32_t w = HW.writes;
        she_out_apply_config(&O, &F_BOARD, &F_CFG);
        SHE_TEST_ASSERT_INT_EQ(HW.writes, w);       /* no relay write on re-config */
    }
    SHE_TEST_ASSERT_INT_EQ(O.auto_off_at[2], 6000); /* auto-off timer preserved */
    SHE_TEST_ASSERT(she_out_relay(&O, 2));          /* ch 2 still ON */
    SHE_TEST_ASSERT(!she_out_relay(&O, 1));         /* ch 1 cmd preserved (OFF) */

    /* the first scan after the change is a baseline: no event */
    HW.lines[1] = false;
    she_out_scan(&O);
    she_out_scan(&O);
    she_out_scan(&O);
    SHE_TEST_ASSERT(!she_out_relay(&O, 1));

    /* momentary: press -> ON, release ignored */
    scan_line(1, true);
    SHE_TEST_ASSERT(she_out_relay(&O, 1));
    SHE_TEST_ASSERT_INT_EQ(O.last_source[1], SHE_OUT_SRC_SWITCH);
    scan_line(1, false);            /* release ignored */
    SHE_TEST_ASSERT(she_out_relay(&O, 1));
    /* app OFF works, and the next press toggles back ON, release ignored */
    SHE_TEST_ASSERT_INT_EQ(she_out_apply(&O, 1, false, SHE_OUT_SRC_APP), SHE_OUT_OK);
    SHE_TEST_ASSERT(!she_out_relay(&O, 1));
    scan_line(1, true);             /* press -> ON */
    SHE_TEST_ASSERT(she_out_relay(&O, 1));
    scan_line(1, false);            /* release ignored */
    SHE_TEST_ASSERT(she_out_relay(&O, 1));
    scan_line(1, true);             /* next press -> OFF */
    SHE_TEST_ASSERT(!she_out_relay(&O, 1));

    /* di_direct flips both ways: a feedback channel (ch 3, line 3 is its AC
     * sense) switched to momentary becomes Family A (has_obs=false, app OFF
     * accepted via she_out_apply); switching it back to disabled restores the
     * feedback line and the observed truth. */
    reset_all();
    SHE_TEST_ASSERT(O.ch[3].has_obs);          /* in[3] = DISABLED */
    F_CFG.in[3].mode = SHE_SW_MOMENTARY;
    F_CFG.in[3].target = 3;
    she_out_apply_config(&O, &F_BOARD, &F_CFG);
    SHE_TEST_ASSERT(!O.ch[3].has_obs);
    SHE_TEST_ASSERT(!she_out_channel_has_feedback(&O, 3));
    SHE_TEST_ASSERT_INT_EQ(she_out_apply(&O, 3, true, SHE_OUT_SRC_APP), SHE_OUT_OK);
    SHE_TEST_ASSERT(she_out_relay(&O, 3));
    SHE_TEST_ASSERT_INT_EQ(she_out_apply(&O, 3, false, SHE_OUT_SRC_APP), SHE_OUT_OK);
    SHE_TEST_ASSERT(!she_out_relay(&O, 3));
    F_CFG.in[3].mode = SHE_SW_DISABLED;
    HW.lines[3] = true;                        /* feedback sense asserts */
    she_out_apply_config(&O, &F_BOARD, &F_CFG);
    SHE_TEST_ASSERT(O.ch[3].has_obs);
    SHE_TEST_ASSERT(she_out_channel_has_feedback(&O, 3));
    SHE_TEST_ASSERT(she_out_relay(&O, 3));     /* obs re-seeded from the line */
    SHE_TEST_ASSERT(!she_out_cmd(&O, 3));      /* cmd preserved (OFF); reported = obs */

    return she_test_report();
}
