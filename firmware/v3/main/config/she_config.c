/* =============================================================================
 * SHE V3 firmware — config/she_config.c
 * =============================================================================
 * Function & board configuration surface (V3-MULTIBOARD-FIRMWARE §5.7 v1.5).
 * See she_config.h for the contract. Implementation notes:
 *
 *  - JSON handling is a fixed-buffer token walker: no DOM (§5.7 memory
 *    shape). Tokens live in one fixed array; every extraction is
 *    length-bounded. The MULTI-KILOBYTE working sets (the token array, the
 *    store texts, the emit buffers) are single-shot blocks acquired from the
 *    HEAP for the duration of one call and freed on every path (v2): the
 *    import handler runs on a 4 KiB httpd worker stack and the boot loader on
 *    the 3.5 KiB main-task stack, where v1's 19.6 KiB frames crashed the
 *    board at the first import / boot load. Nothing is allocated in any
 *    steady-state path — the §5.7 "no dynamic allocation" intent (no DOM,
 *    no unbounded growth, nothing that survives the call) is preserved;
 *    every block is bounded by the compile-time caps below, and split so no
 *    single block exceeds ~9 KiB — the §7 largest-block floor (12 KB min).
 *  - The stored NVS value for she_func/she_sw IS the canonical JSON text
 *    (self-describing, and FW-CF-02's "export still readable" is then exact:
 *    an unknown-version store is re-exported verbatim).
 *  - Last-known-good: a successful import first snapshots the currently
 *    applied store text to *_lkg, then writes the new one, reads it back and
 *    verifies byte-for-byte (write -> verify -> apply). Boot: current corrupt
 *    or unknown-version -> *_lkg -> defaults, loud either way (X3 policy).
 *  - Import commits atomically: both candidates fully validate before either
 *    store is written; a verify failure on the second rolls the first back
 *    from its snapshot.
 *
 * Pure C: no ESP-IDF includes. The target adapter (NVS strings) sits at the
 * bottom behind SHE_CFG_TARGET_NVS; the host battery compiles the module with
 * its own in-memory backend.
 * ==========================================================================*/

#include "she_config.h"

#include <inttypes.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* ---- Applied state (target) -----------------------------------------------*/
static she_cfg_t  s_cfg;
static bool       s_cfg_valid;
static bool       s_probe_exact;
static bool       s_probe_degraded;

const she_cfg_t *she_config_get(void)     { return s_cfg_valid ? &s_cfg : NULL; }
void she_config_note_probe(bool exact, bool degraded)
{
    s_probe_exact = exact;
    s_probe_degraded = degraded;
}
bool she_config_probe_was_exact(void)    { return s_probe_exact; }
bool she_config_probe_was_degraded(void) { return s_probe_degraded; }

/* =========================================================================
 * JSON token walker (jsmn-style, no allocation)
 * =========================================================================*/

typedef enum {
    TOK_UNDEF = 0, TOK_OBJ, TOK_ARR, TOK_STR, TOK_PRIM,
} tok_kind_t;

typedef struct {
    tok_kind_t kind;
    int start;               /* offset into the source text */
    int end;                  /* one past the last char (STR: inside quotes) */
    int parent;              /* token index of the parent object/array */
} she_tok_t;

typedef struct {
    const char *src;
    size_t      src_len;
    she_tok_t   tok[SHE_CFG_TOKENS_MAX];
    int         tok_n;
    bool        bad;          /* tokenizer error */
    bool        tok_ovf;      /* token array overflow (its own error class) */
} she_jt_t;

static bool jtk_is_ws(char c) { return c == ' ' || c == '\t' || c == '\n' || c == '\r'; }

static bool jtk_is_delim(char c)
{
    return c == ':' || c == ',' || c == ']' || c == '}' || c == '\0' ||
           ((unsigned char)c < 32);   /* control chars — cast for the
                                        * unsigned-char ABIs (xtensa) */
}

static int jtk_parse(she_jt_t *j, const char *src, size_t len)
{
    memset(j, 0, sizeof(*j));
    j->src = src;
    j->src_len = len;
    if (len == 0 || len > SHE_CFG_FILE_JSON_MAX) { j->bad = true; return -1; }

    int depth = 0;
    int idx = -1;   /* enclosing container token index */

    size_t i = 0;
    while (i < len) {
        char c = src[i];
        if (jtk_is_ws(c)) { i++; continue; }
        if (c == ':' || c == ',') { i++; continue; }   /* separators */

        if (c == '{' || c == '[') {
            if (j->tok_n >= (int)SHE_CFG_TOKENS_MAX) {
                j->bad = true; j->tok_ovf = true; return -1;
            }
            she_tok_t *t = &j->tok[j->tok_n];
            t->kind = (c == '{') ? TOK_OBJ : TOK_ARR;
            t->start = (int)i;
            t->parent = idx;
            idx = j->tok_n;
            j->tok_n++;
            i++;
            if (++depth > 16) { j->bad = true; return -1; }
            continue;
        }
        if (c == '}' || c == ']') {
            if (idx < 0 || depth == 0) { j->bad = true; return -1; }
            j->tok[idx].end = (int)i + 1;
            idx = j->tok[idx].parent;
            depth--;
            i++;
            continue;
        }
        if (c == '"') {
            size_t s = i + 1;
            while (s < len) {
                if (src[s] == '\\') { s += 2; continue; }
                if (src[s] == '"') break;
                s++;
            }
            if (s >= len) { j->bad = true; return -1; }
            if (j->tok_n >= (int)SHE_CFG_TOKENS_MAX) {
                j->bad = true; j->tok_ovf = true; return -1;
            }
            she_tok_t *t = &j->tok[j->tok_n];
            t->kind = TOK_STR;
            t->start = (int)(i + 1);      /* inside the quotes */
            t->end = (int)s;               /* before the closing quote */
            t->parent = idx;
            j->tok_n++;
            i = s + 1;
            continue;
        }
        /* primitive: number / true / false / null */
        {
            size_t s = i;
            while (s < len && !jtk_is_delim(src[s]) && !jtk_is_ws(src[s])) s++;
            if (s == i) { j->bad = true; return -1; }   /* stray delimiter */
            if (j->tok_n >= (int)SHE_CFG_TOKENS_MAX) {
                j->bad = true; j->tok_ovf = true; return -1;
            }
            she_tok_t *t = &j->tok[j->tok_n];
            t->kind = TOK_PRIM;
            t->start = (int)i;
            t->end = (int)s;
            t->parent = idx;
            j->tok_n++;
            i = s;
        }
    }
    if (depth != 0) { j->bad = true; return -1; }
    return 0;
}

/* Is token `t` inside the subtree rooted at `root` (inclusive)? */
static bool jtk_within(const she_jt_t *j, int root, int t)
{
    for (int p = t; p >= 0; p = j->tok[p].parent) {
        if (p == root) return true;
    }
    return false;
}

/* Value token of key `k` among members of object token `obj`; -1 when absent.
 * The VALUE of a key may be a container — its subtree is skipped while
 * scanning so a same-named nested key is not mistaken for a sibling. */
static int jtk_obj_get(const she_jt_t *j, int obj, const char *k)
{
    if (obj < 0 || j->tok[obj].kind != TOK_OBJ) return -1;
    const size_t klen = strlen(k);
    for (int t = obj + 1; t < j->tok_n; t++) {
        if (!jtk_within(j, obj, t)) break;          /* left the object */
        if (j->tok[t].parent != obj) continue;
        if (j->tok[t].kind != TOK_STR) continue;     /* keys are strings */
        if (t + 1 >= j->tok_n) break;
        int v = t + 1;
        if (j->tok[v].parent != obj) continue;       /* not a key/value pair */
        const size_t tlen = (size_t)(j->tok[t].end - j->tok[t].start);
        if (tlen == klen &&
            strncmp(j->src + j->tok[t].start, k, klen) == 0) {
            return v;
        }
        /* skip the container value's whole subtree */
        if (j->tok[v].kind == TOK_OBJ || j->tok[v].kind == TOK_ARR) {
            t = v;
            while (t + 1 < j->tok_n && jtk_within(j, v, t + 1)) t++;
        }
    }
    return -1;
}

