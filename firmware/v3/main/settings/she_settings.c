/* =============================================================================
 * SHE V3 firmware — settings/she_settings.c
 * =============================================================================
 * The eight KinCony-parity settings stores: defaults per profile, the full
 * §4.3 validation (every field, gated by the board's capabilities), the
 * masked view/export, and the all-or-nothing she_settings_v1 import with
 * write -> verify -> apply and rollback. See she_settings.h for ownership
 * boundaries and the memory-shape notes; the design references are
 * SHE-V3-KINCONY-PARITY-DESIGN §4.3 / §4.6 / §4.9 and API rows §5.
 *
 * Secret policy (one rule, everywhere): export/view writes SHE_ST_MASK over
 * kc_http.secret, tuya.key and net.ap_pass, and "" + has_pass for net.pass;
 * import and PUT read the same sentinels back as "keep the stored value"
 * (empty pass also keeps), so a page or bundle round-trip can never wipe a
 * secret. Credentials are never part of any bundle (she_auth.c owns them).
 * ==========================================================================*/

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(SHE_SETTINGS_TARGET_NVS)
#include "nvs_keys.h"     /* single source for SHE_NVS_NAMESPACE + keys */
#endif
#include "settings/she_settings.h"

/* ---- Applied state ---------------------------------------------------------*/
static she_settings_t S;
static bool S_booted;
static she_st_report_t S_boot_rep;

const she_settings_t *she_settings_get(void) { return S_booted ? &S : NULL; }
const she_st_report_t *she_settings_boot_report(void) { return &S_boot_rep; }

/* ---- Bounded emitter --------------------------------------------------------*/
typedef struct { char *b; size_t cap, len; bool ovf; } eb_t;

static void eb_fmt(eb_t *e, const char *fmt, ...)
{
    if (e->ovf) return;
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(e->b + e->len, e->cap - e->len, fmt, ap);
    va_end(ap);
    if (n < 0 || (size_t)n >= e->cap - e->len) { e->ovf = true; return; }
    e->len += (size_t)n;
}

/* Quoted, escaped string value. */
static void eb_str(eb_t *e, const char *s)
{
    eb_fmt(e, "\"");
    for (; *s; s++) {
        if (*s == '"' || *s == '\\') eb_fmt(e, "\\%c", *s);
        else if ((unsigned char)*s < 0x20) eb_fmt(e, "\\u%04x", *s);
        else eb_fmt(e, "%c", *s);
    }
    eb_fmt(e, "\"");
}

/* Verbatim JSON text (already validated). */
static void eb_raw(eb_t *e, const char *s)
{
    if (e->ovf) return;
    size_t n = strlen(s);
    if (e->len + n + 1 > e->cap) { e->ovf = true; return; }
    memcpy(e->b + e->len, s, n);
    e->len += n;
    e->b[e->len] = '\0';
}

/* ---- Tokenizer (fixed budget, no DOM) --------------------------------------*/
enum {
    JT_EOF = 0, JT_LBRACE = 1, JT_RBRACE, JT_LBRACK, JT_RBRACK,
    JT_COLON, JT_COMMA, JT_STR, JT_NUM, JT_TRUE, JT_FALSE, JT_NULL
};

/* 8 bytes per token (was 24 with an inline double): the token array is the
 * largest allocation in the import path, and the device's runtime heap only
 * guarantees a ~12 KiB largest block while MQTT/TLS are up. Numbers are
 * re-parsed with strtod() on demand (j_num), so the token carries only its
 * source span. */
typedef struct { uint32_t off; uint16_t len; uint8_t type; uint8_t pad; } jtok_t;

typedef struct {
    const char *src;
    jtok_t    *tk;
    uint32_t   n, i;
    char       err[SHE_ST_REASON_MAX];
    bool       failed;
} J_t;

static bool jerr(J_t *J, const char *fmt, ...)
{
    if (!J->failed) {
        J->failed = true;
        va_list ap;
        va_start(ap, fmt);
        vsnprintf(J->err, sizeof(J->err), fmt, ap);
        va_end(ap);
    }
    return false;
}

/* Returns the token count, -1 on a syntax error, -2 when the token budget
 * (`max`) is exceeded — the caller reports the two distinctly. */
static int json_tokenize(const char *src, jtok_t *tk, uint32_t max)
{
    size_t i = 0;
    uint32_t n = 0;
    size_t len = strlen(src);

    while (i < len) {
        char c = src[i];
        if (c == ' ' || c == '\t' || c == '\r' || c == '\n') { i++; continue; }
        if (n >= max) return -2;                     /* budget, not syntax */
        if (c == '{' || c == '}' || c == '[' || c == ']' ||
            c == ':' || c == ',') {
            tk[n].type = (c == '{') ? JT_LBRACE : (c == '}') ? JT_RBRACE :
                         (c == '[') ? JT_LBRACK : (c == ']') ? JT_RBRACK :
                         (c == ':') ? JT_COLON : JT_COMMA;
            tk[n].off = (uint32_t)i;
            tk[n].len = 1;     /* section spans cover the closing token */
            tk[n].pad = 0;
            n++;
            i++;
            continue;
        }
        if (c == '"') {
            i++;
            size_t s = i;
            while (i < len && src[i] != '"') {
                if (src[i] == '\\' && i + 1 < len) i++;
                i++;
            }
            if (i >= len) return -1;                 /* unterminated string */
            tk[n].type = JT_STR;
            tk[n].off = (uint32_t)s;
            tk[n].len = (uint16_t)(i - s);
            tk[n].pad = 0;
            n++;
            i++;
            continue;
        }
        if (!strncmp(src + i, "true", 4))  { tk[n].type = JT_TRUE;  tk[n].off = (uint32_t)i; tk[n].len = 4; n++; i += 4; continue; }
        if (!strncmp(src + i, "false", 5)) { tk[n].type = JT_FALSE; tk[n].off = (uint32_t)i; tk[n].len = 5; n++; i += 5; continue; }
        if (!strncmp(src + i, "null", 4))  { tk[n].type = JT_NULL;  tk[n].off = (uint32_t)i; tk[n].len = 4; n++; i += 4; continue; }
        if ((c >= '0' && c <= '9') || c == '-' || c == '+') {
            char *end = NULL;
            double v = strtod(src + i, &end);
            (void)v;
            if (!end || end == src + i) return -1;
            tk[n].type = JT_NUM;
            tk[n].off = (uint32_t)i;
            tk[n].len = (uint16_t)(end - (src + i));
            tk[n].pad = 0;
            n++;
            i = (size_t)(end - src);
            continue;
        }
        return -1;                                    /* bad character */
    }
    return (int)n;
}

/* ---- Cursor primitives ------------------------------------------------------*/
static uint8_t jt_peek(const J_t *J)
{
    return J->i < J->n ? J->tk[J->i].type : JT_EOF;
}

static void jt_adv(J_t *J) { if (J->i < J->n) J->i++; }

static bool j_consume(J_t *J, uint8_t type)
{
    if (jt_peek(J) == type) { jt_adv(J); return true; }
    return false;
}

/* Current STR token's raw content equals `name`? */
static bool tk_is(const J_t *J, const char *name)
{
    const jtok_t *t = &J->tk[J->i];
    size_t nl = strlen(name);
    return t->type == JT_STR && t->len == nl &&
           !memcmp(J->src + t->off, name, nl);
}

/* "<name>": — consumes the key string and the colon. */
static bool j_key(J_t *J, const char *name)
{
    if (!tk_is(J, name)) return false;
    jt_adv(J);
    if (!j_consume(J, JT_COLON)) return jerr(J, "expected ':' after \"%s\"", name);
    return true;
}

/* Separator inside an object/array: ',' keeps going, the closer ends it. */
static bool j_sep(J_t *J, uint8_t closer)
{
    if (jt_peek(J) == JT_COMMA) { jt_adv(J); return true; }
    if (jt_peek(J) == closer) return true;         /* caller sees the closer */
    return jerr(J, "expected ',' or '%c'",
                closer == JT_RBRACE ? '}' : ']');
}

static bool j_string(J_t *J, char *out, size_t cap, const char *field)
{
    if (jt_peek(J) != JT_STR)
        return jerr(J, "%s must be a string", field);
    const jtok_t *t = &J->tk[J->i];
    size_t w = 0;
    for (uint32_t k = 0; k < t->len; k++) {
        char ch = J->src[t->off + k];
        if (ch == '\\') {
            if (++k >= t->len) break;
            char e = J->src[t->off + k];
            switch (e) {
            case '"': case '\\': case '/': ch = e; break;
            case 'n': ch = '\n'; break;
            case 't': ch = '\t'; break;
            case 'r': ch = '\r'; break;
            case 'u': return jerr(J, "unicode escapes are not accepted in %s", field);
            default:  ch = e; break;
            }
        }
        if (w + 1 >= cap)
            return jerr(J, "%s is too long (max %u characters)", field, (unsigned)(cap - 1));
        out[w++] = ch;
    }
    out[w] = '\0';
    jt_adv(J);
    return true;
}

static bool j_num(J_t *J, double *v, const char *field)
{
    if (jt_peek(J) != JT_NUM) return jerr(J, "%s must be a number", field);
    /* Re-parse from the source span (tokens no longer carry a double):
     * the tokenizer stopped exactly at the end of the number, and src is
     * NUL-terminated, so strtod consumes the same characters again. */
    *v = strtod(J->src + J->tk[J->i].off, NULL);
    jt_adv(J);
    return true;
}

static bool j_int(J_t *J, long *v, const char *field)
{
    double d;
    if (!j_num(J, &d, field)) return false;
    if (d != (double)(long)d) return jerr(J, "%s must be an integer", field);
    *v = (long)d;
    return true;
}

static bool j_bool(J_t *J, bool *v, const char *field)
{
    if (jt_peek(J) == JT_TRUE)  { *v = true;  jt_adv(J); return true; }
    if (jt_peek(J) == JT_FALSE) { *v = false; jt_adv(J); return true; }
    return jerr(J, "%s must be true or false", field);
}

