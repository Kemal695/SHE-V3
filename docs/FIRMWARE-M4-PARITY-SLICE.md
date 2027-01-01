# SHE V3 — KinCony-parity M4 firmware slice (auth/session + settings stores)

Status: host-battery green, rev 2 (review fixes applied), 2027-01-01. Baseline:
master 82e7ec4 (after PR #152).
Design reference: `SHE-V3-KINCONY-PARITY-DESIGN.md` (approved as-is), §4.2, §4.3,
§4.9, §4.10 and the §5 API contract; milestone row M4 in its §7.

## 1. What this slice is

M4 is software-only (design §7: "gate: none"), so this slice delivers the whole
M4 logic as pure, host-testable C — the same discipline M1–M3 used: NVS and
crypto sit behind vtables, the modules compile into the image unchanged, and
the host battery drives the real code paths against a fake store and a
reference crypto. What is *not* in this slice is the httpd wiring (cookie
plumbing, handler registration, the page swap) — that needs the firmware
repository tree and is itemised in §7 with exact call/JSON contracts so the
branch work is mechanical.

Files (paths as they land in the repo):

| File | Content |
|---|---|
| `main/auth/she_auth.c` + `.h` | credential store (PBKDF2-HMAC-SHA256, salted, NVS namespace `she_auth`), login + per-source throttle (FW-AU-01/02), session table (hashed tokens, 30-min idle, caps 4 device-wide / 3 per source with oldest-idle eviction, FW-AU-06), `/she/io` poll budget (FW-AU-07), password rotation (FW-AU-04/05, same per-source throttle on a wrong `current`, session rotation), factory reseed, and the §4.10 route-gate policy table |
| `main/settings/she_settings.c` + `.h` | the eight stores (`she_sys, she_net, she_proto, she_outputs, she_sensors, she_rf, she_ir, she_rules` in the `she_nvs` namespace), defaults per profile, full §4.3 validation gated by the board's capabilities (every rule condition/action type must carry its mandatory operands), masked view/export, all-or-nothing `she_settings_v1` import with write→verify→apply and rollback (per-section tokenization), sync-time persistence (RTC-gated), settings factory |
| `host-verify/test_auth_settings.c` | the battery: 343 checks, reference SHA-256/HMAC/PBKDF2 (vectors cross-checked against python hashlib through the module's own derivation loop), fake NVS with targeted write/read fault injection |
| `run.sh` (hunk) | new section 9: battery compile+run in two ABI passes, stack-frame ceiling gate for both modules |
| `main/CMakeLists.txt`, `main/nvs_keys.h` (hunks) | sources + target defines + the new NVS key names |

`func_cfg_v1` and `/she/config/*` are untouched (design §0: "func_cfg_v1
untouched"). Credentials are never part of any settings bundle.

## 2. Battery results (host, w64devkit gcc 16.2.0)

```
== 9a. reference crypto (SHA-256, PBKDF2 via the module) ==       PASS
== 9b. credential store, login, gate matrix, rotation ==         PASS
== 9c. throttle, session caps, poll budget ==                    PASS
== 9d. settings stores: defaults, view, PUT validation ==        PASS
== 9e. import/export, bounds, rollback, sync-time, factory ==    PASS
PASSED: 343 checks, 0 failure(s)          (-O1 -std=gnu17 -Wall -Wextra -Werror)
PASSED: 343 checks, 0 failure(s)          (-O2 -funsigned-char pass, xtensa ABI proxy)
auth/she_auth.c:     max frame  544 B (ceiling 1500)
settings/she_settings.c: max frame 736 B (ceiling 1500)
```

The stack gate is not theatre: the first cut of `she_settings.c` kept the
~5.4 KB `she_settings_t` candidate on the stack of `she_settings_import`
(5,072 B frame) and the gate failed it — exactly the P0 class that crashed
the board at boot in M3 v1. The candidates are heap blocks for the duration
of one call now, freed on every path. The xtensa build in CI re-measures
the same gate with the target compiler (host numbers are an ABI proxy).

## 3. Contract traceability (§5 row → battery check)

| §5 row | Battery assertions |
|---|---|
| `POST /she/login` | `9b/9c`: 200 `admin/admin` + `must_change`, token 64-hex; 401 FW-AU-01 (wrong user/pass, `retry_after:0`); 5th failure sets the lock (retry_after 30); 429 FW-AU-02 while locked — even with correct credentials; a second source is unaffected; lock expires after 30 s |
| `POST /she/logout` | `9c`: revokes exactly that session, others survive |
| `GET /she/session` (public) | `9b`: route gate allows it with no credentials |
| `POST /she/auth/password` | `9b`: FW-AU-04 wrong current; FW-AU-05 short new (checked before hashing/throttle, stored password unchanged); ok → re-hash, `must_change` cleared, **every session revoked** (§4.9 rotation), new credentials persist across a re-boot; `9b` throttle: 5 wrong `current` values from one source → `SHE_AUTH_LOCKED` (even with the right current), another source is unaffected |
| must_change enforcement | `9b` gate matrix: every session route except password/logout refuses (`403 FW-AU-03 {must_change:true}` model); the PoP credential is never subject to it; public routes need nothing |
| Boot (both stores) | `9b`/`9e`: absent credential/settings store seeds defaults; corrupt credential store or unknown schema reseeds `admin/admin` + must_change; corrupt settings section falls back to that section's default and is left as-is for inspection; a backend error (`-2`) on read fails closed — auth boot returns `SHE_AUTH_STORE`, settings boot keeps the default in RAM, and neither overwrites the unreadable store |
| `GET /she/settings` | `9d`: masked view — schema + all eight sections, `pass:"" has_pass`, `ap_pass` masked-or-empty, secrets masked, `time_synced_at` never exported |
| `PUT /she/settings/{store}` | `9d`: round-trips for all eight; FW-ST-02 unknown store; FW-ST-01 with precise reasons (mode enum, eth_first without Ethernet, sta without SSID, WPA2 ap_pass 8..63, ports, Modbus addr 1..247/baud/parity/RS485 gate, mqtt reserved, outputs count/dup/ranges, sensor profile gating, RF/IR protocol+capability gates, code action needs type/ch/on, rule shape incl. condition/action types, sensor kinds, channel bounds, **mandatory operands per condition/action type** — 14 negative cases: input/relay ch+state, sensor kind+op+value, timer exactly one of every_s/at, rf/ir code_id, network up, relay ch+on, delay s, rf/ir code_id; trailing data after the section; per-section token budget: 1,300 numbers in 2,601 B → `section too complex (token budget exceeded)`; oversize rules section refused `too large`, never truncated) — and **nothing applied** on refusal |
| `GET /she/settings/export` | `9d`: masked export == view; `9e`: full round-trip import; 16-rule envelope (2,061 B) round-trips through PUT → NVS → export → import |
| `POST /she/settings/import` | `9e`: all-or-nothing (one bad `net` section → FW-ST-01, `sys` store byte-identical, applied state untouched), applied[] names only present sections, masked/empty secrets keep stored values, wrong schema / missing schema / trailing garbage rejected, unknown top-level keys skipped (forward compat), per-section tokenization (an over-budget section fails the whole bundle before any write), **rollback on write-verify failure** (fault-injected on `she_net`: `sys` restored byte-identical from the previous applied state, `net` never written, RAM unchanged, `reason` says rolled back; same bundle applies once the backend recovers) |
| `POST /she/system/sync-time` | `9e`: epoch persisted into `she_sys` only when the profile says RTC; not persisted otherwise |
| `POST /she/system/factory` | `9e`: eight stores reseeded to profile defaults; `she_auth_factory` reseeds `admin/admin` + must_change, revokes sessions, and neither factory touches the other's stores |
| `POST /she/system/restart` / `system/info` | httpd layer (§7); no state to battery-test beyond session revocation on restart, asserted in the gate matrix design |
| FW-AU-06 caps | `9c`: 3-per-source refusal; 4th device-wide from a new source OK; 5th device-wide evicts the oldest idle (evicted token invalid) |
| FW-AU-07 budget | `9c`: burst 2, refusal, refill; per-session isolation |
| Idle expiry | `9c`: 31-minute-old session lazily reclaimed on lookup |

## 4. Decisions taken in this slice (within the approved design)

1. **PBKDF2 is portable C over a three-primitive vtable** (random, SHA-256,
   one-shot HMAC). The battery's reference vectors exercise the module's own
   derivation loop, so host and target cannot drift; the target backend wraps
   mbedtls primitives (version-stable — no `mbedtls_md` context API).
2. **Masked view = bundle shape.** `GET /she/settings` emits exactly the
   masked shape of the export (§4.3: pass/ap_pass write-only, never echoed).
   The approved page already keys its "set — leave empty to keep"
   placeholders on `has_pass` and on `ap_pass` truthiness, so this is
   page-compatible.
3. **One keep-sentinel rule everywhere.** Import *and* PUT treat the export
   mask `••••` (and, for `net.pass`, the empty string) as "keep the stored
   value". The approved simulator did this for `kc_http.secret`/`net.pass`/
   `net.ap_pass` but would overwrite `tuya.key` with the mask on a
   round-trip; the firmware closes that gap (mask never wipes a secret).
4. **Unknown keys inside a section are skipped** (forward compatibility —
   `has_pass` etc. round-trip); unknown *sensor* keys are rejected, as the
   full contract demands.
5. **`mqtt:{enabled:true}` is FW-ST-01** in a PUT or bundle — §4.3 reserves
   it for milestone 2; a disabled section round-trips fine.
6. **rf / ir / rules are stored as schema-validated text.** The stores, view
   and bundle carry them verbatim; the M6/M7/M8 consumers parse them. This
   keeps M4 at its milestone scope (stores + export/import) without
   pre-building the rule engine.
7. **Import refusals name the section** — `"section net: net.mode must be
   ap, sta or eth_first"` — an operator-facing improvement over the sim's
   bare reason (the §5 contract allows `reason` to be this precise).
8. **Corrupt stores degrade, never lock out.** An unparsable `she_auth`
   store (or an unknown `she_auth_v1` schema) reseeds `admin/admin` with
   `must_change` set; a corrupt settings store falls back to that section's
   defaults, recorded in the boot report. Settings stores deliberately carry
   no last-known-good twin (that mechanism belongs to `func_cfg_v1`).
9. **FW-AU-06 mapping at the httpd layer:** the per-source refusal answers
   `429 {ok:false,error:"FW-AU-06",reason:"session limit reached"}`; the
   device-wide cap never refuses a login — it evicts the oldest idle session.
10. **Boot clears RAM state** (sessions, throttle, poll budgets) — reboot
    semantics; only the credential store survives.
11. **`read_str` contract = length EXCLUDING the NUL.** ESP-IDF
    `nvs_get_str()` reports its length *including* the terminator, so both
    target backends (`auth_nvs_read`, `st_nvs_read`) subtract it; without
    this every write-verify compared `req` against `strlen(text)` and failed
    on the target while the host fake (which returns `strlen`) passed. The
    host fake obeys the same contract.
12. **Per-section tokenization with 8-byte tokens.** `jtok_t` carries only
    `{off, len, type}` (8 B; numbers are re-parsed with `strtod` on demand),
    and the import bundle is scanned at the top level (brace/string-aware
    span walker), then each known section is copied into a
    `SHE_ST_SECTION_MAX` (3,088 B) scratch buffer and tokenized on its own
    against `SHE_ST_TOKENS_MAX` (1,280 tokens = 10,240 B). A whole-bundle
    token array was a single ~27 KB allocation (1152 × 24 B) that the
    device's ~12 KiB largest-block floor could not satisfy with MQTT/TLS up.
    The tokenizer distinguishes syntax (`-1`) from budget overflow (`-2`),
    and the reason names the offending section.
13. **Rollback re-emits the previous applied state.** On a mid-import
    write-verify failure the stores already written are rewritten from the
    old `S` via `emit_store` — no per-store backup buffers; a store that was
    never written is untouched. (v1 claimed this in the doc but had no such
    path; it is now battery-tested with a fault-injected write.)
14. **Caps sized for the approved page, not guessed.** `SHE_ST_RULES_MAX`
    3,072 B (16 minimal rules measure 2,061 B / 801 tokens → ~33% headroom
    and ~1,194 tokens at full cap, inside the 1,280 budget);
    `SHE_ST_EXPORT_MAX` 8,192 B (worst case = 8 sections at their caps =
    7,456 B + keys/schema). Callers (the httpd handlers) allocate the view
    buffer on the heap, never on the worker stack.
15. **Rule conditions/actions are fully validated.** Every condition type
    requires its operands (input/relay ch+state, sensor kind+op+value,
    timer exactly one of every_s/at, rf/ir code_id, network up) and every
    action type too (relay ch+on, delay s, rf/ir code_id); rf/ir code
    actions need type+ch+on. Half-filled rules cannot reach the M7 engine.
16. **Auth hardening in the same review pass:** `she_auth_boot` fails
    closed (`SHE_AUTH_STORE`) on a backend read error instead of reseeding
    over the operator's password; `she_auth_password` now takes
    `(src_addr, now_ms)` and shares the per-source throttle with login
    (too-short candidates are refused before throttle/hashing); throttle
    slot eviction prefers unlocked stale trackers, then the soonest lock
    expiry, so a locked-out source cannot be pushed out by fresh sources;
    the target HMAC primitive accepts any `data_len` (heap fallback above
    32 B, fail-closed zeroed MAC on OOM); NVS key names are single-sourced
    from `nvs_keys.h` on target (`SHE_NVS_KEYS_H` guard in
    `she_settings.h`, `SHE_NVS_NS_AUTH` fallback in `she_auth.c`; the
    parity JSON rules blob uses `SHE_NVS_KEY_ST_RULES` = `"she_rules"` to
    avoid aliasing the legacy `SHE_NVS_KEY_RULES` = `"rules"` binary blob
    consumed by `local_rules.c`). The
    PBKDF2 iteration count is stored per record; measure login wall-time on
    the target at M4 acceptance (10,000 iterations is the design default and
    runs on a 4 KiB httpd worker).

## 5. Memory shape (§6 budget check)

- Applied settings: one module global, `sizeof(she_settings_t)` = 5,480 B
  (host ABI; text sections bounded: rf/ir 768 B each, rules 3 KB) + boot
  report ~250 B. Against the §6 heap table this is DRAM, not the 44 KB
  heap pool; recorded here so the M5+ reviews see it.
- Import working set (single-shot heap, freed on every path): token array
  1280 × 8 B = 10,240 B (largest block, ~10 KiB, inside the 12 KiB floor)
  + section scratch 3,088 B + candidate copy 5,480 B + per-write verify
  buffer ≤ 3,089 B → peak ~21.9 KB. PUT/boot hold the same token array +
  scratch + candidate (~18.8 KB peak). The 4 KiB httpd workers never hold
  any of it on their stacks.
- Auth: session table 4 × ~104 B, throttle 4 × 32 B, credential text
  bounded at 400 B.
- Frames: 544 / 736 B host-ABI proxy (ceiling 1500) — the multi-KB class is
  structurally excluded because the working sets are heap blocks.

## 6. What the M4 branch still adds (needs the repository tree)

Ordered as commits on `feat/parity-m4-auth-settings`:

1. **Module + build + battery** — this slice's patch: new files, CMake
   sources + `SHE_AUTH_TARGET_NVS`/`SHE_SETTINGS_TARGET_NVS` defines, NVS
   key names, run.sh §9. CI runs the battery; size gate re-measured
   (§6 estimate: ~2 KB auth + ~3 KB settings code + the new page, see 4).
2. **Boot order** (main.c, after the config load): `she_auth_boot()` then
   `she_settings_boot()` with the profile handoff struct built from the
   resolved `she_board_desc_t` (relay/input counts, sensor bits, eth/rs485/
   rf/ir/rtc caps, profile key for the hostname seed). Both report
   degradations loudly like the config boot does.
3. **httpd handlers**, all behind `auth_gate()` (route classes per §4.10,
   battery-tested table):
   - `POST /she/login` → 200 `{ok,user,must_change}` + `Set-Cookie:
     she_session=<hex>; HttpOnly; SameSite=Strict` (+ `token` in the body is
     preview-only — do not emit), `401 FW-AU-01 {retry_after}` / `429
     FW-AU-02 {retry_after}` / `429 FW-AU-06`;
   - `GET /she/session` (public) `{logged_in,user,must_change}`;
   - `POST /she/logout` 200;
   - `POST /she/auth/password` — call
     `she_auth_password(&io, &cr, current, new_pass, src_addr, now_ms)`
     (the new `(src_addr, now_ms)` args drive the shared throttle);
     `200 / 403 FW-AU-04 / 422 FW-AU-05 / 429 FW-AU-02` — new cookie issued
     to the changing client (the core revokes all);
   - `GET /she/settings` / `PUT /she/settings/{store}` / export / import on
     the module API; the view/export buffer is a **heap** block of
     `SHE_ST_EXPORT_MAX` (8 KiB) held for the request only, never a worker
     stack buffer; statuses `200 / 404 FW-ST-02 / 422 FW-ST-01 /
     500 FW-ST-03`; `she_settings_get()` returns NULL before a successful
     boot — handlers must 503 rather than dereference;
   - `GET /she/system/info` `{fw, uptime_s, heap_free, time, time_src, ip,
     mode}`; `restart` (revoke sessions, ack, esp_restart); `factory`
     (config defaults + `she_settings_factory` + `she_auth_factory`,
     network to AP, sessions revoked); `sync-time {epoch}` →
     `she_settings_note_time(..., caps.rtc)`.
   - Non-idempotent session routes check `Origin`/`Referer` host (§4.2);
     `/sw_ctl.cgi`, `/she/diag/*`, `/she/ctrl` keep their existing paths.
4. **The page swap**: strip the simulator harness from the approved
   `SHE-ui-v3-kincony-full-preview.html` (measured 20,617 B gzip), embed it
   as the served page (same gzip pipeline as the M3 config page), and verify
   the login/forced-change/settings round-trips over HTTP against a bench
   board — the M4 acceptance test.

## 7. Verification performed here

- `gcc -O1 -std=gnu17 -Wall -Wextra -Werror` and `-O2 -funsigned-char`
  passes: 343/343 checks each (w64devkit gcc 16.2.0).
- PBKDF2 vector generated by python `hashlib.pbkdf2_hmac` (not typed from
  memory) and asserted against the module's own loop; SHA-256 checked
  against the FIPS vectors for `abc` and the empty string.
- Stack-frame ceiling 1500 B gate on both modules (§8c discipline): max
  736 B (`she_settings_import`) / 544 B (`she_auth_password`).
- Import atomicity verified at the NVS layer (store text byte-identical
  after a rejected bundle), plus the rollback path when a store write-verify
  fails mid-import (fault injected on `she_net`): the earlier-written `sys`
  store is restored byte-identical, `net` is never written, RAM is
  unchanged, and the same bundle applies once the fault clears.
- Bounds: 16-rule envelope round-trip (2,061 B), oversize rules refused,
  per-section token budget (1,300 numbers in 2,601 B) refused in PUT and in
  import (whole bundle rejected before any write), trailing data refused in
  PUT, 14 incomplete rule condition/action forms refused with their named
  reason, rf/ir code action shape enforced.
- Boot resilience: backend read error (`-2`) fails closed for auth
  (`SHE_AUTH_STORE`, store byte-identical) and keeps the default in RAM for
  settings without overwriting the store; corrupt settings store left as-is
  for inspection; absent stores seed defaults.
- No emoji, no Markdown artefacts, all strings ASCII except the mask
  sentinel `••••` (UTF-8 bytes, spelled `\xE2\x80\xA2` in the source so no
  toolchain surprises).

Reproduce locally (host):
`gcc -O1 -std=gnu17 -Wall -Wextra -Werror -I main -I host-verify -o test_auth_settings host-verify/test_auth_settings.c main/auth/she_auth.c main/settings/she_settings.c && ./test_auth_settings "$(python3 -c 'import hashlib;print(hashlib.pbkdf2_hmac("sha256",b"password",b"salt",1).hex())')"`
(the same commands are in `run.sh` §9 once this slice lands).
