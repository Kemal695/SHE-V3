/* =============================================================================
 * SHE V3 firmware — settings/she_settings.h
 * =============================================================================
 * KinCony-parity M4 (SHE-V3-KINCONY-PARITY-DESIGN §4.3 stores, §4.6 network
 * fields, §4.9 system actions; API contract §5 rows settings / settings/{store}
 * / export / import / sync-time / factory).
 *
 * WHAT THIS OWNS: the eight new NVS stores (she_sys, she_net, she_proto,
 * she_outputs, she_sensors, she_rf, she_ir, she_rules — all in the existing
 * she_nvs namespace, beside she_func / she_sw), their defaults per resolved
 * profile, their validation (the FULL §4.3 contract: every field, gated by
 * the board's capabilities), the masked view/export, and the all-or-nothing
 * she_settings_v1 bundle import with write -> verify -> apply and rollback.
 * func_cfg_v1 (she_config.c) is untouched.
 *
 * WHAT THIS NEVER OWNS: credentials (she_auth.c — bundles never carry
 * them), live relay writes (M5's she_out_apply), the network stack (M6's
 * she_net.c consumes this store), the protocol engines and rules engine
 * (M6/M7 consumers), RF/IR capture (M8). rf/ir/rules are stored as
 * schema-VALIDATED text sections here — their runtimes parse them later.
 *
 * Memory shape per the M3 discipline: the parser is a fixed-budget token
 * walker (no DOM, heap tokens held only for the duration of one parse);
 * the applied settings live in one module global (~6 KB .bss — §6 budget);
 * the battery never places a she_settings_t on the stack and the import
 * candidate is a single-shot heap copy; every emitter is bounded and fails
 * closed on overflow.
 * ==========================================================================*/

#ifndef SHE_SETTINGS_H
#define SHE_SETTINGS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ---- Schema + bounds ------------------------------------------------------*/
#define SHE_ST_SCHEMA          "she_settings_v1"

/* Mask sentinel: exactly what the export writes over every secret. Import
 * and PUT treat it (and, for pass fields, the empty string) as "keep the
 * stored value" so a page or bundle round-trip can never wipe a secret. */
#define SHE_ST_MASK            "\xE2\x80\xA2\xE2\x80\xA2\xE2\x80\xA2\xE2\x80\xA2"

#define SHE_ST_STORES          8u    /* sys net proto outputs sensors rf ir rules */
#define SHE_ST_NAME_MAX        8u    /* "outputs" / "sensors"                  */
#define SHE_ST_REASON_MAX      160u
#define SHE_ST_CODE_MAX        12u

/* Per-store text caps (NVS SZ entries top out at ~4000 B including the NUL;
 * every cap stays below that, and a section over budget is rejected with its
 * own precise reason). RULES_MAX 3072 holds the 16-rule envelope the
 * approved page allows: a minimal 1-if/1-then rule (with id/name) measures
 * 127 B, so 16 rules = 2,061 B; 3072 leaves ~33% headroom for longer
 * names/conditions. */
#define SHE_ST_SYS_MAX         160u
#define SHE_ST_NET_MAX         512u
#define SHE_ST_PROTO_MAX       512u
#define SHE_ST_OUT_MAX         1536u
#define SHE_ST_SENS_MAX        128u
#define SHE_ST_RF_MAX          768u
#define SHE_ST_IR_MAX          768u
#define SHE_ST_RULES_MAX       3072u

/* One section value (scratch buffer for the per-section tokenizer): the
 * largest section + NUL. Sections are tokenized ONE AT A TIME so the token
 * array never has to cover a whole bundle. */
#define SHE_ST_SECTION_MAX     (SHE_ST_RULES_MAX + 16u)

/* Token budget PER SECTION (not per bundle). Tokens are 8 B each
 * (off/len/type — numbers are re-parsed on demand), so 1280 tokens =
 * 10,240 B, inside the design's 12 KiB largest-block floor. Measured:
 * a minimal rule is 127 B / 49 tokens, 16 rules = 2,061 B / 801 tokens
 * (0.39 tokens/byte); 3,072 B of rules needs ~1,194 tokens, so 1280 covers
 * the envelope and a pathological tiny-token array beyond it fails closed
 * with "section too complex". */
#define SHE_ST_TOKENS_MAX      1280u
/* Masked view / bundle emit bound: worst case = 8 sections at their caps
 * (sys 160 + net 512 + proto 512 + outputs 1536 + sensors 128 + rf 768 +
 * ir 768 + rules 3072 = 7,456 B) + keys/schema. One caller-held heap block
 * (8 KiB), inside the 12 KiB floor. */
#define SHE_ST_EXPORT_MAX      8192u

#define SHE_OUT_MAX            32u    /* widest board in the family (A24)   */
#define SHE_ST_SENS_TH_MAX     10000.0
#define SHE_ST_DELAY_MAX       86400u
#define SHE_ST_INTERLOCK_MAX   15u
#define SHE_ST_HOST_MAX        32u    /* hostname, chars [A-Za-z0-9-]       */