/* Skip any value (unknown keys stay forward-compatible). Depth-bounded. */
static bool j_skip(J_t *J, int depth)
{
    if (depth > 12) return jerr(J, "nesting too deep");
    switch (jt_peek(J)) {
    case JT_STR: case JT_NUM: case JT_TRUE: case JT_FALSE: case JT_NULL:
        jt_adv(J);
        return true;
    case JT_LBRACE:
        jt_adv(J);
        while (jt_peek(J) != JT_RBRACE) {
            if (jt_peek(J) != JT_STR) return jerr(J, "object key must be a string");
            jt_adv(J);
            if (!j_consume(J, JT_COLON)) return jerr(J, "expected ':' in object");
            if (!j_skip(J, depth + 1)) return false;
            if (jt_peek(J) == JT_COMMA) { jt_adv(J); continue; }
            break;
        }
        return j_consume(J, JT_RBRACE) ? true : jerr(J, "expected '}' in object");
    case JT_LBRACK:
        jt_adv(J);
        while (jt_peek(J) != JT_RBRACK) {
            if (!j_skip(J, depth + 1)) return false;
            if (jt_peek(J) == JT_COMMA) { jt_adv(J); continue; }
            break;
        }
        return j_consume(J, JT_RBRACK) ? true : jerr(J, "expected ']' in array");
    default:
        return jerr(J, "unexpected token in value");
    }
}

/* Unknown key: consume the key, its colon and its value (forward compat —
 * fields this build does not know ride through a round-trip untouched). */
static bool j_unknown(J_t *J)
{
    if (jt_peek(J) != JT_STR) return jerr(J, "object key must be a string");
    jt_adv(J);
    if (!j_consume(J, JT_COLON)) return jerr(J, "expected ':' after object key");
    return j_skip(J, 0);
}

/* ---- Field validators --------------------------------------------------------*/
static bool dotted_quad(const char *s)
{
    const char *p = s;
    for (int part = 0; part < 4; part++) {
        int digits = 0;
        long v = 0;
        while (*p >= '0' && *p <= '9' && digits < 3) {
            v = v * 10 + (*p - '0');
            digits++;
            p++;
        }
        if (!digits || v > 255) return false;
        if (part < 3) {
            if (*p != '.') return false;
            p++;
        }
    }
    return *p == '\0';
}

static bool valid_hostname(const char *s)
{
    for (const char *p = s; *p; p++) {
        char c = *p;
        if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
              (c >= '0' && c <= '9') || c == '-')) return false;
    }
    return true;
}

static bool valid_baud(long b)
{
    const long list[] = { 4800, 9600, 19200, 38400, 57600, 115200 };
    for (size_t i = 0; i < sizeof(list) / sizeof(list[0]); i++)
        if (list[i] == b) return true;
    return false;
}

static bool valid_hhmm(const char *s)
{
    if (strlen(s) != 5 || s[2] != ':') return false;
    for (int i = 0; i < 5; i++)
        if (i != 2 && (s[i] < '0' || s[i] > '9')) return false;
    int hh = (s[0] - '0') * 10 + (s[1] - '0');
    int mm = (s[3] - '0') * 10 + (s[4] - '0');
    return hh <= 23 && mm <= 59;
}

static bool sens_present(const she_settings_profile_t *p, const char *kind)
{
    if (!strcmp(kind, "dht22_t") || !strcmp(kind, "dht22_h"))
        return (p->sensors & SHE_ST_SENS_DHT22) != 0;
    if (!strcmp(kind, "mq135")) return (p->sensors & SHE_ST_SENS_MQ135) != 0;
    if (!strcmp(kind, "soil"))  return (p->sensors & SHE_ST_SENS_SOIL) != 0;
    return false;
}

/* ---- Section parsers (validate inline; write into the candidate) -------------*/

/* sys := {"auto_adc":bool, "adc_period_s":1..86400, "debounce_ms":1..1000} */
static bool parse_sys_sec(J_t *J, she_settings_t *c,
                          const she_settings_profile_t *p)
{
    (void)p;
    if (!j_consume(J, JT_LBRACE)) return jerr(J, "sys must be an object");
    while (jt_peek(J) != JT_RBRACE) {
        if (jt_peek(J) != JT_STR) return jerr(J, "sys key must be a string");
        if (j_key(J, "auto_adc")) {
            if (!j_bool(J, &c->sys_auto_adc, "auto_adc")) return false;
        } else if (j_key(J, "adc_period_s")) {
            long v;
            if (!j_int(J, &v, "adc_period_s")) return false;
            if (v < 1 || v > 86400) return jerr(J, "adc_period_s must be 1..86400");
            c->sys_adc_period_s = (uint32_t)v;
        } else if (j_key(J, "debounce_ms")) {
            long v;
            if (!j_int(J, &v, "debounce_ms")) return false;
            if (v < 1 || v > 1000) return jerr(J, "debounce_ms must be 1..1000");
            c->sys_debounce_ms = (uint32_t)v;
        } else if (j_key(J, "time_synced_at")) {
            if (!j_skip(J, 0)) return false;      /* device-local, ignored */
        } else {
            if (!j_unknown(J)) return false;
        }
        if (!j_sep(J, JT_RBRACE)) return false;
    }
    return j_consume(J, JT_RBRACE) ? true : jerr(J, "sys must end with '}'");
}

/* net := mode/ssid/pass/ap_pass/hostname/ap_ssid/static{...} */
static bool parse_net_sec(J_t *J, she_settings_t *c,
                          const she_settings_profile_t *p)
{
    if (!j_consume(J, JT_LBRACE)) return jerr(J, "net must be an object");
    while (jt_peek(J) != JT_RBRACE) {
        if (jt_peek(J) != JT_STR) return jerr(J, "net key must be a string");
        if (j_key(J, "mode")) {
            char m[16];
            if (!j_string(J, m, sizeof(m), "net.mode")) return false;
            if (!strcmp(m, "ap")) c->net_mode = SHE_NET_AP;
            else if (!strcmp(m, "sta")) c->net_mode = SHE_NET_STA;
            else if (!strcmp(m, "eth_first")) c->net_mode = SHE_NET_ETH_FIRST;
            else return jerr(J, "net.mode must be ap, sta or eth_first");
            if (c->net_mode == SHE_NET_ETH_FIRST && !p->eth)
                return jerr(J, "eth_first on a board without Ethernet");
        } else if (j_key(J, "ssid")) {
            if (!j_string(J, c->net_ssid, sizeof(c->net_ssid), "ssid")) return false;
        } else if (j_key(J, "pass")) {
            if (!j_string(J, c->net_pass, sizeof(c->net_pass), "net.pass")) return false;
        } else if (j_key(J, "ap_pass")) {
            if (!j_string(J, c->net_ap_pass, sizeof(c->net_ap_pass), "net.ap_pass")) return false;
            if (c->net_ap_pass[0] && strlen(c->net_ap_pass) < 8)
                return jerr(J, "net.ap_pass must be 8..63 characters (WPA2)");
        } else if (j_key(J, "hostname")) {
            if (!j_string(J, c->net_hostname, sizeof(c->net_hostname), "hostname")) return false;
            if (!valid_hostname(c->net_hostname))
                return jerr(J, "hostname allows letters, digits and hyphens");
        } else if (j_key(J, "ap_ssid")) {
            if (!j_string(J, c->net_ap_ssid, sizeof(c->net_ap_ssid), "ap_ssid")) return false;
        } else if (j_key(J, "static")) {
            if (!j_consume(J, JT_LBRACE)) return jerr(J, "static must be an object");
            while (jt_peek(J) != JT_RBRACE) {
                if (jt_peek(J) != JT_STR) return jerr(J, "static key must be a string");
                if (j_key(J, "enabled")) {
                    if (!j_bool(J, &c->net_static_en, "static.enabled")) return false;
                } else if (j_key(J, "ip")) {
                    if (!j_string(J, c->net_ip, sizeof(c->net_ip), "static.ip")) return false;
                } else if (j_key(J, "mask")) {
                    if (!j_string(J, c->net_mask, sizeof(c->net_mask), "static.mask")) return false;
                } else if (j_key(J, "gw")) {
                    if (!j_string(J, c->net_gw, sizeof(c->net_gw), "static.gw")) return false;
                } else {
                    if (!j_unknown(J)) return false;
                }
                if (!j_sep(J, JT_RBRACE)) return false;
            }
            if (!j_consume(J, JT_RBRACE)) return jerr(J, "static must end with '}'");
            if (c->net_static_en) {
                if (!dotted_quad(c->net_ip))   return jerr(J, "static IP must be a dotted quad");
                if (!dotted_quad(c->net_mask)) return jerr(J, "static mask must be a dotted quad");
                if (!dotted_quad(c->net_gw))   return jerr(J, "static gateway must be a dotted quad");
            }
        } else {
            if (!j_unknown(J)) return false;   /* has_pass etc. round-trip */
        }
        if (!j_sep(J, JT_RBRACE)) return false;
    }
    if (!j_consume(J, JT_RBRACE)) return jerr(J, "net must end with '}'");
    if (c->net_mode == SHE_NET_STA && !c->net_ssid[0])
        return jerr(J, "sta mode needs an SSID");
    return true;
}

