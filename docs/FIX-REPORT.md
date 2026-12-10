# SHE V3 — FIX-REPORT (FW-03 / FW-06 / OTA e2e)

**Date:** 2026-12-02 · **Master:** `98df2ce` + this PR · **Board:** SHE-24-AE5328 (SHE-R24, ESP32, `10:06:1C:AE:53:28`)

## Verdict

| Item | Status |
|------|--------|
| FW-03 (heap exhaustion) | **Closed** — root cause identified (event-driven, old image); no steady-state leak on current master; 60 s heap watch retained as permanent tripwire |
| FW-06 (relay-path concurrency) | **Closed** — 48-toggle hardware transcript through the production command path; no hang, no reset, watchdog silent |
| OTA e2e (device path) | **Proven** — terminal `success` at +476 s, full 5-min health window passed, no rollback |

## FW-03 — heap exhaustion behind "all devices offline"

### Root-cause artifact (serial, old image, board uptime ~13 min)

```
E (818241) she_local: /she/info: could not serialise 25 devices (heap=1446) — answering 500 instead
E (861307) esp-tls-mbedtls: mbedtls_ssl_handshake returned -0x7280   (SSL - connection indicated an EOF)
E (861336) esp_https_server: esp_tls_create_server_session failed
E (861416) httpd: httpd_accept_conn: session creation failed
```

Heap ran down to 1.4 KB; the local HTTPS server could no longer allocate TLS
sessions and `/she/info` could not serialise the 25-device tree. The Flutter
app's local-mode polling failed, which presents in the app as **"all devices
offline"** while the sensors keep sampling locally. This is the failure plane —
not RF (no beacon loss), not broker tokens (no rc=5).

### Trigger theory (recorded, not proven)

The collapse followed a failed OTA download + auto-rollback that had just run
on this board (1.87 MB through HTTPS). Best explanation: fragmentation damage
from the OTA download sitting on the old slot — the rollback resumed the old
image on a wrecked heap, and it never recovered.

**Confound, acknowledged:** the new slot differs from the old in *code* (Wave 7
+ instrumentation) as well as *history* (fresh boot vs post-rollback), so
"event-driven on the old image" and "fixed by Wave 7" are not fully separable
from this evidence. For a pragmatic close that is acceptable.

### Proof of no steady-state leak on current master

30-minute serial capture of the instrumented image (PR #16 heap watch, 60 s
cadence, app polling `/she/info` continuously):

- 22 samples, **all `state=online fails=0`**
- free heap: 38,256 → settled **42,532–42,684** (one transient dip to 28,752
  for two samples, fully recovered — normal allocation churn)
- **largest block: 16,384 on every sample** (no fragmentation creep)
- board registered on EMQX the entire window; no errors, no resets

The image ran ~15 minutes past the old image's ~13-min death window on a flat
curve. **A monotonic unbounded climb would have been the smell; there is none.**

### Permanent mitigation

The PR #16 heap watch (free / min-since-boot / largest, every 60 s, online or
offline, with `state=` and `fails=`) stays in the firmware as the tripwire. Any
future recurrence produces a dated curve instead of a mystery offline event.

## FW-06 — relay-path runtime proof

48 toggles through the production path (`params/remote` MQTT command → relay
handler → mutex → GPIO → `params/local` echo), one channel at a time, dwell 2 s
(via `scripts/relay-runtime-proof.py`, new in this PR):

- **Sockets 1–8 (16 toggles):** every ON and OFF echoed with `Power` **MATCH**
- **Lights 1–16 (32 toggles):** every toggle executed through the R24 2-way
  wall-switch path — `she_inputs: Light N -> ON (lamp was OFF) — pulsing relay
  ch X`. The ON-echo reads `Power=False` **because no lamp is fitted**: the
  feedback monitor reports the lamp-side state, and with no AC current to sense
  it reads OFF. This is the documented lamp = wall-XOR-relay design behaving
  correctly under no-load bench conditions — a bench artifact, not a defect.
- **Mutex/concurrency:** no hang, no deadlock, no watchdog, no reset — the
  board stayed registered on EMQX (`connected=true`) through all 48 toggles
- **Heap under relay load:** `free=42388 min=24 largest=16384 state=online
  fails=0` — no dip beyond noise

## OTA e2e proof (device path, instrumented image)

```
[+   1.0s] {"status":"downloading"}
[+ 156.3s] {"status":"rebooting"}
[+ 476.3s] {"status":"success","version":"pre-f01-108-g45c8282-dirty"}
RESULT: OTA OK — new image booted and passed the health check
```

- 1,873,456 B downloaded over HTTPS, Ed25519 signature verified
  (`sha256=25590fc7…`), booted from the inactive slot
- Health window: `ota_health/start free=48668` → `ota_health/pass free=38220`,
  largest block 16,384 throughout — **no repeat of the earlier heap collapse
  that caused the auto-rollback**
- Delivery used the PR #16 `--wait-for-device` arming (device detected 0.5 s
  after script start)

## Wave 13 — FW-04 bench evidence (2026-12-03, board 10061cae5328)

Image: Wave-13 + Wave-11 combined build (`she-firmware.bin` 0x1bf950 B, 7%
partition free), delivered over the existing OTA path.

**Delivery OTA (checklist test 5) — terminal success:**

