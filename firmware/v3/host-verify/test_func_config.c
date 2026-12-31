/* =============================================================================
 * SHE V3 firmware — tests/host/test_func_config.c
 * =============================================================================
 * The §5.7 function-config store, host-tested against the REAL shipped
 * profile objects (spec §9.1 "test_func_config.c"):
 *
 *   - schema validation against the resolved profile (channel/input counts,
 *     group-mask legality, per-input capability per §5.5.3);
 *   - version handling: unknown schema -> FW-CF-02, never applied, export
 *     still readable (the operator is never locked out of their own data);
 *   - corrupt store -> FW-CF-01 + last-known-good fallback, defaults only
 *     when none exists (X3 policy);
 *   - wrong-board config file -> rejected with the fingerprint mismatch
 *     shown (which board the file belongs to);
 *   - atomic commit ordering (write -> verify -> apply), incl. the
 *     she_sw-failure rollback of an already-written she_func;
 *   - round trip: export -> import -> identical semantics.
 * ==========================================================================*/

#include "she_config.h"
#include "she_test.h"

#include <stdio.h>
#include <string.h>

/* ---- In-memory storage backend (the fake NVS) --------------------------- */

#define STORE_KEYS 4u
static const char *const s_keys[STORE_KEYS] = {
    SHE_CFG_KEY_FUNC, SHE_CFG_KEY_SW, SHE_CFG_KEY_FUNC_LKG, SHE_CFG_KEY_SW_LKG,
};

typedef struct {
    char   v[STORE_KEYS][SHE_CFG_FILE_JSON_MAX];
    size_t len[STORE_KEYS];
    bool   full[STORE_KEYS];
    int    fail_on_write;   /* 1-based write ordinal to fail; 0 = never */
    int    writes;
} fake_store_t;

static int fs_read(void *ctx, const char *key, char *buf, size_t len)
{
    fake_store_t *fs = (fake_store_t *)ctx;
    for (unsigned i = 0; i < STORE_KEYS; i++) {
        if (strcmp(key, s_keys[i]) == 0) {
            if (!fs->full[i]) return -1;
            if (fs->len[i] >= len) return -2;
            memcpy(buf, fs->v[i], fs->len[i] + 1);
            return (int)fs->len[i];
        }
    }
    return -1;
}

static int fs_write(void *ctx, const char *key, const char *value)
{
    fake_store_t *fs = (fake_store_t *)ctx;
    fs->writes++;
    if (fs->fail_on_write == fs->writes) return -2;
    for (unsigned i = 0; i < STORE_KEYS; i++) {
        if (strcmp(key, s_keys[i]) == 0) {
            size_t n = strlen(value);
            if (n >= sizeof(fs->v[i])) return -2;
            memcpy(fs->v[i], value, n + 1);
            fs->len[i] = n;
            fs->full[i] = true;
            return 0;
        }
    }
    return -2;
}

static void fs_reset(fake_store_t *fs)
{
    memset(fs, 0, sizeof(*fs));
}

/* Bind the fake store into an io vtable (ctx is per-instance). */
#define FS_IO(fsp) (&(she_cfg_io_t){ .read_str = fs_read, \
                                     .write_str = fs_write, .ctx = (fsp) })

/* ---- helpers --------------------------------------------------------------*/

static const she_board_desc_t *bench24(void)
{
    return she_board_by_key("bench24");
}
static const she_board_desc_t *a24(void)  { return she_board_by_key("a24"); }

/* TRUE when the two configs agree on every field the file carries. */
static bool cfg_semantically_equal(const she_cfg_t *a, const she_cfg_t *b,
                                   const she_board_desc_t *bd)
{
    if (a->input_n != b->input_n) return false;
    for (uint8_t c = 0; c < bd->relay_count; c++) {
        if (a->role[c] != b->role[c]) return false;
    }
    for (unsigned g = 0; g < SHE_CFG_GROUPS_MAX; g++) {
        if (a->group_custom[g] != b->group_custom[g]) return false;
    }
    if (a->sensor_en != b->sensor_en || a->thermo_en != b->thermo_en) return false;
    if (a->restore_policy != b->restore_policy ||
        a->force_off_mask != b->force_off_mask) return false;
    if (a->net_eth_primary != b->net_eth_primary) return false;
    for (uint8_t i = 0; i < a->input_n; i++) {
        if (a->in[i].mode != b->in[i].mode ||
            a->in[i].inverted != b->in[i].inverted ||
            a->in[i].target != b->in[i].target ||
            a->in[i].debounce_n != b->in[i].debounce_n) return false;
    }
    return true;
}