/* proto := kc_http{...} kc_tcp{...} modbus{...} tuya{...} mqtt{...} */
static bool parse_proto_sec(J_t *J, she_settings_t *c,
                            const she_settings_profile_t *p)
{
    if (!j_consume(J, JT_LBRACE)) return jerr(J, "proto must be an object");
    while (jt_peek(J) != JT_RBRACE) {
        if (jt_peek(J) != JT_STR) return jerr(J, "proto key must be a string");
        if (j_key(J, "kc_http")) {
            if (!j_consume(J, JT_LBRACE)) return jerr(J, "kc_http must be an object");
            while (jt_peek(J) != JT_RBRACE) {
                if (jt_peek(J) != JT_STR) return jerr(J, "kc_http key must be a string");
                if (j_key(J, "enabled")) {
                    if (!j_bool(J, &c->kc_http_en, "kc_http.enabled")) return false;
                } else if (j_key(J, "port")) {
                    long v;
                    if (!j_int(J, &v, "kc_http port")) return false;
                    if (v < 1 || v > 65535) return jerr(J, "kc_http port out of range");
                    c->kc_http_port = (uint16_t)v;
                } else if (j_key(J, "secret")) {
                    if (!j_string(J, c->kc_secret, sizeof(c->kc_secret), "kc_http.secret")) return false;
                } else {
                    if (!j_unknown(J)) return false;
                }
                if (!j_sep(J, JT_RBRACE)) return false;
            }
            if (!j_consume(J, JT_RBRACE)) return jerr(J, "kc_http must end with '}'");
        } else if (j_key(J, "kc_tcp")) {
            if (!j_consume(J, JT_LBRACE)) return jerr(J, "kc_tcp must be an object");
            while (jt_peek(J) != JT_RBRACE) {
                if (jt_peek(J) != JT_STR) return jerr(J, "kc_tcp key must be a string");
                if (j_key(J, "enabled")) {
                    if (!j_bool(J, &c->kc_tcp_en, "kc_tcp.enabled")) return false;
                } else if (j_key(J, "port")) {
                    long v;
                    if (!j_int(J, &v, "kc_tcp port")) return false;
                    if (v < 1 || v > 65535) return jerr(J, "kc_tcp port out of range");
                    c->kc_tcp_port = (uint16_t)v;
                } else {
                    if (!j_unknown(J)) return false;
                }
                if (!j_sep(J, JT_RBRACE)) return false;
            }
            if (!j_consume(J, JT_RBRACE)) return jerr(J, "kc_tcp must end with '}'");
        } else if (j_key(J, "modbus")) {
            if (!j_consume(J, JT_LBRACE)) return jerr(J, "modbus must be an object");
            while (jt_peek(J) != JT_RBRACE) {
                if (jt_peek(J) != JT_STR) return jerr(J, "modbus key must be a string");
                if (j_key(J, "enabled")) {
                    if (!j_bool(J, &c->mb_en, "modbus.enabled")) return false;
                } else if (j_key(J, "addr")) {
                    long v;
                    if (!j_int(J, &v, "modbus address")) return false;
                    if (v < 1 || v > 247) return jerr(J, "modbus address must be 1..247");
                    c->mb_addr = (uint8_t)v;
                } else if (j_key(J, "baud")) {
                    long v;
                    if (!j_int(J, &v, "modbus baud")) return false;
                    if (!valid_baud(v)) return jerr(J, "modbus baud must be one of 4800..115200");
                    c->mb_baud = (uint32_t)v;
                } else if (j_key(J, "parity")) {
                    char s[4];
                    if (!j_string(J, s, sizeof(s), "modbus parity")) return false;
                    if (strlen(s) != 1 || (s[0] != 'N' && s[0] != 'E' && s[0] != 'O'))
                        return jerr(J, "modbus parity must be N, E or O");
                    c->mb_parity = (uint8_t)s[0];
                } else {
                    if (!j_unknown(J)) return false;
                }
                if (!j_sep(J, JT_RBRACE)) return false;
            }
            if (!j_consume(J, JT_RBRACE)) return jerr(J, "modbus must end with '}'");
            if (c->mb_en && !p->rs485)
                return jerr(J, "modbus enabled on a board without RS485");
        } else if (j_key(J, "tuya")) {
            if (!j_consume(J, JT_LBRACE)) return jerr(J, "tuya must be an object");
            while (jt_peek(J) != JT_RBRACE) {
                if (jt_peek(J) != JT_STR) return jerr(J, "tuya key must be a string");
                if (j_key(J, "enabled")) {
                    if (!j_bool(J, &c->tuya_en, "tuya.enabled")) return false;
                } else if (j_key(J, "license")) {
                    if (!j_string(J, c->tuya_license, sizeof(c->tuya_license), "tuya.license")) return false;
                } else if (j_key(J, "uuid")) {
                    if (!j_string(J, c->tuya_uuid, sizeof(c->tuya_uuid), "tuya.uuid")) return false;
                } else if (j_key(J, "pid")) {
                    if (!j_string(J, c->tuya_pid, sizeof(c->tuya_pid), "tuya.pid")) return false;
                } else if (j_key(J, "key")) {
                    if (!j_string(J, c->tuya_key, sizeof(c->tuya_key), "tuya.key")) return false;
                } else {
                    if (!j_unknown(J)) return false;
                }
                if (!j_sep(J, JT_RBRACE)) return false;
            }
            if (!j_consume(J, JT_RBRACE)) return jerr(J, "tuya must end with '}'");
        } else if (j_key(J, "mqtt")) {
            bool en = false;
            if (!j_consume(J, JT_LBRACE)) return jerr(J, "mqtt must be an object");
            while (jt_peek(J) != JT_RBRACE) {
                if (jt_peek(J) != JT_STR) return jerr(J, "mqtt key must be a string");
                if (j_key(J, "enabled")) {
                    if (!j_bool(J, &en, "mqtt.enabled")) return false;
                    if (en) return jerr(J, "mqtt is reserved (milestone 2)");
                    c->mqtt_en = false;
                } else {
                    if (!j_unknown(J)) return false;
                }
                if (!j_sep(J, JT_RBRACE)) return false;
            }
            if (!j_consume(J, JT_RBRACE)) return jerr(J, "mqtt must end with '}'");
        } else {
            if (!j_unknown(J)) return false;
        }
        if (!j_sep(J, JT_RBRACE)) return false;
    }
    return j_consume(J, JT_RBRACE) ? true : jerr(J, "proto must end with '}'");
}

/* outputs := {"channels":[{i, delay_s, interlock}, ...]} */
static bool parse_outputs_sec(J_t *J, she_settings_t *c,
                              const she_settings_profile_t *p)
{
    (void)p;
    if (!j_consume(J, JT_LBRACE)) return jerr(J, "outputs must be an object");
    while (jt_peek(J) != JT_RBRACE) {
        if (jt_peek(J) != JT_STR) return jerr(J, "outputs key must be a string");
        if (!j_key(J, "channels")) { if (!j_unknown(J)) return false; if (!j_sep(J, JT_RBRACE)) return false; continue; }
        if (!j_consume(J, JT_LBRACK)) return jerr(J, "channels must be an array");
        uint32_t n = 0;
        uint32_t seen = 0;                        /* dup-channel bitmask    */
        while (jt_peek(J) != JT_RBRACK) {
            if (n >= p->relay_count)
                return jerr(J, "outputs exceed this board's relay count");
            uint8_t  i = 0;
            uint32_t delay = 0;
            uint8_t  interlock = 0;
            if (!j_consume(J, JT_LBRACE)) return jerr(J, "channel entry must be an object");
            while (jt_peek(J) != JT_RBRACE) {
                if (jt_peek(J) != JT_STR) return jerr(J, "channel key must be a string");
                if (j_key(J, "i")) {
                    long v;
                    if (!j_int(J, &v, "channel i")) return false;
                    if (v < 0 || v >= (long)p->relay_count)
                        return jerr(J, "channel i out of range for this board");
                    i = (uint8_t)v;
                } else if (j_key(J, "delay_s")) {
                    long v;
                    if (!j_int(J, &v, "delay_s")) return false;
                    if (v < 0 || v > (long)SHE_ST_DELAY_MAX)
                        return jerr(J, "delay_s must be 0..%u", SHE_ST_DELAY_MAX);
                    delay = (uint32_t)v;
                } else if (j_key(J, "interlock")) {
                    long v;
                    if (!j_int(J, &v, "interlock")) return false;
                    if (v < 0 || v > (long)SHE_ST_INTERLOCK_MAX)
                        return jerr(J, "interlock must be 0..%u (0 = none)", SHE_ST_INTERLOCK_MAX);
                    interlock = (uint8_t)v;
                } else {
                    if (!j_unknown(J)) return false;
                }
                if (!j_sep(J, JT_RBRACE)) return false;
            }
            if (!j_consume(J, JT_RBRACE)) return jerr(J, "channel entry must end with '}'");
            if (seen & (1u << i)) return jerr(J, "duplicate output channel %u", i);
            seen |= (1u << i);
            c->out[n].i = i;
            c->out[n].delay_s = delay;
            c->out[n].interlock = interlock;
            n++;
            if (jt_peek(J) == JT_COMMA) { jt_adv(J); continue; }
            break;
        }
        if (!j_consume(J, JT_RBRACK)) return jerr(J, "channels must end with ']'");
        c->out_n = (uint8_t)n;
        if (!j_sep(J, JT_RBRACE)) return false;
    }
    return j_consume(J, JT_RBRACE) ? true : jerr(J, "outputs must end with '}'");
}

/* sensors := {dht22{t,h}, mq135{v}, soil{v}} — only where the profile has it */
static bool parse_sensors_sec(J_t *J, she_settings_t *c,
                              const she_settings_profile_t *p)
{
    if (!j_consume(J, JT_LBRACE)) return jerr(J, "sensors must be an object");
    while (jt_peek(J) != JT_RBRACE) {
        if (jt_peek(J) != JT_STR) return jerr(J, "sensors key must be a string");
        if (tk_is(J, "dht22")) {
            jt_adv(J);
            if (!j_consume(J, JT_COLON)) return jerr(J, "expected ':' after dht22");
            if (!(p->sensors & SHE_ST_SENS_DHT22))
                return jerr(J, "dht22 not present on this board");
            if (!j_consume(J, JT_LBRACE)) return jerr(J, "dht22 must be an object");
            while (jt_peek(J) != JT_RBRACE) {
                if (jt_peek(J) != JT_STR) return jerr(J, "dht22 key must be a string");
                if (j_key(J, "t")) {
                    double v;
                    if (!j_num(J, &v, "dht22.t")) return false;
                    if (v < 0 || v > SHE_ST_SENS_TH_MAX) return jerr(J, "dht22.t must be >= 0");
                    c->sen_dht22_t = (float)v;
                } else if (j_key(J, "h")) {
                    double v;
                    if (!j_num(J, &v, "dht22.h")) return false;
                    if (v < 0 || v > SHE_ST_SENS_TH_MAX) return jerr(J, "dht22.h must be >= 0");
                    c->sen_dht22_h = (float)v;
                } else {
                    if (!j_unknown(J)) return false;
                }
                if (!j_sep(J, JT_RBRACE)) return false;
            }
            if (!j_consume(J, JT_RBRACE)) return jerr(J, "dht22 must end with '}'");
        } else if (tk_is(J, "mq135")) {
            jt_adv(J);
            if (!j_consume(J, JT_COLON)) return jerr(J, "expected ':' after mq135");
            if (!(p->sensors & SHE_ST_SENS_MQ135))
                return jerr(J, "mq135 not present on this board");
            if (!j_consume(J, JT_LBRACE)) return jerr(J, "mq135 must be an object");
            while (jt_peek(J) != JT_RBRACE) {
                if (jt_peek(J) != JT_STR) return jerr(J, "mq135 key must be a string");
                if (j_key(J, "v")) {
                    double v;
                    if (!j_num(J, &v, "mq135.v")) return false;
                    if (v < 0 || v > SHE_ST_SENS_TH_MAX) return jerr(J, "mq135.v must be >= 0");
                    c->sen_mq135_v = (float)v;
                } else {
                    if (!j_unknown(J)) return false;
                }
                if (!j_sep(J, JT_RBRACE)) return false;
            }
            if (!j_consume(J, JT_RBRACE)) return jerr(J, "mq135 must end with '}'");
        } else if (tk_is(J, "soil")) {
            jt_adv(J);
            if (!j_consume(J, JT_COLON)) return jerr(J, "expected ':' after soil");
            if (!(p->sensors & SHE_ST_SENS_SOIL))
                return jerr(J, "soil not present on this board");
            if (!j_consume(J, JT_LBRACE)) return jerr(J, "soil must be an object");
            while (jt_peek(J) != JT_RBRACE) {
                if (jt_peek(J) != JT_STR) return jerr(J, "soil key must be a string");
                if (j_key(J, "v")) {
                    double v;
                    if (!j_num(J, &v, "soil.v")) return false;
                    if (v < 0 || v > SHE_ST_SENS_TH_MAX) return jerr(J, "soil.v must be >= 0");
                    c->sen_soil_v = (float)v;
                } else {
                    if (!j_unknown(J)) return false;
                }
                if (!j_sep(J, JT_RBRACE)) return false;
            }
            if (!j_consume(J, JT_RBRACE)) return jerr(J, "soil must end with '}'");
        } else {
            /* Unknown sensor key: full-contract refusal, like the simulator. */
            char k[24];
            if (!j_string(J, k, sizeof(k), "sensor key")) return false;
            return jerr(J, "unknown sensor %s", k);
        }
        if (!j_sep(J, JT_RBRACE)) return false;
    }
    return j_consume(J, JT_RBRACE) ? true : jerr(J, "sensors must end with '}'");
}

