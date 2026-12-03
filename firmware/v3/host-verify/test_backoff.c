/* =============================================================================
 * SHE V3 — host-verify/test_backoff.c  (FW-07 battery)
 * =============================================================================
 * Compiles firmware/v3/main/auth_backoff.c VERBATIM (the module is pure C99 —
 * that is enforced by this harness: any ESP include breaks this build) and
 * asserts the backoff policy end to end. Run by run.sh step 4 in CI.
 * ==========================================================================*/
#include <stdio.h>
#include "auth_backoff.h"

static int g_fail = 0;

#define CHECK(cond) do { \
    if (!(cond)) { printf("  FAIL line %d: %s\n", __LINE__, #cond); g_fail++; } \
} while (0)

/* Policy constants are intentionally duplicated here: the harness asserts the
 * behavior, and if firmware/v3/main/auth_backoff.c changes its constants this
 * battery must be re-tuned in the same commit — that is the tripwire. */
#define W 60u
#define LIM 5u
#define BASE 30u
#define MAXL 3600u
#define TBL 8u

int main(void) {
    printf("== 1. below limit: 4 failures do not lock ==\n");
    {
        uint32_t ip = 0x0A000001; /* 10.0.0.1 */
        for (uint32_t t = 0; t < LIM - 1; t++) auth_backoff_fail(ip, t);
        CHECK(!auth_backoff_locked(ip, 10));
        CHECK(auth_backoff_retry_after(ip, 10) == 0);
    }

    printf("== 2. the LIM-th failure locks; lock lasts exactly BASE ==\n");
    {
        uint32_t ip = 0x0A000002;
        /* fails at t=0..4; the 5th (t=4) triggers lock_until = 4 + BASE = 34 */
        for (uint32_t t = 0; t < LIM; t++) auth_backoff_fail(ip, t);
        CHECK(auth_backoff_retry_after(ip, 4) == BASE);
        CHECK(auth_backoff_locked(ip, 5));
        CHECK(auth_backoff_locked(ip, 33));        /* locked through t=33 */
        CHECK(!auth_backoff_locked(ip, 34));       /* expired exactly at 34 */
        CHECK(auth_backoff_retry_after(ip, 34) == 0);
    }

    printf("== 3. escalation: bursts double, clamp at MAXL, no overflow ==\n");
    {
        uint32_t ip = 0x0A000003;
        uint32_t t = 0;
        for (int burst = 1; burst <= 12; burst++) {
            for (uint32_t i = 0; i < LIM; i++, t++) auth_backoff_fail(ip, t);
            uint32_t want = (1u << (burst - 1)) * BASE;
            if (want > MAXL) want = MAXL;
            CHECK(auth_backoff_retry_after(ip, t - 1) == want);
            CHECK(auth_backoff_locked(ip, t));     /* locked right after trigger */
            t += auth_backoff_retry_after(ip, t - 1);  /* wait out the lock */
            CHECK(!auth_backoff_locked(ip, t));    /* expired exactly */
        }
    }

    printf("== 4. failures age out: fresh start after a quiet window ==\n");
    {
        uint32_t ip = 0x0A000004;
        for (uint32_t t = 0; t < LIM - 1; t++) auth_backoff_fail(ip, t);
        auth_backoff_fail(ip, W + 10);          /* old failures expired */
        CHECK(!auth_backoff_locked(ip, W + 10)); /* only 1 fresh failure */
        auth_backoff_fail(ip, W + 11);
        CHECK(!auth_backoff_locked(ip, W + 11)); /* 2 fresh < LIM */
    }

    printf("== 5. success clears state completely ==\n");
    {
        uint32_t ip = 0x0A000005;
        for (uint32_t t = 0; t < LIM - 1; t++) auth_backoff_fail(ip, t);
        auth_backoff_clear(ip, 10);
        /* needs a full LIM fresh failures to lock again */
        for (uint32_t t = 10; t < 10 + LIM - 1; t++) auth_backoff_fail(ip, t);
        CHECK(!auth_backoff_locked(ip, 10 + LIM - 1));
        /* and a locked source that succeeds is unlocked immediately */
        uint32_t ip2 = 0x0A000051;
        for (uint32_t t = 0; t < LIM; t++) auth_backoff_fail(ip2, t);
        CHECK(auth_backoff_locked(ip2, 5));
        auth_backoff_clear(ip2, 6);
        CHECK(!auth_backoff_locked(ip2, 6));
        CHECK(auth_backoff_retry_after(ip2, 6) == 0);
    }

    printf("== 6. sources are independent (no cross-poisoning) ==\n");
    {
        uint32_t a = 0x0A0000A1, b = 0x0A0000A2;
        for (uint32_t t = 0; t < LIM; t++) auth_backoff_fail(a, t);
        CHECK(auth_backoff_locked(a, 5));
        CHECK(!auth_backoff_locked(b, 5));
        auth_backoff_fail(b, 5);
        CHECK(!auth_backoff_locked(b, 6));
    }

    printf("== 7. table eviction: TBL+1 sources, oldest state forgotten ==\n");
    {
        uint32_t first = 0x0A00FF01;
        for (uint32_t t = 0; t < LIM - 1; t++) auth_backoff_fail(first, t);
        /* fill the remaining TBL-1 slots, each source newer than the last */
        for (uint32_t i = 1; i <= TBL - 1; i++) {
            auth_backoff_fail(0x0A00FF01 + i, 100 + i);
            auth_backoff_fail(0x0A00FF01 + i, 101 + i);
        }
        /* one more source forces eviction of the least-recently-seen */
        auth_backoff_fail(0x0A00FF99, 400);
        CHECK(!auth_backoff_locked(first, 401));
        /* evicted = fresh state, not poisoned state: first needs LIM fails again */
        for (uint32_t t = 401; t < 401 + LIM - 1; t++) auth_backoff_fail(first, t);
        CHECK(!auth_backoff_locked(first, 401 + LIM - 1));
    }

    printf("== 8. zero IP (unknown source) is never tracked ==\n");
    {
        CHECK(!auth_backoff_locked(0, 0));
        for (uint32_t t = 0; t < LIM + 10; t++) auth_backoff_fail(0, t);
        CHECK(!auth_backoff_locked(0, LIM + 10));
        CHECK(auth_backoff_retry_after(0, LIM + 10) == 0);
    }

    printf("== 9. retry_after shrinks by 1 per second while locked ==\n");
    {
        uint32_t ip = 0x0A000009;
        for (uint32_t t = 0; t < LIM; t++) auth_backoff_fail(ip, t);
        uint32_t prev = auth_backoff_retry_after(ip, 4);
        CHECK(prev == BASE);
        for (uint32_t t = 5; t < 4 + BASE; t++) {
            uint32_t cur = auth_backoff_retry_after(ip, t);
            CHECK(cur == prev - 1);
            prev = cur;
        }
        CHECK(auth_backoff_retry_after(ip, 4 + BASE) == 0);
    }

    if (g_fail == 0) {
        printf("ALL BACKOFF TESTS PASSED\n");
        return 0;
    }
    printf("%d CHECK(s) FAILED\n", g_fail);
    return 1;
}
