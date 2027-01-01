/* =============================================================================
 * SHE V3 firmware — auth/she_auth.c
 * =============================================================================
 * Login, sessions, credential store, throttle, route gate and the /she/io
 * poll budget. See she_auth.h for the ownership boundaries; the design
 * references are SHE-V3-KINCONY-PARITY-DESIGN §4.2 (credentials, sessions),
 * §4.9 (password rotation, factory), §4.10 (gate policy, caps, poll budget)
 * and the §5 API rows for login / logout / session / auth/password.
 *
 * Host-testable by construction: NVS and crypto sit behind vtables; the
 * PBKDF2 loop below is the same C the image compiles. Stored credential
 * text is a bounded heap block held only for the duration of a write.
 * ==========================================================================*/

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "auth/she_auth.h"

/* The vtables boot handed us — token hashing needs the crypto backend in
 * calls that take no vtable argument. */
static const she_auth_crypto_t *CR;
static const she_auth_io_t     *IO;

/* ---- Credential state (the applied store) ---------------------------------*/
static struct {
    char     user[SHE_AUTH_USER_MAX];
    uint8_t  salt[SHE_AUTH_SALT_LEN];
    uint8_t  hash[SHE_AUTH_HASH_LEN];
    uint32_t iters;
    bool     must_change;
    bool     loaded;      /* boot ran at least once */
} A;

/* ---- Session table (RAM only — reboot clears it by construction) ----------*/
typedef struct {
    bool     used;
    uint8_t  token_hash[SHE_AUTH_HASH_LEN];   /* SHA-256 of the 32 B token */
    uint32_t src_addr;
    char     user[SHE_AUTH_USER_MAX];
    int64_t  created_ms;
    int64_t  seen_ms;        /* idle-expiry clock (30 min)                */
    int64_t  rate_ms;        /* /she/io token-bucket clock                */
    int32_t  tok_x256;       /* tokens, fixed point 1/256, burst cap 2    */
} sess_slot_t;

static sess_slot_t SESS[SHE_AUTH_SESSIONS_MAX];

/* ---- Login throttle (per source address) ----------------------------------*/
typedef struct {
    bool     used;
    uint32_t addr;
    uint32_t fails;
    int64_t  lock_until_ms;
    int64_t  last_fail_ms;
} thr_slot_t;

static thr_slot_t THR[SHE_AUTH_SRC_TRACK];

/* ---- Small helpers --------------------------------------------------------*/
static int ct_diff(const uint8_t *a, const uint8_t *b, size_t n)
{
    uint8_t d = 0;
    for (size_t i = 0; i < n; i++) d |= (uint8_t)(a[i] ^ b[i]);
    return (int)d;                       /* 0 == equal */
}

static void bytes_hex(const uint8_t *in, size_t n, char *out, size_t out_len)
{
    size_t pos = 0;
    for (size_t i = 0; i < n && pos + 2 < out_len; i++) {
        pos += (size_t)snprintf(out + pos, out_len - pos, "%02x", in[i]);
    }
    out[pos] = '\0';
}

