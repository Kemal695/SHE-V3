/* =============================================================================
 * SHE V3 firmware — factory_keygen.c
 * =============================================================================
 * FW-01 (High, P2): device half of the on-chip keypair + CSR factory flow.
 * See factory_keygen.h for the threat model and the flow; ADR-014 + D4 for the
 * decision; V3-FACTORY-OPS §3 for the process this implements.
 *
 * Transport: the boot console (UART0 over USB-serial) — the same link the
 * factory already uses for `verify-boot` log capture (V3-FACTORY-OPS §6.1
 * step 3). No new transport is introduced; the task installs the UART0
 * driver for interrupt-driven reads (esp_console's own pattern:
 * uart_driver_install + esp_vfs_dev_uart_use_driver) and serves one
 * line-based protocol:
 *
 *   SHE-KEYGEN HELLO        -> SHE-KEYGEN HELLO fw=... mac=<cn> state=EMPTY
 *   SHE-KEYGEN STATUS       -> SHE-KEYGEN STATUS state=... key=... cert=...
 *   SHE-KEYGEN KEYGEN       -> generate + persist the P-256 key (EMPTY only)
 *   SHE-KEYGEN CSR          -> PEM CSR between CSR BEGIN / CSR END lines
 *   SHE-KEYGEN CERT BEGIN   -> then paste the PEM cert; END CERTIFICATE stores
 *   SHE-KEYGEN CERT ABORT   -> cancel a cert receive in progress
 *
 * Key hygiene (the whole point of FW-01):
 *   - the private key is generated with mbedtls_ecp_gen_key() ON-CHIP and
 *     written straight to fctry NVS (SHE_FCTRY_KEY_KEY — the exact key
 *     she_mqtt.c:load_device_cert() and local_ctrl.c:read_fctry_pem() read);
 *   - the key PEM buffer is zeroised before free; key material is never
 *     logged and never emitted on any interface;
 *   - there is no getter for the key: the only operations are generate,
 *     CSR (public) and cert-receive (public, and checked with
 *     mbedtls_pk_check_pair() against the stored key before it is written);
 *   - KEYGEN is refused once a key exists — regenerating would orphan the
 *     cert step-ca already signed for the old public key.
 *
 * At rest, the key is protected by Flash Encryption / NVS encryption on a
 * production unit (CONFIG_NVS_ENCRYPTION=y + the nvs.keys partition, eFuse
 * sequence per ADR-013 / CANONICAL-DECISIONS P0-3). This module does not
 * change how fctry is opened — it uses the same nvs_open_from_partition()
 * calls as every other fctry consumer, so an encrypted production partition
 * and the current bench (unencrypted devkit) both work unchanged.
 *
 * HOST-VERIFIABLE: the policy block below (FW-01 POLICY BLOCK) is plain C99
 * with ZERO ESP-IDF/mbedTLS dependencies. firmware/v3/host-verify/run.sh §5
 * extracts it VERBATIM and runs the assertion battery in test_fw01.c. Keep it
 * pure — an #include of anything ESP breaks the harness on purpose.
 * ==========================================================================*/

#include "factory_keygen.h"
#include "nvs_keys.h"

#include "esp_log.h"
#include "esp_mac.h"           /* esp_read_mac() — eFuse MAC fallback */
#include "nvs.h"
#include "nvs_flash.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "driver/uart.h"       /* uart_driver_install() on the console port */
#include "esp_vfs_dev.h"       /* esp_vfs_dev_uart_use_driver() */

#include "mbedtls/entropy.h"
#include "mbedtls/ctr_drbg.h"
#include "mbedtls/pk.h"
#include "mbedtls/ecp.h"
#include "mbedtls/x509_csr.h"
#include "mbedtls/x509_crt.h"

#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <stdarg.h>

static const char *TAG = "factory_keygen";

/* === FW-01 POLICY BLOCK BEGIN (host-verified: host-verify/run.sh §5) ======== */
/* Everything between BEGIN and END is plain C99 over stdint/stdbool/string/
 * ctype. The device half calls into it; the host harness compiles it alone. */

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
#include <string.h>
#include <ctype.h>

/* Slot states, derived fresh from fctry NVS on every command (no caching —
 * NVS is the single source of truth, and a re-flash between two commands must
 * be observed, not papered over). */
typedef enum {
    FK_SLOT_EMPTY = 0,     /* no device_key in fctry                       */
    FK_SLOT_KEYED = 1,     /* device_key present, device_cert missing      */
    FK_SLOT_COMPLETE = 2,  /* device_key + device_cert — factory done      */
} fk_slot_state_t;