/* Copy a string token's text (bounded, NUL-terminated). */
static bool jtk_str(const she_jt_t *j, int t, char *buf, size_t len)
{
    if (t < 0 || j->tok[t].kind != TOK_STR) return false;
    size_t n = (size_t)(j->tok[t].end - j->tok[t].start);
    if (n >= len) return false;
    memcpy(buf, j->src + j->tok[t].start, n);
    buf[n] = '\0';
    return true;
}

/* Signed integer token (no floats in this schema). */
static bool jtk_int(const she_jt_t *j, int t, long *out)
{
    if (t < 0) return false;
    if (j->tok[t].kind != TOK_PRIM) return false;
    long v = 0;
    bool neg = false;
    int i = j->tok[t].start;
    if (i < j->tok[t].end && (j->src[i] == '-' || j->src[i] == '+')) {
        neg = (j->src[i] == '-');
        i++;
    }
    if (i >= j->tok[t].end) return false;
    for (; i < j->tok[t].end; i++) {
        if (j->src[i] < '0' || j->src[i] > '9') return false;
        v = v * 10 + (j->src[i] - '0');
        if (v > 1000000L) return false;
    }
    *out = neg ? -v : v;
    return true;
}

static bool jtk_bool(const she_jt_t *j, int t, bool *out)
{
    if (t < 0 || j->tok[t].kind != TOK_PRIM) return false;
    const int n = j->tok[t].end - j->tok[t].start;
    const char *s = j->src + j->tok[t].start;
    if (n == 4 && strncmp(s, "true", 4) == 0)  { *out = true;  return true; }
    if (n == 5 && strncmp(s, "false", 5) == 0) { *out = false; return true; }
    return false;
}

static bool jtk_null(const she_jt_t *j, int t)
{
    if (t < 0 || j->tok[t].kind != TOK_PRIM) return false;
    return (j->tok[t].end - j->tok[t].start) == 4 &&
           strncmp(j->src + j->tok[t].start, "null", 4) == 0;
}

/* First element token of an array; -1 when empty/not an array. */
static int jtk_arr_first(const she_jt_t *j, int arr)
{
    if (arr < 0 || j->tok[arr].kind != TOK_ARR) return -1;
    if (arr + 1 >= j->tok_n) return -1;
    if (j->tok[arr + 1].parent != arr) return -1;
    return arr + 1;
}

/* Next sibling element inside the same array; -1 at the end. */
static int jtk_arr_next(const she_jt_t *j, int elem)
{
    for (int t = elem + 1; t < j->tok_n; t++) {
        if (j->tok[t].parent == j->tok[elem].parent) return t;
        if (!jtk_within(j, j->tok[elem].parent, t)) break;
    }
    return -1;
}

/* "0x…" (hex) or decimal mask string -> uint32_t. Decimal is base 10 — a
 * hand-written "255" is 255, not 0x255 (v2 fix; emitted masks are always
 * 0x-form). */
static bool jtk_mask(const she_jt_t *j, int t, uint32_t *out)
{
    char buf[24];
    if (!jtk_str(j, t, buf, sizeof(buf))) return false;
    int i = 0;
    bool hex = false;
    if (buf[0] == '0' && (buf[1] == 'x' || buf[1] == 'X')) { hex = true; i = 2; }
    uint32_t v = 0;
    for (; buf[i]; i++) {
        char c = buf[i];
        uint32_t d;
        if (c >= '0' && c <= '9') d = (uint32_t)(c - '0');
        else if (hex && c >= 'a' && c <= 'f') d = (uint32_t)(c - 'a' + 10);
        else if (hex && c >= 'A' && c <= 'F') d = (uint32_t)(c - 'A' + 10);
        else return false;
        if (v > 0xFFFFFFFu) return false;   /* overflow guard (both bases) */
        v = hex ? (v * 16u + d) : (v * 10u + d);
    }
    if (i == (hex ? 2 : 0)) return false;     /* empty */
    *out = v;
    return true;
}

/* =========================================================================
 * Name tables (file-facing strings)
 * =========================================================================*/

static const char *const s_mode_name[5] = {
    "disabled", "momentary", "latching", "2way_mains", "bypass_feedback",
};

static bool mode_from_name(const char *n, she_sw_mode_t *out)
{
    for (int i = 0; i < 5; i++) {
        if (strcmp(n, s_mode_name[i]) == 0) { *out = (she_sw_mode_t)i; return true; }
    }
    return false;
}

static const char *const s_role_name[3] = { "light", "socket", "custom" };

static bool role_from_name(const char *n, she_role_t *out)
{
    for (int i = 0; i < 3; i++) {
        if (strcmp(n, s_role_name[i]) == 0) { *out = (she_role_t)i; return true; }
    }
    return false;
}

/* =========================================================================
 * Report helpers
 * =========================================================================*/

static void rep_set(she_cfg_report_t *rep, she_cfg_status_t st,
                    const char *code, const char *fmt, ...)
{
    if (!rep) return;
    memset(rep, 0, sizeof(*rep));
    rep->status = st;
    snprintf(rep->error_code, sizeof(rep->error_code), "%s", code ? code : "");
    va_list ap;
    va_start(ap, fmt);
    (void)vsnprintf(rep->reason, sizeof(rep->reason), fmt, ap);
    va_end(ap);
}

/* =========================================================================
 * Defaults
 * =========================================================================*/

void she_config_defaults(const she_board_desc_t *b, she_cfg_t *cfg)
{
    memset(cfg, 0, sizeof(*cfg));
    for (uint8_t c = 0; c < b->relay_count && c < SHE_MAX_RELAYS; c++) {
        if (b->group_lights & (1u << c))        cfg->role[c] = SHE_ROLE_LIGHT;
        else if (b->group_sockets & (1u << c))  cfg->role[c] = SHE_ROLE_SOCKET;
        else                                     cfg->role[c] = SHE_ROLE_CUSTOM;
    }
    cfg->sensor_en = (uint8_t)(b->sensors & 0x07u);   /* the 3 user-facing
                                    * enables (the DS3231 clock follows the
                                    * hardware, not configuration) */
    cfg->thermo_en = (b->thermo_count >= SHE_MAX_THERMO)
                     ? 0x07u : (uint8_t)((1u << b->thermo_count) - 1u);
    cfg->restore_policy = SHE_RESTORE_LAST;
    cfg->net_eth_primary = ((b->net_caps & SHE_NET_ETH) != 0) ? 1u : 0u;
    cfg->input_n = b->switch_count;
    for (uint8_t i = 0; i < b->switch_count && i < SHE_CFG_INPUTS_MAX; i++) {
        cfg->in[i].mode = SHE_SW_DISABLED;
        cfg->in[i].inverted = false;   /* §5.5.3: polarity default from wiring */
        cfg->in[i].target = 0xFF;
        cfg->in[i].debounce_n = 3;     /* §5.5.4: 3 equal reads at 10 ms */
    }
}

/* =========================================================================
 * Validation against the resolved profile (§5.5.3 + §5.7)
 * =========================================================================*/

