/* test_fw01.c — FW-01 on-chip keygen policy battery.
 *
 * Compiled against the FW-01 POLICY BLOCK extracted VERBATIM from
 * firmware/v3/main/factory_keygen.c (the extraction is in run.sh §5, so this
 * always exercises the current file, never a stale copy). The policy
 * constants are duplicated here as a tripwire, exactly like test_backoff.c:
 * change one in the module and this battery must be re-tuned in the same
 * commit.
 *
 * What is NOT tested here (needs mbedtls/NVS/UART — device-only, covered by
 * the §5 real-mbedtls-header syntax check + factory-floor QC):
 *   key generation itself, CSR PEM emission, cert parse + key match, NVS
 *   persistence, console I/O.
 */
#include <assert.h>
#include <stdio.h>
#include <string.h>

/* ---- tripwire constants (must match factory_keygen.c policy block) ---- */
#define T_MAC_HEX_LEN      12u
#define T_SUBJECT_MAX      20u
#define T_CERT_MIN_LEN     100u
#define T_CERT_MAX_LEN     3000u
#define T_PEM_LINE_MAX     96u

/* The extracted block defines these; the tripwires above must agree. */
#include "fw01_policy.inc"

static int passed = 0;
#define CHECK(cond) do { \
    if (!(cond)) { printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); return 1; } \
    passed++; \
} while (0)

/* A realistic well-formed PEM cert shape (fake base64 body). */
#define GOOD_CERT \
    "-----BEGIN CERTIFICATE-----\n" \
    "MIIB0aCCAr2gAwIBAgIQdH2z9mBlO3wYqfGk1jXpQjAKBggqhkjOPQQDAjBHMQsw\n" \
    "CQYDVQQGEwJFVDEPMA0GA1UECgwGU0hFIEVUMRcwFQYDVQQDDA5zaGVpbnRlcm1l\n" \
    "ZGlhdGUwHhcNMjQwMTAxMDAwMDAwWhcNMjkwMTAxMDAwMDAwWjAUMRIwEAYDVQQD\n" \
    "DAkxMDA2MWNhZTUzMjgwWTATBgcqhkjOPQIBBgmjXVAHBAKBggqhkjOPQMBBAMh\n" \
    "AAMmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZ\n" \
    "o4GfMIGcMA4GA1UdDwEB/wQEAwIFoDAfBgNVHSMEGDAWgBTA2pr1QvJmJpDLSxLl\n" \
    "ZmZmZmZmZmZmZmZmZjAjBgNVHR8EHjAMggqhkjOPQQDAjBLMEkGCCsGAQUFBwAB\n" \
    "-----END CERTIFICATE-----\n"