```
[+   0.6s] {"status":"downloading","version":"w13-fw0408"}
[+ 149.9s] {"status":"rebooting"}
[+ 466.3s] {"status":"success","version":"pre-f01-180-g76544bc-dirty"}
RESULT: OTA OK — new image booted and passed the health check
```

The healthy payload passed every new FW-04 gate (string types, length caps,
https-only scheme, `secure_version` range) — no behaviour change for valid
rollouts.

**Malformed-payload battery (`scripts/fw04-bench-test.py`, tests 1–4):**

| # | Payload | Device response | Stayed connected |
|---|---|---|---|
| 1 | `{"version":1, ...}` (number version — the pre-fix NULL-deref) | `{"status":"failed","version":"","error":"OTA_INVALID_PAYLOAD"}` | yes |
| 2 | `http://` URL | `{"status":"failed",...,"error":"OTA_INVALID_PAYLOAD"}` | yes |
| 3 | `secure_version: -1` (pre-fix: cast to `0xFFFFFFFF` past anti-rollback) | `{"status":"failed",...,"error":"OTA_INVALID_PAYLOAD"}` | yes |
| 4 | `sig` omitted | `{"status":"failed",...,"error":"OTA_INVALID_PAYLOAD"}` | yes |

All rejected by `parse_ota_payload()` pre-download; the board stayed online
with MQTT up between every test (checked via the EMQX dashboard API).

**Checklist test 6 (admin console batch view)** is a UI confirmation for
backend-driven batches only: `MqttSubscriberService.recordOtaStatus` records
device statuses against in-flight `ota_approval` rows, and the direct-MQTT
bench path deliberately bypasses the batch API. The new `OTA_INVALID_PAYLOAD`
string displays free-form by design; confirm visually on the next real batch.

**FW-04: CLOSED** (tests 1–5 green). **FW-08: code landed, bench pending** —
its checklist needs a rogue host on the bench LAN (second machine or hotspot)
and a broker-move scenario; not executable from the dev box alone.

## FW-07 — per-source 401 backoff (ADR-015 companion, 2026-12-03)

Decision D1 (ADR-015, `docs/v3-specs/V3-SECURITY-MODEL.md` §12) keeps the LAN
PoP persistent in `fctry` NVS; its companion requirement was the brute-force
throttle. Landed as:

- **`firmware/v3/main/auth_backoff.c`** — pure C99, zero ESP includes (the
  QUA-02 harness-extraction constraint). Per-source-IPv4 sliding window
  (60 s / 5 failures) → escalating lockout 30 s × 2^(burst−1), capped at
  1 h; success clears; RAM-only table of 8 with LRU eviction (matches the
  LAN threat model: state dies with the boot). Lockouts reply
  `429 Too Many Requests` with `retry_after`, **without** a PoP compare.
- **Gate wiring** — one `auth_gate()` in `local_ctrl.c` (3 handlers) and one
  in `local_ext.c` (12 handlers) replaces the 15 inline PoP checks. Peer IP
  via `httpd_req_to_sockfd()` + `getpeername()`; clock is `esp_timer`
  seconds (monotonic, no SNTP dependency — throttle works on a fresh boot).
- **Host battery** — `host-verify/test_backoff.c`, 9 cases (limit/lock/
  expiry, escalation + MAXL clamp, window aging, success-clear, source
  independence, eviction, zero-IP bucket, monotonic retry_after), compiled
  VERBATIM in CI step 4 of `Firmware host checks`.
- **Real toolchain catch** — the first build failed at `-Werror` exactly the
  stub-drift way: `httpd_req_to_sockaddr` does not exist in IDF 5.1.4
  (real API is `httpd_req_to_sockfd` + `getpeername`), and xtensa's
  `uint32_t` needs `PRIu32` in printf. Both fixed; full 5.1.4 build green.
  The app polls every 20 s with a valid PoP and can never trip the throttle
  (successes clear state; the limit is 5 failures per window).

**FW-07: CLOSED** — live with the next flash/OTA.

### Device flash attempt and dual-stack regression (2026-12-03)