int she_config_validate(const she_board_desc_t *b, const she_cfg_t *cfg,
                        she_cfg_report_t *rep)
{
    char first[SHE_CFG_REASON_MAX];
    int errors = 0;
    const uint32_t ch_mask = (b->relay_count >= 32)
                             ? 0xFFFFFFFFu : ((1u << b->relay_count) - 1u);

    #define VFAIL(...)                                                        \
        do {                                                                  \
            if (errors == 0) {                                                \
                snprintf(first, sizeof(first), __VA_ARGS__);                  \
            }                                                                 \
            errors++;                                                          \
        } while (0)

    if (cfg->input_n != b->switch_count) {
        VFAIL("switch table has %u inputs, profile declares %u",
              (unsigned)cfg->input_n, (unsigned)b->switch_count);
    }

    /* Custom groups: masks within relay_count. */
    for (unsigned g = 0; g < SHE_CFG_GROUPS_MAX; g++) {
        if (cfg->group_custom[g] & ~ch_mask) {
            VFAIL("custom group %u mask 0x%08" PRIX32 " beyond %u channels",
                  g + 1, cfg->group_custom[g], (unsigned)b->relay_count);
        }
    }

    /* Sensor enables: only what the profile carries (DS3231 excluded — it
     * is a clock, its presence is a wiring fact, not a user choice). */
    if (cfg->sensor_en & (uint8_t)~(b->sensors & 0x07u)) {
        VFAIL("sensor enables 0x%02X include a sensor this board does not "
              "carry (profile has 0x%02X)",
              (unsigned)cfg->sensor_en, (unsigned)(b->sensors & 0x07u));
    }
    if (b->thermo_count < SHE_MAX_THERMO &&
        (cfg->thermo_en & (uint8_t)~((1u << b->thermo_count) - 1u))) {
        VFAIL("thermo enable bits beyond the %u channels the profile declares",
              (unsigned)b->thermo_count);
    }

    /* Restore policy + per-channel mask. */
    if (cfg->restore_policy != SHE_RESTORE_LAST &&
        cfg->restore_policy != SHE_RESTORE_OFF) {
        VFAIL("restore policy %u is not a known value",
              (unsigned)cfg->restore_policy);
    }
    if (cfg->force_off_mask & ~ch_mask) {
        VFAIL("force_off mask 0x%08" PRIX32 " beyond %u channels",
              cfg->force_off_mask, (unsigned)b->relay_count);
    }

    /* Network precedence: ETH primary needs the PHY. */
    if (cfg->net_eth_primary && !(b->net_caps & SHE_NET_ETH)) {
        VFAIL("eth_primary set but this board carries no Ethernet PHY");
    }

    /* Per-input capability + mapping rules (§5.5.3). latching_owner is a
     * LOCAL — the v1 shared static made concurrent imports on the 4 httpd
     * workers write one table from two calls (24 B on the frame is nothing). */
    bool latching_owner[SHE_MAX_RELAYS] = {0};
    for (uint8_t i = 0; i < cfg->input_n && i < SHE_CFG_INPUTS_MAX; i++) {
        const she_sw_config_t *e = &cfg->in[i];
        if (i >= b->switch_count) break;   /* count checked above */
        if (e->target != 0xFF && e->target >= b->relay_count) {
            VFAIL("input %u targets channel %u, profile has %u relays",
                  (unsigned)i, (unsigned)e->target, (unsigned)b->relay_count);
            continue;
        }
        switch (e->mode) {
        case SHE_SW_MOMENTARY:
        case SHE_SW_2WAY:
            /* any number of momentary inputs per channel is legal (§5.5.3);
             * 2way_mains is one wall-position input per channel in practice,
             * but XOR stays consistent with several readers. Both still map
             * SOMEWHERE: a switch that toggles nothing is silent dead config. */
            if (e->target == 0xFF) {
                VFAIL("input %u mode %s without a target channel",
                      (unsigned)i, s_mode_name[e->mode]);
            }
            break;
        case SHE_SW_DISABLED:
            break;
        case SHE_SW_LATCHING:
            if (e->target == 0xFF) {
                VFAIL("input %u latching without a target channel", (unsigned)i);
            } else if (latching_owner[e->target]) {
                VFAIL("two latching inputs on channel %u — one switch per "
                      "channel (§5.5.3); use momentary for multi-control",
                      (unsigned)e->target);
            } else {
                latching_owner[e->target] = true;
            }
            break;
        case SHE_SW_BYPASS:
            if (e->target == 0xFF) {
                VFAIL("input %u bypass_feedback without a target channel",
                      (unsigned)i);
                break;
            }
            {
                bool has_line = false;
                for (uint8_t f = 0; f < b->feedback_line_n && !has_line; f++) {
                    if (b->feedback_lines[f].channel == e->target) has_line = true;
                }
                if (!has_line) {
                    VFAIL("bypass_feedback on channel %u: no measured feedback "
                          "line for that channel (§5.5.3 capability)",
                          e->target);
                }
            }
            break;
        default:
            VFAIL("input %u mode %u is not a known mode", (unsigned)i,
                  (unsigned)e->mode);
            break;
        }
        if (e->debounce_n < 1 || e->debounce_n > 10) {
            VFAIL("input %u debounce %u outside 1..10",
                  (unsigned)i, (unsigned)e->debounce_n);
        }
    }

    if (errors && rep) {
        rep->status = SHE_CFG_REJECTED;
        snprintf(rep->error_code, sizeof(rep->error_code), "FW-SW-02");
        snprintf(rep->reason, sizeof(rep->reason), "%s", first);
    }
    #undef VFAIL
    return errors;
}

/* =========================================================================
 * Parsing: JSON text -> candidate fields
 * =========================================================================*/

typedef struct {
    char schema[24];
    char fp_key[SHE_PROFILE_KEY_MAX];
    char fp_sku[16];
    long fp_relays, fp_inputs, fp_feedback;
    bool has_fp;

    uint8_t  role[SHE_MAX_RELAYS];
    bool     role_seen[SHE_MAX_RELAYS];
    uint32_t group_custom[SHE_CFG_GROUPS_MAX];
    bool     group_seen[SHE_CFG_GROUPS_MAX];
    uint8_t  sensor_en;
    uint8_t  thermo_en;
    uint8_t  restore_policy;
    uint32_t force_off_mask;
    uint8_t  net_eth_primary;

    uint8_t  input_n;
    bool     input_seen[SHE_CFG_INPUTS_MAX];
    she_sw_config_t in[SHE_CFG_INPUTS_MAX];
} she_cfg_file_t;

static void file_reset(const she_board_desc_t *b, she_cfg_file_t *f)
{
    memset(f, 0, sizeof(*f));
    f->fp_relays = f->fp_inputs = f->fp_feedback = -1;
    for (uint8_t c = 0; c < SHE_MAX_RELAYS; c++) f->role[c] = SHE_ROLE_CUSTOM;
    f->restore_policy = SHE_RESTORE_LAST;
    (void)b;
}

typedef struct {
    int  errors;
    char first[SHE_CFG_REASON_MAX];
} parse_err_t;

#define PFAIL(p, ...)                                                        \
    do {                                                                      \
        if ((p)->errors == 0)                                                 \
            snprintf((p)->first, sizeof((p)->first), __VA_ARGS__);            \
        (p)->errors++;                                                          \
    } while (0)

/* The schema + board fingerprint at the root (both stores + the merged file). */
static void parse_head(const she_jt_t *j, int root, she_cfg_file_t *f)
{
    char buf[24];
    if (jtk_str(j, jtk_obj_get(j, root, "schema"), buf, sizeof(buf))) {
        snprintf(f->schema, sizeof(f->schema), "%s", buf);
    }
    int fb = jtk_obj_get(j, root, "board");
    if (fb < 0 || j->tok[fb].kind != TOK_OBJ) return;
    f->has_fp = true;
    if (!jtk_str(j, jtk_obj_get(j, fb, "key"), f->fp_key, sizeof(f->fp_key)) ||
        !jtk_str(j, jtk_obj_get(j, fb, "sku"), f->fp_sku, sizeof(f->fp_sku))) {
        f->has_fp = false;
        return;
    }
    long v;
    if (jtk_int(j, jtk_obj_get(j, fb, "relays"), &v))  f->fp_relays = v;
    if (jtk_int(j, jtk_obj_get(j, fb, "inputs"), &v))  f->fp_inputs = v;
    if (jtk_int(j, jtk_obj_get(j, fb, "feedback"), &v)) f->fp_feedback = v;
}

