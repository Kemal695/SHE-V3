/* =============================================================================
 * SHE V3 firmware — config/she_config.h
 * =============================================================================
 * Function & board configuration surface (V3-MULTIBOARD-FIRMWARE §5.7, locked
 * v1.5; §5.5.3 for the per-input schema and capability validation).
 *
 * WHAT THIS OWNS: the installation-level function configuration — channel
 * roles, custom groups, sensor enables, restore policy, network precedence
 * (NVS `she_func`) and the per-input wall-switch table (NVS `she_sw`). Both
 * stores are versioned JSON strings (schema `func_cfg_v1`), validated against
 * the RESOLVED profile before anything is applied, and backed by a
 * last-known-good snapshot:
 *   - corrupt / unparsable        -> FW-CF-01, fall back to last-known-good,
 *                                    defaults only when none exists
 *   - schema this build unknown    -> FW-CF-02, never applied, export still
 *                                    readable (the operator is never locked
 *                                    out of their own data)
 *   - a mode the hardware cannot
 *     support, or a target that
 *     does not exist              -> FW-SW-02, last-known-good (§5.5.3)
 *
 * WHAT THIS NEVER OWNS: the board identity. Pin maps, expander addresses and
 * transports are firmware data resolved per §4.4 and are settable only on the
 * diagnostics surface (/she/diag) — X2. The config surface rejects any file
 * whose board fingerprint does not match the resolved profile, naming the
 * board the file belongs to.
 *
 * Memory shape per §5.7: the parser is a fixed-buffer token walker (no DOM);
 * every buffer is bounded by the profile's channel/input counts, and the
 * import path is the only place a full file is parsed — host-tested in
 * host-verify/test_func_config.c. The multi-KB working sets (token array,
 * store texts, emit buffers) are single-shot HEAP blocks for the duration
 * of one call — the boot loader runs on the 3.5 KiB main-task stack and the
 * import/export handlers on 4 KiB httpd workers, which cannot hold them
 * (v1 crashed the board at boot with ~17 KB of frames there). Bounded,
 * freed on every path, split below the §7 largest-block floor, and gated by
 * the host battery's stack-frame ceiling (run.sh §8c).
 * ==========================================================================*/

#ifndef SHE_CONFIG_H
#define SHE_CONFIG_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "board/she_board.h"
#include "switch_state.h"     /* she_sw_config_t — one per-input type, shared
                               * with the §5.5 state machine (Step 5g runtime) */