/* NVS keys (she_nvs namespace). On target the single source is nvs_keys.h
 * (included by she_settings.c before this header when SHE_SETTINGS_TARGET_NVS
 * is defined); the literals keep the host battery self-contained. */
#ifdef SHE_NVS_KEYS_H
#define SHE_ST_KEY_SYS         SHE_NVS_KEY_SYS
#define SHE_ST_KEY_NET         SHE_NVS_KEY_NET
#define SHE_ST_KEY_PROTO       SHE_NVS_KEY_PROTO
#define SHE_ST_KEY_OUT         SHE_NVS_KEY_OUT
#define SHE_ST_KEY_SENS        SHE_NVS_KEY_SENS
#define SHE_ST_KEY_RF          SHE_NVS_KEY_RF
#define SHE_ST_KEY_IR          SHE_NVS_KEY_IR
#define SHE_ST_KEY_RULES       SHE_NVS_KEY_ST_RULES
#else
#define SHE_ST_KEY_SYS         "she_sys"
#define SHE_ST_KEY_NET         "she_net"
#define SHE_ST_KEY_PROTO       "she_proto"
#define SHE_ST_KEY_OUT         "she_outputs"
#define SHE_ST_KEY_SENS        "she_sensors"
#define SHE_ST_KEY_RF          "she_rf"
#define SHE_ST_KEY_IR          "she_ir"
#define SHE_ST_KEY_RULES       "she_rules"
#endif

/* ---- Profile handoff (built from the resolved she_board_desc_t by the
 *      target glue in main.c — battery passes its own) --------------------*/
#define SHE_ST_SENS_DHT22      0x01u
#define SHE_ST_SENS_MQ135      0x02u
#define SHE_ST_SENS_SOIL       0x04u

typedef struct {
    uint8_t  relay_count;               /* profile relays                  */
    uint8_t  input_count;               /* profile switch inputs           */
    uint8_t  sensors;                   /* SHE_ST_SENS_* bitmask           */
    bool     eth;                       /* Ethernet PHY on the profile      */
    bool     rs485;                      /* RS485 transceiver present       */
    bool     rf;                        /* 433 MHz receiver present        */
    bool     ir;                        /* IR receiver + emitter present   */
    bool     rtc;                       /* probe-confirmed RTC             */
    char     hostname_seed[16];         /* profile key, e.g. "bench24"     */
} she_settings_profile_t;

/* ---- The applied settings -------------------------------------------------*/
typedef enum {
    SHE_NET_AP = 0,
    SHE_NET_STA = 1,
    SHE_NET_ETH_FIRST = 2,
} she_net_mode_t;

typedef struct {
    /* she_sys */
    bool     sys_auto_adc;
    uint32_t sys_adc_period_s;           /* 1..86400, default 5             */
    uint32_t sys_debounce_ms;            /* 1..1000, default 30             */
    int64_t  sys_time_synced_at;          /* epoch s, 0 = never (not exported) */

    /* she_net — pass/ap_pass never echoed; kept here for the network
     * manager (M6) and persisted in NVS, which is encrypted at rest. */
    uint8_t  net_mode;                   /* she_net_mode_t                   */
    char     net_ssid[33];
    char     net_pass[65];
    char     net_hostname[33];
    char     net_ap_ssid[33];
    char     net_ap_pass[65];            /* "" = derived from the PoP label  */
    bool     net_static_en;
    char     net_ip[16], net_mask[16], net_gw[16];

    /* she_proto */
    bool     kc_http_en;                 /* default true, port 80            */
    uint16_t kc_http_port;
    char     kc_secret[33];              /* sw_ctl.cgi postpwd, write-only   */
    bool     kc_tcp_en;                 /* default false, port 4196         */
    uint16_t kc_tcp_port;
    bool     mb_en;                      /* requires rs485 on the profile    */
    uint8_t  mb_addr;                    /* 1..247                           */
    uint32_t mb_baud;                    /* 4800..115200, discrete           */
    uint8_t  mb_parity;                  /* 'N' / 'E' / 'O'                  */
    bool     tuya_en;
    char     tuya_license[33], tuya_uuid[33], tuya_pid[17], tuya_key[33];
    bool     mqtt_en;                    /* reserved false (§4.3)            */

    /* she_outputs: per channel {i, delay_s, interlock}                    */
    uint8_t  out_n;
    struct {
        uint8_t  i;
        uint32_t delay_s;                /* 0..86400 auto-off               */
        uint8_t  interlock;              /* 0 = none, else group 1..15      */
    } out[SHE_OUT_MAX];

    /* she_sensors: report thresholds (only where the profile has the sensor) */
    float    sen_dht22_t, sen_dht22_h;  /* defaults 0.5 / 2                */
    float    sen_mq135_v, sen_soil_v;   /* defaults 10 / 20                */

    /* she_rf / she_ir / she_rules: validated text (the M7/M8 consumers
     * parse these; the store, view and bundle carry them verbatim). */
    char     rf_txt[SHE_ST_RF_MAX];
    char     ir_txt[SHE_ST_IR_MAX];
    char     rules_txt[SHE_ST_RULES_MAX];
} she_settings_t;