/* channels / groups / sensors / restore / net — the she_func content. */
static void parse_func(const she_jt_t *j, int root, const she_board_desc_t *b,
                       she_cfg_file_t *f, parse_err_t *pe)
{
    /* channels: [{i, role}] — every channel exactly once. */
    int jch = jtk_obj_get(j, root, "channels");
    if (jch < 0 || j->tok[jch].kind != TOK_ARR) {
        PFAIL(pe, "missing channels array");
    } else {
        int e = jtk_arr_first(j, jch);
        while (e >= 0) {
            if (j->tok[e].kind == TOK_OBJ) {
                long ch = -1;
                if (!jtk_int(j, jtk_obj_get(j, e, "i"), &ch) || ch < 0 ||
                    ch >= (long)SHE_MAX_RELAYS) {
                    PFAIL(pe, "channel entry with bad i");
                } else if (f->role_seen[ch]) {
                    PFAIL(pe, "channel %ld listed twice", ch);
                } else {
                    char role[16];
                    she_role_t r = SHE_ROLE_CUSTOM;
                    if (!jtk_str(j, jtk_obj_get(j, e, "role"), role, sizeof(role)) ||
                        !role_from_name(role, &r)) {
                        PFAIL(pe, "channel %ld has an unknown role", ch);
                    } else {
                        f->role[ch] = (uint8_t)r;
                        f->role_seen[ch] = true;
                    }
                }
            } else {
                PFAIL(pe, "channels array must hold objects");
            }
            e = jtk_arr_next(j, e);
        }
        unsigned seen = 0;
        for (uint8_t c = 0; c < SHE_MAX_RELAYS; c++) seen += f->role_seen[c] ? 1u : 0u;
        if (b && seen != b->relay_count) {
            PFAIL(pe, "channels lists %u entries, this board has %u relays",
                  seen, b->relay_count);
        }
    }

    /* groups: [{id, mask}] — up to 4 custom groups, id 1..4. */
    int jgr = jtk_obj_get(j, root, "groups");
    if (jgr >= 0 && j->tok[jgr].kind == TOK_ARR) {
        int e = jtk_arr_first(j, jgr);
        while (e >= 0) {
            if (j->tok[e].kind == TOK_OBJ) {
                long id = -1;
                uint32_t mask = 0;
                if (!jtk_int(j, jtk_obj_get(j, e, "id"), &id) || id < 1 ||
                    id > (long)SHE_CFG_GROUPS_MAX) {
                    PFAIL(pe, "group id must be 1..%u", SHE_CFG_GROUPS_MAX);
                } else if (f->group_seen[id - 1]) {
                    PFAIL(pe, "group %ld listed twice", id);
                } else if (!jtk_mask(j, jtk_obj_get(j, e, "mask"), &mask)) {
                    PFAIL(pe, "group %ld has a bad mask", id);
                } else {
                    f->group_seen[id - 1] = true;
                    f->group_custom[id - 1] = mask;
                }
            } else {
                PFAIL(pe, "groups array must hold objects");
            }
            e = jtk_arr_next(j, e);
        }
    }

    /* sensors: {dht22, mq135, soil, thermo:[bool,...]} */
    int jse = jtk_obj_get(j, root, "sensors");
    if (jse >= 0 && j->tok[jse].kind == TOK_OBJ) {
        static const char *const skeys[3] = { "dht22", "mq135", "soil" };
        for (int k = 0; k < 3; k++) {
            bool on = false;
            if (jtk_bool(j, jtk_obj_get(j, jse, skeys[k]), &on) && on) {
                f->sensor_en |= (uint8_t)(1u << k);
            }
        }
        int jth = jtk_obj_get(j, jse, "thermo");
        if (jth >= 0 && j->tok[jth].kind == TOK_ARR) {
            int e = jtk_arr_first(j, jth);
            uint8_t bit = 0;
            while (e >= 0 && bit < SHE_MAX_THERMO) {
                bool on = false;
                if (jtk_bool(j, e, &on) && on) f->thermo_en |= (uint8_t)(1u << bit);
                bit++;
                e = jtk_arr_next(j, e);
            }
        }
    }

    /* restore: {policy, force_off:[ch,...]} */
    int jr = jtk_obj_get(j, root, "restore");
    if (jr >= 0 && j->tok[jr].kind == TOK_OBJ) {
        char pol[12];
        if (jtk_str(j, jtk_obj_get(j, jr, "policy"), pol, sizeof(pol))) {
            if (strcmp(pol, "last") == 0)      f->restore_policy = SHE_RESTORE_LAST;
            else if (strcmp(pol, "off") == 0) f->restore_policy = SHE_RESTORE_OFF;
            else PFAIL(pe, "unknown restore policy \"%s\"", pol);
        }
        int jf = jtk_obj_get(j, jr, "force_off");
        if (jf >= 0 && j->tok[jf].kind == TOK_ARR) {
            int e = jtk_arr_first(j, jf);
            while (e >= 0) {
                long ch = -1;
                if (!jtk_int(j, e, &ch) || ch < 0 || ch >= (long)SHE_MAX_RELAYS) {
                    PFAIL(pe, "force_off entry with a bad channel");
                } else {
                    f->force_off_mask |= (1u << ch);
                }
                e = jtk_arr_next(j, e);
            }
        }
    }

    /* net: {eth_primary} */
    int jn = jtk_obj_get(j, root, "net");
    if (jn >= 0 && j->tok[jn].kind == TOK_OBJ) {
        bool on = false;
        if (jtk_bool(j, jtk_obj_get(j, jn, "eth_primary"), &on) && on) {
            f->net_eth_primary = 1;
        }
    }
}

/* switches: [{input, mode, polarity, target, debounce}] — all inputs, once. */
static void parse_sw(const she_jt_t *j, int root, const she_board_desc_t *b,
                     she_cfg_file_t *f, parse_err_t *pe)
{
    int jsw = jtk_obj_get(j, root, "switches");
    if (jsw < 0 || j->tok[jsw].kind != TOK_ARR) {
        PFAIL(pe, "missing switches array");
        return;
    }
    long counted = 0;
    for (int e = jtk_arr_first(j, jsw); e >= 0; e = jtk_arr_next(j, e)) counted++;
    if (counted > (long)SHE_CFG_INPUTS_MAX) {
        PFAIL(pe, "switches has %ld entries, family bound is %u",
              counted, SHE_CFG_INPUTS_MAX);
        return;
    }
    f->input_n = (uint8_t)counted;

    for (int e = jtk_arr_first(j, jsw); e >= 0; e = jtk_arr_next(j, e)) {
        if (j->tok[e].kind != TOK_OBJ) {
            PFAIL(pe, "switches array must hold objects");
            continue;
        }
        long input = -1;
        if (!jtk_int(j, jtk_obj_get(j, e, "input"), &input) || input < 0 ||
            input >= (long)SHE_CFG_INPUTS_MAX) {
            PFAIL(pe, "switch entry with bad input index");
            continue;
        }
        if (f->input_seen[input]) {
            PFAIL(pe, "input %ld listed twice", input);
            continue;
        }
        she_sw_config_t *c = &f->in[input];
        char mode[20], pol[10];
        she_sw_mode_t m;
        if (!jtk_str(j, jtk_obj_get(j, e, "mode"), mode, sizeof(mode)) ||
            !mode_from_name(mode, &m)) {
            PFAIL(pe, "input %ld has an unknown mode", input);
            continue;
        }
        f->input_seen[input] = true;
        c->mode = m;
        c->inverted = false;
        if (jtk_str(j, jtk_obj_get(j, e, "polarity"), pol, sizeof(pol)) &&
            strcmp(pol, "inverted") == 0) {
            c->inverted = true;
        }
        int jt = jtk_obj_get(j, e, "target");
        long t = 0xFF;
        if (jtk_null(j, jt)) t = 0xFF;
        else if (!jtk_int(j, jt, &t) || t < -1 || t > 255) {
            PFAIL(pe, "input %ld has a bad target", input);
            f->input_seen[input] = false;
            c->mode = SHE_SW_DISABLED;
            continue;
        }
        c->target = (uint8_t)((t < 0) ? 0xFF : t);
        long d = 3;
        if (jtk_int(j, jtk_obj_get(j, e, "debounce"), &d)) {
            c->debounce_n = (uint8_t)((d < 1 || d > 10) ? 3 : d);
        } else {
            c->debounce_n = 3;
        }
    }

    /* Every declared input must appear (sparse files rejected — an omitted
     * input would silently re-default, the "never to silence" class). */
    for (uint8_t i = 0; i < f->input_n; i++) {
        if (!f->input_seen[i]) {
            PFAIL(pe, "input %u missing from switches — the file must list "
                      "every input (unused ones as disabled)", i);
        }
    }
    if (b && f->input_n != b->switch_count) {
        PFAIL(pe, "switches lists %u inputs, this board has %u",
              f->input_n, b->switch_count);
    }
}

/* Candidate file fields -> she_cfg_t (defaults pre-filled by the caller). */
static void file_to_cfg(const she_cfg_file_t *f, she_cfg_t *cfg)
{
    for (uint8_t c = 0; c < SHE_MAX_RELAYS; c++) cfg->role[c] = f->role[c];
    for (unsigned g = 0; g < SHE_CFG_GROUPS_MAX; g++) {
        cfg->group_custom[g] = f->group_custom[g];
    }
    cfg->sensor_en = f->sensor_en;
    cfg->thermo_en = f->thermo_en;
    cfg->restore_policy = f->restore_policy;
    cfg->force_off_mask = f->force_off_mask;
    cfg->net_eth_primary = f->net_eth_primary;
    cfg->input_n = f->input_n;
    for (uint8_t i = 0; i < SHE_CFG_INPUTS_MAX; i++) cfg->in[i] = f->in[i];
}