#ifdef __cplusplus
extern "C" {
#endif

/* ---- Schema + bounds ------------------------------------------------------*/
#include "nvs_keys.h"        /* pure #defines — host-safe; the store keys live
                              * beside every other NVS key, single source */

#define SHE_CFG_SCHEMA          "func_cfg_v1"
#define SHE_CFG_GROUPS_MAX      4u    /* custom groups beyond lights/sockets/all */
#define SHE_CFG_INPUTS_MAX      32u   /* widest board in the family (A24 O-17) */
#define SHE_CFG_REASON_MAX      160u
#define SHE_CFG_CODE_MAX        12u

/* Stored-JSON size caps. NVS values are capped well below the ~4 KB entry
 * limit; the merged export file is bounded by the two together. */
#define SHE_CFG_FUNC_JSON_MAX   1600u
#define SHE_CFG_SW_JSON_MAX     3000u
#define SHE_CFG_FILE_JSON_MAX   4800u
/* Token budget: the family's biggest merged file (a24 — 24 relays + 24
 * switch inputs) measures ~448 tokens, ~2.8 KB; 512 gives it margin.
 * v1's 384 rejected the A24's own export at import (FW-CF-01 with a
 * misleading "not parsable JSON" — now its own precise error). */
#define SHE_CFG_TOKENS_MAX      512u

/* NVS keys (she_nvs namespace — defined in nvs_keys.h). */
#define SHE_CFG_KEY_FUNC        SHE_NVS_KEY_FUNC
#define SHE_CFG_KEY_SW          SHE_NVS_KEY_SW
#define SHE_CFG_KEY_FUNC_LKG    SHE_NVS_KEY_FUNC_LKG
#define SHE_CFG_KEY_SW_LKG      SHE_NVS_KEY_SW_LKG

/* ---- Channel roles (drives default group membership) ----------------------*/
typedef enum {
    SHE_ROLE_LIGHT = 0,
    SHE_ROLE_SOCKET = 1,
    SHE_ROLE_CUSTOM = 2,
} she_role_t;

/* ---- Restore policy (§5.6 rule 6) ------------------------------------------*/
typedef enum {
    SHE_RESTORE_LAST = 0,      /* re-energise last commanded state */
    SHE_RESTORE_OFF = 1,       /* everything comes back off */
} she_restore_t;

/* ---- The applied configuration --------------------------------------------*/
typedef struct {
    /* NVS she_func */
    uint8_t  role[SHE_MAX_RELAYS];          /* she_role_t, per relay channel */
    uint32_t group_custom[SHE_CFG_GROUPS_MAX]; /* masks bounded by relay_count */
    uint8_t  sensor_en;                    /* SHE_SENSOR_BIT_* enables */
    uint8_t  thermo_en;                    /* bit n = thermo channel n on */
    uint8_t  restore_policy;               /* she_restore_t */
    uint32_t force_off_mask;               /* per-channel force_off_on_restore */
    uint8_t  net_eth_primary;              /* O-9: ETH primary vs Wi-Fi standby */

    /* NVS she_sw */
    uint8_t          input_n;              /* == profile switch_count */
    she_sw_config_t  in[SHE_CFG_INPUTS_MAX];
} she_cfg_t;

/* ---- Storage backend (vtable so the host battery fakes NVS) ---------------*/
typedef struct {
    /* Read a key into buf; returns the string length (>= 0), or -1 when the
     * key is absent, -2 on a backend/storage error. */
    int  (*read_str)(void *ctx, const char *key, char *buf, size_t len);
    /* Write a key; 0 on success, -2 on a backend/storage error. */
    int  (*write_str)(void *ctx, const char *key, const char *value);
    void *ctx;
} she_cfg_io_t;

/* ---- Status reporting ------------------------------------------------------*/
typedef enum {
    SHE_CFG_OK = 0,
    SHE_CFG_CORRUPT = 1,      /* FW-CF-01 */
    SHE_CFG_BAD_VERSION = 2,  /* FW-CF-02 */
    SHE_CFG_REJECTED = 3,     /* FW-SW-02-class validation failure */
    SHE_CFG_STORE_ERR = 4,
} she_cfg_status_t;

typedef struct {
    she_cfg_status_t status;
    char     reason[SHE_CFG_REASON_MAX];   /* operator-readable first error */
    char     error_code[SHE_CFG_CODE_MAX];  /* "FW-CF-01" | "FW-CF-02" | "FW-SW-02" | "" */
    bool     used_lkg;                     /* fell back to last-known-good */
    bool     used_defaults;                 /* no snapshot existed */
    /* Import fingerprint mismatch detail: which board the file belongs to. */
    char     file_board[64];
} she_cfg_report_t;

/* ---- API ------------------------------------------------------------------*/

/* Factory defaults per the resolved profile: roles from the profile's group
 * masks (lights -> SHE_ROLE_LIGHT, sockets -> SHE_ROLE_SOCKET, rest custom),
 * every profile-carried sensor on, restore = last, ETH primary when the
 * profile carries Ethernet, inputs disabled (§5.5.3: the default mapping is
 * an allocation fact decided per board — O-11 — so nothing is invented). */
void she_config_defaults(const she_board_desc_t *b, she_cfg_t *cfg);

/* Boot load (Step 5h): validate both stores against the resolved profile,
 * apply them, fall back last-known-good / defaults per the policy above. */
she_cfg_status_t she_config_load(const she_board_desc_t *b,
                                 const she_cfg_io_t *io,
                                 she_cfg_t *cfg, she_cfg_report_t *rep);

/* Import (POST /she/config/import): parse + validate the merged
 * she-config.json, then commit ATOMICALLY — both candidates validate fully
 * before either is written; each store is written, read back and verified
 * (write -> verify -> apply); a failure on the second rolls the first back
 * from its last-known-good. `cfg` is OUTPUT-ONLY: the applied result lands
 * there (and in the module's applied global); the last-known-good snapshot
 * is taken from the module's own currently-applied state, never from the
 * caller's buffer. */
she_cfg_status_t she_config_import(const she_board_desc_t *b,
                                   const she_cfg_io_t *io,
                                   const char *file_json,
                                   she_cfg_t *cfg, she_cfg_report_t *rep);

/* Export (GET /she/config/export): emit the merged she-config.json for the
 * APPLIED state. FW-CF-02 export-readability: when a store's schema version is
 * unknown, its stored text is emitted verbatim instead of a re-encoding, so
 * the operator's own data is never locked in. */
she_cfg_status_t she_config_export(const she_board_desc_t *b,
                                   const she_cfg_io_t *io,
                                   const she_cfg_t *cfg,
                                   char *out, size_t out_len);

/* The applied configuration on target (NULL before a successful load). The
 * HTTP surface and Step 5g read this; the host battery passes its own. */
const she_cfg_t *she_config_get(void);

/* Target boot entry (main.c Step 5h): loads both stores into the applied
 * state, retains the boot report for /she/board, returns the status the
 * caller logs loudly (FW-CF-01 / FW-CF-02 / FW-SW-02 with used_lkg /
 * used_defaults). */
she_cfg_status_t she_config_boot(const she_board_desc_t *b,
                                  const she_cfg_io_t *io);
const she_cfg_report_t *she_config_boot_report(void);

/* NVS string backend (defined only when built for target). */
#ifdef SHE_CFG_TARGET_NVS
const she_cfg_io_t *she_config_io_nvs(void);
#endif

/* Boot probe note for /she/board (set by main.c Step 3a). */
void she_config_note_probe(bool exact, bool degraded);
bool she_config_probe_was_exact(void);
bool she_config_probe_was_degraded(void);

/* Validate one candidate against the resolved profile (pure — the import
 * loader, the boot loader and the host battery share it). Errors are counted
 * and the first lands in rep->reason with error_code "FW-SW-02". */
int she_config_validate(const she_board_desc_t *b, const she_cfg_t *cfg,
                        she_cfg_report_t *rep);

#ifdef __cplusplus
}
#endif

#endif /* SHE_CONFIG_H */