/* ---- RF / IR codes (validated shape, stored verbatim) -------------------------*/
static bool parse_code_action(J_t *J, const she_settings_profile_t *p)
{
    if (!j_consume(J, JT_LBRACE)) return jerr(J, "action must be an object");
    bool have_type = false, have_ch = false, have_on = false;
    while (jt_peek(J) != JT_RBRACE) {
        if (jt_peek(J) != JT_STR) return jerr(J, "action key must be a string");
        if (j_key(J, "type")) {
            char t[12];
            if (!j_string(J, t, sizeof(t), "action.type")) return false;
            if (strcmp(t, "relay")) return jerr(J, "code actions must target a relay");
            have_type = true;
        } else if (j_key(J, "ch")) {
            long v;
            if (!j_int(J, &v, "action.ch")) return false;
            if (v < 0 || v >= (long)p->relay_count)
                return jerr(J, "action channel out of range for this board");
            have_ch = true;
        } else if (j_key(J, "on")) {
            char on[8];
            if (!j_string(J, on, sizeof(on), "action.on")) return false;
            if (strcmp(on, "on") && strcmp(on, "off") && strcmp(on, "toggle"))
                return jerr(J, "action.on must be on, off or toggle");
            have_on = true;
        } else {
            if (!j_unknown(J)) return false;
        }
        if (!j_sep(J, JT_RBRACE)) return false;
    }
    if (!have_type || !have_ch || !have_on)
        return jerr(J, "code action needs type, ch and on");
    return j_consume(J, JT_RBRACE) ? true : jerr(J, "action must end with '}'");
}

/* One shared walker for rf/ir code objects; `ir` adds tx_ch and its own
 * protocol set. Text is captured by the caller from the token span. */
static bool parse_code_list(J_t *J, she_settings_t *c,
                            const she_settings_profile_t *p, bool ir)
{
    uint32_t count = 0;
    if (!j_consume(J, JT_LBRACK)) return jerr(J, ir ? "ir codes must be an array" : "rf codes must be an array");
    while (jt_peek(J) != JT_RBRACK) {
        if (!j_consume(J, JT_LBRACE)) return jerr(J, "code entry must be an object");
        while (jt_peek(J) != JT_RBRACE) {
            if (jt_peek(J) != JT_STR) return jerr(J, "code key must be a string");
            if (j_key(J, "id")) {
                long v;
                if (!j_int(J, &v, "code id")) return false;
                if (v < 0) return jerr(J, "code id must be >= 0");
            } else if (j_key(J, "protocol")) {
                char s[12];
                if (!j_string(J, s, sizeof(s), "code protocol")) return false;
                if (ir) {
                    if (strcmp(s, "NEC") && strcmp(s, "RC5"))
                        return jerr(J, "unknown IR protocol %s", s);
                } else {
                    if (strcmp(s, "EV1527") && strcmp(s, "PT2262") && strcmp(s, "PT2264"))
                        return jerr(J, "unknown RF protocol %s", s);
                }
            } else if (j_key(J, "code")) {
                char s[32];
                if (!j_string(J, s, sizeof(s), "code value")) return false;
            } else if (j_key(J, "bits")) {
                long v;
                if (!j_int(J, &v, "code bits")) return false;
                if (v < 1 || v > 64) return jerr(J, "code bits must be 1..64");
            } else if (j_key(J, "tx_ch")) {
                if (!ir) return jerr(J, "tx_ch belongs to IR codes");
                long v;
                if (!j_int(J, &v, "tx_ch")) return false;
                if (v < 0 || v > 3) return jerr(J, "tx_ch must be 0..3");
            } else if (j_key(J, "action")) {
                if (!parse_code_action(J, p)) return false;
            } else {
                if (!j_skip(J, 0)) return false;
            }
            if (!j_sep(J, JT_RBRACE)) return false;
        }
        if (!j_consume(J, JT_RBRACE)) return jerr(J, "code entry must end with '}'");
        count++;
        if (jt_peek(J) == JT_COMMA) { jt_adv(J); continue; }
        break;
    }
    if (!j_consume(J, JT_RBRACK)) return jerr(J, "codes must end with ']'");
    if (count > 0 && (ir ? !p->ir : !p->rf))
        return jerr(J, ir ? "IR codes on a board without an IR transceiver"
                          : "RF codes on a board without a receiver");
    (void)c;
    return true;
}

/* rf / ir section := {"codes":[ ... ]} — validated, then captured verbatim. */
static bool parse_rf_ir_sec(J_t *J, she_settings_t *c,
                            const she_settings_profile_t *p, bool ir,
                            char *txt_dst, size_t txt_cap, const char *field)
{
    uint32_t t0 = J->i;
    if (!j_consume(J, JT_LBRACE)) return jerr(J, "%s must be an object", field);
    while (jt_peek(J) != JT_RBRACE) {
        if (jt_peek(J) != JT_STR) return jerr(J, "%s key must be a string", field);
        if (j_key(J, "codes")) {
            if (!parse_code_list(J, c, p, ir)) return false;
        } else {
            if (!j_unknown(J)) return false;
        }
        if (!j_sep(J, JT_RBRACE)) return false;
    }
    if (!j_consume(J, JT_RBRACE)) return jerr(J, "%s must end with '}'", field);

    /* Capture the section text (token span, no trailing separator). */
    uint32_t t1 = (J->i > t0) ? (J->i - 1) : t0;
    const jtok_t *first = &J->tk[t0];
    const jtok_t *last = &J->tk[t1];
    size_t span = (size_t)(last->off + last->len) - first->off;
    if (span + 1 > txt_cap)
        return jerr(J, "%s section too large for the store", field);
    memcpy(txt_dst, J->src + first->off, span);
    txt_dst[span] = '\0';
    return true;
}

static bool parse_rf_sec(J_t *J, she_settings_t *c,
                         const she_settings_profile_t *p)
{
    return parse_rf_ir_sec(J, c, p, false, c->rf_txt, sizeof(c->rf_txt), "rf");
}

static bool parse_ir_sec(J_t *J, she_settings_t *c,
                         const she_settings_profile_t *p)
{
    return parse_rf_ir_sec(J, c, p, true, c->ir_txt, sizeof(c->ir_txt), "ir");
}

/* ---- Rules (validated shape, stored verbatim) ---------------------------------*/
static bool parse_rule_cond(J_t *J, const she_settings_profile_t *p)
{
    enum { C_NONE = 0, C_INPUT, C_RELAY, C_SENSOR, C_TIMER, C_RF, C_IR, C_NETWORK };
    if (!j_consume(J, JT_LBRACE)) return jerr(J, "condition must be an object");
    int ctype = C_NONE;
    bool have_ch = false, have_state = false, have_kind = false;
    bool have_op = false, have_value = false, have_every = false, have_at = false;
    bool have_code = false, have_up = false;
    long ch = -1;
    while (jt_peek(J) != JT_RBRACE) {
        if (jt_peek(J) != JT_STR) return jerr(J, "condition key must be a string");
        if (j_key(J, "type")) {
            if (jt_peek(J) != JT_STR) return jerr(J, "condition type must be a string");
            if (tk_is(J, "input")) ctype = C_INPUT;
            else if (tk_is(J, "relay")) ctype = C_RELAY;
            else if (tk_is(J, "sensor")) ctype = C_SENSOR;
            else if (tk_is(J, "timer")) ctype = C_TIMER;
            else if (tk_is(J, "rf")) ctype = C_RF;
            else if (tk_is(J, "ir")) ctype = C_IR;
            else if (tk_is(J, "network")) ctype = C_NETWORK;
            else return jerr(J, "unknown condition type");
            jt_adv(J);
        } else if (j_key(J, "ch")) {
            if (!j_int(J, &ch, "condition channel")) return false;
            have_ch = true;
        } else if (j_key(J, "state")) {
            bool b;
            if (!j_bool(J, &b, "condition.state")) return false;
            have_state = true;
        } else if (j_key(J, "kind")) {
            char k[12];
            if (!j_string(J, k, sizeof(k), "sensor kind")) return false;
            if (strcmp(k, "dht22_t") && strcmp(k, "dht22_h") &&
                strcmp(k, "mq135") && strcmp(k, "soil"))
                return jerr(J, "unknown sensor kind %s", k);
            if (!sens_present(p, k))
                return jerr(J, "%s not present on this board", k);
            have_kind = true;
        } else if (j_key(J, "op")) {
            char o[4];
            if (!j_string(J, o, sizeof(o), "comparison op")) return false;
            if (strcmp(o, ">") && strcmp(o, "<") && strcmp(o, ">=") &&
                strcmp(o, "<=") && strcmp(o, "=="))
                return jerr(J, "unknown comparison operator %s", o);
            have_op = true;
        } else if (j_key(J, "value")) {
            double v;
            if (!j_num(J, &v, "threshold value")) return false;
            have_value = true;
        } else if (j_key(J, "every_s")) {
            long v;
            if (!j_int(J, &v, "timer every_s")) return false;
            if (v < 1 || v > 86400) return jerr(J, "timer every_s must be 1..86400");
            have_every = true;
        } else if (j_key(J, "at")) {
            char a[8];
            if (!j_string(J, a, sizeof(a), "timer at")) return false;
            if (!valid_hhmm(a)) return jerr(J, "timer at must be HH:MM");
            have_at = true;
        } else if (j_key(J, "code_id")) {
            long v;
            if (!j_int(J, &v, "code_id")) return false;
            if (v < 0) return jerr(J, "code_id must be >= 0");
            have_code = true;
        } else if (j_key(J, "up")) {
            bool b;
            if (!j_bool(J, &b, "network.up")) return false;
            have_up = true;
        } else {
            if (!j_unknown(J)) return false;
        }
        if (!j_sep(J, JT_RBRACE)) return false;
    }
    if (ctype == C_NONE) return jerr(J, "condition needs a type");
    /* Every condition type must carry its mandatory operands — the M7 rule
     * engine consumes these fields directly; a half-filled condition must
     * not reach the store. */
    switch (ctype) {
    case C_INPUT:
        if (!have_ch || !have_state)
            return jerr(J, "input condition needs ch and state");
        if (ch < 0 || ch >= (long)p->input_count)
            return jerr(J, "input condition channel out of range for this board");
        break;
    case C_RELAY:
        if (!have_ch || !have_state)
            return jerr(J, "relay condition needs ch and state");
        if (ch < 0 || ch >= (long)p->relay_count)
            return jerr(J, "relay condition channel out of range for this board");
        break;
    case C_SENSOR:
        if (!have_kind || !have_op || !have_value)
            return jerr(J, "sensor condition needs kind, op and value");
        break;
    case C_TIMER:
        if (have_every == have_at)
            return jerr(J, "timer condition needs exactly one of every_s or at");
        break;
    case C_RF:
    case C_IR:
        if (!have_code)
            return jerr(J, "rf/ir condition needs code_id");
        break;
    case C_NETWORK:
        if (!have_up)
            return jerr(J, "network condition needs up");
        break;
    default:
        break;
    }
    return j_consume(J, JT_RBRACE) ? true : jerr(J, "condition must end with '}'");
}

