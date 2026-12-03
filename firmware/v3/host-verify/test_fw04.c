/* FW-04 host test: runs the EXACT parser code extracted from ota_handler.c
 * against real cJSON, with a battery of hostile/malformed payloads.
 * A NULL-deref crash (the original bug) would segfault this test. */
#include <stdio.h>
#include <string.h>
#include <strings.h>
#include <limits.h>
#include <stdbool.h>
#include <stdlib.h>
#include "cJSON.h"
#include "esp_err.h"          /* stub: ESP_OK / ESP_FAIL */
#include "parser_extracted.inc"

static int failures = 0, passes = 0;

static void run(const char *name, const char *json, bool should_pass,
                const char *want_why) {
    ota_payload_t p = {0};
    const char *why = NULL;
    const esp_err_t r = parse_ota_payload(json, strlen(json), &p, &why);
    const bool ok = (r == ESP_OK);
    if (ok != should_pass) {
        printf("FAIL %-28s expected %s got %s (why=%s)\n", name,
               should_pass ? "ACCEPT" : "REJECT", ok ? "ACCEPT" : "REJECT",
               why ? why : "-");
        failures++;
        return;
    }
    if (!ok && want_why != NULL && (why == NULL || strstr(why, want_why) == NULL)) {
        printf("FAIL %-28s expected reason '%s', got '%s'\n", name, want_why,
               why ? why : "(null)");
        failures++;
        return;
    }
    passes++;
    printf("ok   %-28s -> %s%s%s\n", name, ok ? "accepted" : "rejected",
           ok ? "" : " (", ok ? "" : (why ? why : "?"));
}

/* the good payload from V3-MQTT-STANDARDS §8.8 */
static const char *GOOD =
    "{\"version\":\"1.5.0\",\"secure_version\":15,"
    "\"url\":\"https://minio.she.et/she-firmware/v1.5.0/SHE-R8.bin?presigned=x\","
    "\"sig\":\"base64-ed25519-signature-of-sha256-of-image\","
    "\"size\":1245184,\"min_hw_rev\":\"rev-b\",\"seq\":8393}";

