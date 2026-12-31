/* =============================================================================
 * SHE V3 firmware — tests/host/test_max31855_decode.c
 * =============================================================================
 * §9.1 frame vectors: +25.00, -10.25, 0.00, +1372.00 (K ITS-90 max), -200.00
 * and +1350.00 (module limits); cold junction; D0 open / D1 short_gnd /
 * D2 short_vcc; three-strike counter; open-circuit latching.
 * ==========================================================================*/

#include "max31855_decode.h"
#include "she_test.h"

#include <math.h>

/* Assemble a 32-bit frame from temperature, cold junction, fault bits. */
static uint32_t make_frame(int32_t tc_quarter_c, int32_t cj_sixteenth_c,
                           uint32_t fault_bits)
{
    uint32_t tc = ((uint32_t)tc_quarter_c & 0x3FFFu) << 18;
    uint32_t cj = ((uint32_t)cj_sixteenth_c & 0x0FFFu) << 4;
    uint32_t fault_flag = fault_bits ? (1u << 16) : 0u;
    return tc | fault_flag | cj | (fault_bits & 0x7u);
}

static void assert_close(float a, float b)
{
    SHE_TEST_ASSERT(fabsf(a - b) < 0.001f);
}

int main(void)
{
    /* ---- temperature vectors (§9.1) ------------------------------------- */
    const struct { int32_t quarter; float expected; } vec[] = {
        {  100,   25.00f },   /* +25.00 °C */
        {  -41,  -10.25f },   /* -10.25 °C */
        {    0,    0.00f },   /* 0.00 °C */
        { 5488, 1372.00f },   /* +1372.00 °C — K-type ITS-90 upper limit */
        { -800, -200.00f },   /* -200.00 °C — module lower limit */
        { 5400, 1350.00f },   /* +1350.00 °C — module upper limit */
    };
    for (unsigned i = 0; i < sizeof(vec) / sizeof(vec[0]); i++) {
        she_th_frame_t f = she_th_decode(make_frame(vec[i].quarter, 0, 0));
        SHE_TEST_ASSERT_INT_EQ(f.fault, SHE_TH_FAULT_NONE);
        SHE_TEST_ASSERT(!f.fault_flag);
        assert_close(f.temp_c, vec[i].expected);
    }

    /* ---- cold-junction decode ------------------------------------------- */
    {
        she_th_frame_t f = she_th_decode(make_frame(100, 25 * 16, 0));
        assert_close(f.cj_c, 25.0f);
        assert_close(f.temp_c, 25.0f);
        she_th_frame_t neg = she_th_decode(make_frame(0, -64, 0)); /* -4.00 °C */
        assert_close(neg.cj_c, -4.0f);
    }

    /* ---- fault bits: D0 open, D1 short_gnd, D2 short_vcc (B4b) ---------- */
    {
        she_th_frame_t open = she_th_decode(make_frame(0, 0, 1u << 0));
        SHE_TEST_ASSERT(open.fault_flag);
        SHE_TEST_ASSERT_INT_EQ(open.fault, SHE_TH_FAULT_OPEN);
        SHE_TEST_ASSERT_STR_EQ(she_th_fault_str(open.fault), "open");

        she_th_frame_t gnd = she_th_decode(make_frame(0, 0, 1u << 1));
        SHE_TEST_ASSERT_INT_EQ(gnd.fault, SHE_TH_FAULT_SHORT_GND);
        SHE_TEST_ASSERT_STR_EQ(she_th_fault_str(gnd.fault), "short_gnd");

        she_th_frame_t vcc = she_th_decode(make_frame(0, 0, 1u << 2));
        SHE_TEST_ASSERT_INT_EQ(vcc.fault, SHE_TH_FAULT_SHORT_VCC);
        SHE_TEST_ASSERT_STR_EQ(she_th_fault_str(vcc.fault), "short_vcc");

        she_th_frame_t gen = she_th_decode(make_frame(0, 0, 1u << 16));
        SHE_TEST_ASSERT(gen.fault_flag);
        SHE_TEST_ASSERT_INT_EQ(gen.fault, SHE_TH_FAULT_GENERIC);
        SHE_TEST_ASSERT_STR_EQ(she_th_fault_str(gen.fault), "fault");

        SHE_TEST_ASSERT_STR_EQ(she_th_fault_str(SHE_TH_FAULT_NONE), "");
    }

    /* ---- three-strike persistence + self-clear on repair ---------------- */
    {
        she_th_state_t st;
        she_th_state_init(&st);
        SHE_TEST_ASSERT_INT_EQ(st.fault_streak, 0);
        SHE_TEST_ASSERT(!st.persistent);

        she_th_frame_t ok = she_th_decode(make_frame(100, 0, 0));
        SHE_TEST_ASSERT(!she_th_feed(&st, &ok));
        SHE_TEST_ASSERT_INT_EQ(st.fault_streak, 0);

        she_th_frame_t open = she_th_decode(make_frame(0, 0, 1u << 0));
        SHE_TEST_ASSERT(!she_th_feed(&st, &open)); /* strike 1 */
        SHE_TEST_ASSERT_INT_EQ(st.fault_streak, 1);
        SHE_TEST_ASSERT(!st.persistent);
        SHE_TEST_ASSERT(!she_th_feed(&st, &open)); /* strike 2 */
        SHE_TEST_ASSERT_INT_EQ(st.fault_streak, 2);
        SHE_TEST_ASSERT(!st.persistent);
        SHE_TEST_ASSERT(she_th_feed(&st, &open));  /* strike 3 -> FW-TH-03 */
        SHE_TEST_ASSERT_INT_EQ(st.fault_streak, 3);
        SHE_TEST_ASSERT(st.persistent);
        SHE_TEST_ASSERT_INT_EQ(st.latched_open, SHE_TH_FAULT_OPEN);

        /* Keeps polling, self-clears on repair. */
        SHE_TEST_ASSERT(!she_th_feed(&st, &ok));
        SHE_TEST_ASSERT_INT_EQ(st.fault_streak, 0);
        SHE_TEST_ASSERT(!st.persistent);
        SHE_TEST_ASSERT_INT_EQ(st.latched_open, SHE_TH_FAULT_NONE);
    }

    /* ---- short fault does not latch open -------------------------------- */
    {
        she_th_state_t st;
        she_th_state_init(&st);
        she_th_frame_t gnd = she_th_decode(make_frame(0, 0, 1u << 1));
        SHE_TEST_ASSERT(!she_th_feed(&st, &gnd));
        SHE_TEST_ASSERT(!she_th_feed(&st, &gnd));
        SHE_TEST_ASSERT(she_th_feed(&st, &gnd));
        SHE_TEST_ASSERT(st.persistent);
        SHE_TEST_ASSERT_INT_EQ(st.latched_open, SHE_TH_FAULT_NONE);
    }

    /* ---- streak saturates (no uint8 wrap) ------------------------------- */
    {
        she_th_state_t st;
        she_th_state_init(&st);
        she_th_frame_t vcc = she_th_decode(make_frame(0, 0, 1u << 2));
        for (int i = 0; i < 300; i++) (void)she_th_feed(&st, &vcc);
        SHE_TEST_ASSERT_INT_EQ(st.fault_streak, 255);
        SHE_TEST_ASSERT(st.persistent);
    }

    return she_test_report();
}