static bool parse_rule_action(J_t *J, const she_settings_profile_t *p)
{
    enum { A_NONE = 0, A_RELAY, A_DELAY, A_RF, A_IR };
    if (!j_consume(J, JT_LBRACE)) return jerr(J, "action must be an object");
    int atype = A_NONE;
    bool have_ch = false, have_on = false, have_s = false, have_code = false;
    while (jt_peek(J) != JT_RBRACE) {
        if (jt_peek(J) != JT_STR) return jerr(J, "action key must be a string");
        if (j_key(J, "type")) {
            if (jt_peek(J) != JT_STR) return jerr(J, "action type must be a string");
            if (tk_is(J, "relay")) atype = A_RELAY;
            else if (tk_is(J, "delay")) atype = A_DELAY;
            else if (tk_is(J, "rf")) atype = A_RF;
            else if (tk_is(J, "ir")) atype = A_IR;
            else return jerr(J, "unknown action type");
            jt_adv(J);
        } else if (j_key(J, "ch")) {
            long v;
            if (!j_int(J, &v, "action.ch")) return false;
            if (v < 0 || v >= (long)p->relay_count)
                return jerr(J, "action channel out of range for this board");
            have_ch = true;
        } else if (j_key(J, "on")) {
            char on[8];
            if (!j_string(J, on, sizeof(on), "action.on")) return false;
            if (strcmp(on, "on") && strcmp(on, "off") && strcmp(on, "toggle"))
                return jerr(J, "action.on must be on, off or toggle");
            have_on = true;
        } else if (j_key(J, "s")) {
            long v;
            if (!j_int(J, &v, "delay s")) return false;
            if (v < 1 || v > 3600) return jerr(J, "delay s must be 1..3600");
            have_s = true;
        } else if (j_key(J, "code_id")) {
            long v;
            if (!j_int(J, &v, "code_id")) return false;
            if (v < 0) return jerr(J, "code_id must be >= 0");
            have_code = true;
        } else {
            if (!j_unknown(J)) return false;
        }
        if (!j_sep(J, JT_RBRACE)) return false;
    }
    if (atype == A_NONE) return jerr(J, "action needs a type");
    switch (atype) {
    case A_RELAY:
        if (!have_ch || !have_on) return jerr(J, "relay action needs ch and on");
        break;
    case A_DELAY:
        if (!have_s) return jerr(J, "delay action needs s");
        break;
    case A_RF:
    case A_IR:
        if (!have_code) return jerr(J, "rf/ir action needs code_id");
        break;
    default:
        break;
    }
    return j_consume(J, JT_RBRACE) ? true : jerr(J, "action must end with '}'");
}

static bool parse_rules_sec(J_t *J, she_settings_t *c,
                            const she_settings_profile_t *p)
{
    uint32_t t0 = J->i;
    if (!j_consume(J, JT_LBRACK)) return jerr(J, "rules must be an array");
    while (jt_peek(J) != JT_RBRACK) {
        if (!j_consume(J, JT_LBRACE)) return jerr(J, "rule must be an object");
        uint32_t n_ifs = 0, n_thens = 0;
        while (jt_peek(J) != JT_RBRACE) {
            if (jt_peek(J) != JT_STR) return jerr(J, "rule key must be a string");
            if (j_key(J, "id")) {
                long v;
                if (!j_int(J, &v, "rule id")) return false;
                if (v < 0) return jerr(J, "rule id must be >= 0");
            } else if (j_key(J, "name")) {
                char nm[64];
                if (!j_string(J, nm, sizeof(nm), "rule name")) return false;
                if (!nm[0]) return jerr(J, "rule needs a name");
            } else if (j_key(J, "enabled")) {
                bool b;
                if (!j_bool(J, &b, "rule.enabled")) return false;
            } else if (j_key(J, "scene")) {
                bool b;
                if (!j_bool(J, &b, "rule.scene")) return false;
            } else if (j_key(J, "logic")) {
                char l[6];
                if (!j_string(J, l, sizeof(l), "rule logic")) return false;
                if (strcmp(l, "AND") && strcmp(l, "OR"))
                    return jerr(J, "rule logic must be AND or OR");
            } else if (j_key(J, "ifs")) {
                if (!j_consume(J, JT_LBRACK)) return jerr(J, "ifs must be an array");
                while (jt_peek(J) != JT_RBRACK) {
                    if (!parse_rule_cond(J, p)) return false;
                    n_ifs++;
                    if (jt_peek(J) == JT_COMMA) { jt_adv(J); continue; }
                    break;
                }
                if (!j_consume(J, JT_RBRACK)) return jerr(J, "ifs must end with ']'");
            } else if (j_key(J, "thens")) {
                if (!j_consume(J, JT_LBRACK)) return jerr(J, "thens must be an array");
                while (jt_peek(J) != JT_RBRACK) {
                    if (!parse_rule_action(J, p)) return false;
                    n_thens++;
                    if (jt_peek(J) == JT_COMMA) { jt_adv(J); continue; }
                    break;
                }
                if (!j_consume(J, JT_RBRACK)) return jerr(J, "thens must end with ']'");
            } else {
                if (!j_skip(J, 0)) return false;
            }
            if (!j_sep(J, JT_RBRACE)) return false;
        }
        if (!j_consume(J, JT_RBRACE)) return jerr(J, "rule must end with '}'");
        if (!n_ifs)   return jerr(J, "rule needs at least one condition");
        if (!n_thens) return jerr(J, "rule needs at least one action");
        if (jt_peek(J) == JT_COMMA) { jt_adv(J); continue; }
        break;
    }
    if (!j_consume(J, JT_RBRACK)) return jerr(J, "rules must end with ']'");

    uint32_t t1 = (J->i > t0) ? (J->i - 1) : t0;
    const jtok_t *first = &J->tk[t0];
    const jtok_t *last = &J->tk[t1];
    size_t span = (size_t)(last->off + last->len) - first->off;
    if (span + 1 > sizeof(c->rules_txt))
        return jerr(J, "rules section too large for the store");
    memcpy(c->rules_txt, J->src + first->off, span);
    c->rules_txt[span] = '\0';
    return true;
}

/* ---- Section table + bundle parse --------------------------------------------*/
typedef bool (*sec_fn_t)(J_t *, she_settings_t *, const she_settings_profile_t *);

static const struct {
    const char *name;
    const char *nvs_key;
    sec_fn_t    fn;
} SECTIONS[SHE_ST_STORES] = {
    { "sys",     SHE_ST_KEY_SYS,    parse_sys_sec },
    { "net",     SHE_ST_KEY_NET,    parse_net_sec },
    { "proto",   SHE_ST_KEY_PROTO,  parse_proto_sec },
    { "outputs", SHE_ST_KEY_OUT,    parse_outputs_sec },
    { "sensors", SHE_ST_KEY_SENS,   parse_sensors_sec },
    { "rf",      SHE_ST_KEY_RF,     parse_rf_sec },
    { "ir",      SHE_ST_KEY_IR,     parse_ir_sec },
    { "rules",   SHE_ST_KEY_RULES,  parse_rules_sec },
};

static int section_index(const char *name)
{
    for (int i = 0; i < (int)SHE_ST_STORES; i++)
        if (!strcmp(SECTIONS[i].name, name)) return i;
    return -1;
}

/* Masked/empty secret sentinels -> keep the stored value (POST-processed). */
static void apply_keep_rules(she_settings_t *c, const she_settings_t *cur)
{
    if (!c->net_pass[0])
        snprintf(c->net_pass, sizeof(c->net_pass), "%s", cur->net_pass);
    if (!c->net_ap_pass[0] || !strcmp(c->net_ap_pass, SHE_ST_MASK))
        snprintf(c->net_ap_pass, sizeof(c->net_ap_pass), "%s", cur->net_ap_pass);
    if (!strcmp(c->kc_secret, SHE_ST_MASK))
        snprintf(c->kc_secret, sizeof(c->kc_secret), "%s", cur->kc_secret);
    if (!strcmp(c->tuya_key, SHE_ST_MASK))
        snprintf(c->tuya_key, sizeof(c->tuya_key), "%s", cur->tuya_key);
}

/* ---- Emitters ----------------------------------------------------------------*/
static void emit_sys_store(eb_t *e, const she_settings_t *s)
{
    eb_fmt(e, "{\"auto_adc\":%s,\"adc_period_s\":%lu,\"debounce_ms\":%lu,"
              "\"time_synced_at\":%lld}",
           s->sys_auto_adc ? "true" : "false",
           (unsigned long)s->sys_adc_period_s,
           (unsigned long)s->sys_debounce_ms,
           (long long)s->sys_time_synced_at);
}

