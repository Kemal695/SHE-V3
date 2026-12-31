/* =============================================================================
 * SHE V3 firmware — tests/host/test_board_desc.c
 * =============================================================================
 * Descriptor invariants on the REAL shipped profile objects (§9.1):
 *   - every profile validates (capacity, preserve disjointness, coverage,
 *     CS bits ∩ relay bits = ∅, addresses in the fingerprint);
 *   - the family table has unique ids, keys and SKUs;
 *   - the exact-set fingerprints are pairwise distinguishable (the A8/A16S
 *     subset case is the reason the probe compares SETS, not presence).
 * ==========================================================================*/

#include "she_board.h"
#include "she_test.h"

#include <string.h>

static unsigned popcount16(uint16_t v)
{
    unsigned n = 0;
    while (v) { n += (unsigned)(v & 1u); v >>= 1; }
    return n;
}

/* Build the per-bus address mask of a profile: four 32-bit words cover
 * 0x00-0x7F per bus (the scan range is 0x08-0x77). */
#define SHE_FP_WORDS 4u
static void fingerprint(const she_board_desc_t *b, uint32_t mask[SHE_MAX_I2C_BUSES][SHE_FP_WORDS])
{
    memset(mask, 0, sizeof(uint32_t) * SHE_MAX_I2C_BUSES * SHE_FP_WORDS);
    for (uint8_t d = 0; d < b->i2c_device_n; d++) {
        const she_i2c_device_t *dev = &b->i2c_devices[d];
        if (dev->bus < SHE_MAX_I2C_BUSES && dev->addr < 0x80) {
            mask[dev->bus][dev->addr >> 5] |= 1u << (dev->addr & 31u);
        }
    }
}

