/* =============================================================================
 * SHE V3 firmware — auth_backoff.c
 * =============================================================================
 * FW-07 (P2): per-source 401 backoff. See auth_backoff.h for the threat model.
 *
 * HOST-VERIFIABLE (QUA-02 pattern, as run for FW-04/FW-08 in Wave 13): this
 * file has ZERO ESP-IDF dependencies — plain C99 over stdint/stdbool/string,
 * with time handed in as a parameter by the caller (local_ctrl.c/local_ext.c
 * use esp_timer seconds, which is monotonic and needs no SNTP sync). The
 * firmware/v3/host-verify harness compiles THIS FILE VERBATIM and runs the
 * assertion battery in test_backoff.c. If you need an ESP include here, the
 * harness breaks on purpose — keep the module pure.
 *
 * Threading: every caller gate runs inside the single httpd server task
 * (one server instance is started per boot, see start_https_server()), so no
 * lock is needed. Do NOT call these functions from another task without
 * adding one.
 * ==========================================================================*/
#include "auth_backoff.h"
#include <string.h>

/* ---- Policy constants ----------------------------------------------------- */
/* Window 60 s / limit 5: an app that polls every 20 s and gets auth-failing
 * responses never trips this (its failures are at most one per poll and a
 * successful poll resets the count); a 6-digit PoP brute force at, say, 50
 * tries/s gets exactly 5 guesses per minute worst-case — the search space
 * stays infeasible (1e6 / 5 minutes ≈ 2e4 min ≈ 14 days for full coverage,
 * with escalating locks pushing that far beyond practical interest). */
#define AB_WINDOW_S   60u    /* sliding window for failure counting        */
#define AB_LIMIT      5u     /* failures within the window trigger a lock  */
#define AB_BASE_S     30u    /* first lock duration                        */
#define AB_MAX_S      3600u  /* escalation cap — one hour, not forever     */
#define AB_TABLE_SZ   8u     /* LAN: one phone + attacker + spare          */

typedef struct {
    uint32_t ip;
    uint32_t window_start; /* start of the current failure-counting window */
    uint32_t fails;        /* failures counted inside the current window   */
    uint32_t burst;        /* completed lockouts — drives the escalation   */
    uint32_t lock_until;   /* 0 = never locked                             */
    uint32_t last_seen;    /* eviction recency                             */
} ab_entry_t;

static ab_entry_t s_table[AB_TABLE_SZ];

/* ---- Internals ------------------------------------------------------------ */

static ab_entry_t *ab_find(uint32_t ip) {
    for (unsigned i = 0; i < AB_TABLE_SZ; i++) {
        if (s_table[i].ip == ip) return &s_table[i];
    }
    return NULL;
}

/* Take an empty or least-recently-seen slot (linear scan is fine at size 8). */
static ab_entry_t *ab_alloc(uint32_t ip) {
    ab_entry_t *empty = NULL;
    ab_entry_t *lru = &s_table[0];
    for (unsigned i = 0; i < AB_TABLE_SZ; i++) {
        if (s_table[i].ip == 0 && !empty) empty = &s_table[i];  /* 0 is never a real key */
        if (s_table[i].last_seen < lru->last_seen) lru = &s_table[i];
    }
    ab_entry_t *slot = empty ? empty : lru;
    memset(slot, 0, sizeof(*slot));
    slot->ip = ip;   /* ALWAYS stamp the key — the empty-slot fast path must too */
    return slot;
}

/* Lock duration for the burst the source just triggered: base × 2^(burst−1),
 * clamped to AB_MAX_S. burst-1 shift is bounded so an attacker cannot make
 * the shift count explode. */
static uint32_t ab_lock_duration(uint32_t burst) {
    uint32_t dur = AB_BASE_S;
    for (uint32_t i = 1; i < burst && dur < AB_MAX_S; i++) {
        dur *= 2;
    }
    return dur > AB_MAX_S ? AB_MAX_S : dur;
}

/* ---- Public API ----------------------------------------------------------- */

void auth_backoff_fail(uint32_t src_ip, uint32_t now_s) {
    if (src_ip == 0) return;                    /* 0 reserved as "unknown"     */
    ab_entry_t *e = ab_find(src_ip);
    if (!e) e = ab_alloc(src_ip);
    e->last_seen = now_s;

    /* Expire the window: old failures no longer count. */
    if (now_s - e->window_start >= AB_WINDOW_S) {
        e->window_start = now_s;
        e->fails = 0;
    }
    e->fails++;

    if (e->fails >= AB_LIMIT && e->lock_until < now_s) {
        e->burst++;
        uint32_t dur = ab_lock_duration(e->burst);
        e->lock_until = now_s + dur;
        e->window_start = now_s;
        e->fails = 0;                           /* the lock itself is the window */
    }
}

void auth_backoff_clear(uint32_t src_ip, uint32_t now_s) {
    ab_entry_t *e = ab_find(src_ip);
    if (!e) return;
    memset(e, 0, sizeof(*e));                   /* full reset on genuine success */
    (void)now_s;
}

bool auth_backoff_locked(uint32_t src_ip, uint32_t now_s) {
    ab_entry_t *e = ab_find(src_ip);
    if (!e) return false;
    e->last_seen = now_s;
    return e->lock_until > now_s;
}

uint32_t auth_backoff_retry_after(uint32_t src_ip, uint32_t now_s) {
    ab_entry_t *e = ab_find(src_ip);
    if (!e || e->lock_until <= now_s) return 0;
    return e->lock_until - now_s;
}