typedef enum {
    FK_CMD_UNKNOWN = 0,
    FK_CMD_HELLO,
    FK_CMD_STATUS,
    FK_CMD_KEYGEN,
    FK_CMD_CSR,
    FK_CMD_CERT_BEGIN,
    FK_CMD_CERT_ABORT,
} fk_cmd_t;

#define FK_CMD_PREFIX       "SHE-KEYGEN "
#define FK_MAC_HEX_LEN      12u   /* CN = 12 lowercase hex chars, no colons */
#define FK_SUBJECT_MAX      20u   /* "CN=" + 12 hex + NUL, padded           */
#define FK_CERT_MIN_LEN     100u  /* sanity floor for a parseable PEM cert  */
#define FK_CERT_MAX_LEN     3000u /* << NVS single-entry limit (~4 KB)      */
#define FK_PEM_LINE_MAX     96u   /* longest accepted base64 body line      */
#define FK_PEM_BEGIN_CERT   "-----BEGIN CERTIFICATE-----"
#define FK_PEM_END_CERT     "-----END CERTIFICATE-----"

/* CN format: the backend's EMQX auth requires clientid == cn, and
 * she_mqtt.c builds its client_id as "lowercase, colons stripped"
 * (10:06:1C:AE:53:28 -> 10061cae5328). The CSR subject MUST use the same
 * 12-char lowercase form or the issued cert can never authenticate. */
static int fk_normalize_mac(const char *mac, char *out, size_t out_len)
{
    if (mac == NULL || out == NULL || out_len < FK_MAC_HEX_LEN + 1u) {
        return -1;
    }
    size_t o = 0;
    for (const char *p = mac; *p != '\0'; p++) {
        if (isxdigit((unsigned char)*p)) {
            if (o >= FK_MAC_HEX_LEN) {
                return -1;                 /* more than 12 hex digits */
            }
            out[o++] = (char)tolower((unsigned char)*p);
        }
        /* separators (':' '-' '.' ' ' ...) are simply skipped */
    }
    out[o] = '\0';
    return (o == FK_MAC_HEX_LEN) ? 0 : -1;  /* fewer than 12 is bad too */
}

static int fk_csr_subject(const char *mac, char *out, size_t out_len)
{
    char cn[FK_MAC_HEX_LEN + 1u];
    if (fk_normalize_mac(mac, cn, sizeof(cn)) != 0) {
        return -1;
    }
    if (out == NULL || out_len < FK_SUBJECT_MAX) {
        return -1;
    }
    /* plain strcpy-sized copy: "CN=" + 12 + NUL = 16 < FK_SUBJECT_MAX */
    out[0] = 'C'; out[1] = 'N'; out[2] = '=';
    memcpy(out + 3, cn, FK_MAC_HEX_LEN + 1u);
    return 0;
}

static fk_slot_state_t fk_slot_state(bool has_key, bool has_cert)
{
    if (has_key) {
        return has_cert ? FK_SLOT_COMPLETE : FK_SLOT_KEYED;
    }
    /* a cert without a key is a corrupt slot, not a state — treat as EMPTY
     * so KEYGEN can repair it (the cert-mismatch check on receive protects
     * against the resulting mismatched pair ever being completed). */
    return FK_SLOT_EMPTY;
}

static const char *fk_slot_name(fk_slot_state_t st)
{
    switch (st) {
    case FK_SLOT_COMPLETE: return "COMPLETE";
    case FK_SLOT_KEYED:    return "KEYED";
    default:               return "EMPTY";
    }
}

/* KEYGEN only from EMPTY: never regenerate over an existing key. If a cert
 * was already signed for the old public key, replacing the key orphans it —
 * the backend would hold a device_certs row that matches nothing on-device. */
static bool fk_may_generate_key(fk_slot_state_t st)
{
    return st == FK_SLOT_EMPTY;
}

/* The CSR is public data and re-emitting it is harmless (e.g. the workstation
 * retrying the step-ca round-trip); it just must not be possible keyless. */
static bool fk_may_emit_csr(fk_slot_state_t st)
{
    return st != FK_SLOT_EMPTY;
}

/* Accept a cert only into a KEYED slot: EMPTY has no key to match the cert
 * against, and COMPLETE is already provisioned (no silent replacement —
 * re-provisioning goes through the documented reflash recovery). */
static bool fk_may_accept_cert(fk_slot_state_t st)
{
    return st == FK_SLOT_KEYED;
}