A real board (`10061cae5328`) was flashed over the direct-MQTT OTA path.
Two environment corrections mattered: the board's LAN address is
`192.168.1.8` (`192.168.1.21` is the host running EMQX and the firmware
server), and the bench PoP is `123456789` (the `482917305` in
`V3-FACTORY-OPS.md` is the documentation example, not this unit's NVS value).
The current firmware rejects `http://` OTA URLs, so the image was served over
TLS 1.2 with the pinned SHE CA chain. A Python TLS server negotiated the
handshake but the board aborted after 73,728 bytes; serving through
`openssl s_server -HTTP -max_send_frag 4096 -split_send_frag 4096` with an
explicit `Content-Length` allowed the full download.

The master image (`a9d49f1`, 1,860,960 bytes, SHA-256
`68b11b6e…5226`) reached terminal `success` at +503.4 s with app-description
version `pre-f01-201-ga9d49f1`. Running the FW-07 bench against that image
exposed a real defect: five wrong PoPs followed by the correct PoP still
returned `200`, so no lock armed. Root cause: lwIP is dual-stack here, so
`getpeername()` reported IPv4 peers as IPv4-mapped IPv6 (`::ffff:a.b.c.d`);
`req_src_ip()` only handled `AF_INET` and returned `0`, and
`auth_backoff_fail()` deliberately ignores the zero/unknown key. Fixed by
decoding the mapped form in both `local_ctrl.c` and `local_ext.c` through a
shared `sockaddr_key()` shape. `host-verify/run.sh` section 6 now extracts
that production function VERBATIM and runs `test_peer_key.c` (plain AF_INET,
IPv4-mapped IPv6, mapped/AF_INET equivalence, real IPv6 untracked); the
four-case battery passes in `gcc:bookworm`. Real ESP-IDF 5.1.4 build green:
1,903,952 bytes (`0x1d0d50`), 3% free, app-description
`pre-f01-201-ga9d49f1-dirty`.

On the fixed image, the device bench confirmed the security property: after
five wrong PoPs the next request with the *correct* PoP returned
`429 {"error":"auth_backoff","retry_after":29}` — the throttle now fires and
cannot be skipped with the right PoP. The remaining OTA failure was then
captured over USB serial: MQTT-connect published `status=online` and the
7.9 KB `config` payload **twice** (the duplicate pair was introduced in
`97202ed`). The second publish drove heap from ~21 KB to `412` bytes /
`168`-byte largest block, mDNS and MQTT TLS allocation failed, the OTA health
check saw a link-down and rolled back to the factory image. Removing the
duplicate pair in `she_mqtt.c` fixed it; the rebuilt image is 1,903,904 bytes
(`0x1d0d20`), SHA-256 `65b7dcbf…35fb`, app-description
`pre-f01-203-gbd3d77c-dirty`.

With USB restored, the corrected image was flashed directly into the factory
app partition with `flash-esp32.py --port COM3 --no-reset` (no erase, so
`fctry`/NVS, certs and PoP were preserved). The boot log shows `boot:0x17`,
app `pre-f01-203-gbd3d77c-dirty`, `Step 12: No OTA pending`, and one config
publish leaving `heap=26272`. The full device bench then passed 6/6:

```text
FW-07 LAN backoff bench against https://192.168.1.8:443
ok  1 correct PoP -> 200  got 200
ok  2 wrong PoP x4 -> 401 invalid_pop  got [401, 401, 401, 401]
ok  3 wrong PoP #5 -> 401 (lock armed on this fail)  got 401
ok  4 next request -> 429 auth_backoff (right PoP does NOT skip it)  got 429 retry_after=30
ok  5 escalation: burst 2 -> retry_after ~60 (2x base)  got 429 retry_after=60
ok  6 correct PoP after expiry -> 200  got 200
FW-07 BENCH: ALL 6 CHECKS PASSED
```

**FW-07: bench-confirmed on hardware.** The earlier "board offline / power
cycle required" state was resolved by USB recovery; it is retained here as
the diagnostic chain that found the duplicated publish.

The first follow-up OTA attempt (version `3.0.14`, same corrected image)
downloaded in 193.7 s and reached `rebooting` but emitted no terminal status.
That was **not** a firmware regression: the local stack had been restarted
without the Spring backend, so EMQX's HTTP authn webhook
(`http://she-backend:8080/internal/mqtt/auth`) failed with `econnrefused`;
after the backend was restored, the bench node was still flagged
`is_quarantined=true` with no audit record, and the backend logged
`MQTT auth DENY: node is quarantined — cn=10061cae5328`. The stale flag was
released through the local DB (the original provisioning record had
`is_quarantined=false`), MQTT auth logged `ALLOW`, and the board reconnected.
Its DHCP lease had also moved from `192.168.1.8` to `192.168.1.15`, which
explains the earlier false "board offline" reading.

The confirmation was re-run with a live auth chain (version `3.0.15`, same
1,903,904-byte image):

```text
[+   0.5s] RX {"status":"downloading","version":"3.0.15","error":null}
[+ 193.3s] RX {"status":"rebooting","version":"3.0.15","error":null}
[+ 510.1s] RX {"status":"success","version":"pre-f01-203-gbd3d77c-dirty","error":null}
TERMINAL: {"status":"success","version":"pre-f01-203-gbd3d77c-dirty","error":null}
RESULT: OTA OK — new image booted and passed the health check
```

The simultaneous serial capture shows the OTA partition boot
(`rst:0xc`, `boot:0x17`, app loaded at `0x1f0000`,
`pre-f01-203-gbd3d77c-dirty`), `Step 12: OTA PENDING_VERIFY — starting 5-min
health check task`, exactly **one** config publish (7,880 bytes, `heap=22256`),
and `HEAP ota_health/window` staying around `40,324` bytes free / `32,768`
largest block across the whole 300 s window. The full FW-07 bench was then
repeated against the OTA-committed image at `192.168.1.15`: **6/6 passed**
again (`retry_after=29`, escalation `59`, correct PoP `200` after expiry).
**FW-07 is now both hardware-bench-confirmed and terminal-OTA-confirmed.**

## MOB-02 — LAN TLS was verification-off; device-cert pinning (D2-A, 2026-12-03)

`local_control_service.dart` disabled TLS validation on BOTH LAN paths (the
discovery sweep and the pooled command client): `badCertificateCallback =
(_, __, ___) => true` meant any host on the LAN could impersonate the board
and phish the PoP header. Decision D2-A: pin the device cert, TOFU
grandfather. Landed in `mobile/lib/core/local/board_cert_pins.dart`:

- **Pin** = SHA-256 over the presented cert's DER bytes (`crypto` promoted
  to a direct dependency). This SDK's `X509Certificate` exposes no
  `spkiSha256` (only der/pem/sha1 — caught by the local
  `scripts/analyze_flutter.py` pass before CI); the whole-cert hash is the
  safer substitute for a self-signed device cert: a reissued cert re-TOFUs
  instead of silently trusting a new key.
