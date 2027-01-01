/* =============================================================================
 * SHE V3 firmware — auth/she_auth.h
 * =============================================================================
 * KinCony-parity M4 (SHE-V3-KINCONY-PARITY-DESIGN §4.2, §4.9, §4.10; API
 * contract §5 rows login / logout / session / auth/password / system).
 *
 * WHAT THIS OWNS: the login surface — credentials (NVS namespace `she_auth`,
 * salted PBKDF2-HMAC-SHA256, never part of any settings bundle), the RAM
 * session table (hashed tokens, 30-minute idle expiry), the login throttle
 * (per source address), the session caps (4 device-wide / 3 per source,
 * FW-AU-06, oldest idle session evicted), the /she/io poll budget (FW-AU-07)
 * and the §4.10 route-gate policy table (must_change, session-exempt routes,
 * PoP as machine credential).
 *
 * WHAT THIS NEVER OWNS: relay writes, settings content (she_settings.c), the
 * Origin/Referer CSRF check on non-idempotent requests (the httpd layer's,
 * §4.2), and the PoP verification itself (local_ctrl.c keeps it; the gate
 * only consumes has_pop).
 *
 * Memory shape per the M3 discipline: no function here needs more than a
 * few hundred bytes of stack — the credential hash, session table and
 * throttle state are module globals; the stored-JSON text is a bounded
 * heap block held only for the duration of a store write (httpd workers
 * run on 4 KiB stacks).
 * ==========================================================================*/

#ifndef SHE_AUTH_H
#define SHE_AUTH_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ---- Bounds (§4.2, §4.10) -------------------------------------------------*/
#define SHE_AUTH_USER_MAX        32u   /* user names, NUL included           */
#define SHE_AUTH_PASS_MAX        65u   /* passwords, NUL included            */
#define SHE_AUTH_PASS_MIN        8u    /* FW-AU-05 threshold                 */
#define SHE_AUTH_SALT_LEN        16u   /* per-device salt, bytes             */
#define SHE_AUTH_HASH_LEN        32u   /* PBKDF2-SHA256 output, bytes        */
/* Default iteration count. Stored per credential record ("iters"), so the
 * number can be lowered later without invalidating existing hashes. Measure
 * login wall-time on the classic-ESP32 target at the M4 acceptance test:
 * 10k iterations of software mbedtls SHA-256 is the dominant login cost and
 * runs on the 4 KiB httpd worker (design §4.2 fixed the default; if the
 * measured cost is too high, lower this constant — the loader honours the
 * stored value in the 1000..200000 range). */
#define SHE_AUTH_ITERS           10000u
#define SHE_AUTH_TOKEN_LEN       32u   /* raw random session token, bytes    */
#define SHE_AUTH_STORE_MAX       400u  /* stored she_auth JSON bound         */

#define SHE_AUTH_SESSIONS_MAX    4u    /* device-wide cap (FW-AU-06)         */
#define SHE_AUTH_PER_SOURCE_MAX  3u    /* per source-address cap             */
#define SHE_AUTH_IDLE_MS         (30UL * 60UL * 1000UL)
#define SHE_AUTH_THROTTLE_FAILS 5u
#define SHE_AUTH_THROTTLE_MS     30000UL
#define SHE_AUTH_SRC_TRACK       4u    /* distinct throttled sources         */

/* /she/io poll budget: 2 requests per second per session (FW-AU-07),
 * token bucket with a burst of 2 — the page polls at 1 s on Monitor and
 * 5 s elsewhere, so honest tabs never trip it. */
#define SHE_AUTH_IO_RPS          2u
#define SHE_AUTH_IO_BURST        2u

/* NVS: namespace "she_auth", single key (nvs_keys.h on target). */
#define SHE_AUTH_KEY             "cred"

