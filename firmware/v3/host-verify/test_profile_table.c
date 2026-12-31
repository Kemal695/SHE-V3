/* =============================================================================
 * SHE V3 firmware — tests/host/test_profile_table.c
 * =============================================================================
 * Resolver precedence and exact-set probe, on the real shipped table (§9.1):
 *   - factory value -> OK; diagnostics-set override beats factory (X1);
 *   - unknown override -> UNKNOWN_KEY (never a silent fallback);
 *   - no provisioning -> UNPROVISIONED (FW-BR-04), and no scan is performed;
 *   - label mismatch -> LABEL_MISMATCH (FW-BR-01);
 *   - probe: exact set passes; expected-absent fails; unexpected-present fails;
 *     the A8/A16S subset case fails in BOTH directions;
 *   - a probe callback error propagates.
 * ==========================================================================*/

#include "she_board.h"
#include "she_test.h"

#include <string.h>

/* ---- fake bus probe ------------------------------------------------------*/
typedef struct {
    uint32_t present[SHE_PROBE_MAX_BUSES][4];   /* 4 x 32-bit words = 0x00-0x7F */
    int      fail_bus;
    int      calls;
} fake_bus_t;

static void fake_add(fake_bus_t *fb, uint8_t bus, uint8_t addr)
{
    fb->present[bus][addr >> 5] |= 1u << (addr & 31u);
}

static void fake_del(fake_bus_t *fb, uint8_t bus, uint8_t addr)
{
    fb->present[bus][addr >> 5] &= ~(1u << (addr & 31u));
}

static int fake_probe(void *ctx, uint8_t bus, uint8_t addr, bool *present)
{
    fake_bus_t *fb = (fake_bus_t *)ctx;
    fb->calls++;
    if (bus >= SHE_PROBE_MAX_BUSES) return -1;
    if (fb->fail_bus >= 0 && bus == (uint8_t)fb->fail_bus) return -2;
    *present = (fb->present[bus][addr >> 5] >> (addr & 31u)) & 1u;
    return 0;
}

static void fake_from_profile(fake_bus_t *fb, const she_board_desc_t *b)
{
    memset(fb, 0, sizeof(*fb));
    fb->fail_bus = -1;
    for (uint8_t d = 0; d < b->i2c_device_n; d++) {
        fake_add(fb, b->i2c_devices[d].bus, b->i2c_devices[d].addr);
    }
}