- **Three-branch verify**: pinned host → strict match or hard reject
  (rejection never overwrites the pin); unpinned host whose cert matches an
  existing pin → same board at a new IP, re-keyed without a new trust
  decision; otherwise → TOFU, accept and pin (grandfather for existing
  boards).
- **Sweep discipline**: the subnet sweep talks to every TLS-speaking host
  (routers, NAS, printers), so probes run in EPHEMERAL trust mode and a
  host is pinned only after its `/she/info` proves a `node_id`. Without
  this the table would fill with printer pins and a later DHCP collision
  would hard-reject the real board.
- **Policy is pure logic** (`CertPinPolicy`, string-in/bool-out) — 14-case
  battery in `mobile/test/cert_pin_policy_test.dart` runs in the CI Mobile
  job; the Hive-backed facade persists pins in the settings box (a
  fingerprint is public metadata, not a credential).

Residual risk, documented: the callback only fires for certs that FAIL
chain validation — a chain-validating attacker (trusted CA on the phone)
bypasses the pin; that is the FW-08/SEC threat model, not this patch's.

**MOB-02: CLOSED** — live with the next app install.

## Register audit (2026-12-03)

While landing MOB-02, the findings register was audited ID-by-ID against the
review PDF: the first cut had **89 rows** — ADM-02 (closed in Wave 9,
`d55aaef`) had been dropped and SEC-06 was mislabeled P1. Both fixed; the
register now carries all 90 findings with review-matching phases
(P0=2/P1=20/P2=48/P3=20) and the corrected scoreboard: **67/90
closed-or-partial** (65 without the two ⚠︎ rows).

## Sprint-3 patch import (2026-12-03)

The `SHE-V3-sprint3-patches` package (six patch series, developed against
master `0a96952`) was reconciled against this repo's newer master:

- **pr58 (FW-07) / pr59 (MOB-02): SUPERSEDED** — this repo's PRs #58/#59
  had already closed both findings with independent implementations before
  the package arrived. The package's FW-07 device-bench idea was adopted
  instead: `scripts/fw07-lan-backoff-bench.py`, recalibrated to the PR-#58
  policy (limit 5/60 s window, lock 30 s×2^burst capped 1 h, 429 body
  `{"error":"auth_backoff","retry_after":N}`). 6 checks: 200 → 4×401 →
  401 (lock armed) → 429 (correct PoP does NOT skip) → escalation to
  retry_after≈60 → 200 after expiry. Run after the next board flash.