/* Trim trailing CR/LF and leading spaces in place; return the new length. */
static size_t fk_trim_line(char *s)
{
    if (s == NULL) {
        return 0;
    }
    size_t len = strlen(s);
    while (len > 0 && (s[len - 1] == '\n' || s[len - 1] == '\r')) {
        s[--len] = '\0';
    }
    size_t start = 0;
    while (s[start] == ' ' || s[start] == '\t') {
        start++;
    }
    if (start > 0) {
        memmove(s, s + start, len - start + 1u);
        len -= start;
    }
    return len;
}

static bool fk_line_equals(const char *line, const char *literal)
{
    return line != NULL && strcmp(line, literal) == 0;
}

static bool fk_pem_cert_begin_line(const char *line)
{
    return fk_line_equals(line, FK_PEM_BEGIN_CERT);
}

static bool fk_pem_cert_end_line(const char *line)
{
    return fk_line_equals(line, FK_PEM_END_CERT);
}

/* A PEM body line: 1..FK_PEM_LINE_MAX-1 chars, base64 alphabet only. */
static bool fk_pem_body_line_ok(const char *line)
{
    if (line == NULL) {
        return false;
    }
    size_t n = 0;
    for (const char *p = line; *p != '\0'; p++) {
        const char c = *p;
        const bool b64 = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
                         (c >= '0' && c <= '9') || c == '+' || c == '/' || c == '=';
        if (!b64) {
            return false;
        }
        if (++n >= FK_PEM_LINE_MAX) {
            return false;
        }
    }
    return n > 0;
}

/* Whole-buffer PEM check before mbedtls ever sees it: right markers, sane
 * size, every body line base64. This is the gate that keeps garbage out of
 * NVS (where it would only surface much later, as an opaque mTLS handshake
 * failure in the customer's home). */
static bool fk_pem_cert_wellformed(const char *pem, size_t len)
{
    if (pem == NULL || len < FK_CERT_MIN_LEN || len > FK_CERT_MAX_LEN) {
        return false;
    }
    /* Work on a line-scan over the buffer: first line must be BEGIN, the
     * last non-empty line must be END, everything between must be body-ok. */
    size_t i = 0;
    bool seen_begin = false;
    bool seen_end = false;
    bool seen_body = false;
    size_t body_lines = 0;
    char tmp[FK_PEM_LINE_MAX];
    while (i < len) {
        size_t j = i;
        size_t t = 0;
        while (j < len && pem[j] != '\n' && pem[j] != '\r' && t + 1u < sizeof(tmp)) {
            tmp[t++] = pem[j++];
        }
        tmp[t] = '\0';
        /* skip the (optional) EOL bytes */
        while (j < len && (pem[j] == '\n' || pem[j] == '\r')) {
            j++;
        }
        const size_t tlen = fk_trim_line(tmp);
        if (tlen == 0) {
            i = j;
            continue;
        }
        if (!seen_begin) {
            if (fk_pem_cert_begin_line(tmp)) {
                seen_begin = true;
            }
            /* leading junk before BEGIN is rejected */
            else {
                return false;
            }
        } else if (seen_end) {
            return false;                  /* content after the END marker */
        } else if (fk_pem_cert_end_line(tmp)) {
            seen_end = true;
        } else if (fk_pem_body_line_ok(tmp)) {
            seen_body = true;
            body_lines++;
        } else {
            return false;
        }
        i = j;
    }
    return seen_begin && seen_end && seen_body && body_lines >= 1u;
}

/* Parse "SHE-KEYGEN <SUB>" (case-sensitive, one word). Anything else —
 * including boot-log noise a tool might echo back — is UNKNOWN and ignored. */
static fk_cmd_t fk_parse_command(const char *line)
{
    if (line == NULL) {
        return FK_CMD_UNKNOWN;
    }
    const size_t plen = strlen(FK_CMD_PREFIX);
    if (strncmp(line, FK_CMD_PREFIX, plen) != 0) {
        return FK_CMD_UNKNOWN;
    }
    const char *sub = line + plen;
    if (strcmp(sub, "HELLO") == 0)       return FK_CMD_HELLO;
    if (strcmp(sub, "STATUS") == 0)      return FK_CMD_STATUS;
    if (strcmp(sub, "KEYGEN") == 0)      return FK_CMD_KEYGEN;
    if (strcmp(sub, "CSR") == 0)         return FK_CMD_CSR;
    if (strcmp(sub, "CERT BEGIN") == 0)  return FK_CMD_CERT_BEGIN;
    if (strcmp(sub, "CERT ABORT") == 0)  return FK_CMD_CERT_ABORT;
    return FK_CMD_UNKNOWN;
}
/* === FW-01 POLICY BLOCK END ================================================= */

/* ---- Device-only constants ------------------------------------------------ */

/* The bench + factory console: UART0 behind the CH340/FT232 USB bridge.
 * FIRMWARE-BUILD-FLASH.md §1 pins the console baud at 115200. */