static int hex_val(char c)
{
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

static int hex_bytes(const char *hex, uint8_t *out, size_t out_n)
{
    if (strlen(hex) != 2 * out_n) return -1;
    for (size_t i = 0; i < out_n; i++) {
        int hi = hex_val(hex[2 * i]), lo = hex_val(hex[2 * i + 1]);
        if (hi < 0 || lo < 0) return -1;
        out[i] = (uint8_t)((hi << 4) | lo);
    }
    return 0;
}

/* Tiny fixed-format scanner for the store we ourselves emit: find "key" and
 * return a pointer past the ':'. Only ever runs on self-emitted,
 * length-bounded text (SHE_AUTH_STORE_MAX). */
static const char *json_key(const char *buf, const char *key)
{
    char pat[64];
    snprintf(pat, sizeof(pat), "\"%s\"", key);
    const char *p = strstr(buf, pat);
    if (!p) return NULL;
    p += strlen(pat);
    while (*p == ' ' || *p == '\t') p++;
    if (*p != ':') return NULL;
    p++;
    while (*p == ' ' || *p == '\t') p++;
    return p;
}

static int json_str(const char *p, char *out, size_t out_n)
{
    if (!p || *p != '"') return -1;
    p++;
    size_t w = 0;
    while (*p && *p != '"') {
        if (*p == '\\' && p[1]) p++;       /* escaped char: keep the inner */
        if (w + 1 >= out_n) return -1;
        out[w++] = *p++;
    }
    if (*p != '"') return -1;
    out[w] = '\0';
    return (int)w;
}

static int json_bool(const char *p, bool *out)
{
    if (!p) return -1;
    if (!strncmp(p, "true", 4))  { *out = true;  return 0; }
    if (!strncmp(p, "false", 5)) { *out = false; return 0; }
    if (*p == '1') { *out = true;  return 0; }
    if (*p == '0') { *out = false; return 0; }
    return -1;
}

/* ---- PBKDF2 (RFC 2898) over the crypto vtable ----------------------------*
 * Same arithmetic on host and target: the battery's reference vectors apply
 * to the shipped code path, not to a parallel implementation. */
void she_auth_pbkdf2_sha256(const she_auth_crypto_t *cr, const char *pass,
                          const uint8_t *salt, size_t salt_len,
                          uint32_t iters, uint8_t out[32])
{
    uint8_t u[32], t[32];
    uint8_t msg[SHE_AUTH_SALT_LEN + 4];

    if (salt_len > SHE_AUTH_SALT_LEN) salt_len = SHE_AUTH_SALT_LEN;
    memcpy(msg, salt, salt_len);

    /* U1 = HMAC(P, S || INT(32-BE, 1)) */
    msg[salt_len]     = 0;
    msg[salt_len + 1] = 0;
    msg[salt_len + 2] = 0;
    msg[salt_len + 3] = 1;
    cr->hmac_sha256(cr->ctx, (const uint8_t *)pass, strlen(pass),
                    msg, salt_len + 4, u);
    memcpy(t, u, 32);

    for (uint32_t i = 1; i < iters; i++) {
        cr->hmac_sha256(cr->ctx, (const uint8_t *)pass, strlen(pass),
                        u, 32, u);
        for (int k = 0; k < 32; k++) t[k] ^= u[k];
    }
    memcpy(out, t, 32);
}

/* ---- Credential store text ------------------------------------------------*/
#define AUTH_SCHEMA "she_auth_v1"

static int store_emit(char *buf, size_t buf_n)
{
    char salt_h[2 * SHE_AUTH_SALT_LEN + 1] = { 0 };
    char hash_h[2 * SHE_AUTH_HASH_LEN + 1] = { 0 };
    bytes_hex(A.salt, sizeof(A.salt), salt_h, sizeof(salt_h));
    bytes_hex(A.hash, sizeof(A.hash), hash_h, sizeof(hash_h));
    int n = snprintf(buf, buf_n,
                     "{\"schema\":\"%s\",\"user\":\"%s\",\"salt\":\"%s\","
                     "\"iters\":%lu,\"hash\":\"%s\",\"must_change\":%d}",
                     AUTH_SCHEMA, A.user, salt_h, (unsigned long)A.iters,
                     hash_h, A.must_change ? 1 : 0);
    return (n > 0 && (size_t)n < buf_n) ? n : -1;
}

/* Seeds admin/admin + must_change and persists it (write -> verify). */
static she_auth_status_t seed_defaults(const she_auth_io_t *io,
                                       const she_auth_crypto_t *cr)
{
    char *buf = malloc(SHE_AUTH_STORE_MAX);
    if (!buf) return SHE_AUTH_STORE;

    strcpy(A.user, "admin");
    cr->random(cr->ctx, A.salt, sizeof(A.salt));
    A.iters = SHE_AUTH_ITERS;
    A.must_change = true;
    she_auth_pbkdf2_sha256(cr, "admin", A.salt, sizeof(A.salt), A.iters, A.hash);
    A.loaded = true;

    she_auth_status_t st = SHE_AUTH_OK;
    if (store_emit(buf, SHE_AUTH_STORE_MAX) < 0 ||
        io->write_str(io->ctx, SHE_AUTH_KEY, buf) != 0) {
        st = SHE_AUTH_STORE;
    } else {
        char chk[SHE_AUTH_STORE_MAX];
        if (io->read_str(io->ctx, SHE_AUTH_KEY, chk, sizeof(chk)) < 0 ||
            strcmp(chk, buf) != 0) {
            st = SHE_AUTH_STORE;
        }
    }
    free(buf);
    return st;
}

/* ---- Boot / factory -------------------------------------------------------*/
she_auth_status_t she_auth_boot(const she_auth_io_t *io,
                                 const she_auth_crypto_t *cr)
{
    IO = io;
    CR = cr;

    /* Reboot semantics: sessions and throttle state are RAM-only and die
     * with the process; only the credential store survives. */
    she_auth_revoke_all();

    char *buf = malloc(SHE_AUTH_STORE_MAX);
    if (!buf) return SHE_AUTH_STORE;

    int r = io->read_str(io->ctx, SHE_AUTH_KEY, buf, SHE_AUTH_STORE_MAX);
    if (r == -2) {
        /* Backend/storage error (not "absent"): never overwrite a credential
         * store we could not read — a transient NVS error must not reset the
         * operator's password. Fail closed; the caller logs the error. */
        free(buf);
        return SHE_AUTH_STORE;
    }
    if (r < 0) {                                   /* absent: first boot */
        free(buf);
        return seed_defaults(io, cr);
    }

    const char *p;
    char schema[24];
    if (!(p = json_key(buf, "schema")) ||
        json_str(p, schema, sizeof(schema)) < 0 ||
        strcmp(schema, AUTH_SCHEMA) != 0) {
        /* Unknown schema or unparsable credential text: the hash cannot be
         * trusted, so reseed the default sign-in with must_change set — the
         * operator is never locked out of their own device. */
        free(buf);
        return seed_defaults(io, cr);
    }

    char salt_h[2 * SHE_AUTH_SALT_LEN + 1] = { 0 };
    char hash_h[2 * SHE_AUTH_HASH_LEN + 1] = { 0 };
    if (!(p = json_key(buf, "user")) ||
        json_str(p, A.user, sizeof(A.user)) < 0 ||
        !(p = json_key(buf, "salt")) ||
        json_str(p, salt_h, sizeof(salt_h)) < 0 ||
        hex_bytes(salt_h, A.salt, sizeof(A.salt)) != 0 ||
        !(p = json_key(buf, "hash")) ||
        json_str(p, hash_h, sizeof(hash_h)) < 0 ||
        hex_bytes(hash_h, A.hash, sizeof(A.hash)) != 0) {
        free(buf);
        return seed_defaults(io, cr);
    }
    p = json_key(buf, "iters");
    long it = p ? strtol(p, NULL, 10) : 0;
    A.iters = (it >= 1000 && it <= 200000) ? (uint32_t)it : SHE_AUTH_ITERS;
    bool mc = true;
    p = json_key(buf, "must_change");
    if (p && json_bool(p, &mc) == 0) A.must_change = mc;
    else A.must_change = true;
    A.loaded = true;
    free(buf);
    return SHE_AUTH_OK;
}

she_auth_status_t she_auth_factory(const she_auth_io_t *io,
                                    const she_auth_crypto_t *cr)
{
    she_auth_revoke_all();
    io->erase(io->ctx, SHE_AUTH_KEY);     /* best effort: reseed below    */
    return seed_defaults(io, cr);
}

/* ---- Sessions --------------------------------------------------------------*/
static void sess_clear(int i)
{
    memset(&SESS[i], 0, sizeof(SESS[i]));
}

static bool sess_active(int i, int64_t now_ms)
{
    return SESS[i].used &&
           (now_ms - SESS[i].seen_ms) < (int64_t)SHE_AUTH_IDLE_MS;
}

void she_auth_revoke_all(void)
{
    memset(SESS, 0, sizeof(SESS));
    memset(THR, 0, sizeof(THR));
}

/* Hash the raw token and match it against the table. Idle-expired slots are
 * reclaimed; a match refreshes the idle stamp (the "touch"). */
int she_auth_session_find(const uint8_t *token, size_t len, int64_t now_ms)
{
    if (!token || len != SHE_AUTH_TOKEN_LEN || !CR) return -1;
    uint8_t th[32];
    CR->sha256(CR->ctx, token, len, th);
    for (int i = 0; i < (int)SHE_AUTH_SESSIONS_MAX; i++) {
        if (!SESS[i].used) continue;
        if (ct_diff(th, SESS[i].token_hash, 32) != 0) continue;
        if ((now_ms - SESS[i].seen_ms) >= (int64_t)SHE_AUTH_IDLE_MS) {
            sess_clear(i);              /* idle-expired: reclaim now */
            continue;
        }
        SESS[i].seen_ms = now_ms;
        return i;
    }
    return -1;
}

bool she_auth_logout(const uint8_t *token, size_t len)
{
    if (!token || len != SHE_AUTH_TOKEN_LEN || !CR) return false;
    uint8_t th[32];
    CR->sha256(CR->ctx, token, len, th);
    for (int i = 0; i < (int)SHE_AUTH_SESSIONS_MAX; i++) {
        if (SESS[i].used && ct_diff(th, SESS[i].token_hash, 32) == 0) {
            sess_clear(i);
            return true;
        }
    }
    return false;
}

/* ---- Throttle --------------------------------------------------------------*/
static thr_slot_t *thr_slot(uint32_t addr)
{
    uint32_t i;
    for (i = 0; i < SHE_AUTH_SRC_TRACK; i++) {
        if (THR[i].used && THR[i].addr == addr) return &THR[i];
    }
    for (i = 0; i < SHE_AUTH_SRC_TRACK; i++) {
        if (!THR[i].used) break;
    }
    if (i == SHE_AUTH_SRC_TRACK) {
        /* All trackers busy: evict the stalest UNLOCKED tracker first, so a
         * locked-out source cannot be cleared by a few fresh sources; if
         * every tracker is locked, evict the one whose lock expires soonest. */
        uint32_t pick = SHE_AUTH_SRC_TRACK;
        for (i = 0; i < SHE_AUTH_SRC_TRACK; i++) {
            if (THR[i].lock_until_ms == 0 &&
                (pick == SHE_AUTH_SRC_TRACK ||
                 THR[i].last_fail_ms < THR[pick].last_fail_ms)) {
                pick = i;
            }
        }
        if (pick == SHE_AUTH_SRC_TRACK) {
            pick = 0;
            for (i = 1; i < SHE_AUTH_SRC_TRACK; i++) {
                if (THR[i].lock_until_ms < THR[pick].lock_until_ms) pick = i;
            }
        }
        i = pick;
    }
    memset(&THR[i], 0, sizeof(THR[i]));
    THR[i].used = true;
    THR[i].addr = addr;
    return &THR[i];
}

/* ---- Login -----------------------------------------------------------------*/
she_auth_status_t she_auth_login(const she_auth_io_t *io,
                                  const she_auth_crypto_t *cr,
                                  const char *user, const char *pass,
                                  uint32_t src_addr, int64_t now_ms,
                                  she_auth_login_t *out)
{
    if (!out) return SHE_AUTH_ARGS;
    memset(out, 0, sizeof(*out));
    out->session_idx = -1;
    out->evicted_idx = -1;
    if (!io || !cr || !user || !pass) return SHE_AUTH_ARGS;

    IO = io;
    CR = cr;

    /* 1. Throttle gate for this source (FW-AU-02). */
    thr_slot_t *ts = thr_slot(src_addr);
    if (now_ms < ts->lock_until_ms) {
        int64_t left = ts->lock_until_ms - now_ms;
        out->status = SHE_AUTH_LOCKED;
        out->retry_after_s = (int32_t)((left + 999) / 1000);
        return SHE_AUTH_LOCKED;
    }

    /* 2. Verify (constant-time hash compare, exact user match). */
    bool user_ok = strcmp(user, A.user) == 0 && A.loaded;
    uint8_t h[32];
    she_auth_pbkdf2_sha256(cr, pass, A.salt, sizeof(A.salt), A.iters, h);
    bool ok = user_ok && ct_diff(h, A.hash, 32) == 0;
    if (!ok) {
        ts->fails++;
        ts->last_fail_ms = now_ms;
        if (ts->fails >= SHE_AUTH_THROTTLE_FAILS) {
            ts->lock_until_ms = now_ms + (int64_t)SHE_AUTH_THROTTLE_MS;
            out->retry_after_s = (int32_t)(SHE_AUTH_THROTTLE_MS / 1000);
        }
        out->status = SHE_AUTH_WRONG;
        return SHE_AUTH_WRONG;
    }

    /* 3. Credentials good: reset the source's counters. */
    ts->fails = 0;
    ts->lock_until_ms = 0;

    /* 4. Per-source cap (FW-AU-06): at most 3 concurrent sessions. */
    uint32_t mine = 0;
    for (int i = 0; i < (int)SHE_AUTH_SESSIONS_MAX; i++) {
        if (sess_active(i, now_ms) && SESS[i].src_addr == src_addr) mine++;
    }
    if (mine >= SHE_AUTH_PER_SOURCE_MAX) {
        out->status = SHE_AUTH_CAP;
        return SHE_AUTH_CAP;
    }

    /* 5. Find a slot: a free/expired one, else evict the oldest idle
     *    session device-wide (§4.10: the cap evicts, it does not lock out). */
    int slot = -1;
    for (int i = 0; i < (int)SHE_AUTH_SESSIONS_MAX; i++) {
        if (!SESS[i].used) { slot = i; break; }
    }
    if (slot < 0) {
        for (int i = 0; i < (int)SHE_AUTH_SESSIONS_MAX; i++) {
            if (!sess_active(i, now_ms)) { slot = i; break; }
        }
    }
    if (slot < 0) {
        int oldest = 0;
        for (int i = 1; i < (int)SHE_AUTH_SESSIONS_MAX; i++) {
            if (SESS[i].seen_ms < SESS[oldest].seen_ms) oldest = i;
        }
        slot = oldest;
        out->evicted_idx = oldest;
    }

    /* 6. Draw a token that does not collide with a live hash. */
    uint8_t tok[SHE_AUTH_TOKEN_LEN];
    uint8_t th[32];
    for (int tries = 0; tries < 4; tries++) {
        cr->random(cr->ctx, tok, sizeof(tok));
        cr->sha256(cr->ctx, tok, sizeof(tok), th);
        bool clash = false;
        for (int i = 0; i < (int)SHE_AUTH_SESSIONS_MAX; i++) {
            if (i != slot && SESS[i].used &&
                ct_diff(th, SESS[i].token_hash, 32) == 0) {
                clash = true;
                break;
            }
        }
        if (!clash) break;
    }

    sess_clear(slot);
    SESS[slot].used = true;
    memcpy(SESS[slot].token_hash, th, 32);
    SESS[slot].src_addr = src_addr;
    snprintf(SESS[slot].user, sizeof(SESS[slot].user), "%s", A.user);
    SESS[slot].created_ms = now_ms;
    SESS[slot].seen_ms = now_ms;
    SESS[slot].rate_ms = now_ms;
    SESS[slot].tok_x256 = SHE_AUTH_IO_BURST * 256;   /* fresh burst budget */

    memcpy(out->token_raw, tok, sizeof(tok));
    bytes_hex(tok, sizeof(tok), out->token_hex, sizeof(out->token_hex));
    out->session_idx = slot;
    out->must_change = A.must_change;
    out->status = SHE_AUTH_OK;
    return SHE_AUTH_OK;
}

/* ---- /she/io poll budget (FW-AU-07) ---------------------------------------*/
bool she_auth_io_allow(int session_idx, int64_t now_ms)
{
    if (session_idx < 0 || session_idx >= (int)SHE_AUTH_SESSIONS_MAX) return false;
    sess_slot_t *s = &SESS[session_idx];
    if (!s->used) return false;

    int64_t elapsed = now_ms - s->rate_ms;
    if (elapsed < 0) elapsed = 0;
    if (elapsed > 60000) elapsed = 60000;
    int32_t cap = SHE_AUTH_IO_BURST * 256;
    int32_t tok = s->tok_x256 + (int32_t)((elapsed * (int64_t)(SHE_AUTH_IO_RPS * 256)) / 1000);
    if (tok > cap) tok = cap;

    s->rate_ms = now_ms;
    if (tok >= 256) {
        s->tok_x256 = tok - 256;
        return true;
    }
    s->tok_x256 = tok;
    return false;
}

/* ---- Password rotation (§4.9) ----------------------------------------------*/
she_auth_status_t she_auth_password(const she_auth_io_t *io,
                                     const she_auth_crypto_t *cr,
                                     const char *current, const char *new_pass,
                                     uint32_t src_addr, int64_t now_ms)
{
    if (!io || !cr || !current || !new_pass) return SHE_AUTH_ARGS;
    size_t nl = strlen(new_pass);
    if (nl < SHE_AUTH_PASS_MIN) return SHE_AUTH_TOO_SHORT;
    if (nl + 1 > SHE_AUTH_PASS_MAX) return SHE_AUTH_ARGS;

    /* Same per-source throttle as a failed login (FW-AU-02): a stolen
     * session must not be able to brute-force `current` at HTTP rate. */
    thr_slot_t *ts = thr_slot(src_addr);
    if (now_ms < ts->lock_until_ms) return SHE_AUTH_LOCKED;

    uint8_t h[32];
    she_auth_pbkdf2_sha256(cr, current, A.salt, sizeof(A.salt), A.iters, h);
    if (!A.loaded || ct_diff(h, A.hash, 32) != 0) {
        ts->fails++;
        ts->last_fail_ms = now_ms;
        if (ts->fails >= SHE_AUTH_THROTTLE_FAILS) {
            ts->lock_until_ms = now_ms + (int64_t)SHE_AUTH_THROTTLE_MS;
        }
        return SHE_AUTH_BAD_CURRENT;
    }
    ts->fails = 0;
    ts->lock_until_ms = 0;

    /* Re-salt, re-hash, clear must_change, rotate every session. */
    char *buf = malloc(SHE_AUTH_STORE_MAX);
    if (!buf) return SHE_AUTH_STORE;

    IO = io;
    CR = cr;
    cr->random(cr->ctx, A.salt, sizeof(A.salt));
    A.iters = SHE_AUTH_ITERS;
    she_auth_pbkdf2_sha256(cr, new_pass, A.salt, sizeof(A.salt), A.iters, A.hash);
    A.must_change = false;

    she_auth_status_t st = SHE_AUTH_OK;
    if (store_emit(buf, SHE_AUTH_STORE_MAX) < 0 ||
        io->write_str(io->ctx, SHE_AUTH_KEY, buf) != 0) {
        st = SHE_AUTH_STORE;
    } else {
        char chk[SHE_AUTH_STORE_MAX];
        if (io->read_str(io->ctx, SHE_AUTH_KEY, chk, sizeof(chk)) < 0 ||
            strcmp(chk, buf) != 0) st = SHE_AUTH_STORE;
    }
    free(buf);

    memset(SESS, 0, sizeof(SESS));        /* rotate: all sessions revoked */
    return st;
}

/* ---- Introspection ---------------------------------------------------------*/
bool she_auth_must_change(void) { return A.must_change; }
const char *she_auth_user(void) { return A.user; }

/* ---- §4.10 route-gate policy ------------------------------------------------*/
she_gate_result_t she_auth_gate(she_route_class_t route,
                                 bool has_session, bool has_pop)
{
    switch (route) {
    case SHE_ROUTE_LOGIN:                  /* public */
    case SHE_ROUTE_SESSION:                /* public, answers logged_in:false */
    case SHE_ROUTE_PUBLIC:                 /* static page, sw_ctl.cgi        */
        return SHE_GATE_ALLOW;

    case SHE_ROUTE_POP_API:                /* /she/diag + /she/ctrl (PoP)     */
        return has_pop ? SHE_GATE_ALLOW : SHE_GATE_NO_SESSION;

    case SHE_ROUTE_LOGOUT:                 /* session; must_change-exempt    */
    case SHE_ROUTE_PASSWORD:               /* session; must_change-exempt    */
    case SHE_ROUTE_SESSION_API:            /* every other session route      */
    default:
        if (!has_session && !has_pop) return SHE_GATE_NO_SESSION;
        /* The PoP machine credential is never subject to must_change. */
        if (has_session && !has_pop && A.must_change &&
            route != SHE_ROUTE_LOGOUT && route != SHE_ROUTE_PASSWORD) {
            return SHE_GATE_MUST_CHANGE;
        }
        return SHE_GATE_ALLOW;
    }
}

/* ---- Target-only backends ---------------------------------------------------*/
#ifdef SHE_AUTH_TARGET_NVS
#include "nvs.h"
#include "nvs_keys.h"       /* SHE_NVS_NS_AUTH — single source with nvs_keys.h */
#include "esp_random.h"
#include "mbedtls/sha256.h"

#ifndef SHE_NVS_NS_AUTH
#define SHE_NVS_NS_AUTH "she_auth"
#endif

static int auth_nvs_read(void *ctx, const char *key, char *buf, size_t len)
{
    (void)ctx;
    nvs_handle_t h;
    if (nvs_open(SHE_NVS_NS_AUTH, NVS_READONLY, &h) != ESP_OK) return -1;
    size_t req = len;
    esp_err_t e = nvs_get_str(h, key, buf, &req);
    nvs_close(h);
    /* ESP-IDF nvs_get_str() reports the stored size INCLUDING the NUL
     * terminator; the vtable contract is the string length without it. */
    if (e == ESP_OK) return req > 0 ? (int)req - 1 : 0;
    return (e == ESP_ERR_NVS_NOT_FOUND) ? -1 : -2;
}

static int auth_nvs_write(void *ctx, const char *key, const char *value)
{
    (void)ctx;
    nvs_handle_t h;
    if (nvs_open(SHE_NVS_NS_AUTH, NVS_READWRITE, &h) != ESP_OK) return -2;
    esp_err_t e = nvs_set_str(h, key, value);
    if (e == ESP_OK) e = nvs_commit(h);
    nvs_close(h);
    return (e == ESP_OK) ? 0 : -2;
}

static int auth_nvs_erase(void *ctx, const char *key)
{
    (void)ctx;
    nvs_handle_t h;
    if (nvs_open(SHE_NVS_NS_AUTH, NVS_READWRITE, &h) != ESP_OK) return -2;
    esp_err_t e = nvs_erase_key(h, key);
    if (e == ESP_ERR_NVS_NOT_FOUND) e = ESP_OK;
    if (e == ESP_OK) e = nvs_commit(h);
    nvs_close(h);
    return (e == ESP_OK) ? 0 : -2;
}

static const she_auth_io_t auth_io_nvs = {
    auth_nvs_read, auth_nvs_write, auth_nvs_erase, NULL
};
const she_auth_io_t *she_auth_io_nvs(void) { return &auth_io_nvs; }

static void auth_random(void *ctx, uint8_t *buf, size_t n)
{
    (void)ctx;
    esp_fill_random(buf, n);
}

static void auth_sha256(void *ctx, const uint8_t *data, size_t len,
                        uint8_t *out)
{
    (void)ctx;
    mbedtls_sha256(data, len, out, 0 /* SHA-256, not SHA-224 */);
}

/* One-shot HMAC-SHA256 via the primitive hash (version-stable: no
 * mbedtls_md context API dependency). PBKDF2 only passes <= 32 B of data
 * (salt+4 / the 32 B U value); a larger input falls back to a heap block so
 * the primitive is safe for any caller. */
static void auth_hmac_sha256(void *ctx, const uint8_t *key, size_t key_len,
                              const uint8_t *data, size_t data_len,
                              uint8_t *out)
{
    (void)ctx;
    uint8_t k[64];
    uint8_t ipad_small[64 + 32], opad[64 + 32];
    uint8_t *ipad = ipad_small;
    if (data_len > 32) {
        ipad = malloc(64 + data_len);
        if (!ipad) {                       /* fail closed: zero the MAC */
            memset(out, 0, 32);
            return;
        }
    }
    memset(k, 0, sizeof(k));
    if (key_len > 64) mbedtls_sha256(key, key_len, k, 0);
    else memcpy(k, key, key_len);

    for (int i = 0; i < 64; i++) {
        ipad[i] = (uint8_t)(k[i] ^ 0x36);
        opad[i] = (uint8_t)(k[i] ^ 0x5c);
    }
    memcpy(ipad + 64, data, data_len);
    uint8_t ih[32];
    mbedtls_sha256(ipad, 64 + data_len, ih, 0);
    if (ipad != ipad_small) free(ipad);
    memcpy(opad + 64, ih, 32);
    mbedtls_sha256(opad, 64 + 32, out, 0);
}

static const she_auth_crypto_t auth_crypto = {
    auth_random, auth_sha256, auth_hmac_sha256, NULL
};
const she_auth_crypto_t *she_auth_crypto_mbedtls(void) { return &auth_crypto; }
#endif /* SHE_AUTH_TARGET_NVS */