/* ---- Status (§5 error codes) ----------------------------------------------*/
typedef enum {
    SHE_ST_OK = 0,
    SHE_ST_INVALID = 1,      /* FW-ST-01 section invalid, reason filled    */
    SHE_ST_UNKNOWN = 2,      /* FW-ST-02 no such store                      */
    SHE_ST_STORE = 3,        /* NVS backend / write-verify failure          */
} she_st_status_t;

typedef struct {
    she_st_status_t status;
    char     reason[SHE_ST_REASON_MAX];
    char     error_code[SHE_ST_CODE_MAX];   /* "" | "FW-ST-01" | "FW-ST-02" */
    char     applied[SHE_ST_STORES][SHE_ST_NAME_MAX];  /* import response   */
    int      applied_n;
    bool     used_defaults[SHE_ST_STORES];  /* boot report per store        */
} she_st_report_t;

/* ---- Storage backend (vtable — same shape as she_config.c / she_auth.c) ---*/
typedef struct {
    int  (*read_str)(void *ctx, const char *key, char *buf, size_t len);
    int  (*write_str)(void *ctx, const char *key, const char *value);
    int  (*erase)(void *ctx, const char *key);
    void *ctx;
} she_settings_io_t;

/* ---- API ------------------------------------------------------------------*/

/* Factory defaults per profile (§4.3 seed: eth_first on Ethernet boards,
 * AP otherwise; kc_http enabled on 80; modbus disabled; thresholds only
 * for sensors the profile carries; empty rf/ir/rules). */
void she_settings_defaults(const she_settings_profile_t *p, she_settings_t *s);

/* Boot (main.c): load each store; absent -> default (persisted); corrupt or
 * unparsable -> default for that store, recorded in the boot report —
 * settings stores carry no last-known-good twin (func_cfg_v1 has one). */
she_st_status_t she_settings_boot(const she_settings_io_t *io,
                                  const she_settings_profile_t *p);
const she_st_report_t *she_settings_boot_report(void);

/* The applied settings on target (NULL before a successful boot). */
const she_settings_t *she_settings_get(void);

/* PUT /she/settings/{store}: body is the store object, or an array for
 * rf/ir/rules. Validates the FULL section against the profile; masked /
 * empty secret fields keep the stored value; write -> verify -> apply. */
she_st_status_t she_settings_put(const she_settings_io_t *io,
                                 const she_settings_profile_t *p,
                                 const char *store, const char *json,
                                 she_st_report_t *rep);

/* Masked view (GET /she/settings) and bundle (GET /she/settings/export),
 * one emitter: schema + the eight sections, secrets replaced per the
 * sentinel rules; time_synced_at is device-local and never exported.
 * `out` is a caller-held heap buffer of SHE_ST_EXPORT_MAX. */
she_st_status_t she_settings_view(const she_settings_profile_t *p,
                                   const she_settings_t *s,
                                   char *out, size_t out_n);

/* POST /she/settings/import: parse + validate the WHOLE bundle against
 * the profile (all-or-nothing — a single bad section rejects the file and
 * nothing is applied), then commit every present section with
 * write -> verify -> apply and rollback of already-written stores on a
 * storage failure. Rollback re-emits the previous applied state (the old
 * `S`), so no per-store backup buffers are needed. Sections are tokenized
 * one at a time (SHE_ST_SECTION_MAX scratch + SHE_ST_TOKENS_MAX tokens);
 * peak heap is ~21 KB with a 10 KB largest block, inside the device's
 * runtime heap and the design's 12 KiB floor. Masked/empty secrets keep
 * their stored values. */
she_st_status_t she_settings_import(const she_settings_io_t *io,
                                    const she_settings_profile_t *p,
                                    const char *bundle,
                                    she_st_report_t *rep);

/* POST /she/system/sync-time (§4.9): persists the soft-clock epoch in the
 * sys store only when the board has a probe-confirmed RTC. */
she_st_status_t she_settings_note_time(const she_settings_io_t *io,
                                       int64_t epoch_s, bool rtc_present);

/* POST /she/system/factory (§4.9): erase the eight stores, reseed the
 * defaults, leave board identity / calibration / func_cfg_v1 to their own
 * owners (the existing config path wipes func_cfg_v1). */
she_st_status_t she_settings_factory(const she_settings_io_t *io,
                                     const she_settings_profile_t *p);

/* Target-only: NVS string backend (defined when built inside the image;
 * the host battery passes its own). */
#ifdef SHE_SETTINGS_TARGET_NVS
const she_settings_io_t *she_settings_io_nvs(void);
#endif

#ifdef __cplusplus
}
#endif

#endif /* SHE_SETTINGS_H */