#define FK_UART_NUM         UART_NUM_0
#define FK_UART_RX_BUF      1024u
/* Command lines and PEM body lines both fit (body policy caps at 96). */
#define FK_LINE_MAX         128
/* mbedtls scratch: SEC1 P-256 key PEM ≈ 230 B, CSR PEM ≈ 600 B, cert ≈ 1 KB.
 * Allocated on the heap, NOT the task stack — main.c's small-stack lessons. */
#define FK_KEY_PEM_MAX      512u
#define FK_CSR_PEM_MAX      2048u
#define FK_TASK_STACK       4096u
#define FK_TASK_PRIO        3u

static bool s_task_running = false;

/* ---- fctry NVS helpers (same pattern as she_mqtt.c / main.c Step 7) ------- */

static bool fk_fctry_len(const char *key, size_t *len_out)
{
    nvs_handle_t h;
    if (nvs_open_from_partition("fctry", SHE_FCTRY_NAMESPACE, NVS_READONLY, &h) != ESP_OK) {
        return false;
    }
    size_t len = 0;
    bool ok = (nvs_get_str(h, key, NULL, &len) == ESP_OK) && len > 0;
    nvs_close(h);
    if (ok && len_out) {
        *len_out = len;
    }
    return ok;
}

static bool fk_fctry_get_str(const char *key, char *out, size_t out_len)
{
    nvs_handle_t h;
    if (nvs_open_from_partition("fctry", SHE_FCTRY_NAMESPACE, NVS_READONLY, &h) != ESP_OK) {
        return false;
    }
    size_t len = out_len;
    bool ok = (nvs_get_str(h, key, out, &len) == ESP_OK);
    nvs_close(h);
    return ok;
}

static esp_err_t fk_fctry_put_str(const char *key, const char *value)
{
    nvs_handle_t h;
    esp_err_t err = nvs_open_from_partition("fctry", SHE_FCTRY_NAMESPACE,
                                            NVS_READWRITE, &h);
    if (err != ESP_OK) {
        return err;
    }
    err = nvs_set_str(h, key, value);
    if (err == ESP_OK) {
        err = nvs_commit(h);          /* a lost key = a lost identity: commit */
    }
    nvs_close(h);
    return err;
}

/* The MAC the factory wrote into the identity image (colon form); falls back
 * to the eFuse MAC (what ble_provisioning.c does when fctry is empty). Both
 * normalize to the same CN on a healthy line. */
static bool fk_get_mac_colon(char *out, size_t out_len)
{
    if (out_len < 18u) {
        return false;
    }
    if (fk_fctry_get_str(SHE_FCTRY_KEY_MAC, out, out_len)) {
        return true;
    }
    uint8_t raw[6] = {0};
    if (esp_read_mac(raw, ESP_MAC_WIFI_STA) != ESP_OK) {
        return false;
    }
    snprintf(out, out_len, "%02X:%02X:%02X:%02X:%02X:%02X",
             raw[0], raw[1], raw[2], raw[3], raw[4], raw[5]);
    return true;
}

/* ---- Command handlers ------------------------------------------------------ */

static void fk_reply(const char *fmt, ...)
{
    /* Protocol lines are plain printf (no log timestamps/colors), so the
     * factory tool can match them exactly. ESP_LOGx stays for humans. */
    va_list ap;
    va_start(ap, fmt);
    vprintf(fmt, ap);
    va_end(ap);
    printf("\n");
    fflush(stdout);
}

static void fk_cmd_hello(void)
{
    char mac[18] = {0};
    char cn[FK_MAC_HEX_LEN + 1u] = {0};
    const bool have_mac = fk_get_mac_colon(mac, sizeof(mac)) &&
                          fk_normalize_mac(mac, cn, sizeof(cn)) == 0;
    fk_reply("SHE-KEYGEN HELLO fw=%s mac=%s state=%s",
             CONFIG_SHE_FIRMWARE_VERSION,
             have_mac ? cn : "unknown",
             fk_slot_name(fk_slot_state(fk_fctry_len(SHE_FCTRY_KEY_KEY, NULL),
                                        fk_fctry_len(SHE_FCTRY_KEY_CERT, NULL))));
    fk_reply("SHE-KEYGEN PROTOCOL cmds=HELLO,STATUS,KEYGEN,CSR,'CERT BEGIN','CERT ABORT'");
}