/* =========================================================================
 * Emitting: she_cfg_t -> JSON text (bounded)
 * =========================================================================*/

static size_t em(size_t n, size_t len, char *out, const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    int w = vsnprintf(out + n, len - n, fmt, ap);
    va_end(ap);
    return (w < 0) ? len : n + (size_t)w;
}

static bool emit_func_store(const she_board_desc_t *b, const she_cfg_t *cfg,
                            char *out, size_t len)
{
    size_t n = 0;
    n = em(n, len, out, "{\"schema\":\"%s\",\"board\":{\"key\":\"%s\","
                      "\"sku\":\"%s\",\"relays\":%u,\"inputs\":%u,"
                      "\"feedback\":%u},\"channels\":[",
           SHE_CFG_SCHEMA, b->key, b->sku, b->relay_count, b->switch_count,
           b->feedback_line_n);
    if (n >= len) return false;
    for (uint8_t c = 0; c < b->relay_count; c++) {
        n = em(n, len, out, "%s{\"i\":%u,\"role\":\"%s\"}",
               c ? "," : "", c, s_role_name[cfg->role[c]]);
        if (n >= len) return false;
    }
    n = em(n, len, out, "],\"groups\":[");
    if (n >= len) return false;
    for (unsigned g = 0; g < SHE_CFG_GROUPS_MAX; g++) {
        n = em(n, len, out, "%s{\"id\":%u,\"mask\":\"0x%08" PRIX32 "\"}",
               g ? "," : "", g + 1, cfg->group_custom[g]);
        if (n >= len) return false;
    }
    n = em(n, len, out, "],\"sensors\":{\"dht22\":%s,\"mq135\":%s,"
                       "\"soil\":%s,\"thermo\":[",
           (cfg->sensor_en & SHE_SENSOR_BIT_DHT22) ? "true" : "false",
           (cfg->sensor_en & SHE_SENSOR_BIT_MQ135) ? "true" : "false",
           (cfg->sensor_en & SHE_SENSOR_BIT_SOIL) ? "true" : "false");
    if (n >= len) return false;
    for (uint8_t t = 0; t < SHE_MAX_THERMO; t++) {
        n = em(n, len, out, "%s%s", t ? "," : "",
               (cfg->thermo_en & (1u << t)) ? "true" : "false");
        if (n >= len) return false;
    }
    n = em(n, len, out, "]},\"restore\":{\"policy\":\"%s\",\"force_off\":[",
           cfg->restore_policy == SHE_RESTORE_OFF ? "off" : "last");
    if (n >= len) return false;
    {
        bool wrote = false;
        for (uint8_t c = 0; c < b->relay_count; c++) {
            if (cfg->force_off_mask & (1u << c)) {
                n = em(n, len, out, "%s%u", wrote ? "," : "", c);
                if (n >= len) return false;
                wrote = true;
            }
        }
    }
    n = em(n, len, out, "]},\"net\":{\"eth_primary\":%s}}",
           cfg->net_eth_primary ? "true" : "false");
    if (n >= len) return false;
    return true;
}

static bool emit_sw_store(const she_board_desc_t *b, const she_cfg_t *cfg,
                          char *out, size_t len)
{
    size_t n = 0;
    n = em(n, len, out, "{\"schema\":\"%s\",\"board\":{\"key\":\"%s\","
                      "\"sku\":\"%s\",\"relays\":%u,\"inputs\":%u,"
                      "\"feedback\":%u},\"switches\":[",
           SHE_CFG_SCHEMA, b->key, b->sku, b->relay_count, b->switch_count,
           b->feedback_line_n);
    if (n >= len) return false;
    for (uint8_t i = 0; i < cfg->input_n; i++) {
        const she_sw_config_t *e = &cfg->in[i];
        char target[8];
        if (e->target == 0xFF) snprintf(target, sizeof(target), "null");
        else snprintf(target, sizeof(target), "%u", e->target);
        n = em(n, len, out,
               "%s{\"input\":%u,\"mode\":\"%s\",\"polarity\":\"%s\","
               "\"target\":%s,\"debounce\":%u}",
               i ? "," : "", i, s_mode_name[e->mode],
               e->inverted ? "inverted" : "normal", target, e->debounce_n);
        if (n >= len) return false;
    }
    n = em(n, len, out, "]}");
    if (n >= len) return false;
    return true;
}

/* Merged export file: one document carrying both stores' content (func
 * fields + switches). Emitted in one pass — no splicing. */
static bool emit_file(const she_board_desc_t *b, const she_cfg_t *cfg,
                      char *out, size_t len)
{
    size_t n = 0;
    n = em(n, len, out, "{\"schema\":\"%s\",\"board\":{\"key\":\"%s\","
                      "\"sku\":\"%s\",\"relays\":%u,\"inputs\":%u,"
                      "\"feedback\":%u},\"channels\":[",
           SHE_CFG_SCHEMA, b->key, b->sku, b->relay_count, b->switch_count,
           b->feedback_line_n);
    if (n >= len) return false;
    for (uint8_t c = 0; c < b->relay_count; c++) {
        n = em(n, len, out, "%s{\"i\":%u,\"role\":\"%s\"}",
               c ? "," : "", c, s_role_name[cfg->role[c]]);
        if (n >= len) return false;
    }
    n = em(n, len, out, "],\"groups\":[");
    if (n >= len) return false;
    for (unsigned g = 0; g < SHE_CFG_GROUPS_MAX; g++) {
        n = em(n, len, out, "%s{\"id\":%u,\"mask\":\"0x%08" PRIX32 "\"}",
               g ? "," : "", g + 1, cfg->group_custom[g]);
        if (n >= len) return false;
    }
    n = em(n, len, out, "],\"sensors\":{\"dht22\":%s,\"mq135\":%s,"
                       "\"soil\":%s,\"thermo\":[",
           (cfg->sensor_en & SHE_SENSOR_BIT_DHT22) ? "true" : "false",
           (cfg->sensor_en & SHE_SENSOR_BIT_MQ135) ? "true" : "false",
           (cfg->sensor_en & SHE_SENSOR_BIT_SOIL) ? "true" : "false");
    if (n >= len) return false;
    for (uint8_t t = 0; t < SHE_MAX_THERMO; t++) {
        n = em(n, len, out, "%s%s", t ? "," : "",
               (cfg->thermo_en & (1u << t)) ? "true" : "false");
        if (n >= len) return false;
    }
    n = em(n, len, out, "]},\"restore\":{\"policy\":\"%s\",\"force_off\":[",
           cfg->restore_policy == SHE_RESTORE_OFF ? "off" : "last");
    if (n >= len) return false;
    {
        bool wrote = false;
        for (uint8_t c = 0; c < b->relay_count; c++) {
            if (cfg->force_off_mask & (1u << c)) {
                n = em(n, len, out, "%s%u", wrote ? "," : "", c);
                if (n >= len) return false;
                wrote = true;
            }
        }
    }
    n = em(n, len, out, "]},\"net\":{\"eth_primary\":%s}}",
           cfg->net_eth_primary ? "true" : "false");
    if (n >= len) return false;
    /* switches live in the same document after the func fields */
    n--;
    out[n] = '\0';
    n = em(n, len, out, ",\"switches\":[");
    if (n >= len) return false;
    for (uint8_t i = 0; i < cfg->input_n; i++) {
        const she_sw_config_t *e = &cfg->in[i];
        char target[8];
        if (e->target == 0xFF) snprintf(target, sizeof(target), "null");
        else snprintf(target, sizeof(target), "%u", e->target);
        n = em(n, len, out,
               "%s{\"input\":%u,\"mode\":\"%s\",\"polarity\":\"%s\","
               "\"target\":%s,\"debounce\":%u}",
               i ? "," : "", i, s_mode_name[e->mode],
               e->inverted ? "inverted" : "normal", target, e->debounce_n);
        if (n >= len) return false;
    }
    n = em(n, len, out, "]}");
    if (n >= len) return false;
    return true;
}