int main(void) {
    run("good payload (spec 8.8)", GOOD, true, NULL);

    /* --- the original crash: number where a string belongs --- */
    run("version is a number", "{\"version\":1,\"url\":\"https://x\",\"sig\":\"s\"}", false, "not a string");
    run("url is a number",     "{\"version\":\"1\",\"url\":8080,\"sig\":\"s\"}",     false, "not a string");
    run("sig is a bool",       "{\"version\":\"1\",\"url\":\"https://x\",\"sig\":true}", false, "not a string");
    run("version is an object","{\"version\":{\"a\":1},\"url\":\"https://x\",\"sig\":\"s\"}", false, "not a string");

    /* --- missing required fields --- */
    run("sig missing",  "{\"version\":\"1\",\"url\":\"https://x\"}", false, "missing");
    run("url missing",  "{\"version\":\"1\",\"sig\":\"s\"}",         false, "missing");
    run("version missing", "{\"url\":\"https://x\",\"sig\":\"s\"}",  false, "missing");
    run("all missing",  "{}",                                        false, "missing");

    /* --- empty / whitespace strings --- */
    run("version empty",     "{\"version\":\"\",\"url\":\"https://x\",\"sig\":\"s\"}", false, "empty");
    run("url empty",         "{\"version\":\"1\",\"url\":\"\",\"sig\":\"s\"}",         false, "empty");

    /* --- truncation must be rejected, not silently cut --- */
    {   char big[700]; memset(big, 'a', sizeof(big) - 1); big[sizeof(big)-1] = 0;
        char j[1600];
        snprintf(j, sizeof(j), "{\"version\":\"1\",\"url\":\"https://%s\",\"sig\":\"s\"}", big);
        run("url longer than 511", j, false, "too long"); }
    {   char v[64]; memset(v, 'v', 40); v[40] = 0;
        char j[256];
        snprintf(j, sizeof(j), "{\"version\":\"%s\",\"url\":\"https://x\",\"sig\":\"s\"}", v);
        run("version longer than 31", j, false, "too long"); }
    {   char sig[200]; memset(sig, 'g', sizeof(sig) - 1); sig[sizeof(sig)-1] = 0;   /* 199 chars */
        char j[512];
        snprintf(j, sizeof(j), "{\"version\":\"1\",\"url\":\"https://x\",\"sig\":\"%s\"}", sig);
        run("sig longer than 127", j, false, "too long"); }

    /* --- scheme enforcement --- */
    run("http url rejected", "{\"version\":\"1\",\"url\":\"http://minio.she.et/x.bin\",\"sig\":\"s\"}", false, "https");
    run("HTTPS:// uppercase ok", "{\"version\":\"1\",\"url\":\"HTTPS://minio.she.et/x.bin\",\"sig\":\"s\"}", true, NULL);
    run("hTTps:// mixed ok",  "{\"version\":\"1\",\"url\":\"hTTps://minio.she.et/x.bin\",\"sig\":\"s\"}", true, NULL);
    run("ftp url rejected",   "{\"version\":\"1\",\"url\":\"ftp://x/x.bin\",\"sig\":\"s\"}", false, "https");
    run("javascript-ish url", "{\"version\":\"1\",\"url\":\"httpsx://evil/x\",\"sig\":\"s\"}", false, "https");

    /* --- numbers: type + range --- */
    run("secure_version negative", "{\"version\":\"1\",\"url\":\"https://x\",\"sig\":\"s\",\"secure_version\":-1}", false, "out of range");
    run("secure_version 33",       "{\"version\":\"1\",\"url\":\"https://x\",\"sig\":\"s\",\"secure_version\":33}", false, "out of range");
    run("secure_version 1e12",     "{\"version\":\"1\",\"url\":\"https://x\",\"sig\":\"s\",\"secure_version\":1000000000000}", false, "out of range");
    run("secure_version 32 ok",    "{\"version\":\"1\",\"url\":\"https://x\",\"sig\":\"s\",\"secure_version\":32}", true, NULL);
    run("secure_version 0 ok",     "{\"version\":\"1\",\"url\":\"https://x\",\"sig\":\"s\",\"secure_version\":0}", true, NULL);
    run("secure_version string",   "{\"version\":\"1\",\"url\":\"https://x\",\"sig\":\"s\",\"secure_version\":\"15\"}", false, "not a number");
    run("secure_version absent -> 0", "{\"version\":\"1\",\"url\":\"https://x\",\"sig\":\"s\"}", true, NULL);
    run("size negative",   "{\"version\":\"1\",\"url\":\"https://x\",\"sig\":\"s\",\"size\":-5}", false, "out of range");
    run("size string",     "{\"version\":\"1\",\"url\":\"https://x\",\"sig\":\"s\",\"size\":\"1245184\"}", false, "not a number");
    run("size 0 ok (backend sends 0)", "{\"version\":\"1\",\"url\":\"https://x\",\"sig\":\"s\",\"size\":0}", true, NULL);
    run("size fraction -> int", "{\"version\":\"1\",\"url\":\"https://x\",\"sig\":\"s\",\"size\":1245184.9}", true, NULL);

    /* --- optional min_hw_rev --- */
    run("min_hw_rev missing ok",   "{\"version\":\"1\",\"url\":\"https://x\",\"sig\":\"s\"}", true, NULL);
    run("min_hw_rev string ok",    "{\"version\":\"1\",\"url\":\"https://x\",\"sig\":\"s\",\"min_hw_rev\":\"rev-b\"}", true, NULL);
    run("min_hw_rev number bad",   "{\"version\":\"1\",\"url\":\"https://x\",\"sig\":\"s\",\"min_hw_rev\":2}", false, "not a string");
    run("min_hw_rev null rejected", "{\"version\":\"1\",\"url\":\"https://x\",\"sig\":\"s\",\"min_hw_rev\":null}", false, "not a string");
    run("url null rejected",        "{\"version\":\"1\",\"url\":null,\"sig\":\"s\"}", false, "not a string");
    run("sig null rejected",        "{\"version\":\"1\",\"url\":\"https://x\",\"sig\":null}", false, "not a string");

    /* --- root not an object / not json --- */
    run("root is array",   "[1,2,3]", false, "not a JSON object");
    run("root is string",  "\"hello\"", false, "not a JSON object");
    run("root is number",  "42", false, "not a JSON object");
    run("root is null",    "null", false, "not a JSON object");
    run("empty input",     "", false, "not valid JSON");
    run("truncated json",  "{\"version\":\"1\",\"url\":", false, "not valid JSON");

    /* --- accepted payload carries the right values through --- */
    {
        ota_payload_t p = {0}; const char *why = NULL;
        if (parse_ota_payload(GOOD, strlen(GOOD), &p, &why) == ESP_OK) {
            if (strcmp(p.version, "1.5.0") || p.secure_version != 15 ||
                p.size != 1245184 || strcmp(p.min_hw_rev, "rev-b") ||
                strncmp(p.url, "https://minio.she.et/", 21) ||
                strlen(p.sig) < 10) {
                printf("FAIL field round-trip mismatch\n"); failures++;
            } else { passes++; printf("ok   field round-trip\n"); }
        } else { printf("FAIL good payload rejected in round-trip\n"); failures++; }
    }

    /* --- extra unknown fields are ignored (seq, ts) --- */
    run("unknown fields ignored", "{\"version\":\"1\",\"url\":\"https://x\",\"sig\":\"s\",\"seq\":8393,\"ts\":\"2024\"}", true, NULL);

    printf("\n%d passed, %d failed\n", passes, failures);
    return failures ? 1 : 0;
}