int main(void)
{
    /* ---- resolution precedence ------------------------------------------*/
    {
        she_resolve_input_t in = {
            .factory_sku = "SHE-R24",
            .factory_profile = "bench24",
            .user_profile = NULL,
        };
        she_resolve_report_t r;
        SHE_TEST_ASSERT_INT_EQ(she_board_resolve(&in, &r), SHE_RESOLVE_OK);
        SHE_TEST_ASSERT(r.profile != NULL);
        SHE_TEST_ASSERT_STR_EQ(r.profile->key, "bench24");
    }
    {
        /* A diagnostics-set user override beats the factory value (X1). */
        she_resolve_input_t in = {
            .factory_sku = "SHE-R24",
            .factory_profile = "bench24",
            .user_profile = "a24",
        };
        she_resolve_report_t r;
        SHE_TEST_ASSERT_INT_EQ(she_board_resolve(&in, &r), SHE_RESOLVE_OK);
        SHE_TEST_ASSERT_STR_EQ(r.profile->key, "a24");
    }
    {
        /* An unknown override dies loudly; it never falls back to factory. */
        she_resolve_input_t in = {
            .factory_sku = "SHE-R24",
            .factory_profile = "bench24",
            .user_profile = "not-a-profile",
        };
        she_resolve_report_t r;
        SHE_TEST_ASSERT_INT_EQ(she_board_resolve(&in, &r), SHE_RESOLVE_UNKNOWN_KEY);
        SHE_TEST_ASSERT(r.profile == NULL);
        SHE_TEST_ASSERT(strlen(r.reason) > 0);
    }
    {
        /* Unprovisioned: loud refusal, never a guess. */
        she_resolve_input_t in = { 0 };
        she_resolve_report_t r;
        SHE_TEST_ASSERT_INT_EQ(she_board_resolve(&in, &r), SHE_RESOLVE_UNPROVISIONED);
        SHE_TEST_ASSERT(r.profile == NULL);
        SHE_TEST_ASSERT(strstr(r.reason, "FW-BR-04") != NULL);
    }
    {
        /* Label mismatch: the profile is right, the factory SKU is not. */
        she_resolve_input_t in = {
            .factory_sku = "SHE-A16S",
            .factory_profile = "bench24",
        };
        she_resolve_report_t r;
        SHE_TEST_ASSERT_INT_EQ(she_board_resolve(&in, &r), SHE_RESOLVE_LABEL_MISMATCH);
        SHE_TEST_ASSERT(r.profile == NULL);
        SHE_TEST_ASSERT(strstr(r.reason, "FW-BR-01") != NULL);
    }
    {
        /* A missing label is not a pass. */
        she_resolve_input_t in = {
            .factory_sku = "",
            .factory_profile = "bench24",
        };
        she_resolve_report_t r;
        SHE_TEST_ASSERT_INT_EQ(she_board_resolve(&in, &r), SHE_RESOLVE_LABEL_MISMATCH);
    }
    {
        /* NULL input is refused, not crashed on. */
        she_resolve_report_t r;
        SHE_TEST_ASSERT_INT_EQ(she_board_resolve(NULL, &r), SHE_RESOLVE_UNPROVISIONED);
    }

    /* ---- exact-set probe ------------------------------------------------*/
    const she_board_desc_t *bench = she_board_by_key("bench24");
    const she_board_desc_t *a8    = she_board_by_key("kc868a8");
    const she_board_desc_t *a16s  = she_board_by_key("a16s");
    SHE_TEST_ASSERT(bench && a8 && a16s);

    {
        /* The exact expected set passes on every bus. */
        fake_bus_t fb;
        fake_from_profile(&fb, bench);
        she_probe_report_t rep;
        SHE_TEST_ASSERT_INT_EQ(she_board_probe(bench, fake_probe, &fb, &rep), 0);
        SHE_TEST_ASSERT(rep.exact);
        SHE_TEST_ASSERT_INT_EQ(rep.bus_n, 2);
        SHE_TEST_ASSERT_INT_EQ(rep.bus[0].missing_n, 0);
        SHE_TEST_ASSERT_INT_EQ(rep.bus[0].unexpected_n, 0);
        SHE_TEST_ASSERT_INT_EQ(rep.bus[1].missing_n, 0);
        SHE_TEST_ASSERT_INT_EQ(rep.bus[1].unexpected_n, 0);
    }
    {
        /* An OPTIONAL device absent (input expander on bus 1) degrades the
         * feature but does NOT refuse the board: the outputs keep working
         * (§4.4 step 6, §5.8). */
        fake_bus_t fb;
        fake_from_profile(&fb, bench);
        fake_del(&fb, 1, 0x21);
        she_probe_report_t rep;
        SHE_TEST_ASSERT_INT_EQ(she_board_probe(bench, fake_probe, &fb, &rep), 0);
        SHE_TEST_ASSERT(rep.exact);
        SHE_TEST_ASSERT(rep.degraded);
        SHE_TEST_ASSERT_INT_EQ(rep.bus[1].missing_n, 0);
        SHE_TEST_ASSERT_INT_EQ(rep.bus[1].missing_optional_n, 1);
        SHE_TEST_ASSERT_INT_EQ(rep.bus[1].missing_optional[0], 0x21);
    }
    {
        /* A REQUIRED device absent (output chip) refuses the board. */
        fake_bus_t fb;
        fake_from_profile(&fb, bench);
        fake_del(&fb, 0, 0x24);
        she_probe_report_t rep;
        SHE_TEST_ASSERT_INT_EQ(she_board_probe(bench, fake_probe, &fb, &rep), 0);
        SHE_TEST_ASSERT(!rep.exact);
        SHE_TEST_ASSERT_INT_EQ(rep.bus[0].missing_n, 1);
        SHE_TEST_ASSERT_INT_EQ(rep.bus[0].missing[0], 0x24);
    }
    {
        /* The RTC absent: degraded, outputs unaffected. */
        fake_bus_t fb;
        fake_from_profile(&fb, bench);
        fake_del(&fb, 1, 0x68);
        she_probe_report_t rep;
        SHE_TEST_ASSERT_INT_EQ(she_board_probe(bench, fake_probe, &fb, &rep), 0);
        SHE_TEST_ASSERT(rep.exact);
        SHE_TEST_ASSERT(rep.degraded);
        SHE_TEST_ASSERT_INT_EQ(rep.bus[1].missing_optional[0], 0x68);
    }
    {
        /* Unexpected-present fails: an extra device on bus 0. */
        fake_bus_t fb;
        fake_from_profile(&fb, bench);
        fake_add(&fb, 0, 0x20);
        she_probe_report_t rep;
        SHE_TEST_ASSERT_INT_EQ(she_board_probe(bench, fake_probe, &fb, &rep), 0);
        SHE_TEST_ASSERT(!rep.exact);
        SHE_TEST_ASSERT_INT_EQ(rep.bus[0].unexpected_n, 1);
        SHE_TEST_ASSERT_INT_EQ(rep.bus[0].unexpected[0], 0x20);
    }
    {
        /* The subset case, direction 1: an A16S board provisioned as an A8.
         * The A8 profile expects {0x22,0x24}; the board also answers 0x23 and
         * 0x25, so the probe sees UNEXPECTED devices and refuses. */
        fake_bus_t fb;
        fake_from_profile(&fb, a16s);
        she_probe_report_t rep;
        SHE_TEST_ASSERT_INT_EQ(she_board_probe(a8, fake_probe, &fb, &rep), 0);
        SHE_TEST_ASSERT(!rep.exact);
        SHE_TEST_ASSERT_INT_EQ(rep.bus[0].unexpected_n, 2);
    }
    {
        /* The subset case, direction 2: a broken A16S missing exactly 0x23 and
         * 0x25 would read like an A8 — but the A16S profile expects them, so
         * the probe sees MISSING devices and refuses. */
        fake_bus_t fb;
        fake_from_profile(&fb, a8);          /* only the A8 devices answer */
        she_probe_report_t rep;
        SHE_TEST_ASSERT_INT_EQ(she_board_probe(a16s, fake_probe, &fb, &rep), 0);
        SHE_TEST_ASSERT(!rep.exact);
        SHE_TEST_ASSERT_INT_EQ(rep.bus[0].missing_n, 1);          /* 0x25 output */
        SHE_TEST_ASSERT_INT_EQ(rep.bus[0].missing_optional_n, 1); /* 0x23 input */
    }
    {
        /* A probe callback error propagates; the caller treats it as a refusal. */
        fake_bus_t fb;
        fake_from_profile(&fb, bench);
        fb.fail_bus = 1;
        she_probe_report_t rep;
        SHE_TEST_ASSERT_INT_EQ(she_board_probe(bench, fake_probe, &fb, &rep), -2);
    }
    {
        /* The probe never scans a bus the profile does not declare. */
        fake_bus_t fb;
        fake_from_profile(&fb, bench);
        she_probe_report_t rep;
        fb.calls = 0;
        SHE_TEST_ASSERT_INT_EQ(she_board_probe(bench, fake_probe, &fb, &rep), 0);
        /* 2 buses x (0x77-0x08+1) = 2 x 112 = 224 probes. */
        SHE_TEST_ASSERT_INT_EQ(fb.calls, 224);
    }

    /* ---- resolved-profile setter/getter ---------------------------------*/
    {
        she_board_set_resolved(NULL);
        SHE_TEST_ASSERT(she_board_get() == NULL);
        she_board_set_resolved(bench);
        SHE_TEST_ASSERT(she_board_get() == bench);
        she_board_set_resolved(NULL);
    }

    return she_test_report();
}