/* ---- storage read + parse helpers ----------------------------------------*/

typedef enum { STORE_OK, STORE_ABSENT, STORE_ERR } store_cls_t;

static store_cls_t store_read(const she_cfg_io_t *io, const char *key,
                              char *buf, size_t len)
{
    int r = io->read_str(io->ctx, key, buf, len);
    if (r == -1) return STORE_ABSENT;
    if (r == -2) return STORE_ERR;
    return STORE_OK;
}

/* Parse one store text into a file candidate (f). Fills schema + fields.
 * Returns false with pe->errors == 0 when the schema is unknown (the caller
 * distinguishes version vs corruption). `what` selects the store's fields:
 * the she_func text carries channels/groups/sensors/restore/net, the she_sw
 * text carries switches, a merged file carries both. */
typedef enum { PARSE_FUNC_ONLY, PARSE_SW_ONLY, PARSE_FILE } parse_what_t;

static bool store_parse(const char *text, const she_board_desc_t *b,
                        she_cfg_file_t *f, parse_err_t *pe, parse_what_t what)
{
    /* The token workspace is ~8.4 KB at TOKENS_MAX=512 — a heap block, not
     * a frame: store_parse runs from the boot loader (3.5 KiB main-task
     * stack) and the import handler (4 KiB httpd worker) alike. */
    she_jt_t *j = malloc(sizeof(*j));
    if (!j) {
        PFAIL(pe, "no heap for the %u-byte parse workspace",
              (unsigned)sizeof(*j));
        return false;
    }
    if (jtk_parse(j, text, strlen(text)) != 0) {
        PFAIL(pe, j->tok_ovf
                 ? "store exceeds the %u-token budget for this build"
                 : "store is not parsable JSON",
              (unsigned)SHE_CFG_TOKENS_MAX);
        free(j);
        return false;
    }
    if (j->tok_n == 0 || j->tok[0].kind != TOK_OBJ) {
        PFAIL(pe, "store root is not an object");
        free(j);
        return false;
    }
    parse_head(j, 0, f);
    if (strcmp(f->schema, SHE_CFG_SCHEMA) != 0) {
        free(j);
        return false;                       /* version, not corruption */
    }
    if (what == PARSE_FUNC_ONLY) {
        parse_func(j, 0, b, f, pe);
    } else if (what == PARSE_SW_ONLY) {
        parse_sw(j, 0, b, f, pe);
    } else {
        parse_func(j, 0, b, f, pe);
        parse_sw(j, 0, b, f, pe);
    }
    free(j);
    return true;
}

/* Fingerprint match against the resolved profile. */
static bool fingerprint_ok(const she_board_desc_t *b, const she_cfg_file_t *f,
                           she_cfg_report_t *rep)
{
    if (!f->has_fp) {
        rep_set(rep, SHE_CFG_REJECTED, "FW-CF-01",
                "file carries no board fingerprint");
        return false;
    }
    if (strcmp(f->fp_key, b->key) != 0 || strcmp(f->fp_sku, b->sku) != 0 ||
        f->fp_relays != (long)b->relay_count ||
        f->fp_inputs != (long)b->switch_count ||
        f->fp_feedback != (long)b->feedback_line_n) {
        char file_board[64], this_board[64];
        snprintf(file_board, sizeof(file_board), "%s (%s, %ld relays)",
                 f->fp_key, f->fp_sku, f->fp_relays);
        snprintf(this_board, sizeof(this_board), "%s (%s, %u relays)",
                 b->key, b->sku, b->relay_count);
        rep_set(rep, SHE_CFG_REJECTED, "FW-CF-01",
                "file belongs to board %s; this board is %s — export the "
                "file on the board it came from", file_board, this_board);
        snprintf(rep->file_board, sizeof(rep->file_board), "%s", file_board);
        return false;
    }
    return true;
}

/* One load attempt from a pair of store keys (current or LKG). */
typedef enum {
    ATTEMPT_OK = 0, ATTEMPT_ABSENT, ATTEMPT_CORRUPT, ATTEMPT_BADVER,
    ATTEMPT_REJECTED, ATTEMPT_ERR,
} attempt_t;

/* Load-attempt working records — heap (v2): the candidates + their error
 * contexts together ~1.1 KB, kept off the boot chain's frames. */
typedef struct {
    she_cfg_file_t f;        /* the she_func candidate */
    she_cfg_file_t fsw;      /* the she_sw candidate */
    parse_err_t   pe;
    parse_err_t   spe;
} load_ws_t;

static attempt_t load_attempt(const she_cfg_io_t *io,
                              const char *func_key, const char *sw_key,
                              const she_board_desc_t *b, she_cfg_t *cand,
                              she_cfg_report_t *rep)
{
    attempt_t res = ATTEMPT_ERR;
    /* The two store texts (4.8 KB each) and the candidate records (~1.1 KB)
     * are heap blocks, not frames: this runs from she_config_boot on the
     * 3.5 KiB main-task stack, where v1's 10.9 KB of locals alone crashed
     * the board (store_parse's own 8.4 KB token workspace is a separate
     * nested heap block). All freed on every path. */
    char *text = malloc(SHE_CFG_FILE_JSON_MAX);
    char *text2 = malloc(SHE_CFG_FILE_JSON_MAX);
    load_ws_t *ws = malloc(sizeof(*ws));
    if (!text || !text2 || !ws) {
        rep_set(rep, SHE_CFG_STORE_ERR, "",
                "load: no heap for the %u-byte store texts",
                (unsigned)SHE_CFG_FILE_JSON_MAX);
        goto out;
    }
    memset(ws, 0, sizeof(*ws));
    store_cls_t fc = store_read(io, func_key, text, SHE_CFG_FILE_JSON_MAX);
    if (fc == STORE_ERR) {
        rep_set(rep, SHE_CFG_STORE_ERR, "", "she_func store read failed");
        goto out;
    }
    store_cls_t sc = store_read(io, sw_key, text2, SHE_CFG_FILE_JSON_MAX);
    if (sc == STORE_ERR) {
        rep_set(rep, SHE_CFG_STORE_ERR, "", "she_sw store read failed");
        goto out;
    }
    if (fc == STORE_ABSENT && sc == STORE_ABSENT) {
        res = ATTEMPT_ABSENT;
        goto out;
    }
    if (fc == STORE_ABSENT || sc == STORE_ABSENT) {
        /* one present, one missing: a split store is corruption, not absence */
        rep_set(rep, SHE_CFG_CORRUPT, "FW-CF-01",
                "stores are split (she_func %s, she_sw %s)",
                fc == STORE_ABSENT ? "absent" : "present",
                sc == STORE_ABSENT ? "absent" : "present");
        res = ATTEMPT_CORRUPT;
        goto out;
    }

    parse_err_t *pe = &ws->pe;
    file_reset(b, &ws->f);
    bool fver = store_parse(text, b, &ws->f, pe, PARSE_FUNC_ONLY);
    if (!fver && pe->errors == 0) {
        rep_set(rep, SHE_CFG_BAD_VERSION, "FW-CF-02",
                "she_func schema \"%s\" not understood by this firmware",
                ws->f.schema);
        res = ATTEMPT_BADVER;
        goto out;
    }
    if (pe->errors > 0) {
        rep_set(rep, SHE_CFG_CORRUPT, "FW-CF-01",
                "she_func store invalid: %s", pe->first);
        res = ATTEMPT_CORRUPT;
        goto out;
    }

    parse_err_t *spe = &ws->spe;
    file_reset(b, &ws->fsw);
    bool sver = store_parse(text2, b, &ws->fsw, spe, PARSE_SW_ONLY);
    if (!sver && spe->errors == 0) {
        rep_set(rep, SHE_CFG_BAD_VERSION, "FW-CF-02",
                "she_sw schema \"%s\" not understood by this firmware",
                ws->fsw.schema);
        res = ATTEMPT_BADVER;
        goto out;
    }
    if (spe->errors > 0) {
        rep_set(rep, SHE_CFG_CORRUPT, "FW-CF-01",
                "she_sw store invalid: %s", spe->first);
        res = ATTEMPT_CORRUPT;
        goto out;
    }

    memcpy(ws->f.in, ws->fsw.in, sizeof(ws->f.in));
    ws->f.input_n = ws->fsw.input_n;

    she_config_defaults(b, cand);
    file_to_cfg(&ws->f, cand);
    if (she_config_validate(b, cand, rep) != 0) {
        res = ATTEMPT_REJECTED;             /* FW-SW-02 in rep */
        goto out;
    }
    res = ATTEMPT_OK;
out:
    free(ws);
    free(text);
    free(text2);
    return res;
}