static void fk_cmd_status(void)
{
    size_t key_len = 0, cert_len = 0;
    const bool has_key = fk_fctry_len(SHE_FCTRY_KEY_KEY, &key_len);
    const bool has_cert = fk_fctry_len(SHE_FCTRY_KEY_CERT, &cert_len);
    fk_reply("SHE-KEYGEN STATUS state=%s key_bytes=%u cert_bytes=%u",
             fk_slot_name(fk_slot_state(has_key, has_cert)),
             has_key ? (unsigned)key_len : 0u,
             has_cert ? (unsigned)cert_len : 0u);
}

/* Generate the P-256 keypair on-chip and persist it. The key never leaves
 * this function's heap buffer except into fctry NVS. */
static void fk_handle_keygen(void)
{
    fk_slot_state_t st = fk_slot_state(fk_fctry_len(SHE_FCTRY_KEY_KEY, NULL),
                                       fk_fctry_len(SHE_FCTRY_KEY_CERT, NULL));
    if (!fk_may_generate_key(st)) {
        fk_reply("SHE-KEYGEN KEYGEN ALREADY state=%s", fk_slot_name(st));
        return;
    }

    mbedtls_entropy_context entropy;
    mbedtls_ctr_drbg_context drbg;
    mbedtls_pk_context pk;
    unsigned char *pem = NULL;
    int ret = 0;

    mbedtls_entropy_init(&entropy);
    mbedtls_ctr_drbg_init(&drbg);
    mbedtls_pk_init(&pk);

    pem = malloc(FK_KEY_PEM_MAX);
    if (pem == NULL) {
        fk_reply("SHE-KEYGEN KEYGEN ERR no_mem");
        goto cleanup;
    }

    ret = mbedtls_ctr_drbg_seed(&drbg, mbedtls_entropy_func, &entropy, NULL, 0);
    if (ret != 0) {
        ESP_LOGE(TAG, "ctr_drbg_seed failed: -0x%04x", (unsigned)-ret);
        fk_reply("SHE-KEYGEN KEYGEN ERR rng");
        goto cleanup;
    }

    ret = mbedtls_pk_setup(&pk, mbedtls_pk_info_from_type(MBEDTLS_PK_ECKEY));
    if (ret != 0) {
        ESP_LOGE(TAG, "pk_setup failed: -0x%04x", (unsigned)-ret);
        fk_reply("SHE-KEYGEN KEYGEN ERR pk");
        goto cleanup;
    }

    ret = mbedtls_ecp_gen_key(MBEDTLS_ECP_DP_SECP256R1, mbedtls_pk_ec(pk),
                              mbedtls_ctr_drbg_random, &drbg);
    if (ret != 0) {
        ESP_LOGE(TAG, "ecp_gen_key failed: -0x%04x", (unsigned)-ret);
        fk_reply("SHE-KEYGEN KEYGEN ERR gen");
        goto cleanup;
    }

    /* SEC1 "-----BEGIN EC PRIVATE KEY-----" — the classic EC form the mTLS
     * stack parses without ambiguity (see scripts/issue-device-cert.py) and
     * the same form the legacy workstation flow used to flash, so the reader
     * side (she_mqtt.c / local_ctrl.c) needs no change. */
    ret = mbedtls_pk_write_key_pem(&pk, pem, FK_KEY_PEM_MAX);
    if (ret != 0) {
        ESP_LOGE(TAG, "pk_write_key_pem failed: -0x%04x", (unsigned)-ret);
        fk_reply("SHE-KEYGEN KEYGEN ERR pem");
        goto cleanup;
    }

    esp_err_t err = fk_fctry_put_str(SHE_FCTRY_KEY_KEY, (const char *)pem);
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "fctry write '%s' failed: %s", SHE_FCTRY_KEY_KEY,
                 esp_err_to_name(err));
        fk_reply("SHE-KEYGEN KEYGEN ERR nvs");
        goto cleanup;
    }

    ESP_LOGI(TAG, "Generated ECDSA P-256 keypair on-chip (curve=secp256r1, "
                  "%u-byte PEM) — private key never leaves the device",
             (unsigned)strlen((const char *)pem));
    fk_reply("SHE-KEYGEN KEYGEN OK curve=secp256r1");

cleanup:
    /* Private-key hygiene: wipe before free, always. */
    if (pem != NULL) {
        memset(pem, 0, FK_KEY_PEM_MAX);
        free(pem);
    }
    mbedtls_pk_free(&pk);
    mbedtls_ctr_drbg_free(&drbg);
    mbedtls_entropy_free(&entropy);
}