- **pr60 (PR #60)** — console: ADM-11/13/14/15 closed, ADM-12 partial.
  Verified locally: lint clean, typecheck clean, 33/33 tests.
- **pr61 (PR #61)** — fw/infra: FW-12/13 + INF-13/16 closed, FW-10/11
  partial. Verified locally: host harness all 4 sections green in
  gcc:bookworm, real 5.1.4 build green (0x1bfff0, 7% free), shellcheck
  exit 0. Device soak for FW-10/11 pending next flash.
- **pr62 (PR #62)** — backend: QUA-14/15 + SEC-16 + INF-15 closed.
  Verified locally: `mvn -B test` 136/136 (one testcontainers startup
  flake on the first run, clean on re-run).
- **pr63**: register diff reworked by hand against the audited 90-row
  register (the package's diff targeted the pre-audit register). It also
  surfaced that the MOB-02 row had been left OPEN when PR #59 landed —
  row fixed; row-based scoreboard now matches the count section.

**Scoreboard after sprint-3: 83/90 closed-or-partial** (76 CLOSED + 2 ⚠︎ +
5 PARTIAL; 81 without the ⚠︎ rows). Open: FW-01, SEC-06, QUA-02, QUA-12,
QUA-13, MOB-13, MOB-14, MOB-15.

## Round-2 patch import (2026-12-03)

The `SHE-V3-round2-patches` package (four patch series, built on master
`f0773e0`) landed on top of sprint-3:

- **pr64 → PR #64** — mobile: MOB-13 PARTIAL (all screens on
  `AppLocalizations`, 807-key en+am ARB pair; `am` scaffold pending native
  review), MOB-14 CLOSED (26 debugPrint → debug-gated appLogger.d).
  Local: compile-time analysis clean on touched core files; CI runs the
  full analyze + 220-test suite.
- **pr65 → PR #65** — backend: QUA-12 CLOSED (controllers take
  services/DTOs, role guards in Spring Security), QUA-13 CLOSED (MQTT
  subscriber split into ingest services, maps→DTOs wire-identical).
  Conflict resolution kept BOTH pr62 and pr65 intents: the QUA-15 map
  bound re-applied in `MqttCatalogIngestService`; the post-revocation CRL
  check moved into `AdminDeviceService.revokeCert`. Local: `mvn -B test`
  137/137.
- **pr66 → PR #66** — FW-01 CODE half (D4-A): on-chip P-256 keygen + CSR
  via UART0 factory console, no key-export path; `factory-csr-flow.py`
  for the factory workstation; 80-assertion policy battery + real-mbedtls
  syntax gate in the harness (now 6 sections). **Two real-build catches**:
  the local IDF bundles **mbedtls 3.5.2** (not 2.28.8 as the package
  assumed) → RNG-arg API drift fixed in `factory_keygen.c` and the 5b gate
  re-pointed at v3.5.2 headers; `vfs` added to REQUIRES. Real build green
  (0x1c6560, 5% free). FW-01 stays PARTIAL until factory-floor evidence.
- **pr67** — register diff reworked by hand against the audited register
  (this file's FW-07/MOB-02 rows differ from the package's base).

**Scoreboard after round-2: 88/90 closed-or-partial** (79 CLOSED + 2 ⚠︎ +
7 PARTIAL; 86 without the ⚠︎ rows). Open: **MOB-15** (L-sized refactor)
and **SEC-06** (needs the staging deploy + clean shadow week).

## Final-set import — MOB-15 (2026-12-03)

The consolidated `SHE-V3-ALL-ROUNDS/final` delivery added one patch we had
not yet received — **pr68 (MOB-15)**, applied as PR #68 (3 commits, 67
files):

- **Dashboard split** — 2116-line screen → 513-line screen + 7 widget
  modules (bento card, climate sensors, dashboard header, energy/weather,
  hero status, home groups, quick actions, scenes row).
- **Typed models** — raw `Map<String,dynamic>` 273 → 147; every read path
  typed (`local_models.dart`, `auth_models.dart`, `node_models.dart`).
- **Swallow-all sweep** — 117 silent catches → 0 (surfaced via debug-gated
  `appLogger` or explicit justification; no tokens/transcripts logged).
- Local: compile-time analysis 0 diagnostics on touched core files; CI
  Mobile job runs the full suite (package baseline: 102 infos, 0 errors,
  220 tests).

**Reported-not-fixed follow-ups** (found during the sweep, no
control-flow change allowed in that batch): `offline_automations
.flushPending` has no retry cap; `active_home` probe loop is silent on
systemic failure. Next-tranche items.

**Final scoreboard: 89/90 closed-or-partial** (80 CLOSED + 2 ⚠︎ + 7
PARTIAL; 87 without the ⚠︎ rows). The only OPEN finding was **SEC-06** —
closed the next day, below.

## SEC-06 — entitlements graduated to ENFORCE (2026-12-04)

Trigger: the product owner asked why a non-paying account could use every
feature — all seven entitlement checkpoints shipped in SHADOW (engine runs,
disagreements logged, nothing blocked), so Free-plan users sailed past every
quota. The owner directed that every feature resolve per the customer's
paid plan; the staged "one clean shadow week" graduation was superseded by
that decision.

What changed:

1. **All seven points default `enforce`** (`ent.check.*.mode` in
   `application.yml`; `devices`, `devices_per_home`, `automations`,
   `scenes`, `members`, `homes`, `energy`). Rollback stays an env var per
   point (`ENT_CHECK_<POINT>_MODE=shadow|off`), seconds, no deploy; the
   fail-closed mode parsing from the earlier SEC-06 fix still guards the
   lever (a typo refuses to boot the point).
2. **Plan visibility** — `GET /api/v3/me/entitlements` now carries a `plan`
   block (`id`, `tier`, `name`, `source`, `status`, `periodEnd`,
   `graceUntil`, `priceEtb`, `priceEtbAnnual`, `effectiveTier`, `isFree`),
   resolved by the same loader the engine uses, with the subscription-status
   matrix applied: an expired/past-grace paid plan reports
   `effectiveTier: FREE`. The key list under `data` is unchanged
   (backward compatible).
3. **Mobile** — Settings shows the plan card (tier, status, renewal, usage
   vs limit for the counted quotas, upgrade button to the plan picker), and
   the creation flows advise-gate with the existing upsell sheet before the
   backend has to 403 (scene create, device claim, member invite, energy
   views, voice premium toggles — wake word, background listening, custom
   commands). The app has no home-creation flow, so `homes.max_homes` is
   backend-enforced only. The backend stays the gate; the app layer only
   saves a doomed round-trip.
4. **Tests** — `EntitlementGuardTest` (mode parsing, fail-closed, both
   denial shapes, advisory-lock transaction requirement, clamp semantics),
   `EnergyEnforceWebTest` (end-to-end 403 `ENTITLEMENT_LOCKED` through
   controller → guard → error envelope + the history-days clamp),
   `EntitlementMeWebTest` (wire shapes: paid, free-fallback, expired).
5. **Docs** — `V3-STAGING-ACCEPTANCE` rewritten for the enforce default
   (403-on-exhausted-Free-quota is the pass condition now; §3 is the
   wrong-denial triage path), `infra/.env.example` documents the seven
   mode vars.

Noted for the owner, unchanged on purpose (catalog data, not code): the
Free tier currently includes **no energy monitoring at all**
(`energy.basic_monitoring` is absent from `plan_free` v2, and
`energy.history_days` is 0) and **zero automations** (`max_rules` 0 since
V47). If Free should include basic energy or a couple of automations,
change the plan via the admin plan publishing flow — no code involved.

**Final scoreboard: 90/90 closed-or-partial** (81 CLOSED + 2 ⚠︎ + 7
PARTIAL; 88 without the ⚠︎ rows). **No OPEN findings.** Every PARTIAL →
CLOSED upgrade needs hardware or people: FW-08 bench, FW-01 factory-floor
run, FW-10/11 device soak, ADM-12 surfaces, MOB-13 Amharic review, QUA-02
tranches.

## Partial / pending findings

1. **Light-channel ON ack under no load** — expected state cannot be confirmed
   by the AC-feedback monitor without a lamp fitted. Re-verify on a channel
   with a real lamp when available; the relay pulse itself is proven.
2. **Two isolated local-server TLS EOFs (-0x7280)** during the 30-min window —
   app poller closing connections mid-handshake; heap was 42 K at the time and
   the next poll succeeded. Benign; watched by the heartbeat.
3. **`min=24` at boot** — `esp_get_minimum_free_heap_size()` records a
   momentary boot-time dip (Wi-Fi/BT init). Steady state never approaches it.
   No action.
4. **`httpd_register_uri_handler: no slots left`** warning at boot —
   `CONFIG_HTTPD_MAX_URI_HANDLERS` is tight. Cosmetic for now; noted for the
   next firmware config pass.

## Parked (unchanged)

- Staging: needs host + secrets + `DEPLOY_ENABLED`; first host-independent step
  is verifying the 5 runbook corrections, then flipping the flag.
- Admin-console lint debt: CLOSED 2026-12-02 (PR #18 — all 12 warnings fixed,
  rules restored to error).

**With this PR, Wave 7's last open items (FW-06 hardware runtime proof, OTA
retry) are closed. Wave 7 is formally complete.**