static void emit_net_store(eb_t *e, const she_settings_t *s)
{
    eb_fmt(e, "{\"mode\":\"%s\",\"ssid\":", 
           s->net_mode == SHE_NET_AP ? "ap" :
           s->net_mode == SHE_NET_STA ? "sta" : "eth_first");
    eb_str(e, s->net_ssid);
    eb_fmt(e, ",\"pass\":");
    eb_str(e, s->net_pass);
    eb_fmt(e, ",\"ap_ssid\":");
    eb_str(e, s->net_ap_ssid);
    eb_fmt(e, ",\"ap_pass\":");
    eb_str(e, s->net_ap_pass);
    eb_fmt(e, ",\"hostname\":");
    eb_str(e, s->net_hostname);
    eb_fmt(e, ",\"static\":{\"enabled\":%s,\"ip\":", s->net_static_en ? "true" : "false");
    eb_str(e, s->net_ip);
    eb_fmt(e, ",\"mask\":");
    eb_str(e, s->net_mask);
    eb_fmt(e, ",\"gw\":");
    eb_str(e, s->net_gw);
    eb_fmt(e, "}}");
}

static void emit_proto_store(eb_t *e, const she_settings_t *s)
{
    eb_fmt(e, "{\"kc_http\":{\"enabled\":%s,\"port\":%u,\"secret\":",
           s->kc_http_en ? "true" : "false", s->kc_http_port);
    eb_str(e, s->kc_secret);
    eb_fmt(e, "},\"kc_tcp\":{\"enabled\":%s,\"port\":%u},"
              "\"modbus\":{\"enabled\":%s,\"addr\":%u,\"baud\":%lu,\"parity\":\"%c\"},"
              "\"tuya\":{\"enabled\":%s,\"license\":",
           s->kc_tcp_en ? "true" : "false", s->kc_tcp_port,
           s->mb_en ? "true" : "false", s->mb_addr, (unsigned long)s->mb_baud,
           (char)s->mb_parity, s->tuya_en ? "true" : "false");
    eb_str(e, s->tuya_license);
    eb_fmt(e, ",\"uuid\":");
    eb_str(e, s->tuya_uuid);
    eb_fmt(e, ",\"pid\":");
    eb_str(e, s->tuya_pid);
    eb_fmt(e, ",\"key\":");
    eb_str(e, s->tuya_key);
    eb_fmt(e, "},\"mqtt\":{\"enabled\":false}}");
}

static void emit_outputs_store(eb_t *e, const she_settings_t *s)
{
    eb_fmt(e, "{\"channels\":[");
    for (uint32_t i = 0; i < s->out_n; i++) {
        eb_fmt(e, "%s{\"i\":%u,\"delay_s\":%lu,\"interlock\":%u}",
               i ? "," : "", s->out[i].i,
               (unsigned long)s->out[i].delay_s, s->out[i].interlock);
    }
    eb_fmt(e, "]}");
}

static void emit_sensors_store(eb_t *e, const she_settings_t *s,
                               const she_settings_profile_t *p)
{
    eb_fmt(e, "{");
    bool first = true;
    if (p->sensors & SHE_ST_SENS_DHT22) {
        eb_fmt(e, "\"dht22\":{\"t\":%.4g,\"h\":%.4g}",
               (double)s->sen_dht22_t, (double)s->sen_dht22_h);
        first = false;
    }
    if (p->sensors & SHE_ST_SENS_MQ135) {
        eb_fmt(e, "%s\"mq135\":{\"v\":%.4g}", first ? "" : ",",
               (double)s->sen_mq135_v);
        first = false;
    }
    if (p->sensors & SHE_ST_SENS_SOIL) {
        eb_fmt(e, "%s\"soil\":{\"v\":%.4g}", first ? "" : ",",
               (double)s->sen_soil_v);
    }
    eb_fmt(e, "}");
}

/* Masked view (GET /she/settings) and bundle (GET /she/settings/export):
 * one emitter, one shape — schema + the eight sections with secrets masked. */
she_st_status_t she_settings_view(const she_settings_profile_t *p,
                                   const she_settings_t *s,
                                   char *out, size_t out_n)
{
    eb_t e = { out, out_n, 0, false };

    eb_fmt(&e, "{\"schema\":\"%s\",\"sys\":{\"auto_adc\":%s,"
               "\"adc_period_s\":%lu,\"debounce_ms\":%lu}",
           SHE_ST_SCHEMA, s->sys_auto_adc ? "true" : "false",
           (unsigned long)s->sys_adc_period_s,
           (unsigned long)s->sys_debounce_ms);

    eb_fmt(&e, ",\"net\":{\"mode\":\"%s\",\"ssid\":",
           s->net_mode == SHE_NET_AP ? "ap" :
           s->net_mode == SHE_NET_STA ? "sta" : "eth_first");
    eb_str(&e, s->net_ssid);
    eb_fmt(&e, ",\"pass\":\"\",\"has_pass\":%s,\"ap_ssid\":",
           s->net_pass[0] ? "true" : "false");
    eb_str(&e, s->net_ap_ssid);
    eb_fmt(&e, ",\"ap_pass\":");
    eb_str(&e, s->net_ap_pass[0] ? SHE_ST_MASK : "");
    eb_fmt(&e, ",\"hostname\":");
    eb_str(&e, s->net_hostname);
    eb_fmt(&e, ",\"static\":{\"enabled\":%s,\"ip\":", s->net_static_en ? "true" : "false");
    eb_str(&e, s->net_ip);
    eb_fmt(&e, ",\"mask\":");
    eb_str(&e, s->net_mask);
    eb_fmt(&e, ",\"gw\":");
    eb_str(&e, s->net_gw);
    eb_fmt(&e, "}}");

    eb_fmt(&e, ",\"proto\":{\"kc_http\":{\"enabled\":%s,\"port\":%u,\"secret\":",
           s->kc_http_en ? "true" : "false", s->kc_http_port);
    eb_str(&e, s->kc_secret[0] ? SHE_ST_MASK : "");
    eb_fmt(&e, "},\"kc_tcp\":{\"enabled\":%s,\"port\":%u},"
               "\"modbus\":{\"enabled\":%s,\"addr\":%u,\"baud\":%lu,\"parity\":\"%c\"},"
               "\"tuya\":{\"enabled\":%s,\"license\":",
           s->kc_tcp_en ? "true" : "false", s->kc_tcp_port,
           s->mb_en ? "true" : "false", s->mb_addr,
           (unsigned long)s->mb_baud, (char)s->mb_parity,
           s->tuya_en ? "true" : "false");
    eb_str(&e, s->tuya_license);
    eb_fmt(&e, ",\"uuid\":");
    eb_str(&e, s->tuya_uuid);
    eb_fmt(&e, ",\"pid\":");
    eb_str(&e, s->tuya_pid);
    eb_fmt(&e, ",\"key\":");
    eb_str(&e, s->tuya_key[0] ? SHE_ST_MASK : "");
    eb_fmt(&e, "},\"mqtt\":{\"enabled\":false}},\"outputs\":");
    emit_outputs_store(&e, s);
    eb_fmt(&e, ",\"sensors\":");
    emit_sensors_store(&e, s, p);
    eb_fmt(&e, ",\"rf\":");
    eb_raw(&e, s->rf_txt);
    eb_fmt(&e, ",\"ir\":");
    eb_raw(&e, s->ir_txt);
    eb_fmt(&e, ",\"rules\":");
    eb_raw(&e, s->rules_txt);
    eb_fmt(&e, "}");

    if (e.ovf) {
        if (out_n) out[0] = 0;
        return SHE_ST_STORE;      /* bounded emitter failed closed */
    }
    return SHE_ST_OK;
}

/* ---- Defaults -----------------------------------------------------------------*/
void she_settings_defaults(const she_settings_profile_t *p, she_settings_t *s)
{
    memset(s, 0, sizeof(*s));
    s->sys_auto_adc = false;
    s->sys_adc_period_s = 5;
    s->sys_debounce_ms = 30;
    s->sys_time_synced_at = 0;

    s->net_mode = p->eth ? (uint8_t)SHE_NET_ETH_FIRST : (uint8_t)SHE_NET_AP;
    snprintf(s->net_hostname, sizeof(s->net_hostname), "she-%s", p->hostname_seed);
    /* ap_ssid: "SHE-" + upper(seed) */
    {
        char up[16] = { 0 };
        snprintf(up, sizeof(up), "%s", p->hostname_seed);
        for (char *c = up; *c; c++)
            if (*c >= 'a' && *c <= 'z') *c = (char)(*c - 'a' + 'A');
        snprintf(s->net_ap_ssid, sizeof(s->net_ap_ssid), "SHE-%s", up);
    }

    s->kc_http_en = true;
    s->kc_http_port = 80;
    s->kc_tcp_en = false;
    s->kc_tcp_port = 4196;
    s->mb_en = false;
    s->mb_addr = 1;
    s->mb_baud = 9600;
    s->mb_parity = (uint8_t)'E';

    s->out_n = p->relay_count;
    for (uint32_t i = 0; i < s->out_n; i++) {
        s->out[i].i = (uint8_t)i;
        s->out[i].delay_s = 0;
        s->out[i].interlock = 0;
    }

    if (p->sensors & SHE_ST_SENS_DHT22) { s->sen_dht22_t = 0.5f; s->sen_dht22_h = 2; }
    if (p->sensors & SHE_ST_SENS_MQ135) s->sen_mq135_v = 10;
    if (p->sensors & SHE_ST_SENS_SOIL) s->sen_soil_v = 20;

    snprintf(s->rf_txt, sizeof(s->rf_txt), "{\"codes\":[]}");
    snprintf(s->ir_txt, sizeof(s->ir_txt), "{\"codes\":[]}");
    snprintf(s->rules_txt, sizeof(s->rules_txt), "[]");
}

/* ---- Persistence: write -> verify -> apply --------------------------------------*/
static she_st_status_t store_write_verify(const she_settings_io_t *io,
                                          const char *key, const char *text,
                                          size_t text_len)
{
    char *chk = malloc(text_len + 1);
    if (!chk) return SHE_ST_STORE;
    if (io->write_str(io->ctx, key, text) != 0) { free(chk); return SHE_ST_STORE; }
    if (io->read_str(io->ctx, key, chk, text_len + 1) != (int)text_len ||
        memcmp(chk, text, text_len) != 0) {
        free(chk);
        return SHE_ST_STORE;
    }
    free(chk);
    return SHE_ST_OK;
}