/* ---- Status (error codes per §5) -------------------------------------------*/
typedef enum {
    SHE_AUTH_OK = 0,
    SHE_AUTH_WRONG = 1,        /* FW-AU-01 wrong username or password   */
    SHE_AUTH_LOCKED = 2,      /* FW-AU-02 throttle, retry_after filled */
    SHE_AUTH_NO_SESSION = 3,  /* FW-AU-03 no session / must_change     */
    SHE_AUTH_BAD_CURRENT = 4, /* FW-AU-04 current password wrong       */
    SHE_AUTH_TOO_SHORT = 5,   /* FW-AU-05 new password too short       */
    SHE_AUTH_CAP = 6,        /* FW-AU-06 session limit reached        */
    SHE_AUTH_RATE = 7,        /* FW-AU-07 /she/io poll rate exceeded   */
    SHE_AUTH_STORE = 8,      /* NVS backend error                     */
    SHE_AUTH_ARGS = 9,       /* malformed request                     */
} she_auth_status_t;

/* ---- Storage backend (vtable so the host battery fakes NVS; same shape
 *      as the she_config.c backend so the target glue is uniform) ----------*/
typedef struct {
    /* Read a key into buf; returns the string length in bytes EXCLUDING the
     * NUL terminator (>= 0), -1 when the key is absent, -2 on a
     * backend/storage error. NOTE: ESP-IDF nvs_get_str() reports its length
     * INCLUDING the NUL — the NVS backend below subtracts it so every
     * backend (target and host fake) obeys this contract. */
    int  (*read_str)(void *ctx, const char *key, char *buf, size_t len);
    /* Write a key; 0 on success, -2 on a backend/storage error. */
    int  (*write_str)(void *ctx, const char *key, const char *value);
    int  (*erase)(void *ctx, const char *key);   /* 0 ok, -2 backend error */
    void *ctx;
} she_auth_io_t;

/* ---- Crypto backend ------------------------------------------------------*
 * Deliberately minimal: only the primitives (random, SHA-256, one-shot
 * HMAC-SHA256) are behind the vtable. The PBKDF2 iteration loop lives in
 * this module as portable C, so the host battery exercises byte-for-byte
 * the derivation the target performs (mbedtls supplies the primitives on
 * the target; a reference implementation lives in the battery). */
typedef struct {
    /* Fill buf with n unpredictable bytes (session tokens, salts). */
    void (*random)(void *ctx, uint8_t *buf, size_t n);
    /* out[32] = SHA-256(data). */
    void (*sha256)(void *ctx, const uint8_t *data, size_t len,
                   uint8_t *out /* 32 B */);
    /* out[32] = HMAC-SHA256(key, data). Any data_len is supported: PBKDF2
     * only passes <= 32 B (salt+4, or the 32 B U value); the target
     * backend falls back to a heap block for larger inputs. */
    void (*hmac_sha256)(void *ctx, const uint8_t *key, size_t key_len,
                        const uint8_t *data, size_t data_len,
                        uint8_t *out /* 32 B */);
    void *ctx;
} she_auth_crypto_t;

/* The shared PBKDF2-HMAC-SHA256 derivation (RFC 2898) over the crypto
 * backend — public so the host battery's reference vectors exercise the
 * exact shipped loop rather than a parallel implementation, and so later
 * modules (e.g. the network manager) reuse one derivation. */
void she_auth_pbkdf2_sha256(const she_auth_crypto_t *cr, const char *pass,
                            const uint8_t *salt, size_t salt_len,
                            uint32_t iters, uint8_t out[32]);

/* ---- Login result ---------------------------------------------------------*/
typedef struct {
    she_auth_status_t status;
    int32_t  retry_after_s;      /* FW-AU-02 / FW-AU-01 while just locked  */
    uint8_t  token_raw[SHE_AUTH_TOKEN_LEN];      /* cookie value on OK     */
    char     token_hex[2 * SHE_AUTH_TOKEN_LEN + 1];
    int      session_idx;        /* slot used, for the httpd layer / tests */
    int      evicted_idx;        /* oldest idle session evicted, else -1   */
    bool     must_change;        /* mirrored in the 200 body              */
} she_auth_login_t;

/* ---- API ------------------------------------------------------------------*/

/* Boot (main.c): seeds admin/admin + must_change when the store is absent
 * or unparsable (an unreadable hash can only be reseeded — the operator is
 * never locked out of a device by corrupt credentials), then loads. */