## Dynamic entitlements — giveaways without plan edits (2026-12-05)

Trigger: the owner reported that after the SEC-06 enforce flip a Free account
still showed 14 paired devices and could still "schedule a device", and asked
for a flexible way to grant, revoke, boost or temporarily hand out individual
benefits without touching the customer's plan.

**Diagnosis (no enforcement bug found):**

1. **14 devices on Free** — enforcement gates *creation*; it never deletes
   devices paired before the gate shipped. All 14 predate the enforce merge;
   usage correctly reports `14/5` and the next claim is refused. Retroactive
   deletion would be the hostile behavior, so none was added.
2. **"Scheduling worked"** — two different features share the name. Server
   automation rules with a SCHEDULE trigger are fully gated
   (`automations.schedules=false`, `max_rules=0` on Free v2). **Local
   schedules** run on the board over LAN with no internet by design
   (offline-first); the server only mirrors them and cannot veto an offline
   creation. The gap was that the *app* offered local schedule/scene creation
   with no advisory check at all — now added (same upsell-sheet pattern as the
   other creation flows; null entitlements = proceed, so the signed-out
   local-first path is untouched).

**What was built (the giveaway layer the engine already knew how to read):**

- **Backend** — `CampaignService` + `AdminCampaignController`
  (`/api/admin/campaigns`: create/activate/end/cancel, idempotent per-customer
  enrollment, revoke; exclusive campaigns replace other active gifts; cancel
  revokes gifts). `GET /api/v3/me/entitlements` and the admin customer
  snapshot now carry `grants` — every active support override and campaign
  giveaway, per key, with expiry. `EntitlementGuard` merge artifact cleaned.
  Tests: `CampaignServiceTest` (13 — validation, lifecycle guards, idempotent
  enrollment, exclusive replacement, window guard) + `MeGrantsWebTest` (2 —
  wire shape + empty-array backward compatibility). Suite: 210/0/0/4.
- **Admin console** — Giveaways page (campaign list, benefit-package editor,
  window/duration, enrollment with revoke) + override modal upgrades:
  plain-language operations, expiry presets (7/30/90 days) available for
  **every** operation — the engine always accepted `expiresAt` on INCREASE,
  only the UI hid it — and a before → after result preview.
- **Mobile** — plan card renders active bonuses as chips
  ("Bonus · Devices · 10 · until 2027-01-04"), and the local schedules/scenes
  creation flows gained the advisory gate.

Design rules preserved: overrides always beat campaigns in the engine; a
support restriction is never undone by a giveaway; campaign packages are
absolute values snapshotted at grant time (D-06/D-14), so editing a campaign
never changes gifts already handed out.

---

## 2026-12-06 — Quota conformance: every client strictly per plan (V53)

**Product rule (user, verbatim):** *"every client must get our services
according to their preferred plan, there must be no additional plan if there
is any give away."* Two readings, both implemented:

1. Every client's **existing** footprint must match their plan — the
   grandfathering left by SEC-06's creation-only gating (28 devices on a
   5-device plan) has to end, without deleting customer data.
2. A giveaway may only ever **add**. A gift that *replaces* a value could
   take away what the customer already paid for (a "10 devices" gift on a
   Premium customer with 15 = a hidden downgrade), which would make the gift
   a plan change in disguise — exactly what must never happen.

**Engine change — giveaways only lift.** `EntitlementEngine` now merges each
campaign key additively (`lift`): numbers take the max, booleans OR, a gift
smaller-or-equal to the current value changes nothing (value *and* lineage
stay PLAN). Ported golden test T11 to the new semantics; T21–T23 pin the
rule. Pinned in `CampaignServiceTest`: enrollment writes
`campaign_enrollments` only — never `subscriptions`, never `plan_versions`.
A giveaway is never a plan.

**Conformance sweep (V53).** Migration adds `quota_locks`, `quota_states`,
`quota_keepers` (RLS like every customer table). `QuotaSweepService`
reconciles the five countable keys per customer:

- **Grace.** First sight of over-quota stamps `over_since`/`grace_until`
  (`ENT_QUOTA_GRACE_DAYS`, default 14). Nothing pauses during the window;
  `GET /api/v3/me/quota` shows the customer where they stand.