int main(void)
{
    char out[64];

    /* == 1. MAC normalization: every common format -> 12 lowercase hex == */
    CHECK(fk_normalize_mac("10:06:1C:AE:53:28", out, sizeof(out)) == 0);
    CHECK(strcmp(out, "10061cae5328") == 0);
    CHECK(fk_normalize_mac("10061cae5328", out, sizeof(out)) == 0);
    CHECK(strcmp(out, "10061cae5328") == 0);
    CHECK(fk_normalize_mac("10-06-1C-AE-53-28", out, sizeof(out)) == 0);
    CHECK(strcmp(out, "10061cae5328") == 0);
    CHECK(fk_normalize_mac("1006.1CAE.5328", out, sizeof(out)) == 0);
    CHECK(strcmp(out, "10061cae5328") == 0);
    /* too short / too long / NULL / tiny buffer */
    CHECK(fk_normalize_mac("10:06:1C:AE:53", out, sizeof(out)) == -1);
    CHECK(fk_normalize_mac("10:06:1C:AE:53:28:99", out, sizeof(out)) == -1);
    CHECK(fk_normalize_mac(NULL, out, sizeof(out)) == -1);
    CHECK(fk_normalize_mac("10:06:1C:AE:53:28", out, T_MAC_HEX_LEN) == -1);
    CHECK(T_MAC_HEX_LEN == 12u && T_MAC_HEX_LEN == FK_MAC_HEX_LEN);

    /* == 2. CSR subject: CN = normalized MAC (clientid == cn, EMQX) == */
    CHECK(fk_csr_subject("10:06:1C:AE:53:28", out, sizeof(out)) == 0);
    CHECK(strcmp(out, "CN=10061cae5328") == 0);
    CHECK(fk_csr_subject("bad-mac", out, sizeof(out)) == -1);
    CHECK(fk_csr_subject("10:06:1C:AE:53:28", out, 5u) == -1);   /* too small */
    CHECK(T_SUBJECT_MAX == FK_SUBJECT_MAX);
    CHECK(T_SUBJECT_MAX >= 3u + FK_MAC_HEX_LEN + 1u);

    /* == 3. slot state machine == */
    CHECK(fk_slot_state(false, false) == FK_SLOT_EMPTY);
    CHECK(fk_slot_state(true, false) == FK_SLOT_KEYED);
    CHECK(fk_slot_state(true, true) == FK_SLOT_COMPLETE);
    /* cert without key = corrupt slot, treated as EMPTY so KEYGEN repairs it */
    CHECK(fk_slot_state(false, true) == FK_SLOT_EMPTY);
    CHECK(strcmp(fk_slot_name(FK_SLOT_EMPTY), "EMPTY") == 0);
    CHECK(strcmp(fk_slot_name(FK_SLOT_KEYED), "KEYED") == 0);
    CHECK(strcmp(fk_slot_name(FK_SLOT_COMPLETE), "COMPLETE") == 0);

    /* == 4. command gating: never regenerate, never replace, never keyless == */
    CHECK(fk_may_generate_key(FK_SLOT_EMPTY) == true);
    CHECK(fk_may_generate_key(FK_SLOT_KEYED) == false);     /* would orphan cert */
    CHECK(fk_may_generate_key(FK_SLOT_COMPLETE) == false);
    CHECK(fk_may_emit_csr(FK_SLOT_EMPTY) == false);
    CHECK(fk_may_emit_csr(FK_SLOT_KEYED) == true);
    CHECK(fk_may_emit_csr(FK_SLOT_COMPLETE) == true);       /* CSR is public */
    CHECK(fk_may_accept_cert(FK_SLOT_EMPTY) == false);      /* no key to match */
    CHECK(fk_may_accept_cert(FK_SLOT_KEYED) == true);
    CHECK(fk_may_accept_cert(FK_SLOT_COMPLETE) == false);   /* no silent replace */

    /* == 5. line trim: CR/LF tails and leading blanks == */
    {
        char l[64];
        strcpy(l, "hello\r\n");       CHECK(fk_trim_line(l) == 5 && strcmp(l, "hello") == 0);
        strcpy(l, "hello\n");         CHECK(fk_trim_line(l) == 5 && strcmp(l, "hello") == 0);
        strcpy(l, "  \thello\r");     CHECK(fk_trim_line(l) == 5 && strcmp(l, "hello") == 0);
        strcpy(l, "");                CHECK(fk_trim_line(l) == 0);
        CHECK(fk_trim_line(NULL) == 0);
    }
    CHECK(fk_line_equals("abc", "abc") && !fk_line_equals("abc", "abd"));
    CHECK(fk_line_equals(NULL, "x") == false);

    /* == 6. PEM markers == */
    CHECK(fk_pem_cert_begin_line("-----BEGIN CERTIFICATE-----"));
    CHECK(fk_pem_cert_begin_line("-----BEGIN CERTIFICATE REQUEST-----") == false);
    CHECK(fk_pem_cert_end_line("-----END CERTIFICATE-----"));
    CHECK(fk_pem_cert_begin_line("-----begin certificate-----") == false);

    /* == 7. PEM body-line policy == */
    CHECK(fk_pem_body_line_ok("MIIB0aCCAr2gAwIBAgIQdH2z9mBlO3wYqfGk1jXpQjAK"));
    CHECK(fk_pem_body_line_ok("AAAA"));                           /* short but valid */
    CHECK(fk_pem_body_line_ok("") == false);
    CHECK(fk_pem_body_line_ok("has space") == false);
    CHECK(fk_pem_body_line_ok("has-dash") == false);
    CHECK(fk_pem_body_line_ok(NULL) == false);
    {
        /* length policy: FK_PEM_LINE_MAX-1 chars pass, FK_PEM_LINE_MAX fail */
        char longline[T_PEM_LINE_MAX + 8];
        memset(longline, 'A', sizeof(longline) - 1);
        longline[sizeof(longline) - 1] = '\0';
        CHECK(fk_pem_body_line_ok(longline) == false);            /* 103 > cap */
        longline[T_PEM_LINE_MAX - 1u] = '\0';
        CHECK(fk_pem_body_line_ok(longline) == true);             /* 95 = cap-1 */
        longline[T_PEM_LINE_MAX - 1u] = 'A';                      /* restore, then cap it */
        longline[T_PEM_LINE_MAX] = '\0';
        CHECK(fk_pem_body_line_ok(longline) == false);            /* 96 = cap */
        CHECK(T_PEM_LINE_MAX == FK_PEM_LINE_MAX);
    }

    /* == 8. whole-buffer PEM wellformedness == */
    CHECK(fk_pem_cert_wellformed(GOOD_CERT, strlen(GOOD_CERT)) == true);
    CHECK(fk_pem_cert_wellformed(GOOD_CERT, strlen(GOOD_CERT) - 6u) == false); /* no END */
    CHECK(fk_pem_cert_wellformed("junk\n" GOOD_CERT, strlen("junk\n" GOOD_CERT)) == false);
    CHECK(fk_pem_cert_wellformed(GOOD_CERT "trailing\n", strlen(GOOD_CERT) + 9u) == false);
    CHECK(fk_pem_cert_wellformed(GOOD_CERT, 50) == false);        /* < MIN */
    CHECK(fk_pem_cert_wellformed(NULL, strlen(GOOD_CERT)) == false);
    CHECK(fk_pem_cert_wellformed(GOOD_CERT, T_CERT_MAX_LEN + 1u) == false);
    /* CRLF tolerance: the receive path builds LF, but a tool paste may CRLF */
    {
        char crlf[2048];
        const char *r = GOOD_CERT;
        size_t o = 0;
        for (; *r != '\0'; r++) {
            if (*r == '\n') { crlf[o++] = '\r'; crlf[o++] = '\n'; }
            else { crlf[o++] = *r; }
        }
        crlf[o] = '\0';
        CHECK(fk_pem_cert_wellformed(crlf, o) == true);
        CHECK(o < T_CERT_MAX_LEN);
    }
    CHECK(T_CERT_MIN_LEN == FK_CERT_MIN_LEN && T_CERT_MAX_LEN == FK_CERT_MAX_LEN);
    /* a key PEM is NOT a cert PEM */
    CHECK(fk_pem_cert_wellformed("-----BEGIN EC PRIVATE KEY-----\nMHcCAQEE\n"
                                 "-----END EC PRIVATE KEY-----\n", 52u) == false);

    /* == 9. command parsing == */
    CHECK(fk_parse_command("SHE-KEYGEN HELLO") == FK_CMD_HELLO);
    CHECK(fk_parse_command("SHE-KEYGEN STATUS") == FK_CMD_STATUS);
    CHECK(fk_parse_command("SHE-KEYGEN KEYGEN") == FK_CMD_KEYGEN);
    CHECK(fk_parse_command("SHE-KEYGEN CSR") == FK_CMD_CSR);
    CHECK(fk_parse_command("SHE-KEYGEN CERT BEGIN") == FK_CMD_CERT_BEGIN);
    CHECK(fk_parse_command("SHE-KEYGEN CERT ABORT") == FK_CMD_CERT_ABORT);
    CHECK(fk_parse_command("SHE-KEYGEN hello") == FK_CMD_UNKNOWN);      /* case */
    CHECK(fk_parse_command("SHE-KEYGEN") == FK_CMD_UNKNOWN);            /* no sub */
    CHECK(fk_parse_command("SHE-KEYGEN ") == FK_CMD_UNKNOWN);
    CHECK(fk_parse_command("SHE-KEYGEN CERT BEGIN extra") == FK_CMD_UNKNOWN);
    CHECK(fk_parse_command("I (789) she_mqtt: boot noise") == FK_CMD_UNKNOWN);
    CHECK(fk_parse_command("") == FK_CMD_UNKNOWN);
    CHECK(fk_parse_command(NULL) == FK_CMD_UNKNOWN);

    printf("%d FW-01 policy assertions passed\n", passed);
    return 0;
}