/* Load the stored key, build the CSR (CN = normalized MAC), emit as PEM. */
static void fk_handle_csr(void)
{
    if (!fk_may_emit_csr(fk_slot_state(fk_fctry_len(SHE_FCTRY_KEY_KEY, NULL),
                                       fk_fctry_len(SHE_FCTRY_KEY_CERT, NULL)))) {
        fk_reply("SHE-KEYGEN CSR ERR no_key");
        return;
    }

    char mac[18] = {0};
    char subject[FK_SUBJECT_MAX];
    char *key_pem = NULL;
    unsigned char *csr_pem = NULL;
    mbedtls_pk_context pk;
    mbedtls_ctr_drbg_context drbg;
    mbedtls_entropy_context entropy;
    mbedtls_x509write_csr csr;
    int ret = 0;

    mbedtls_pk_init(&pk);
    mbedtls_ctr_drbg_init(&drbg);
    mbedtls_entropy_init(&entropy);
    mbedtls_x509write_csr_init(&csr);

    if (!fk_get_mac_colon(mac, sizeof(mac)) ||
        fk_csr_subject(mac, subject, sizeof(subject)) != 0) {
        ESP_LOGE(TAG, "No usable MAC for the CSR subject (fctry %s + eFuse both failed)",
                 SHE_FCTRY_KEY_MAC);
        fk_reply("SHE-KEYGEN CSR ERR no_mac");
        goto cleanup;
    }

    size_t key_len = 0;
    if (!fk_fctry_len(SHE_FCTRY_KEY_KEY, &key_len) || key_len > FK_KEY_PEM_MAX) {
        fk_reply("SHE-KEYGEN CSR ERR key_read");
        goto cleanup;
    }
    key_pem = malloc(key_len);
    csr_pem = malloc(FK_CSR_PEM_MAX);
    if (key_pem == NULL || csr_pem == NULL) {
        fk_reply("SHE-KEYGEN CSR ERR no_mem");
        goto cleanup;
    }
    if (!fk_fctry_get_str(SHE_FCTRY_KEY_KEY, key_pem, key_len)) {
        fk_reply("SHE-KEYGEN CSR ERR key_read");
        goto cleanup;
    }
    /* key_pem is NUL-terminated by NVS (every existing reader relies on that) */
    /* mbedtls 3.x (the local IDF 5.1.4 bundles 3.5.2, not 2.28) takes RNG
     * args on parse_key — seed the DRBG BEFORE the parse. The real 5.1.4
     * build caught the drift; the host 5b gate now compiles against the
     * same 3.5.2 headers. */
    ret = mbedtls_ctr_drbg_seed(&drbg, mbedtls_entropy_func, &entropy, NULL, 0);
    if (ret != 0) {
        fk_reply("SHE-KEYGEN CSR ERR rng");
        goto cleanup;
    }
    ret = mbedtls_pk_parse_key(&pk, (const unsigned char *)key_pem,
                               strlen(key_pem) + 1u, NULL, 0,
                               mbedtls_ctr_drbg_random, &drbg);
    if (ret != 0) {
        ESP_LOGE(TAG, "stored device_key failed to parse: -0x%04x", (unsigned)-ret);
        fk_reply("SHE-KEYGEN CSR ERR key_parse");
        goto cleanup;
    }

    mbedtls_x509write_csr_set_md_alg(&csr, MBEDTLS_MD_SHA256);
    mbedtls_x509write_csr_set_key(&csr, &pk);
    ret = mbedtls_x509write_csr_set_subject_name(&csr, subject);
    if (ret != 0) {
        ESP_LOGE(TAG, "csr subject '%s' rejected: -0x%04x", subject, (unsigned)-ret);
        fk_reply("SHE-KEYGEN CSR ERR subject");
        goto cleanup;
    }

    ret = mbedtls_x509write_csr_pem(&csr, csr_pem, FK_CSR_PEM_MAX,
                                    mbedtls_ctr_drbg_random, &drbg);
    if (ret != 0) {
        ESP_LOGE(TAG, "csr write failed: -0x%04x", (unsigned)-ret);
        fk_reply("SHE-KEYGEN CSR ERR write");
        goto cleanup;
    }

    ESP_LOGI(TAG, "Emitting CSR (subject %s) — public data, safe for the wire", subject);
    fk_reply("SHE-KEYGEN CSR BEGIN");
    {
        size_t pem_len = strlen((const char *)csr_pem);
        if (pem_len == 0) {                 /* paranoid; write_csr failed first */
            fk_reply("SHE-KEYGEN CSR ERR write");
            goto cleanup;
        }
        printf("%s", (const char *)csr_pem);
        if (csr_pem[pem_len - 1u] != '\n') {
            printf("\n");
        }
    }
    fflush(stdout);
    fk_reply("SHE-KEYGEN CSR END");

cleanup:
    if (key_pem != NULL) {
        memset(key_pem, 0, key_len);   /* private material: wipe before free */
        free(key_pem);
    }
    if (csr_pem != NULL) {
        free(csr_pem);                 /* CSR is public — no wipe needed */
    }
    mbedtls_x509write_csr_free(&csr);
    mbedtls_pk_free(&pk);
    mbedtls_ctr_drbg_free(&drbg);
    mbedtls_entropy_free(&entropy);
}