she_auth_status_t she_auth_boot(const she_auth_io_t *io,
                                 const she_auth_crypto_t *cr);

/* Factory (POST /she/system/factory, §4.9): erase the store, revoke every
 * session, reseed the default sign-in with must_change set. */
she_auth_status_t she_auth_factory(const she_auth_io_t *io,
                                    const she_auth_crypto_t *cr);

/* POST /she/login. Throttle is per source address; a source that reaches
 * SHE_AUTH_THROTTLE_FAILS is locked out for SHE_AUTH_THROTTLE_MS. */
she_auth_status_t she_auth_login(const she_auth_io_t *io,
                                  const she_auth_crypto_t *cr,
                                  const char *user, const char *pass,
                                  uint32_t src_addr, int64_t now_ms,
                                  she_auth_login_t *out);

/* Token lookup: validates the 30-minute idle expiry and refreshes the
 * last-seen stamp. Returns the session index or -1. */
int  she_auth_session_find(const uint8_t *token, size_t len, int64_t now_ms);

/* POST /she/logout: revoke that session. */
bool she_auth_logout(const uint8_t *token, size_t len);

/* Password rotation (POST /she/auth/password): verifies `current`
 * (constant-time), enforces the 8-char minimum, re-salts, re-hashes,
 * clears must_change and revokes every session (§4.9 "rotates sessions").
 * A wrong `current` draws the same per-source throttle as a failed login
 * (FW-AU-02 / SHE_AUTH_LOCKED once SHE_AUTH_THROTTLE_FAILS is reached);
 * the caller passes the request's source address and clock. */
she_auth_status_t she_auth_password(const she_auth_io_t *io,
                                    const she_auth_crypto_t *cr,
                                    const char *current, const char *new_pass,
                                    uint32_t src_addr, int64_t now_ms);

bool she_auth_must_change(void);
const char *she_auth_user(void);
void she_auth_revoke_all(void);

/* /she/io poll budget (FW-AU-07): consumes one token for the session. */
bool she_auth_io_allow(int session_idx, int64_t now_ms);

/* ---- §4.10 route-gate policy ----------------------------------------------*/
typedef enum {
    SHE_ROUTE_LOGIN = 0,       /* POST /she/login — public                  */
    SHE_ROUTE_SESSION = 1,     /* GET /she/session — public                 */
    SHE_ROUTE_LOGOUT = 2,      /* session route; must_change-exempt         */
    SHE_ROUTE_PASSWORD = 3,    /* session route; must_change-exempt         */
    SHE_ROUTE_SESSION_API = 4, /* every other /she session route          */
    SHE_ROUTE_POP_API = 5,     /* /she/diag and /she/ctrl — PoP machine   */
    SHE_ROUTE_PUBLIC = 6,      /* static page, /sw_ctl.cgi (own secret)    */
} she_route_class_t;

typedef enum {
    SHE_GATE_ALLOW = 0,
    SHE_GATE_NO_SESSION = 1,   /* 401 {ok:false,error:"FW-AU-03"}          */
    SHE_GATE_MUST_CHANGE = 2,  /* 403 FW-AU-03 {must_change:true}         */
} she_gate_result_t;

/* auth_gate(): ALLOW, or the refusal the httpd layer must answer with.
 * Session-exempt per §4.10: login, public session, the static page,
 * /sw_ctl.cgi (own postpwd secret, no Origin check) and /she/diag (PoP,
 * as today). /she/ctrl stays PoP-gated until the tooling migrates to
 * POST /she/relay/{ch}. The PoP credential is never subject to must_change. */
she_gate_result_t she_auth_gate(she_route_class_t route,
                                 bool has_session, bool has_pop);

/* Target-only: NVS string backend + mbedtls crypto vtable (defined when
 * built inside the image; the host battery passes its own). */
#ifdef SHE_AUTH_TARGET_NVS
const she_auth_io_t *she_auth_io_nvs(void);
const she_auth_crypto_t *she_auth_crypto_mbedtls(void);
#endif

#ifdef __cplusplus
}
#endif

#endif /* SHE_AUTH_H */
