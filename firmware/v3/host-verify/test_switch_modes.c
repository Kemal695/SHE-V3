/* =============================================================================
 * SHE V3 firmware — tests/host/test_switch_modes.c
 * =============================================================================
 * The wall-switch contract of §5.5 (v1.4), on the pure-C state machine:
 *   Family A: debounce, boot baseline, held momentary, momentary-as-latching
 *             blip signature, latching LEVEL-FOLLOW, 2-way SET, polarity;
 *   Family B: bypass observation never writes the relay, and the per-channel
 *             cmd/obs/reported contract (mismatch, reconcile, race, obs loss).
 * ==========================================================================*/

#include "switch_state.h"
#include "she_test.h"

static she_sw_config_t cfg(she_sw_mode_t mode, bool inverted)
{
    she_sw_config_t c = {
        .mode = mode, .inverted = inverted, .target = 3, .debounce_n = 3,
    };
    return c;
}

static she_sw_event_t feed_n(she_sw_input_t *in, bool level, int n)
{
    she_sw_event_t last = { .kind = SHE_SW_EVT_NONE, .level = false };
    for (int i = 0; i < n; i++) last = she_sw_feed(in, level);
    return last;
}

int main(void)
{
    /* ---- baseline: the first sample is never an event ------------------*/
    {
        she_sw_input_t in;
        she_sw_config_t c = cfg(SHE_SW_MOMENTARY, false); she_sw_input_init(&in, &c);
        she_sw_event_t e = she_sw_feed(&in, true);
        SHE_TEST_ASSERT_INT_EQ(e.kind, SHE_SW_EVT_NONE);
        /* ...and the held level stays silent. */
        e = feed_n(&in, true, 10);
        SHE_TEST_ASSERT_INT_EQ(e.kind, SHE_SW_EVT_NONE);
    }

    /* ---- debounce: bounce produces no event; 3 equal reads accept ------*/
    {
        she_sw_input_t in;
        she_sw_config_t c = cfg(SHE_SW_MOMENTARY, false); she_sw_input_init(&in, &c);
        (void)she_sw_feed(&in, false);            /* baseline */
        /* bounce: 1,0,1,0 — each change restarts the run */
        SHE_TEST_ASSERT_INT_EQ(she_sw_feed(&in, true).kind, SHE_SW_EVT_NONE);
        SHE_TEST_ASSERT_INT_EQ(she_sw_feed(&in, false).kind, SHE_SW_EVT_NONE);
        SHE_TEST_ASSERT_INT_EQ(she_sw_feed(&in, true).kind, SHE_SW_EVT_NONE);
        SHE_TEST_ASSERT_INT_EQ(she_sw_feed(&in, false).kind, SHE_SW_EVT_NONE);
        SHE_TEST_ASSERT_INT_EQ(she_sw_feed(&in, true).kind, SHE_SW_EVT_NONE);
        SHE_TEST_ASSERT_INT_EQ(she_sw_feed(&in, true).kind, SHE_SW_EVT_NONE);
        /* third equal read accepts the press */
        she_sw_event_t e = she_sw_feed(&in, true);
        SHE_TEST_ASSERT_INT_EQ(e.kind, SHE_SW_EVT_TOGGLE);
        /* release is ignored for momentary */
        SHE_TEST_ASSERT_INT_EQ(feed_n(&in, false, 5).kind, SHE_SW_EVT_NONE);
    }

    /* ---- held momentary: exactly one toggle -----------------------------*/
    {
        she_sw_input_t in;
        she_sw_config_t c = cfg(SHE_SW_MOMENTARY, false); she_sw_input_init(&in, &c);
        (void)she_sw_feed(&in, false);
        int toggles = 0;
        for (int i = 0; i < 20; i++) {
            if (she_sw_feed(&in, true).kind == SHE_SW_EVT_TOGGLE) toggles++;
        }
        SHE_TEST_ASSERT_INT_EQ(toggles, 1);
    }

    /* ---- momentary wrongly configured as latching: the blip signature --*/
    {
        she_sw_input_t in;
        she_sw_config_t c = cfg(SHE_SW_LATCHING, false); she_sw_input_init(&in, &c);
        (void)she_sw_feed(&in, false);                 /* baseline off */
        she_sw_event_t press = feed_n(&in, true, 3);   /* press -> SET(on) */
        SHE_TEST_ASSERT_INT_EQ(press.kind, SHE_SW_EVT_SET);
        SHE_TEST_ASSERT(press.level);
        she_sw_event_t release = feed_n(&in, false, 3); /* release -> SET(off) */
        SHE_TEST_ASSERT_INT_EQ(release.kind, SHE_SW_EVT_SET);
        SHE_TEST_ASSERT(!release.level);
        /* That on-then-off within the press duration is what FW-SW-03 flags. */
    }

    /* ---- latching is LEVEL-FOLLOW, not toggle (v1.4 correction) ---------*/
    {
        she_sw_input_t in;
        she_sw_config_t c = cfg(SHE_SW_LATCHING, false); she_sw_input_init(&in, &c);
        /* Boot with the channel ON and the rocker OFF: the switch wins. */
        she_sw_event_t boot = she_sw_boot(&in, false, true);
        SHE_TEST_ASSERT_INT_EQ(boot.kind, SHE_SW_EVT_SET);
        SHE_TEST_ASSERT(!boot.level);
        /* Flip the rocker ON: SET(on). */
        she_sw_event_t on = feed_n(&in, true, 3);
        SHE_TEST_ASSERT_INT_EQ(on.kind, SHE_SW_EVT_SET);
        SHE_TEST_ASSERT(on.level);
        /* The app turned the light OFF while the rocker is ON. Flipping the
         * rocker OFF must SET(off) — NOT toggle it back on. */
        she_sw_event_t off = feed_n(&in, false, 3);
        SHE_TEST_ASSERT_INT_EQ(off.kind, SHE_SW_EVT_SET);
        SHE_TEST_ASSERT(!off.level);
        /* A flip toward the current state is a re-sync: SET(on), no toggle. */
        she_sw_event_t resync = feed_n(&in, true, 3);
        SHE_TEST_ASSERT_INT_EQ(resync.kind, SHE_SW_EVT_SET);
        SHE_TEST_ASSERT(resync.level);
    }

    /* ---- 2-way: every accepted change is a SET; the caller applies XOR --*/
    {
        she_sw_input_t in;
        she_sw_config_t c = cfg(SHE_SW_2WAY, false); she_sw_input_init(&in, &c);
        (void)she_sw_feed(&in, false);
        SHE_TEST_ASSERT_INT_EQ(feed_n(&in, true, 3).kind, SHE_SW_EVT_SET);
        SHE_TEST_ASSERT_INT_EQ(feed_n(&in, false, 3).kind, SHE_SW_EVT_SET);
    }

    /* ---- bypass: boot observes; changes observe; never a toggle ---------*/
    {
        she_sw_input_t in;
        she_sw_config_t c = cfg(SHE_SW_BYPASS, false); she_sw_input_init(&in, &c);
        she_sw_event_t boot = she_sw_boot(&in, true, false);
        SHE_TEST_ASSERT_INT_EQ(boot.kind, SHE_SW_EVT_OBSERVE);
        SHE_TEST_ASSERT(boot.level);
        she_sw_event_t e = feed_n(&in, false, 3);
        SHE_TEST_ASSERT_INT_EQ(e.kind, SHE_SW_EVT_OBSERVE);
        SHE_TEST_ASSERT(!e.level);
        /* No TOGGLE is ever produced in bypass mode. */
        for (int i = 0; i < 6; i++) {
            she_sw_event_t x = she_sw_feed(&in, (i & 1) == 0);
            SHE_TEST_ASSERT(x.kind != SHE_SW_EVT_TOGGLE);
        }
    }

    /* ---- polarity: an active-low input is normalized before debounce ---*/
    {
        she_sw_input_t in;
        she_sw_config_t c = cfg(SHE_SW_MOMENTARY, true); she_sw_input_init(&in, &c);
        (void)she_sw_feed(&in, true);                /* raw high = logical off */
        she_sw_event_t e = feed_n(&in, false, 3);    /* raw low = logical press */
        SHE_TEST_ASSERT_INT_EQ(e.kind, SHE_SW_EVT_TOGGLE);
    }

    /* ---- disabled: never an event --------------------------------------*/
    {
        she_sw_input_t in;
        she_sw_config_t c = cfg(SHE_SW_DISABLED, false); she_sw_input_init(&in, &c);
        (void)she_sw_feed(&in, false);
        SHE_TEST_ASSERT_INT_EQ(feed_n(&in, true, 5).kind, SHE_SW_EVT_NONE);
    }

    /* ---- per-channel state contract ------------------------------------*/
    {
        /* No feedback line: the app sees the commanded state. */
        she_ch_state_t ch;
        she_ch_init(&ch, true, false, false);
        SHE_TEST_ASSERT(she_ch_reported(&ch));
        she_ch_set_cmd(&ch, false);
        SHE_TEST_ASSERT(!she_ch_reported(&ch));
        SHE_TEST_ASSERT(!ch.mismatch);
    }
    {
        /* Feedback exists: the app sees the observation, even at boot. */
        she_ch_state_t ch;
        she_ch_init(&ch, true, true, false);
        SHE_TEST_ASSERT(!she_ch_reported(&ch));
        SHE_TEST_ASSERT(!ch.mismatch);              /* waits for the window */
        she_ch_tick(&ch, 1999);
        SHE_TEST_ASSERT(!ch.mismatch);
        she_ch_tick(&ch, 1);
        SHE_TEST_ASSERT(ch.mismatch);               /* FW-SW-04 after 2 s */
    }
    {
        /* A command that the wiring does not let through: mismatch, and no
         * auto-retry (the contract only reports). */
        she_ch_state_t ch;
        she_ch_init(&ch, false, true, false);
        she_ch_set_cmd(&ch, true);                  /* app asks for ON */
        SHE_TEST_ASSERT(!she_ch_reported(&ch));     /* feedback still says OFF */
        she_ch_tick(&ch, 2000);
        SHE_TEST_ASSERT(ch.mismatch);
        /* The wall switch flips: the observation reconciles cmd and clears the
         * mismatch — the firmware never fights the physical input. */
        she_ch_set_obs(&ch, true);
        SHE_TEST_ASSERT(she_ch_reported(&ch));
        SHE_TEST_ASSERT(ch.cmd);
        SHE_TEST_ASSERT(!ch.mismatch);
    }
    {
        /* Race: a command and an observation cross; observed wins. */
        she_ch_state_t ch;
        she_ch_init(&ch, false, true, false);
        she_ch_set_cmd(&ch, true);
        she_ch_set_obs(&ch, false);                 /* wall switch holds it off */
        SHE_TEST_ASSERT(!she_ch_reported(&ch));
        SHE_TEST_ASSERT(!ch.cmd);                   /* shadow reconciled */
        SHE_TEST_ASSERT(!ch.mismatch);
    }
    {
        /* Feedback line lost (FW-SW-05): reporting degrades to commanded. */
        she_ch_state_t ch;
        she_ch_init(&ch, true, true, false);
        she_ch_obs_lost(&ch);
        SHE_TEST_ASSERT(!ch.has_obs);
        SHE_TEST_ASSERT(she_ch_reported(&ch));      /* cmd = true */
        SHE_TEST_ASSERT(!ch.mismatch);
    }
    {
        /* The settle window restarts on every command. */
        she_ch_state_t ch;
        she_ch_init(&ch, false, true, false);
        she_ch_set_cmd(&ch, true);
        she_ch_tick(&ch, 1500);
        she_ch_set_cmd(&ch, true);                  /* same command again */
        she_ch_tick(&ch, 1500);
        SHE_TEST_ASSERT(!ch.mismatch);              /* only 1.5 s since retry */
        she_ch_tick(&ch, 500);
        SHE_TEST_ASSERT(ch.mismatch);
    }

    return she_test_report();
}