/* Receive the signed cert: PEM lines until END CERTIFICATE, then validate
 * (policy check + mbedtls parse + public-key match against the stored key)
 * and persist to fctry NVS. */
static void fk_receive_cert(void)
{
    if (!fk_may_accept_cert(fk_slot_state(fk_fctry_len(SHE_FCTRY_KEY_KEY, NULL),
                                         fk_fctry_len(SHE_FCTRY_KEY_CERT, NULL)))) {
        fk_reply("SHE-KEYGEN CERT ERR not_keyed");
        return;
    }
    fk_reply("SHE-KEYGEN CERT READY (send PEM lines; '%sCERT ABORT' cancels)",
             FK_CMD_PREFIX);

    char line[FK_LINE_MAX];
    char *cert = malloc(FK_CERT_MAX_LEN + 1u);
    if (cert == NULL) {
        fk_reply("SHE-KEYGEN CERT ERR no_mem");
        return;
    }
    size_t cert_len = 0;
    bool receiving = false;
    bool aborted = false;

    while (fgets(line, sizeof(line), stdin) != NULL) {
        (void)fk_trim_line(line);

        if (strcmp(line, FK_CMD_PREFIX "CERT ABORT") == 0) {
            aborted = true;
            break;
        }
        if (!receiving) {
            if (fk_pem_cert_begin_line(line)) {
                receiving = true;
                cert_len = 0;
            }
            /* anything before BEGIN is ignored (operator pastes, tool banners) */
            continue;
        }
        if (fk_pem_cert_end_line(line)) {
            int n = snprintf(cert + cert_len, FK_CERT_MAX_LEN + 1u - cert_len,
                             "%s\n", line);
            if (n < 0 || (size_t)n >= FK_CERT_MAX_LEN + 1u - cert_len) {
                fk_reply("SHE-KEYGEN CERT ERR too_big");
                aborted = true;
                break;
            }
            cert_len += (size_t)n;
            break;                     /* fall through to validation */
        }
        if (!fk_pem_body_line_ok(line)) {
            fk_reply("SHE-KEYGEN CERT ERR bad_line");
            aborted = true;
            break;
        }
        int n = snprintf(cert + cert_len, FK_CERT_MAX_LEN + 1u - cert_len,
                         "%s\n", line);
        if (n < 0 || (size_t)n >= FK_CERT_MAX_LEN + 1u - cert_len) {
            fk_reply("SHE-KEYGEN CERT ERR too_big");
            aborted = true;
            break;
        }
        cert_len += (size_t)n;
    }

    if (aborted || !receiving) {
        fk_reply("SHE-KEYGEN CERT %s", receiving ? "ABORTED" : "TIMEOUT");
        free(cert);
        return;
    }

    if (!fk_pem_cert_wellformed(cert, cert_len)) {
        fk_reply("SHE-KEYGEN CERT ERR malformed");
        free(cert);
        return;
    }

    /* Parse + match: the cert's public key must be the stored key's public
     * half, or the workstation sent the wrong unit's cert (or garbage). */
    mbedtls_x509_crt crt;
    mbedtls_pk_context key_pk;
    char *key_pem = NULL;
    /* mbedtls 3.x: parse_key and check_pair take RNG args. */
    mbedtls_ctr_drbg_context drbg;
    mbedtls_entropy_context entropy;
    mbedtls_x509_crt_init(&crt);
    mbedtls_pk_init(&key_pk);
    mbedtls_ctr_drbg_init(&drbg);
    mbedtls_entropy_init(&entropy);
    int rng_seeded = (mbedtls_ctr_drbg_seed(&drbg, mbedtls_entropy_func,
                                            &entropy, NULL, 0) == 0);

    int ret = mbedtls_x509_crt_parse(&crt, (const unsigned char *)cert, cert_len + 1u);
    if (ret != 0) {
        ESP_LOGE(TAG, "cert parse failed: -0x%04x", (unsigned)-ret);
        fk_reply("SHE-KEYGEN CERT ERR parse");
        goto out;
    }

    size_t key_len = 0;
    if (fk_fctry_len(SHE_FCTRY_KEY_KEY, &key_len) && key_len <= FK_KEY_PEM_MAX) {
        key_pem = malloc(key_len);
    }
    if (!rng_seeded || key_pem == NULL ||
        !fk_fctry_get_str(SHE_FCTRY_KEY_KEY, key_pem, key_len) ||
        mbedtls_pk_parse_key(&key_pk, (const unsigned char *)key_pem,
                             strlen(key_pem) + 1u, NULL, 0,
                             mbedtls_ctr_drbg_random, &drbg) != 0) {
        fk_reply("SHE-KEYGEN CERT ERR key_read");
        goto out;
    }

    if (mbedtls_pk_check_pair(&crt.pk, &key_pk,
                              mbedtls_ctr_drbg_random, &drbg) != 0) {
        ESP_LOGE(TAG, "cert public key does NOT match the stored device key — "
                      "refusing to store");
        fk_reply("SHE-KEYGEN CERT ERR key_mismatch");
        goto out;
    }

    {
        esp_err_t err = fk_fctry_put_str(SHE_FCTRY_KEY_CERT, cert);
        if (err != ESP_OK) {
            ESP_LOGE(TAG, "fctry write '%s' failed: %s", SHE_FCTRY_KEY_CERT,
                     esp_err_to_name(err));
            fk_reply("SHE-KEYGEN CERT ERR nvs");
            goto out;
        }
    }

    {
        char subject_dn[128];
        if (mbedtls_x509_dn_gets(subject_dn, sizeof(subject_dn), &crt.subject) > 0) {
            ESP_LOGI(TAG, "Stored device cert (%u bytes, %s)", (unsigned)cert_len,
                     subject_dn);
        } else {
            ESP_LOGI(TAG, "Stored device cert (%u bytes)", (unsigned)cert_len);
        }
    }
    fk_reply("SHE-KEYGEN CERT OK bytes=%u", (unsigned)cert_len);

out:
    if (key_pem != NULL) {
        memset(key_pem, 0, key_len);
        free(key_pem);
    }
    mbedtls_pk_free(&key_pk);
    mbedtls_x509_crt_free(&crt);
    mbedtls_ctr_drbg_free(&drbg);
    mbedtls_entropy_free(&entropy);
    free(cert);
}