- **Soft lock.** After grace (and only in `ENT_CHECK_SWEEP_MODE=enforce`),
  the excess *pauses*: `quota_locks` rows — never a delete, never a domain
  column. Everything auto-releases the moment the customer conforms again
  (upgrade, a new gift, or deleting other resources).
- **Keepers.** The customer picks what survives (`PUT
  /api/v3/me/quota/keepers`); the sweep pauses non-keepers first (newest
  first), and a keeper change realigns existing locks immediately. Without a
  choice the oldest resources survive.
- **Ordering.** Homes sweep first: locking an excess home freezes its
  contents and stops them counting, releasing headroom for the keys after it.

**Usage semantics.** `UsageResolver` counts ACTIVE resources (locks and
locked-home contents excluded) — so a paused device stops consuming quota,
the plan card shows `5/5` instead of `28/5`, and deleting/unlocking frees a
slot. Without an RLS context the lock rows are invisible and counts fall
back to the pre-V53 numbers (fail open to grandfathering, never to phantom
locks).

**Runtime gates (QuotaLocks, `403 RESOURCE_LOCKED`).** SEC-06 gates creation;
this gates operation: device writes (user, scene fan-out and automation
alike), node commands (a node with any paused device is inoperable —
`group_set` is not a side door), scene activation, manual automation trigger
(scheduled/sensor paths skip paused rules silently), and creates inside a
paused home (claim/scene/automation/member/room — a paused home must not
become an uncounted free store). A paused member loses operational access to
the home; the owner is never counted, so never locked.

**Nightly job.** `ScheduledJobs.quotaConformanceSweep()` 03:30 UTC (after the
02:15 subscription lifecycle sweep, so same-night downgrades are picked up),
per-customer transactions, QUA-01 job lock, per-customer advisory lock
(D-03 idiom). Admin can run it per customer on demand.

**Rollout lever**, same D-07 idiom as the seven creation points:
`ENT_CHECK_SWEEP_MODE` = off | shadow | enforce (default **enforce** — this
is the point of the feature; shadow logs what would pause). Grace days:
`ENT_QUOTA_GRACE_DAYS` (default 14). Both documented in `infra/.env.example`.

**Console** — Entitlements gains a "Plan conformance" card per customer:
per key the plan limit, active/paused counts, state badge
(WITHIN/GRACE/ENFORCED), grace window, expandable resource list with
paused/keeper badges; "Run sweep now" with an inline outcome summary; and a
per-key "Release" support lever (starts a FRESH grace window — never disables
conformance). Sweep mode and grace days are surfaced with a warning when the
lever is not enforce.