/* Emit one store's text (the same emitters write NVS and build the view). */
static void emit_store(eb_t *e, int idx, const she_settings_t *s,
                       const she_settings_profile_t *p)
{
    if (idx == 0) emit_sys_store(e, s);
    else if (idx == 1) emit_net_store(e, s);
    else if (idx == 2) emit_proto_store(e, s);
    else if (idx == 3) emit_outputs_store(e, s);
    else if (idx == 4) emit_sensors_store(e, s, p);
    else if (idx == 5) eb_raw(e, s->rf_txt);
    else if (idx == 6) eb_raw(e, s->ir_txt);
    else eb_raw(e, s->rules_txt);
}

/* ---- Boot ------------------------------------------------------------------------*/
she_st_status_t she_settings_boot(const she_settings_io_t *io,
                                   const she_settings_profile_t *p)
{
    memset(&S_boot_rep, 0, sizeof(S_boot_rep));
    she_settings_defaults(p, &S);

    jtok_t *tk = malloc(sizeof(jtok_t) * SHE_ST_TOKENS_MAX);
    if (!tk) return SHE_ST_STORE;

    char *buf = malloc(SHE_ST_SECTION_MAX);
    if (!buf) { free(tk); return SHE_ST_STORE; }

    /* Candidate working set on the heap for the duration of the loop
     * (run.sh §8c discipline: no multi-KB frames on the 3.5 KiB main task
     * or the 4 KiB httpd workers). */
    she_settings_t *cand = malloc(sizeof(*cand));
    if (!cand) { free(tk); free(buf); return SHE_ST_STORE; }

    for (int idx = 0; idx < (int)SHE_ST_STORES; idx++) {
        int r = io->read_str(io->ctx, SECTIONS[idx].nvs_key, buf, SHE_ST_SECTION_MAX);
        if (r == -2) {
            /* Backend/storage error (e.g. an oversized value): keep the
             * default in RAM, but do NOT overwrite the store — a transient
             * read failure is not ours to erase. */
            S_boot_rep.used_defaults[idx] = true;
            if (!S_boot_rep.reason[0])
                snprintf(S_boot_rep.reason, sizeof(S_boot_rep.reason),
                         "store %s unreadable, defaults applied",
                         SECTIONS[idx].name);
            continue;
        }
        if (r < 0) {
            /* Absent: persist the default section so NVS reflects the state. */
            S_boot_rep.used_defaults[idx] = true;
            eb_t e = { buf, SHE_ST_SECTION_MAX, 0, false };
            emit_store(&e, idx, &S, p);
            if (!e.ovf)
                (void)store_write_verify(io, SECTIONS[idx].nvs_key, buf, strlen(buf));
            continue;
        }

        /* Present: parse it into a candidate copy; a corrupt store falls
         * back to the default for that section (settings stores carry no
         * last-known-good twin — func_cfg_v1 has one, this surface does not). */
        *cand = S;
        J_t J = { buf, tk, 0, 0, { 0 }, false };
        int n = json_tokenize(buf, tk, SHE_ST_TOKENS_MAX);
        J.n = (uint32_t)(n > 0 ? n : 0);
        bool ok = n > 0 && SECTIONS[idx].fn(&J, cand, p) && J.i == J.n;
        if (ok) {
            apply_keep_rules(cand, &S);   /* masked boot text never was; safe */
            S = *cand;
        } else {
            S_boot_rep.used_defaults[idx] = true;
            if (!S_boot_rep.reason[0])
                snprintf(S_boot_rep.reason, sizeof(S_boot_rep.reason),
                         "store %s unreadable, defaults applied",
                         SECTIONS[idx].name);
        }
    }

    free(cand);
    free(buf);
    free(tk);
    S_booted = true;
    return SHE_ST_OK;
}

/* ---- PUT /she/settings/{store} ---------------------------------------------------*/
she_st_status_t she_settings_put(const she_settings_io_t *io,
                                   const she_settings_profile_t *p,
                                   const char *store, const char *json,
                                   she_st_report_t *rep)
{
    if (rep) memset(rep, 0, sizeof(*rep));
    int idx = store ? section_index(store) : -1;
    if (idx < 0) {
        if (rep) {
            rep->status = SHE_ST_UNKNOWN;
            snprintf(rep->error_code, sizeof(rep->error_code), "FW-ST-02");
            snprintf(rep->reason, sizeof(rep->reason), "unknown store");
        }
        return SHE_ST_UNKNOWN;
    }

    jtok_t *tk = malloc(sizeof(jtok_t) * SHE_ST_TOKENS_MAX);
    if (!tk) {
        if (rep) rep->status = SHE_ST_STORE;
        return SHE_ST_STORE;
    }
    int n = json_tokenize(json ? json : "", tk, SHE_ST_TOKENS_MAX);
    if (n <= 0) {
        free(tk);
        if (rep) {
            rep->status = SHE_ST_INVALID;
            snprintf(rep->error_code, sizeof(rep->error_code), "FW-ST-01");
            snprintf(rep->reason, sizeof(rep->reason), "%s",
                     n == -2 ? "section too complex (token budget exceeded)"
                             : "not parsable JSON");
        }
        return SHE_ST_INVALID;
    }

    she_settings_t *cand = malloc(sizeof(*cand));   /* heap: 4 KiB workers */
    if (!cand) {
        free(tk);
        if (rep) rep->status = SHE_ST_STORE;
        return SHE_ST_STORE;
    }
    *cand = S;
    J_t J = { json, tk, (uint32_t)n, 0, { 0 }, false };
    bool ok = SECTIONS[idx].fn(&J, cand, p);
    if (ok && J.i != J.n) {
        ok = false;
        snprintf(J.err, sizeof(J.err), "trailing data after the section");
    }
    free(tk);
    if (!ok) {
        free(cand);
        if (rep) {
            rep->status = SHE_ST_INVALID;
            snprintf(rep->error_code, sizeof(rep->error_code), "FW-ST-01");
            snprintf(rep->reason, sizeof(rep->reason), "%s", J.err);
        }
        return SHE_ST_INVALID;      /* nothing was applied */
    }
    apply_keep_rules(cand, &S);

    /* Emit the ONE store's new text and commit it. */
    char *txt = malloc(SHE_ST_SECTION_MAX);
    if (!txt) {
        free(cand);
        if (rep) rep->status = SHE_ST_STORE;
        return SHE_ST_STORE;
    }
    eb_t e = { txt, SHE_ST_SECTION_MAX, 0, false };
    emit_store(&e, idx, cand, p);

    she_st_status_t st = e.ovf ? SHE_ST_STORE
        : store_write_verify(io, SECTIONS[idx].nvs_key, txt, strlen(txt));
    free(txt);
    if (st != SHE_ST_OK) {
        free(cand);
        if (rep) {
            rep->status = st;
            snprintf(rep->reason, sizeof(rep->reason), "store write failed");
        }
        return st;
    }

    S = *cand;                       /* apply */
    free(cand);
    if (rep) rep->status = SHE_ST_OK;
    return SHE_ST_OK;
}

/* ---- POST /she/settings/import ----------------------------------------------------*/
/* Top-level bundle scanner: walks the outer object and yields each
 * "key": <value> pair as source spans, WITHOUT tokenizing the values.
 * Known sections are copied into a scratch buffer and tokenized one at a
 * time (SHE_ST_SECTION_MAX + SHE_ST_TOKENS_MAX), so the token array never
 * has to cover the whole bundle — the runtime heap only guarantees a
 * ~12 KiB largest block while MQTT/TLS are up, and a whole-bundle token
 * array was a single 27 KiB allocation that could not be satisfied on the
 * device. */
typedef struct {
    const char *src;
    size_t      pos;
    char        err[SHE_ST_REASON_MAX];
} top_t;

static void top_ws(top_t *t)
{
    while (t->src[t->pos] == ' ' || t->src[t->pos] == '\t' ||
           t->src[t->pos] == '\r' || t->src[t->pos] == '\n') t->pos++;
}

static bool top_fail(top_t *t, const char *msg)
{
    if (!t->err[0]) snprintf(t->err, sizeof(t->err), "%s", msg);
    return false;
}

/* Advance over a JSON string starting at its opening quote. */
static bool top_string(top_t *t)
{
    if (t->src[t->pos] != '"') return top_fail(t, "expected a string");
    t->pos++;
    while (t->src[t->pos] && t->src[t->pos] != '"') {
        if (t->src[t->pos] == '\\' && t->src[t->pos + 1]) t->pos++;
        t->pos++;
    }
    if (t->src[t->pos] != '"') return top_fail(t, "unterminated string");
    t->pos++;
    return true;
}

/* Advance over any JSON value: strings, nested objects/arrays (brace
 * matching, string aware) or a scalar up to the next delimiter. */
static bool top_value(top_t *t)
{
    top_ws(t);
    char c = t->src[t->pos];
    if (!c) return top_fail(t, "missing value");
    if (c == '"') return top_string(t);
    if (c == '{' || c == '[') {
        int depth = 0;
        for (;;) {
            c = t->src[t->pos];
            if (!c) return top_fail(t, "unterminated object or array");
            if (c == '"') { if (!top_string(t)) return false; continue; }
            if (c == '{' || c == '[') { depth++; t->pos++; continue; }
            if (c == '}' || c == ']') {
                depth--;
                t->pos++;
                if (depth == 0) return true;
                continue;
            }
            t->pos++;
        }
    }
    size_t s = t->pos;
    while (t->src[t->pos] && t->src[t->pos] != ',' && t->src[t->pos] != '}' &&
           t->src[t->pos] != ']' && t->src[t->pos] != ' ' &&
           t->src[t->pos] != '\t' && t->src[t->pos] != '\r' &&
           t->src[t->pos] != '\n') t->pos++;
    if (t->pos == s) return top_fail(t, "missing value");
    return true;
}