she_cfg_status_t she_config_load(const she_board_desc_t *b,
                                 const she_cfg_io_t *io,
                                 she_cfg_t *cfg, she_cfg_report_t *rep)
{
    if (!b || !io || !cfg) {
        rep_set(rep, SHE_CFG_STORE_ERR, "", "load: NULL argument");
        return SHE_CFG_STORE_ERR;
    }
    she_cfg_report_t keep;
    memset(&keep, 0, sizeof(keep));
    she_cfg_report_t *out = rep ? rep : &keep;

    she_cfg_t cand;
    attempt_t a = load_attempt(io, SHE_CFG_KEY_FUNC, SHE_CFG_KEY_SW, b,
                               &cand, out);
    if (a == ATTEMPT_ERR) return SHE_CFG_STORE_ERR;

    if (a != ATTEMPT_OK && a != ATTEMPT_ABSENT) {
        /* the ladder: current failed -> last-known-good -> defaults */
        she_cfg_report_t first = *out;
        she_cfg_t lkg;
        attempt_t a2 = load_attempt(io, SHE_CFG_KEY_FUNC_LKG,
                                    SHE_CFG_KEY_SW_LKG, b, &lkg, out);
        if (a2 == ATTEMPT_ERR) return SHE_CFG_STORE_ERR;
        if (a2 == ATTEMPT_OK) {
            *cfg = lkg;
            *out = first;
            out->used_lkg = true;
            out->used_defaults = false;
            return (a == ATTEMPT_BADVER) ? SHE_CFG_BAD_VERSION
                 : (a == ATTEMPT_REJECTED) ? SHE_CFG_REJECTED
                 : SHE_CFG_CORRUPT;
        }
        /* no usable snapshot: defaults, loud */
        *out = first;
        she_config_defaults(b, cfg);
        out->used_defaults = true;
        out->used_lkg = false;
        return (a == ATTEMPT_BADVER) ? SHE_CFG_BAD_VERSION
             : (a == ATTEMPT_REJECTED) ? SHE_CFG_REJECTED
             : SHE_CFG_CORRUPT;
    }

    if (a == ATTEMPT_ABSENT) {
        she_config_defaults(b, cfg);
        rep_set(out, SHE_CFG_OK, "", "");
        out->used_defaults = true;   /* X3: a fresh board runs defaults —
                                      * logged loudly by Step 5h, reported on
                                      * /she/board, never silent (v2 fix) */
        return SHE_CFG_OK;           /* a new board — not an error */
    }

    *cfg = cand;
    rep_set(out, SHE_CFG_OK, "", "");
    return SHE_CFG_OK;
}

/* ---- Concurrency (v2) ------------------------------------------------------
 * Two simultaneous imports on the server's 4 httpd workers could interleave
 * the LKG-snapshot / write / verify / apply sequence into a torn pair of
 * stores — import and export serialize on a mutex. It is created in
 * she_config_boot(), which app_main runs BEFORE the HTTP server exists, so
 * creation itself is race-free; she_config_load stays lock-free (it runs
 * once, pre-server). The host battery builds without SHE_CFG_TARGET_NVS
 * and gets the no-op forms (single-threaded by design). Readers of
 * she_config_get() see either the old or the new table — a mid-import torn
 * read is a 10 ms transient the next scan tick heals; Step 5g (the next M3
 * slice) takes a consistent snapshot when it lands. */
#ifdef SHE_CFG_TARGET_NVS
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"

static SemaphoreHandle_t s_cfg_lock;

static void cfg_lock_init(void)
{
    if (!s_cfg_lock) s_cfg_lock = xSemaphoreCreateMutex();
}
static void cfg_lock_take(void)
{
    if (s_cfg_lock) xSemaphoreTake(s_cfg_lock, portMAX_DELAY);
}
static void cfg_lock_give(void)
{
    if (s_cfg_lock) xSemaphoreGive(s_cfg_lock);
}
#else /* host battery: single-threaded */
static void cfg_lock_init(void) {}
static void cfg_lock_take(void)  {}
static void cfg_lock_give(void) {}
#endif

#define CFG_LOCK()   cfg_lock_take()
#define CFG_UNLOCK() cfg_lock_give()

she_cfg_status_t she_config_import(const she_board_desc_t *b,
                                   const she_cfg_io_t *io,
                                   const char *file_json,
                                   she_cfg_t *cfg, she_cfg_report_t *rep)
{
    if (!b || !io || !file_json) {
        rep_set(rep, SHE_CFG_STORE_ERR, "", "import: NULL argument");
        return SHE_CFG_STORE_ERR;
    }
    if (strlen(file_json) > SHE_CFG_FILE_JSON_MAX) {
        rep_set(rep, SHE_CFG_REJECTED, "FW-CF-01",
                "file larger than the %u-byte import bound",
                (unsigned)SHE_CFG_FILE_JSON_MAX);
        return SHE_CFG_REJECTED;
    }

    she_cfg_status_t st = SHE_CFG_STORE_ERR;
    /* Working set (v2) — the heap, never the 4 KiB httpd-worker frame (v1
     * stacked 19.6 KB here). Deliberately SPLIT into sub-9-KiB blocks: the
     * §7 largest-block floor is 12 KB, so one ~21 KB struct could be
     * unallocatable even with the heap half-free. Nothing survives the call;
     * every path frees everything. */
    she_jt_t *j = malloc(sizeof(*j));                 /* ~8.4 KiB (512 tokens) */
    she_cfg_file_t *f = malloc(sizeof(*f));
    she_cfg_t *cand = malloc(sizeof(*cand));
    char *func_new = malloc(SHE_CFG_FUNC_JSON_MAX);
    char *sw_new = malloc(SHE_CFG_SW_JSON_MAX);
    char *func_lkg = malloc(SHE_CFG_FUNC_JSON_MAX);
    char *sw_lkg = malloc(SHE_CFG_SW_JSON_MAX);
    char *chk = malloc(SHE_CFG_SW_JSON_MAX);
    if (!j || !f || !cand || !func_new || !sw_new || !func_lkg || !sw_lkg ||
        !chk) {
        rep_set(rep, SHE_CFG_STORE_ERR, "",
                "import: no heap for the working set");
        goto out;
    }

    CFG_LOCK();
    if (jtk_parse(j, file_json, strlen(file_json)) != 0 ||
        j->tok_n == 0 || j->tok[0].kind != TOK_OBJ) {
        rep_set(rep, SHE_CFG_CORRUPT, "FW-CF-01",
                j->tok_ovf
                    ? "file exceeds the %u-token budget for this build"
                    : "file is not parsable JSON",
                (unsigned)SHE_CFG_TOKENS_MAX);
        st = SHE_CFG_CORRUPT;
        goto unlock;
    }

    parse_err_t pe = {0};
    file_reset(b, f);
    parse_head(j, 0, f);
    if (strcmp(f->schema, SHE_CFG_SCHEMA) != 0) {
        rep_set(rep, SHE_CFG_BAD_VERSION, "FW-CF-02",
                "file schema \"%s\" not understood by this firmware "
                "(this build reads %s)", f->schema, SHE_CFG_SCHEMA);
        st = SHE_CFG_BAD_VERSION;
        goto unlock;
    }
    if (!fingerprint_ok(b, f, rep)) {
        st = SHE_CFG_REJECTED;
        goto unlock;
    }

    parse_func(j, 0, b, f, &pe);
    parse_sw(j, 0, b, f, &pe);
    if (pe.errors > 0) {
        rep_set(rep, SHE_CFG_REJECTED, "FW-SW-02", "%s", pe.first);
        st = SHE_CFG_REJECTED;
        goto unlock;
    }

    she_config_defaults(b, cand);
    file_to_cfg(f, cand);
    if (she_config_validate(b, cand, rep) != 0) {
        st = SHE_CFG_REJECTED;
        goto unlock;
    }

    /* ---- commit: write -> verify -> apply, atomic across both stores ---- */
    if (!emit_func_store(b, cand, func_new, SHE_CFG_FUNC_JSON_MAX) ||
        !emit_sw_store(b, cand, sw_new, SHE_CFG_SW_JSON_MAX)) {
        rep_set(rep, SHE_CFG_STORE_ERR, "",
                "emitted store text exceeded its bound");
        goto unlock;
    }

    /* Snapshot the CURRENTLY APPLIED state as last-known-good — from the
     * module's own applied global (never from the caller's cfg parameter:
     * callers naturally pass an uninitialised buffer for the output, and
     * last-known-good must be the state the module actually applied).
     * Nothing ever applied -> defaults ("defaults only when none exists").
     * The lock makes snapshot+write+verify+apply one indivisible sequence
     * even when two httpd workers import at the same time (v2). */
    she_cfg_t prev;
    const she_cfg_t *src = s_cfg_valid ? &s_cfg : NULL;
    if (!src) {
        she_config_defaults(b, &prev);
        src = &prev;
    }
    if (!emit_func_store(b, src, func_lkg, SHE_CFG_FUNC_JSON_MAX) ||
        !emit_sw_store(b, src, sw_lkg, SHE_CFG_SW_JSON_MAX)) {
        rep_set(rep, SHE_CFG_STORE_ERR, "", "LKG emit failed");
        goto unlock;
    }

    if (io->write_str(io->ctx, SHE_CFG_KEY_FUNC_LKG, func_lkg) != 0 ||
        io->write_str(io->ctx, SHE_CFG_KEY_SW_LKG, sw_lkg) != 0) {
        rep_set(rep, SHE_CFG_STORE_ERR, "", "LKG write failed");
        goto unlock;
    }
    if (io->write_str(io->ctx, SHE_CFG_KEY_FUNC, func_new) != 0) {
        rep_set(rep, SHE_CFG_STORE_ERR, "", "she_func write failed");
        goto unlock;
    }
    if (io->write_str(io->ctx, SHE_CFG_KEY_SW, sw_new) != 0) {
        if (store_read(io, SHE_CFG_KEY_FUNC, chk,
                      SHE_CFG_FUNC_JSON_MAX) == STORE_OK) {
            (void)io->write_str(io->ctx, SHE_CFG_KEY_FUNC, func_lkg);
        }
        rep_set(rep, SHE_CFG_STORE_ERR, "",
                "she_sw write failed (she_func rolled back to last-known-good)");
        goto unlock;
    }
    {
        if (store_read(io, SHE_CFG_KEY_FUNC, chk,
                       SHE_CFG_FUNC_JSON_MAX) != STORE_OK ||
            strcmp(chk, func_new) != 0) {
            (void)io->write_str(io->ctx, SHE_CFG_KEY_FUNC, func_lkg);
            rep_set(rep, SHE_CFG_STORE_ERR, "",
                    "she_func verify-after-write mismatch (rolled back)");
            goto unlock;
        }
        if (store_read(io, SHE_CFG_KEY_SW, chk, SHE_CFG_SW_JSON_MAX) != STORE_OK ||
            strcmp(chk, sw_new) != 0) {
            (void)io->write_str(io->ctx, SHE_CFG_KEY_FUNC, func_lkg);
            (void)io->write_str(io->ctx, SHE_CFG_KEY_SW, sw_lkg);
            rep_set(rep, SHE_CFG_STORE_ERR, "",
                    "she_sw verify-after-write mismatch (both rolled back)");
            goto unlock;
        }
    }

    /* apply */
    if (cfg) *cfg = *cand;
    s_cfg = *cand;
    s_cfg_valid = true;
    rep_set(rep, SHE_CFG_OK, "", "");
    st = SHE_CFG_OK;
unlock:
    CFG_UNLOCK();
out:
    free(j);
    free(f);
    free(cand);
    free(func_new);
    free(sw_new);
    free(func_lkg);
    free(sw_lkg);
    free(chk);
    return st;
}