int main(void)
{
    uint8_t count = 0;
    const she_board_desc_t *const *table = she_board_table(&count);

    SHE_TEST_ASSERT(count >= 4);                 /* bench24, a24, a16s, a8 */
    SHE_TEST_ASSERT(table != NULL);

    /* ---- every profile validates ----------------------------------------*/
    for (uint8_t i = 0; i < count; i++) {
        char err[128];
        const she_board_desc_t *b = table[i];
        bool ok = she_board_desc_validate(b, err, sizeof(err));
        if (!ok) printf("  %s: %s\n", b->key, err);
        SHE_TEST_ASSERT(ok);
    }

    /* ---- unique ids, keys, SKUs -----------------------------------------*/
    for (uint8_t i = 0; i < count; i++) {
        for (uint8_t j = (uint8_t)(i + 1); j < count; j++) {
            SHE_TEST_ASSERT(table[i]->profile_id != table[j]->profile_id);
            SHE_TEST_ASSERT(strcmp(table[i]->key, table[j]->key) != 0);
            /* SKUs are NOT unique across profiles: the bench unit and the
             * vendor A24 both carry the factory SKU SHE-R24 (the unit was
             * provisioned before its identity was resolved). The label check
             * is therefore coarse by design; the exact-set probe is the
             * discriminator, and the fingerprint test below proves the two
             * profiles are distinguishable. */
        }
    }

    /* ---- lookups --------------------------------------------------------*/
    SHE_TEST_ASSERT(she_board_by_id(SHE_PROF_BENCH24) != NULL);
    SHE_TEST_ASSERT(she_board_by_key("a24") != NULL);
    SHE_TEST_ASSERT(she_board_by_key("nope") == NULL);
    SHE_TEST_ASSERT(she_board_by_sku("SHE-A16S") != NULL);
    SHE_TEST_ASSERT(she_board_by_sku("SHE-NOPE") == NULL);
    SHE_TEST_ASSERT(she_board_by_key(NULL) == NULL);

    /* ---- the A24 16-bit capacity and CS guard (review R1/B5c) ----------*/
    const she_board_desc_t *a24 = she_board_by_key("a24");
    SHE_TEST_ASSERT(a24 != NULL);
    SHE_TEST_ASSERT_INT_EQ(a24->relay_count, 24);
    SHE_TEST_ASSERT_INT_EQ(a24->out_chip_n, 2);
    SHE_TEST_ASSERT_INT_EQ(a24->out_chip_n > 0 ? popcount16(a24->out_chips[0].relay_slots) : 0, 12);
    SHE_TEST_ASSERT_INT_EQ(a24->out_chip_n > 0 ? popcount16(a24->out_chips[1].relay_slots) : 0, 12);
    SHE_TEST_ASSERT((a24->out_chips[0].relay_slots & a24->out_chips[0].preserve_mask) == 0);
    SHE_TEST_ASSERT((a24->out_chips[0].preserve_mask & 0xE000u) == 0xE000u);
    SHE_TEST_ASSERT_INT_EQ(a24->thermo_count, 3);
    for (uint8_t t = 0; t < a24->thermo_count; t++) {
        const she_thermo_cs_t *cs = &a24->thermo[t].cs;
        SHE_TEST_ASSERT(cs->kind == SHE_CS_EXPANDER);
        SHE_TEST_ASSERT(cs->exp.bit >= 13 && cs->exp.bit <= 15);
        /* CS bits must sit in the preserve mask of the chip they live on. */
        SHE_TEST_ASSERT((a24->out_chips[0].preserve_mask & (1u << cs->exp.bit)) != 0);
        /* ...and must NOT be relay bits (the R1 collision). */
        SHE_TEST_ASSERT((a24->out_chips[0].relay_slots & (1u << cs->exp.bit)) == 0);
    }

    /* ---- relay coverage is exact on every profile -----------------------*/
    for (uint8_t i = 0; i < count; i++) {
        const she_board_desc_t *b = table[i];
        unsigned covered = 0;
        for (uint8_t c = 0; c < b->out_chip_n; c++) {
            covered += popcount16(b->out_chips[c].relay_slots);
        }
        if (b->out_chip_n > 0) {
            SHE_TEST_ASSERT_INT_EQ(covered, b->relay_count);
        }
    }

    /* ---- fingerprint uniqueness per bus ---------------------------------*/
    /* The A8's {0x22,0x24} is a SUBSET of the A16S's {0x22,0x23,0x24,0x25} on
     * the same pins; the full sets still differ, which is what the exact-set
     * probe needs. Assert pairwise set inequality on bus 0. */
    for (uint8_t i = 0; i < count; i++) {
        for (uint8_t j = (uint8_t)(i + 1); j < count; j++) {
            uint32_t mi[SHE_MAX_I2C_BUSES][SHE_FP_WORDS];
            uint32_t mj[SHE_MAX_I2C_BUSES][SHE_FP_WORDS];
            fingerprint(table[i], mi);
            fingerprint(table[j], mj);
            bool differ = false;
            for (uint8_t bus = 0; bus < SHE_MAX_I2C_BUSES && !differ; bus++) {
                for (uint8_t w = 0; w < SHE_FP_WORDS; w++) {
                    if (mi[bus][w] != mj[bus][w]) { differ = true; break; }
                }
            }
            if (!differ) {
                printf("  profiles %s and %s share a fingerprint\n",
                       table[i]->key, table[j]->key);
            }
            SHE_TEST_ASSERT(differ);
        }
    }

    /* ---- the subset case, stated explicitly -----------------------------*/
    {
        const she_board_desc_t *a8 = she_board_by_key("kc868a8");
        const she_board_desc_t *a16s = she_board_by_key("a16s");
        SHE_TEST_ASSERT(a8 != NULL && a16s != NULL);
        uint32_t m8[SHE_MAX_I2C_BUSES][SHE_FP_WORDS];
        uint32_t m16[SHE_MAX_I2C_BUSES][SHE_FP_WORDS];
        fingerprint(a8, m8);
        fingerprint(a16s, m16);
        bool subset = true, equal = true;
        for (uint8_t w = 0; w < SHE_FP_WORDS; w++) {
            if ((m8[0][w] & m16[0][w]) != m8[0][w]) subset = false;
            if (m8[0][w] != m16[0][w]) equal = false;
        }
        SHE_TEST_ASSERT(subset);   /* subset ... */
        SHE_TEST_ASSERT(!equal);   /* ... but not equal */
    }

    /* ---- bench24 specifics (the measured map) ---------------------------*/
    {
        const she_board_desc_t *b = she_board_by_key("bench24");
        SHE_TEST_ASSERT(b != NULL);
        SHE_TEST_ASSERT_INT_EQ(b->relay_count, 24);
        SHE_TEST_ASSERT_INT_EQ(b->out_chip_n, 3);
        SHE_TEST_ASSERT_INT_EQ(b->in_chip_n, 4);
        SHE_TEST_ASSERT_INT_EQ(b->switch_count, 16);
        /* The middle bank is 0x26, NOT 0x25 — do not tidy it. */
        SHE_TEST_ASSERT_INT_EQ(b->out_chips[1].addr, 0x26);
        SHE_TEST_ASSERT_INT_EQ(b->out_chips[2].addr, 0x25);
        /* Lights are NOT contiguous: ch 0-7 + 16-23. */
        SHE_TEST_ASSERT_INT_EQ(b->group_lights, 0x00FF00FFu);
        SHE_TEST_ASSERT_INT_EQ(b->group_sockets, 0x0000FF00u);
        /* DS3231 is part of the bus-1 fingerprint. */
        bool has_rtc = false;
        for (uint8_t d = 0; d < b->i2c_device_n; d++) {
            if (b->i2c_devices[d].bus == 1 && b->i2c_devices[d].addr == 0x68) has_rtc = true;
        }
        SHE_TEST_ASSERT(has_rtc);
    }

    return she_test_report();
}