/* A full, valid file for `bd` with distinguishing edits:
 * roles as-is from defaults; input 0 -> momentary on channel 0;
 * input 1 -> latching on channel 1; input 2 -> inverted momentary on ch 0;
 * force_off {0, 9}; group 2 = lights 0-7. */
static void build_test_cfg(const she_board_desc_t *bd, she_cfg_t *cfg)
{
    she_config_defaults(bd, cfg);
    cfg->in[0].mode = SHE_SW_MOMENTARY;
    cfg->in[0].target = 0;
    cfg->in[1].mode = SHE_SW_LATCHING;
    cfg->in[1].target = 1;
    cfg->in[2].mode = SHE_SW_MOMENTARY;
    cfg->in[2].target = 0;
    cfg->in[2].inverted = true;
    cfg->in[2].debounce_n = 5;
    cfg->force_off_mask = (1u << 0) | (1u << 9);
    cfg->group_custom[1] = 0x000000FFu;
}

/* ==========================================================================*/

int main(void)
{
    uint8_t n = 0;
    const she_board_desc_t *const *table = she_board_table(&n);
    SHE_TEST_ASSERT_INT_EQ(n, 5);
    SHE_TEST_ASSERT(bench24() != NULL);
    SHE_TEST_ASSERT(a24() != NULL);

    /* -- descriptor facts the capability checks rely on ------------------ */
    SHE_TEST_ASSERT_INT_EQ(bench24()->feedback_line_n, 16);
    SHE_TEST_ASSERT_INT_EQ(a24()->feedback_line_n, 0);
    {
        char err[96];
        for (uint8_t i = 0; i < n; i++) {
            SHE_TEST_ASSERT(she_board_desc_validate(table[i], err, sizeof(err)));
        }
    }

    /* -- defaults ----------------------------------------------------------- */
    {
        const she_board_desc_t *b = bench24();
        she_cfg_t cfg;
        she_config_defaults(b, &cfg);
        SHE_TEST_ASSERT_INT_EQ(cfg.role[0], SHE_ROLE_LIGHT);
        SHE_TEST_ASSERT_INT_EQ(cfg.role[8], SHE_ROLE_SOCKET);
        SHE_TEST_ASSERT_INT_EQ(cfg.role[16], SHE_ROLE_LIGHT);
        SHE_TEST_ASSERT_INT_EQ(cfg.input_n, 16);
        SHE_TEST_ASSERT_INT_EQ(cfg.in[0].mode, SHE_SW_DISABLED);
        SHE_TEST_ASSERT_INT_EQ(cfg.in[0].debounce_n, 3);
        SHE_TEST_ASSERT(cfg.sensor_en & SHE_SENSOR_BIT_DHT22);
        SHE_TEST_ASSERT_INT_EQ(cfg.restore_policy, SHE_RESTORE_LAST);
        SHE_TEST_ASSERT_INT_EQ(cfg.net_eth_primary, 0);   /* bench24: Wi-Fi only */
        SHE_TEST_ASSERT_INT_EQ(cfg.thermo_en, 0);          /* thermo_count is 0 (O-2) */
    }

    /* -- new board: no stores -> defaults, OK (not an error) --------------- */
    {
        fake_store_t fs;
        fs_reset(&fs);
        she_cfg_t cfg;
        she_cfg_report_t rep;
        she_cfg_status_t st = she_config_load(bench24(), FS_IO(&fs), &cfg, &rep);
        SHE_TEST_ASSERT_INT_EQ(st, SHE_CFG_OK);
        she_cfg_t dflt;
        she_config_defaults(bench24(), &dflt);
        SHE_TEST_ASSERT(cfg_semantically_equal(&cfg, &dflt, bench24()));
        SHE_TEST_ASSERT(!rep.used_lkg);
        SHE_TEST_ASSERT(rep.used_defaults);  /* X3: loud even on a fresh
                                                * board — Step 5h logs the
                                                * defaults line, /she/board
                                                * reports it (v2 fix) */
    }

    /* -- export -> import -> identical semantics; boot load picks it up ----- */
    {
        fake_store_t fs;
        fs_reset(&fs);
        const she_board_desc_t *b = bench24();
        she_cfg_t cfg;
        build_test_cfg(b, &cfg);

        char file[SHE_CFG_FILE_JSON_MAX];
        SHE_TEST_ASSERT_INT_EQ(
            she_config_export(b, FS_IO(&fs), &cfg, file, sizeof(file)), SHE_CFG_OK);

        she_cfg_t applied;
        she_cfg_report_t rep;
        SHE_TEST_ASSERT_INT_EQ(
            she_config_import(b, FS_IO(&fs), file, &applied, &rep), SHE_CFG_OK);
        SHE_TEST_ASSERT(cfg_semantically_equal(&cfg, &applied, b));

        /* export again from the store-backed applied state: same text back */
        char file2[SHE_CFG_FILE_JSON_MAX];
        SHE_TEST_ASSERT_INT_EQ(
            she_config_export(b, FS_IO(&fs), &applied, file2, sizeof(file2)),
            SHE_CFG_OK);
        SHE_TEST_ASSERT_STR_EQ(file, file2);

        /* a fresh boot (new load) must pick the imported config up */
        she_cfg_t boot;
        she_cfg_report_t brep;
        SHE_TEST_ASSERT_INT_EQ(
            she_config_load(b, FS_IO(&fs), &boot, &brep), SHE_CFG_OK);
        SHE_TEST_ASSERT(cfg_semantically_equal(&cfg, &boot, b));
        SHE_TEST_ASSERT(!brep.used_lkg);
    }

    /* -- A24 (24 relays / 24 switch inputs): the family's LARGEST merged
     * file — v1's 384-token cap rejected the A24's own export at import
     * with a misleading "not parsable JSON"; the budget is 512 now and the
     * overflow carries its own error class (next block). The A24 round
     * trip is the regression pin — the v1 battery only exercised bench24. */
    {
        fake_store_t fs;
        fs_reset(&fs);
        const she_board_desc_t *b = a24();
        she_cfg_t cfg;
        build_test_cfg(b, &cfg);          /* a24 defaults + the same edits */
        cfg.in[23].mode = SHE_SW_MOMENTARY;
        cfg.in[23].target = 23;

        char file[SHE_CFG_FILE_JSON_MAX];
        SHE_TEST_ASSERT_INT_EQ(
            she_config_export(b, FS_IO(&fs), &cfg, file, sizeof(file)),
            SHE_CFG_OK);
        printf("  a24 merged file: %zu bytes (family's largest)\n",
               strlen(file));
        SHE_TEST_ASSERT(strlen(file) > 2600);   /* it really is the big one */

        she_cfg_t applied;
        she_cfg_report_t rep;
        SHE_TEST_ASSERT_INT_EQ(
            she_config_import(b, FS_IO(&fs), file, &applied, &rep),
            SHE_CFG_OK);

        char file2[SHE_CFG_FILE_JSON_MAX];
        SHE_TEST_ASSERT_INT_EQ(
            she_config_export(b, FS_IO(&fs), &applied, file2, sizeof(file2)),
            SHE_CFG_OK);
        SHE_TEST_ASSERT_STR_EQ(file, file2);

        she_cfg_t boot;
        she_cfg_report_t brep;
        SHE_TEST_ASSERT_INT_EQ(
            she_config_load(b, FS_IO(&fs), &boot, &brep), SHE_CFG_OK);
        SHE_TEST_ASSERT(cfg_semantically_equal(&cfg, &boot, b));
    }

    /* -- decimal mask strings parse as DECIMAL (v1 bug: "255" parsed as
     * 0x255 = 597). Emitted masks are always 0x-form; hand-edited files
     * may legitimately be decimal — the parser comment promised both. */
    {
        fake_store_t fs;
        fs_reset(&fs);
        const she_board_desc_t *b = bench24();
        she_cfg_t cfg;
        build_test_cfg(b, &cfg);
        char file[SHE_CFG_FILE_JSON_MAX];
        SHE_TEST_ASSERT_INT_EQ(
            she_config_export(b, FS_IO(&fs), &cfg, file, sizeof(file)),
            SHE_CFG_OK);
        /* group 2's mask is 0x000000FF in this build — rewrite it decimal */
        char *m = strstr(file, "0x000000FF");
        SHE_TEST_ASSERT(m != NULL);
        memmove(m + 3, m + 10, strlen(m + 10) + 1);   /* shorten in place */
        memcpy(m, "255", 3);

        she_cfg_t applied;
        she_cfg_report_t rep;
        SHE_TEST_ASSERT_INT_EQ(
            she_config_import(b, FS_IO(&fs), file, &applied, &rep),
            SHE_CFG_OK);
        SHE_TEST_ASSERT_INT_EQ(applied.group_custom[1], 0xFF);  /* 255, not 0x255 */
    }

    /* -- a file beyond the token budget: its own error class, never a
     * vague "not parsable JSON" (that misclassification is how the A24
     * failure hid in v1) */
    {
        fake_store_t fs;
        fs_reset(&fs);
        const she_board_desc_t *b = a24();
        she_cfg_t cfg;
        build_test_cfg(b, &cfg);
        char file[SHE_CFG_FILE_JSON_MAX];
        SHE_TEST_ASSERT_INT_EQ(
            she_config_export(b, FS_IO(&fs), &cfg, file, sizeof(file)),
            SHE_CFG_OK);
        /* append an unknown root member of 300 numbers: the merged file's
         * ~448 tokens + 301 exceed the 512 budget */
        char *end = strrchr(file, '}');              /* the root close */
        SHE_TEST_ASSERT(end != NULL);
        const size_t off = (size_t)(end - file);
        char pad[1300];
        size_t p = 0;
        memcpy(pad, ",\"extra\":[", 10);
        p = 10;
        for (int k = 0; k < 300; k++) { pad[p++] = '0'; pad[p++] = ','; }
        p--;                                          /* trailing comma */
        pad[p++] = ']';
        pad[p] = '\0';
        SHE_TEST_ASSERT(off + p + 2 <= sizeof(file));
        memcpy(file + off, pad, p);
        file[off + p] = '}';
        file[off + p + 1] = '\0';

        she_cfg_t applied;
        she_cfg_report_t rep;
        SHE_TEST_ASSERT_INT_EQ(
            she_config_import(b, FS_IO(&fs), file, &applied, &rep),
            SHE_CFG_CORRUPT);
        SHE_TEST_ASSERT_STR_EQ(rep.error_code, "FW-CF-01");
        SHE_TEST_ASSERT(strstr(rep.reason, "token budget") != NULL);
    }

    /* -- wrong-board file: fingerprint mismatch, naming the file's board --- */
    {
        fake_store_t fs;
        fs_reset(&fs);
        const she_board_desc_t *b = bench24();
        she_cfg_t cfg;
        build_test_cfg(b, &cfg);
        char file[SHE_CFG_FILE_JSON_MAX];
        SHE_TEST_ASSERT_INT_EQ(
            she_config_export(b, FS_IO(&fs), &cfg, file, sizeof(file)), SHE_CFG_OK);

        she_cfg_t applied;
        she_cfg_report_t rep;
        SHE_TEST_ASSERT_INT_EQ(
            she_config_import(a24(), FS_IO(&fs), file, &applied, &rep),
            SHE_CFG_REJECTED);
        SHE_TEST_ASSERT_STR_EQ(rep.error_code, "FW-CF-01");
        SHE_TEST_ASSERT(strstr(rep.reason, "bench24") != NULL);
        SHE_TEST_ASSERT(strstr(rep.reason, "a24") != NULL);
        SHE_TEST_ASSERT_STR_EQ(rep.file_board, "bench24 (SHE-R24, 24 relays)");
    }

    /* -- unknown schema version -> FW-CF-02, never applied ------------------ */
    {
        fake_store_t fs;
        fs_reset(&fs);
        const she_board_desc_t *b = bench24();
        she_cfg_t cfg;
        build_test_cfg(b, &cfg);
        char file[SHE_CFG_FILE_JSON_MAX];
        SHE_TEST_ASSERT_INT_EQ(
            she_config_export(b, FS_IO(&fs), &cfg, file, sizeof(file)), SHE_CFG_OK);
        /* tamper the schema string */
        char *sch = strstr(file, "\"func_cfg_v1\"");
        SHE_TEST_ASSERT(sch != NULL);
        memcpy(sch + 9, "9x", 2);   /* "func_cfg_v9x" — unknown version */

        she_cfg_t applied;
        she_cfg_report_t rep;
        SHE_TEST_ASSERT_INT_EQ(
            she_config_import(b, FS_IO(&fs), file, &applied, &rep),
            SHE_CFG_BAD_VERSION);
        SHE_TEST_ASSERT_STR_EQ(rep.error_code, "FW-CF-02");

        /* nothing was committed */
        she_cfg_t boot;
        she_cfg_report_t brep;
        SHE_TEST_ASSERT_INT_EQ(
            she_config_load(b, FS_IO(&fs), &boot, &brep), SHE_CFG_OK);
        she_cfg_t dflt;
        she_config_defaults(b, &dflt);
        SHE_TEST_ASSERT(cfg_semantically_equal(&boot, &dflt, b));
    }

    /* -- corrupt store -> FW-CF-01 -> last-known-good -> defaults ---------- */
    {
        const she_board_desc_t *b = bench24();

        /* (a) corrupt current, GOOD last-known-good: fall back to the LKG */
        fake_store_t fs;
        fs_reset(&fs);
        she_cfg_t good;
        build_test_cfg(b, &good);
        char file[SHE_CFG_FILE_JSON_MAX];
        SHE_TEST_ASSERT_INT_EQ(
            she_config_export(b, FS_IO(&fs), &good, file, sizeof(file)), SHE_CFG_OK);
        she_cfg_t applied;
        she_cfg_report_t rep;
        SHE_TEST_ASSERT_INT_EQ(
            she_config_import(b, FS_IO(&fs), file, &applied, &rep), SHE_CFG_OK);

        /* corrupt the committed she_func (the LKG twin keeps the good text) */
        char junk[SHE_CFG_FUNC_JSON_MAX] = "{\"schema\":\"func_cfg_v1\"@@garbage";
        SHE_TEST_ASSERT_INT_EQ(
            fs_write(&fs, SHE_CFG_KEY_FUNC, junk), 0);

        she_cfg_t boot;
        she_cfg_report_t brep;
        SHE_TEST_ASSERT_INT_EQ(
            she_config_load(b, FS_IO(&fs), &boot, &brep), SHE_CFG_CORRUPT);
        SHE_TEST_ASSERT_STR_EQ(brep.error_code, "FW-CF-01");
        SHE_TEST_ASSERT(brep.used_lkg);
        SHE_TEST_ASSERT(cfg_semantically_equal(&boot, &good, b));

        /* (b) corrupt current AND corrupt LKG -> defaults, loud */
        SHE_TEST_ASSERT_INT_EQ(
            fs_write(&fs, SHE_CFG_KEY_FUNC_LKG, "@@not json at all"), 0);
        she_cfg_t boot2;
        she_cfg_report_t brep2;
        SHE_TEST_ASSERT_INT_EQ(
            she_config_load(b, FS_IO(&fs), &boot2, &brep2), SHE_CFG_CORRUPT);
        SHE_TEST_ASSERT_STR_EQ(brep2.error_code, "FW-CF-01");
        she_cfg_t dflt;
        she_config_defaults(b, &dflt);
        SHE_TEST_ASSERT(cfg_semantically_equal(&boot2, &dflt, b));
    }

    /* -- stored unknown version -> FW-CF-02 at boot; export stays readable -- */
    {
        const she_board_desc_t *b = bench24();
        fake_store_t fs;
        fs_reset(&fs);
        char future[SHE_CFG_FUNC_JSON_MAX];
        snprintf(future, sizeof(future),
                 "{\"schema\":\"func_cfg_v7\",\"board\":{\"key\":\"bench24\","
                 "\"sku\":\"SHE-R24\",\"relays\":24,\"inputs\":16,"
                 "\"feedback\":16},\"future_field\":true}");
        SHE_TEST_ASSERT_INT_EQ(fs_write(&fs, SHE_CFG_KEY_FUNC, future), 0);
        SHE_TEST_ASSERT_INT_EQ(
            fs_write(&fs, SHE_CFG_KEY_SW,
                     "{\"schema\":\"func_cfg_v7\",\"switches\":[]}"), 0);

        she_cfg_t boot;
        she_cfg_report_t brep;
        SHE_TEST_ASSERT_INT_EQ(
            she_config_load(b, FS_IO(&fs), &boot, &brep), SHE_CFG_BAD_VERSION);
        SHE_TEST_ASSERT_STR_EQ(brep.error_code, "FW-CF-02");

        /* the operator is never locked out: export returns the stored text */
        she_cfg_t dflt;
        she_config_defaults(b, &dflt);
        char out[SHE_CFG_FILE_JSON_MAX];
        SHE_TEST_ASSERT_INT_EQ(
            she_config_export(b, FS_IO(&fs), &dflt, out, sizeof(out)),
            SHE_CFG_BAD_VERSION);
        SHE_TEST_ASSERT(strstr(out, "preserved verbatim") != NULL);
        SHE_TEST_ASSERT(strstr(out, "func_cfg_v7") != NULL);
    }

    /* -- capability validation (§5.5.3) ------------------------------------- */
    {
        const she_board_desc_t *b = bench24();
        she_cfg_t cfg;
        she_cfg_report_t rep;

        /* bypass_feedback on a channel WITH a feedback line: accepted */
        she_config_defaults(b, &cfg);
        cfg.in[0].mode = SHE_SW_BYPASS;
        cfg.in[0].target = 0;             /* Light 1 — ACIN1 bit 0 */
        SHE_TEST_ASSERT_INT_EQ(she_config_validate(b, &cfg, &rep), 0);

        /* bypass_feedback on a socket channel (no feedback line): rejected */
        cfg.in[1].mode = SHE_SW_BYPASS;
        cfg.in[1].target = 8;             /* Socket 1 — no AC sense */
        SHE_TEST_ASSERT_INT_EQ(she_config_validate(b, &cfg, &rep), 1);
        SHE_TEST_ASSERT_STR_EQ(rep.error_code, "FW-SW-02");

        /* bypass_feedback on a board with no feedback lines at all */
        she_config_defaults(a24(), &cfg);
        cfg.in[0].mode = SHE_SW_BYPASS;
        cfg.in[0].target = 0;
        SHE_TEST_ASSERT_INT_EQ(she_config_validate(a24(), &cfg, &rep), 1);
        SHE_TEST_ASSERT_STR_EQ(rep.error_code, "FW-SW-02");

        /* two latching inputs on one channel: rejected */
        she_config_defaults(b, &cfg);
        cfg.in[0].mode = SHE_SW_LATCHING;
        cfg.in[0].target = 0;
        cfg.in[1].mode = SHE_SW_LATCHING;
        cfg.in[1].target = 0;
        SHE_TEST_ASSERT_INT_EQ(she_config_validate(b, &cfg, &rep), 1);

        /* target beyond relay_count: rejected */
        she_config_defaults(b, &cfg);
        cfg.in[0].mode = SHE_SW_MOMENTARY;
        cfg.in[0].target = 24;
        SHE_TEST_ASSERT_INT_EQ(she_config_validate(b, &cfg, &rep), 1);

        /* an active mode without any target: rejected (a switch that
         * toggles nothing is silent dead config) */
        she_config_defaults(b, &cfg);
        cfg.in[0].mode = SHE_SW_MOMENTARY;
        cfg.in[0].target = 0xFF;
        SHE_TEST_ASSERT_INT_EQ(she_config_validate(b, &cfg, &rep), 1);
        SHE_TEST_ASSERT_STR_EQ(rep.error_code, "FW-SW-02");
        cfg.in[0].mode = SHE_SW_2WAY;
        cfg.in[0].target = 0xFF;
        SHE_TEST_ASSERT_INT_EQ(she_config_validate(b, &cfg, &rep), 1);

        /* group mask beyond relay_count: rejected */
        she_config_defaults(b, &cfg);
        cfg.group_custom[0] = 0x01000000u;   /* bit 24 does not exist */
        SHE_TEST_ASSERT_INT_EQ(she_config_validate(b, &cfg, &rep), 1);

        /* a sensor the board does not carry: rejected */
        she_config_defaults(b, &cfg);
        cfg.sensor_en |= 0x10;              /* no 5th sensor on this board */
        SHE_TEST_ASSERT_INT_EQ(she_config_validate(b, &cfg, &rep), 1);
    }

    /* -- file-level validation: counts, duplicates, omissions --------------- */
    {
        const she_board_desc_t *b = bench24();
        fake_store_t fs;
        fs_reset(&fs);
        she_cfg_t cfg;
        build_test_cfg(b, &cfg);
        char file[SHE_CFG_FILE_JSON_MAX];
        SHE_TEST_ASSERT_INT_EQ(
            she_config_export(b, FS_IO(&fs), &cfg, file, sizeof(file)), SHE_CFG_OK);

        /* drop one switch entry: the count no longer matches the board */
        {
            char *e = strstr(file, "{\"input\":15,");
            SHE_TEST_ASSERT(e != NULL);
            char *prev_comma = e - 1;
            SHE_TEST_ASSERT(*prev_comma == ',');
            memmove(prev_comma, strchr(e, '}') + 1, strlen(strchr(e, '}') + 1) + 1);
            fake_store_t fs;
            fs_reset(&fs);
            she_cfg_t applied;
            she_cfg_report_t rep;
            SHE_TEST_ASSERT_INT_EQ(
                she_config_import(b, FS_IO(&fs), file, &applied, &rep),
                SHE_CFG_REJECTED);
            SHE_TEST_ASSERT_STR_EQ(rep.error_code, "FW-SW-02");
            /* the count check fires before the completeness loop: 15 entries
             * listed, the board declares 16 (the "never to silence" guard) */
            SHE_TEST_ASSERT(strstr(rep.reason, "this board has 16") != NULL);
        }

        /* a file without the channels array: rejected at the schema level */
        {
            fake_store_t fs;
            fs_reset(&fs);
            char f16[SHE_CFG_FILE_JSON_MAX];
            snprintf(f16, sizeof(f16),
                     "{\"schema\":\"func_cfg_v1\",\"board\":{\"key\":\"bench24\","
                     "\"sku\":\"SHE-R24\",\"relays\":24,\"inputs\":16,"
                     "\"feedback\":16},\"switches\":["
                     "{\"input\":0,\"mode\":\"disabled\",\"polarity\":\"normal\","
                     "\"target\":null,\"debounce\":3}]}");
            she_cfg_t applied;
            she_cfg_report_t rep;
            SHE_TEST_ASSERT_INT_EQ(
                she_config_import(b, FS_IO(&fs), f16, &applied, &rep),
                SHE_CFG_REJECTED);
            SHE_TEST_ASSERT_STR_EQ(rep.error_code, "FW-SW-02");
            SHE_TEST_ASSERT(strstr(rep.reason, "channels") != NULL);
        }
    }

    /* -- atomic commit: the she_sw write failing rolls she_func back ------- */
    {
        const she_board_desc_t *b = bench24();
        fake_store_t fs;
        fs_reset(&fs);
        she_cfg_t cfg;
        build_test_cfg(b, &cfg);
        char file[SHE_CFG_FILE_JSON_MAX];
        SHE_TEST_ASSERT_INT_EQ(
            she_config_export(b, FS_IO(&fs), &cfg, file, sizeof(file)), SHE_CFG_OK);

        /* first, a good import so a real applied state exists to roll back to */
        she_cfg_t applied;
        she_cfg_report_t rep;
        SHE_TEST_ASSERT_INT_EQ(
            she_config_import(b, FS_IO(&fs), file, &applied, &rep), SHE_CFG_OK);
        char func_before[SHE_CFG_FUNC_JSON_MAX];
        char sw_before[SHE_CFG_SW_JSON_MAX];
        SHE_TEST_ASSERT_INT_EQ(
            fs_read(&fs, SHE_CFG_KEY_FUNC, func_before, sizeof(func_before)) > 0, 1);
        SHE_TEST_ASSERT_INT_EQ(
            fs_read(&fs, SHE_CFG_KEY_SW, sw_before, sizeof(sw_before)) > 0, 1);

        /* now an import whose FOURTH write (she_sw itself) fails:
         * order is func_lkg, sw_lkg, func, sw -> fail #4 */
        fs.fail_on_write = 4;
        fs.writes = 0;
        SHE_TEST_ASSERT_INT_EQ(
            she_config_import(b, FS_IO(&fs), file, &applied, &rep),
            SHE_CFG_STORE_ERR);
        SHE_TEST_ASSERT(strstr(rep.reason, "rolled back") != NULL);

        /* she_func must be back to its pre-failure text */
        char func_after[SHE_CFG_FUNC_JSON_MAX];
        SHE_TEST_ASSERT_INT_EQ(
            fs_read(&fs, SHE_CFG_KEY_FUNC, func_after, sizeof(func_after)) > 0, 1);
        SHE_TEST_ASSERT_STR_EQ(func_before, func_after);
    }

    return she_test_report();
}