/* ---- Console task ---------------------------------------------------------- */

static void fk_task(void *arg)
{
    static char line[FK_LINE_MAX];

    /* Interrupt-driven console reads — the esp_console pattern (IDF console
     * example): install the driver, then hand stdin/stdout to it. Log output
     * keeps flowing through the same VFS. */
    esp_err_t err = uart_driver_install(FK_UART_NUM, FK_UART_RX_BUF, 0, 0, NULL, 0);
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "UART%u driver install failed: %s — factory console dead",
                 (unsigned)FK_UART_NUM, esp_err_to_name(err));
        vTaskDelete(NULL);
        return;
    }
    esp_vfs_dev_uart_use_driver(FK_UART_NUM);

    ESP_LOGI(TAG, "Factory keygen console ready (FW-01 on-chip keygen, ADR-014)");
    fk_reply("SHE-KEYGEN READY fw=%s", CONFIG_SHE_FIRMWARE_VERSION);
    fk_cmd_hello();

    for (;;) {
        if (fgets(line, sizeof(line), stdin) == NULL) {
            /* Should not happen with the driver installed; never spin hot. */
            vTaskDelay(pdMS_TO_TICKS(100));
            continue;
        }
        (void)fk_trim_line(line);
        if (line[0] == '\0') {
            continue;                  /* stray EOL from a terminal or tool */
        }

        switch (fk_parse_command(line)) {
        case FK_CMD_HELLO:      fk_cmd_hello();   break;
        case FK_CMD_STATUS:     fk_cmd_status();  break;
        case FK_CMD_KEYGEN:     fk_handle_keygen(); break;
        case FK_CMD_CSR:        fk_handle_csr();  break;
        case FK_CMD_CERT_BEGIN: fk_receive_cert(); break;
        case FK_CMD_CERT_ABORT: fk_reply("SHE-KEYGEN CERT ABORTED"); break;
        default:
            /* Non-protocol input (operator typo) gets an explicit refusal;
             * boot-log noise never reaches stdin, so this cannot spam. */
            fk_reply("SHE-KEYGEN ERR unknown_cmd");
            break;
        }
    }
}

esp_err_t factory_keygen_start(void)
{
    if (s_task_running) {
        return ESP_ERR_INVALID_STATE;
    }
    BaseType_t ok = xTaskCreate(fk_task, "factory_keygen",
                                FK_TASK_STACK, NULL, FK_TASK_PRIO, NULL);
    if (ok != pdPASS) {
        return ESP_ERR_NO_MEM;
    }
    s_task_running = true;
    return ESP_OK;
}