she_st_status_t she_settings_import(const she_settings_io_t *io,
                                     const she_settings_profile_t *p,
                                     const char *bundle, she_st_report_t *rep)
{
    if (rep) memset(rep, 0, sizeof(*rep));
    const char *b = bundle ? bundle : "";

    jtok_t *tk = malloc(sizeof(jtok_t) * SHE_ST_TOKENS_MAX);
    char *work = malloc(SHE_ST_SECTION_MAX);
    she_settings_t *cand = malloc(sizeof(*cand));
    if (!tk || !work || !cand) {
        free(tk); free(work); free(cand);
        if (rep) rep->status = SHE_ST_STORE;
        return SHE_ST_STORE;
    }
    *cand = S;
    bool present[SHE_ST_STORES] = { false };

    top_t T = { b, 0, { 0 } };
    bool have_schema = false;
    top_ws(&T);
    if (b[T.pos] != '{') {
        top_fail(&T, "bundle must be an object");
    } else {
        T.pos++;
        top_ws(&T);
        if (b[T.pos] == '}') {
            T.pos++;
        } else {
            for (;;) {
                top_ws(&T);
                if (b[T.pos] != '"') { top_fail(&T, "bundle key must be a string"); break; }
                size_t koff = T.pos + 1;
                if (!top_string(&T)) break;
                size_t klen = (T.pos - 1) - koff;
                top_ws(&T);
                if (b[T.pos] != ':') { top_fail(&T, "expected ':' after bundle key"); break; }
                T.pos++;
                top_ws(&T);
                size_t voff = T.pos;
                if (!top_value(&T)) break;
                size_t vlen = T.pos - voff;

                if (klen == 6 && !memcmp(b + koff, "schema", 6)) {
                    if (vlen < 2 || b[voff] != '"' || b[voff + vlen - 1] != '"') {
                        top_fail(&T, "schema must be a string");
                        break;
                    }
                    size_t sl = vlen - 2;
                    if (sl != strlen(SHE_ST_SCHEMA) ||
                        memcmp(b + voff + 1, SHE_ST_SCHEMA, sl) != 0) {
                        snprintf(T.err, sizeof(T.err),
                                 "schema not understood (expected %s)", SHE_ST_SCHEMA);
                        break;
                    }
                    have_schema = true;
                } else {
                    int idx = -1;
                    for (int k = 0; k < (int)SHE_ST_STORES; k++) {
                        size_t nl = strlen(SECTIONS[k].name);
                        if (klen == nl && !memcmp(b + koff, SECTIONS[k].name, nl)) {
                            idx = k;
                            break;
                        }
                    }
                    if (idx >= 0) {
                        const char *nm = SECTIONS[idx].name;
                        if (vlen + 1 > SHE_ST_SECTION_MAX) {
                            snprintf(T.err, sizeof(T.err),
                                     "section %s too large for the store", nm);
                            break;
                        }
                        memcpy(work, b + voff, vlen);
                        work[vlen] = '\0';
                        int n = json_tokenize(work, tk, SHE_ST_TOKENS_MAX);
                        if (n == -2) {
                            snprintf(T.err, sizeof(T.err),
                                     "section %s too complex (token budget exceeded)", nm);
                            break;
                        }
                        if (n <= 0) {
                            snprintf(T.err, sizeof(T.err),
                                     "section %s: not parsable JSON", nm);
                            break;
                        }
                        J_t J = { work, tk, (uint32_t)n, 0, { 0 }, false };
                        bool ok = SECTIONS[idx].fn(&J, cand, p);
                        if (ok && J.i != J.n)
                            ok = jerr(&J, "trailing data after the section");
                        if (!ok) {
                            /* Name the offending section: the operator's bundle
                             * has eight of them; "expected ',' or '}'" alone is
                             * not enough to find the bad one. */
                            char pre[SHE_ST_REASON_MAX];
                            int room = (int)sizeof pre - 16;
                            snprintf(pre, sizeof pre, "section %s: %.*s", nm,
                                     room > 0 ? room : 1, J.err);
                            snprintf(T.err, sizeof(T.err), "%s", pre);
                            break;
                        }
                        present[idx] = true;
                    }
                    /* unknown keys are skipped (forward compatibility) */
                }

                top_ws(&T);
                if (b[T.pos] == ',') { T.pos++; continue; }
                if (b[T.pos] == '}') { T.pos++; break; }
                top_fail(&T, "expected ',' or '}' in bundle");
                break;
            }
        }
    }
    if (!T.err[0]) {
        top_ws(&T);
        if (b[T.pos] != '\0') top_fail(&T, "trailing data after the bundle");
        else if (!have_schema) top_fail(&T, "schema missing (expected " SHE_ST_SCHEMA ")");
    }
    if (T.err[0]) {
        free(cand); free(work); free(tk);
        if (rep) {
            rep->status = SHE_ST_INVALID;
            snprintf(rep->error_code, sizeof(rep->error_code), "FW-ST-01");
            snprintf(rep->reason, sizeof(rep->reason), "%s", T.err);
        }
        return SHE_ST_INVALID;      /* all-or-nothing: nothing applied */
    }
    apply_keep_rules(cand, &S);

    /* Commit every present store; on a write-verify failure roll back the
     * stores already written by re-emitting the PREVIOUS applied state (S),
     * so no per-store backup buffers are needed. */
    bool written[SHE_ST_STORES] = { false };
    she_st_status_t st = SHE_ST_OK;
    for (int idx = 0; idx < (int)SHE_ST_STORES && st == SHE_ST_OK; idx++) {
        if (!present[idx]) continue;
        eb_t e = { work, SHE_ST_SECTION_MAX, 0, false };
        emit_store(&e, idx, cand, p);
        if (e.ovf) { st = SHE_ST_STORE; break; }
        st = store_write_verify(io, SECTIONS[idx].nvs_key, work, strlen(work));
        if (st == SHE_ST_OK) written[idx] = true;
    }

    if (st != SHE_ST_OK) {
        for (int idx = 0; idx < (int)SHE_ST_STORES; idx++) {
            if (!written[idx]) continue;
            eb_t e = { work, SHE_ST_SECTION_MAX, 0, false };
            emit_store(&e, idx, &S, p);
            if (!e.ovf)
                (void)io->write_str(io->ctx, SECTIONS[idx].nvs_key, work);
        }
        if (rep) {
            rep->status = SHE_ST_STORE;
            snprintf(rep->reason, sizeof(rep->reason), "store write failed, rolled back");
        }
    } else {
        S = *cand;
        if (rep) {
            rep->status = SHE_ST_OK;
            rep->applied_n = 0;
            for (int idx = 0; idx < (int)SHE_ST_STORES; idx++) {
                if (present[idx]) {
                    snprintf(rep->applied[rep->applied_n],
                             sizeof(rep->applied[0]), "%s", SECTIONS[idx].name);
                    rep->applied_n++;
                }
            }
        }
    }

    free(cand);
    free(work);
    free(tk);
    return st;
}

/* ---- sync-time / factory ------------------------------------------------------------*/
she_st_status_t she_settings_note_time(const she_settings_io_t *io,
                                        int64_t epoch_s, bool rtc_present)
{
    if (!rtc_present) return SHE_ST_OK;   /* soft clock only, not persisted */
    S.sys_time_synced_at = epoch_s;
    char *txt = malloc(SHE_ST_SYS_MAX + 16);
    if (!txt) return SHE_ST_STORE;
    eb_t e = { txt, SHE_ST_SYS_MAX + 16, 0, false };
    emit_sys_store(&e, &S);
    she_st_status_t st = e.ovf ? SHE_ST_STORE
        : store_write_verify(io, SHE_ST_KEY_SYS, txt, strlen(txt));
    free(txt);
    return st;
}

she_st_status_t she_settings_factory(const she_settings_io_t *io,
                                      const she_settings_profile_t *p)
{
    she_settings_defaults(p, &S);
    char *txt = malloc(SHE_ST_SECTION_MAX);
    if (!txt) return SHE_ST_STORE;
    she_st_status_t st = SHE_ST_OK;
    for (int idx = 0; idx < (int)SHE_ST_STORES && st == SHE_ST_OK; idx++) {
        io->erase(io->ctx, SECTIONS[idx].nvs_key);
        eb_t e = { txt, SHE_ST_SECTION_MAX, 0, false };
        emit_store(&e, idx, &S, p);
        if (e.ovf) { st = SHE_ST_STORE; break; }
        st = store_write_verify(io, SECTIONS[idx].nvs_key, txt, strlen(txt));
    }
    free(txt);
    return st;
}

/* ---- Target-only NVS backend ---------------------------------------------------------*/
#ifdef SHE_SETTINGS_TARGET_NVS
#include "nvs.h"

/* The namespace + key names are single-sourced from nvs_keys.h (included
 * before settings/she_settings.h when SHE_SETTINGS_TARGET_NVS is defined). */
#ifndef SHE_NVS_NAMESPACE
#define SHE_NVS_NAMESPACE "she_nvs"
#endif
#define SHE_ST_NVS_NS SHE_NVS_NAMESPACE

static int st_nvs_read(void *ctx, const char *key, char *buf, size_t len)
{
    (void)ctx;
    nvs_handle_t h;
    if (nvs_open(SHE_ST_NVS_NS, NVS_READONLY, &h) != ESP_OK) return -1;
    size_t req = len;
    esp_err_t e = nvs_get_str(h, key, buf, &req);
    nvs_close(h);
    /* ESP-IDF nvs_get_str() reports the stored size INCLUDING the NUL
     * terminator; the vtable contract is the string length without it
     * (store_write_verify compares against strlen(text) — returning req
     * directly made every write-verify fail on the target). */
    if (e == ESP_OK) return req > 0 ? (int)req - 1 : 0;
    return (e == ESP_ERR_NVS_NOT_FOUND) ? -1 : -2;
}

static int st_nvs_write(void *ctx, const char *key, const char *value)
{
    (void)ctx;
    nvs_handle_t h;
    if (nvs_open(SHE_ST_NVS_NS, NVS_READWRITE, &h) != ESP_OK) return -2;
    esp_err_t e = nvs_set_str(h, key, value);
    if (e == ESP_OK) e = nvs_commit(h);
    nvs_close(h);
    return (e == ESP_OK) ? 0 : -2;
}

static int st_nvs_erase(void *ctx, const char *key)
{
    (void)ctx;
    nvs_handle_t h;
    if (nvs_open(SHE_ST_NVS_NS, NVS_READWRITE, &h) != ESP_OK) return -2;
    esp_err_t e = nvs_erase_key(h, key);
    if (e == ESP_ERR_NVS_NOT_FOUND) e = ESP_OK;
    if (e == ESP_OK) e = nvs_commit(h);
    nvs_close(h);
    return (e == ESP_OK) ? 0 : -2;
}

static const she_settings_io_t st_io_nvs = {
    st_nvs_read, st_nvs_write, st_nvs_erase, NULL
};
const she_settings_io_t *she_settings_io_nvs(void) { return &st_io_nvs; }
#endif /* SHE_SETTINGS_TARGET_NVS */