she_cfg_status_t she_config_export(const she_board_desc_t *b,
                                   const she_cfg_io_t *io,
                                   const she_cfg_t *cfg,
                                   char *out, size_t out_len)
{
    if (!b || !io || !out || out_len < 64) {
        return SHE_CFG_STORE_ERR;
    }

    /* FW-CF-02: unknown-version stores export VERBATIM so the operator is
     * never locked out of their own data. The two 3 KB store texts are heap
     * blocks (v2) — v1 stacked 6.6 KB on the 4 KiB httpd worker. */
    CFG_LOCK();
    {
        char *cur = malloc(SHE_CFG_SW_JSON_MAX);
        char *cur2 = malloc(SHE_CFG_SW_JSON_MAX);
        she_cfg_file_t f;
        parse_err_t pe = {0};
        if (!cur || !cur2) {
            free(cur);
            free(cur2);
            CFG_UNLOCK();
            return SHE_CFG_STORE_ERR;
        }
        if (store_read(io, SHE_CFG_KEY_FUNC, cur, SHE_CFG_SW_JSON_MAX) ==
                STORE_OK) {
            file_reset(b, &f);
            bool ok = store_parse(cur, b, &f, &pe, PARSE_FUNC_ONLY);
            if (!ok && pe.errors == 0 && f.schema[0] != '\0') {
                const char *swtxt = "";
                if (store_read(io, SHE_CFG_KEY_SW, cur2,
                               SHE_CFG_SW_JSON_MAX) == STORE_OK) {
                    swtxt = cur2;
                }
                size_t n = (size_t)snprintf(out, out_len,
                    "{\"note\":\"schema version not understood by this "
                    "firmware - stored data preserved verbatim\","
                    "\"she_func\":%s,\"she_sw\":%s}",
                    cur, swtxt);
                (void)n;
                free(cur);
                free(cur2);
                CFG_UNLOCK();
                return (strlen(out) < out_len) ? SHE_CFG_BAD_VERSION
                                               : SHE_CFG_STORE_ERR;
            }
        }
        free(cur);
        free(cur2);
    }
    CFG_UNLOCK();

    if (!cfg) {
        return SHE_CFG_STORE_ERR;
    }
    if (!emit_file(b, cfg, out, out_len)) {
        out[0] = '\0';
        return SHE_CFG_STORE_ERR;
    }
    return SHE_CFG_OK;
}

/* ---- Target entry: boot load + the retained report for /she/board -------*/

static she_cfg_report_t s_boot_report;

she_cfg_status_t she_config_boot(const she_board_desc_t *b,
                                 const she_cfg_io_t *io)
{
    cfg_lock_init();   /* app_main Step 5h — before any httpd worker exists */
    she_cfg_status_t st = she_config_load(b, io, &s_cfg, &s_boot_report);
    s_cfg_valid = (st != SHE_CFG_STORE_ERR);
    return st;
}

const she_cfg_report_t *she_config_boot_report(void)
{
    return &s_boot_report;
}

/* =========================================================================
 * Target adapter: NVS strings in the she_nvs namespace (nvs_keys.h keys)
 * =========================================================================*/
#ifdef SHE_CFG_TARGET_NVS
#include "nvs.h"
#include "nvs_flash.h"
#include "nvs_keys.h"

static int io_read_str(void *ctx, const char *key, char *buf, size_t len)
{
    (void)ctx;
    nvs_handle_t h;
    if (nvs_open(SHE_NVS_NAMESPACE, NVS_READONLY, &h) != ESP_OK) return -1;
    size_t n = len;
    esp_err_t e = nvs_get_str(h, key, buf, &n);
    nvs_close(h);
    if (e == ESP_ERR_NVS_NOT_FOUND) return -1;
    if (e != ESP_OK) return -2;
    return (int)strlen(buf);
}

static int io_write_str(void *ctx, const char *key, const char *value)
{
    (void)ctx;
    nvs_handle_t h;
    if (nvs_open(SHE_NVS_NAMESPACE, NVS_READWRITE, &h) != ESP_OK) return -2;
    esp_err_t e = nvs_set_str(h, key, value);
    if (e == ESP_OK) e = nvs_commit(h);
    nvs_close(h);
    return (e == ESP_OK) ? 0 : -2;
}

const she_cfg_io_t *she_config_io_nvs(void)
{
    static const she_cfg_io_t io = {
        .read_str = io_read_str, .write_str = io_write_str, .ctx = NULL,
    };
    return &io;
}
#endif /* SHE_CFG_TARGET_NVS */