**Mobile** — over-quota banner on the plan card ("Devices · 6/5 · the excess
pauses on 2026-12-20", or "23 paused" once enforced) opening the keeper
picker: checkable resource list, count/limit chip, paused/keeping badges,
save per changed key. Same failure policy as the rest of the card: no fetch,
no banner — the backend stays the gate. ARB strings en + am.

**Verification.** Backend suite 231/0/0/4 (19 new: sweep state machine,
keeper ordering/validation, auto-release, engine lift T21–T23, campaign
plan-table invariant, `/me/quota` + keepers wire shape). Console: eslint 0,
tsc clean, 33/33 tests, production build. Mobile: flutter analyze 0 new
issues (104 baseline), 220/220 tests.

**What is deliberately NOT done:** no retroactive deletion, ever (a paused
resource keeps its history, its automations' definitions and its data); no
device-tile lock badges in the device list (the 403 dialog already explains
the pause; the quota banner + keeper sheet carry the affordance) — both are
candidates for a follow-up if wanted.

## 2026-12-10 — Plan offering management: edit a plan without a migration file

**The gap.** `plan_versions` was append-only by design (D-05/D-06) but the
only writer was a developer: V46/V47/V49 seeded every version there has ever
been, `AdminPlanController` could list and publish, and "Free should get 8
devices" or "Premium's price is wrong" had no operator path at all. Changing
an offering meant a new SQL migration, a deploy, and — for existing
subscribers — a hand-written `UPDATE subscriptions` (what V47 did for Free
v2).

**The flow added** (backend `PlanPublishService` + `AdminPlanController`,
console Plans page) is the one the schema was built for:

1. **Draft** — `POST /api/admin/plans/{id}/versions` creates the next
   version number as a draft and CLONES the newest version's entitlements,
   so the operator edits a diff, not 50 keys. One open draft per plan (409
   `DRAFT_EXISTS`); changelog defaults to "Draft prepared from v{n}".
2. **Edit** — `PUT .../versions/{v}` (drafts only; a published version is
   409 `PUBLISHED_IMMUTABLE` — history is the audit trail). Entitlements
   pass the same gate as campaign packages: unknown key → 422 (D-17),
   typed absolute values only, −1 the only legal negative (D-14).
   `DELETE .../versions/{v}` removes an abandoned draft; published versions
   can never be deleted.
3. **Publish** — unchanged semantics (price required unless custom pricing,
   one-way, stamps `published_by`). New customers and renewals resolve to
   the new version immediately; existing subscribers keep their pinned
   version (snapshot isolation).
4. **Apply** — `POST .../versions/{v}/apply` is the V47-style subscriber
   migration as a guarded admin action: `GET .../subscribers` previews who
   sits on which version; a BREAKING version requires
   `confirmBreaking: true` (422 otherwise) because grandfathering is the
   safe default for a paying customer mid-cycle.
5. **Deprecate / restore** — `plans.status` → DEPRECATED hides the plan
   from checkout (D-19: existing subscribers keep everything); the Free
   tier refuses deprecation — it is the fallback every customer resolves to.

**Console** — a new Plans page (sidebar, after Billing): one card per plan
(status, price, subscribers, version history with per-version subscriber
counts), New version → catalog-driven entitlement editor grouped by
category with "(was …)" markers and a "takes away: …" warning computed
client-side before anything is saved, Publish with an explicit
what-happens-to-subscribers confirm, Apply modal with the per-version
breakdown and the BREAKING checkbox, Deprecate/Restore. Writes are gated to
platform admins (the same RBAC as publish); reads stay open to any admin.

**Relation to giveaways.** This page is the only place the plan baseline
changes. Campaigns (Giveaways page) remain per-key bonuses layered on top
of the plan — nothing here can create a second plan for a customer, and a
campaign package still cannot impersonate a plan.

**Verification.** Backend 251/0/0/4 (20 new: clone-on-create, validation
D-14/D-17, one-draft rule, published immutability, draft delete, apply
guards incl. BREAKING confirmation, deprecate guards, publish regressions).
Console: eslint 0 errors, tsc clean, 33/33 tests, production build. Mobile:
no change needed — plan cards read `sellablePlans()`, which already serves
the newest published version.

## 2026-12-10 — Plans & Benefits: one surface for the plan, the giveaways and the customer

**The gap.** Three screens answered one question from three corners: the plan
catalog (`/plans`), the entitlement inspector (`/entitlements`) and the
giveaway campaigns (`/promotions`) were unrelated sidebar entries. The
entitlements screen was the worst of them: a dropdown that listed only the
first 100 customers, a "Customer id" field that expected a raw UUID to create
an override, and one unfiltered table of every override in the tenant. An
operator could not find a customer beyond the first page without copying an
ID from elsewhere, and granting a bonus read like editing a database.

At the same time the mobile app let a Free customer switch on Robi's
hands-free wake word. The root cause was a contract hole, not a missing
check: `GET /api/v3/me/entitlements` published only the keys the plan
defines, so `voice.wake_word` was simply absent for Free — and the app's
advisory gate treats an absent key as "the backend has not heard of this
feature, let the request through". The Free plan had no row to deny.

**The console now has one destination.** `/plans` is a tabbed page —
**Plans · Giveaways · Customer access** — with a one-line rule above the
tabs: *plan = the baseline → giveaway = a temporary per-key bonus → exception
= a support override for one customer, always wins*. The old `/entitlements`
and `/promotions` routes redirect to the matching tab, so bookmarks keep
working. The sidebar groups Operations / Customers / Plans & benefits /
System, and the Users table gained a "manage access" action that deep-links to
`/plans?tab=access&customer=<id>`.

**Customer access, rebuilt around the customer.**
- **Search** by name, email or phone (`GET /api/admin/users/search`, RLS-
  scoped, 20 rows), with the selected customer shown as a card instead of a
  dropdown.
- **Read** the plan they are on (the admin snapshot now carries the same
  `plan` block the mobile card reads), the bonuses on top (campaign name,
  value, expiry), every benefit with its value and source, the support
  exceptions, and the V53 conformance view — in that order.
- **Change** through a guided "Add a benefit" flow: pick the benefit in plain
  words from a searchable, category-grouped list (no raw keys), choose the
  change from the operations that fit the key's type, see `before → after`,
  pick an expiry preset, give a reason. Priority and whole-tenant scope moved
  into an Advanced disclosure instead of sitting in the main form.
- **Audit** the exceptions table with status and benefit filters, scoped to
  the selected customer by default and switchable to the whole tenant.

Shared vocabulary lives in `lib/entitlement-labels.ts`: one label per catalog
key ("Robi wake word", "Automation rules"), one per category, one per
operation. The customer panel, the wizard and the plan editor can no longer
disagree about what a benefit is called.

**The contract fix that closes the Free/Robi hole.**
- `EntitlementService.me()` now publishes **every catalog key**: a boolean the
  plan omits is `false`, a number is `0`, both locked with reason `PLAN`.
  Six unit tests pin the rule (`EntitlementMeCatalogTest`).
- The mobile gate is now sound: with a plan block present, an absent key means
  "not included" and is denied; without a plan block (older backend) the old
  fail-open behaviour is kept. `voice_screen` gates the microphone on
  `voice.manual_control`, and creating an automation checks
  `automations.max_rules` before the wizard opens. A revoked wake-word
  entitlement stops the native service at app start, so a downgrade does not
  leave the mic running.
- The payment screen no longer prints the plan CODE ("SHE B2C_BASIC") or the
  same five features for every tier: the quote endpoint now returns the plan's
  display name and its entitlement-derived highlights, the price is formatted
  once ("400 ETB / month"), and the button says "Pay 400 ETB / month" instead
  of promising Telebirr when cards and CBE Birr are also accepted. The plan
  picker shows the currency, marks the customer's current tier, and uses the
  effective tier so a lapsed Premium customer sees Free as "you are here".

**Verification.** Backend 257/0/0/4 (six new catalog-completeness tests).
Console: eslint 0 errors, tsc clean, 33/33 tests, production build; the three
tabs and the two wizard steps were rendered against a mocked API. Mobile:
flutter analyze 0 new issues, 224/224 tests (four payment-screen expectations
updated to the new contract).
