# SHE V3 — Findings Register (90 findings, Production Readiness Review 2026-12-01)

Source: `SHE-V3-Production-Readiness-Review.pdf` (Z.ai audit engagement,
master `6c95ddf`, 2026-12-01). This file was created 2026-12-03 (round 4 of
the keep-going cadence) so the scoreboard is auditable in-repo instead of
living only in closeout READMEs.

**Effort rubric (from the review):** S ≤ 1 day · M = 2–5 days · L > 1 week,
for one focused developer. **Phases:** P0 before the deploy gate opens, P1
during the staging week, P2 before public traffic, P3 continuous hygiene.

**Status vocabulary:** `CLOSED` (closed on evidence — merged fix and, where
hardware was involved, bench/run proof), `PARTIAL` (part of the finding is
closed; the remainder is named), `OPEN`.

**Status sources:** per-wave closeouts (Waves 5–13) merged as PRs #10–#55;
bench transcripts in `docs/FIX-REPORT.md`; the Wave-13 closeout's
"remaining open" list (FW-07 remainder, MOB-02, MOB-04, FW-01, SEC-06,
QUA-02 tranches, P3 hygiene set). Wave 8–11 per-row evidence lives in that
closeout's README, which was not committed to the repo — rows closed there
are cited as `Wave 8–11 (PR #22)`.

**Scoreboard reconciliation (audited 2026-12-03 against the review PDF):**
the first cut of this register had 89 rows — **ADM-02** (Wave 9, `d55aaef`)
had been dropped, and **SEC-06** was mislabeled P1 (the review's phase
appendix puts its ENFORCE flip in P2). Both fixed; all **90** IDs from
`SHE-V3-Production-Readiness-Review.pdf` are now present with review-matching
phases. See the Count section for the corrected scoreboard. The remaining
reconciliation follow-up: RESOLVED 2026-12-16 — the two `CLOSED ⚠︎` rows
(SEC-01, SEC-02) now carry in-repo evidence (`InternalTokenWebTest`,
`TokenTypeEnforcementTest`), so the register no longer depends on the
uncommitted Wave 8–11 closeout README.

## Register

| ID | Sev | Area | Finding (abridged) | Phase | Effort | Status | Evidence / note |
|---|---|---|---|---|---|---|---|
| SEC-02 | Critical | Security | JWT type claim never enforced; refresh/access/impersonation interchangeable; revocation bypassed | P1 | S | CLOSED | Wave 8–11 (PR #22). In-repo evidence: `TokenTypeEnforcementTest` (refresh/claim tokens rejected as bearer credentials, missing type rejected, access + impersonation authenticate, blacklisted jti + missing jti rejected, refresh rejects access/impersonation/claim types) and `JwtServiceTest`. The earlier ⚠︎ (evidence lived only in the uncommitted Wave 8–11 closeout README) is cleared — the contract is now pinned in the repo and runs in CI on every PR |
| SEC-01 | High | Security | Unauthenticated /internal/** mints and revokes device certs | P0 | S | CLOSED | Wave 8–11 (PR #22); InternalTokenFilter (constant-time compare, fail-closed). In-repo evidence: `InternalTokenWebTest` — missing token → 401 AUTH_TOKEN_INVALID, wrong token → 401, correct token → 200, unset/blank configured token → 500 fail-closed, non-internal paths unaffected. The earlier ⚠︎ is cleared: the gate is pinned in the repo and runs in CI on every PR |
| ADM-01 | High | Console | Password-reset card accepts any email, shows token when echo on | P1 | S | CLOSED | Wave 5 backend echo gate (PR #10) + Wave 8–11 console UX |
| FW-01 | High | Firmware | Device key generated on workstation, plaintext NVS; ADR-014 says on-chip | P2 | L | PARTIAL | Round-2 pr66 (PR #66): CODE half of D4 done — on-chip P-256 keygen + CSR via UART0 factory console (factory_keygen.c, no key-export path), factory-csr-flow.py; mbedtls 3.5.2 API + vfs fixes applied during import. Closure needs factory-floor evidence: flash 1 unit -> factory-csr-flow STATUS COMPLETE -> V3-FACTORY-OPS §7.1 QC (tests 1-2, 9) |
| FW-02 | High | Firmware | No firmware CI/tests; toolchain unpinned; fresh clone can't build | P2 | M | CLOSED | Wave 8–11 toolchain work + `Firmware host checks` CI job (PR #55) |
| FW-03 | High | Firmware | Acknowledged heap leak degrades LAN/TLS after 35–50 min | P2 | M | CLOSED | Instrumentation (PRs #15/#16), 30-min flat curve + OTA-era health (PR #17, docs/FIX-REPORT.md) |
| INF-01 | High | Infra/CI | No CI for admin console, mobile, firmware | P1 | S | CLOSED | Admin + Mobile jobs (Wave 8–11); firmware host checks (PR #55) |
| INF-02 | High | Infra/CI | Stock infra/.env.example defeats the P0-5 RLS guard | P1 | S | CLOSED | PR #11 env-example hardening |
| INF-04 | High | Infra/CI | README quickstart cannot be followed on a fresh clone | P1 | S | CLOSED | Wave 8–11 (PR #22) |
| MOB-01 | High | Mobile | Release builds debug-signed and unoptimised | P2 | S | CLOSED | Wave 8–11 (PR #22) |
| MOB-02 | High | Mobile | LAN discovery sends device PoP with TLS verification disabled | P2 | M | CLOSED | PR #59 (2026-12-03): `board_cert_pins.dart` — SHA-256 DER cert pin per host, TOFU grandfather, known-board re-key, ephemeral sweep probes pinned only after node_id proof; 14-case policy battery in CI Mobile job |
| MOB-03 | High | Mobile | Wi-Fi passphrase/PoP logged to logcat in release; speech transcripts logged | P2 | S | CLOSED | PR #13 (`79c9867` RobiSpeech behind BuildConfig.DEBUG) + Wave 8–11 |
| MOB-04 | High | Mobile | Phone speech goes to cloud recognizer; privacy spec says on-device | P2 | M | CLOSED | D3 decided 2026-12-03: hybrid voice — on-device default, opt-in cloud for hold-to-talk only, never continuous (`docs/DECISIONS-2026-12-03.md`); closes as a product decision |
| MOB-05 | High | Mobile | iOS not shippable: no permission strings, no Podfile | P2 | S | CLOSED | Wave 8–11 (PR #22) |
| QUA-01 | High | Backend | Scheduled jobs unsafe on the declared two-instance deployment | P2 | M | CLOSED | Wave 8–11 (PR #22) |
| QUA-02 | High | Backend | Critical services lack behavioural tests; no repository/RLS tests | P2 | L | CLOSED | Tranche 1 (PR #34), CI ratchet for firmware harness (PR #55). Tranche 2 (2026-12-16): `HomeServiceImplTest` (10 cases — tenant stamping + OWNER membership on create, fail-closed quota before any write, cross-tenant refusal, tenant-admin read without membership, GUEST read vs ADMIN rename floor, non-member refusal, last-owner invariant, OWNER-grant escalation guard, role whitelist, paused-home room refusal); `NodeClaimServiceTest` (11 cases — enforcement-point order, quota denial before lookup, foreign-tenant claim token, non-claim token type, MAC-taken conflict, tenant/home stamping, soft-delete revival, MAC validation, blank token, membership fallback, no-home VALIDATION_FAILED); `TenantScopedRepositoryTest` (5 cases on H2 — homes/memberships tenant scoping, soft-delete and revocation filters) + `AuditLogRepositoryIT` (4 cases on real Postgres via Testcontainers — filter/export tenant scoping and window, PDPP Art. 17 anonymisation). 30 new tests; suite 261 → 291, 0 failures |
| SEC-06 | Medium | Security | Entitlements shadow-only, fail open; payment completion unaudited | P2 | S | CLOSED | ENFORCE graduated by product decision 2026-12-04 (the owner directed that every feature resolve per the customer's paid plan): all seven enforcement points now default `enforce` (`ent.check.*.mode` in application.yml; per-point rollback stays an env var — seconds, no deploy), the payment-completion audit row landed earlier with QUA-11 (PR #22 lineage), and the fail-open mode-parsing hole the finding named was already closed (unknown mode refuses to boot the point). Plan visibility so customers can see what they are on: `GET /api/v3/me/entitlements` now carries a `plan` block (id/tier/name/source/status/periodEnd/prices/effectiveTier — the engine's subscription-status matrix mirrored, so an expired paid plan reports `effectiveTier: FREE`), and the mobile app surfaces it (Settings plan card + advisory gates with the upsell sheet on scene-create, device claim, member invite, energy and voice premium toggles — the app has no home-creation flow; homes.max_homes is backend-enforced). Contract pinned by `EntitlementGuardTest` (mode parsing, fail-closed, both denial shapes, advisory-lock requirement, clamp semantics), `EnergyEnforceWebTest` (end-to-end 403 `ENTITLEMENT_LOCKED` through controller → guard → error envelope, and the history-days clamp), `EntitlementMeWebTest` (wire shapes incl. backward-compatible `data` list). Shadow observability retained: `/api/admin/entitlements/shadow-report` + `ENT_CHECK_<POINT>_MODE=shadow` for diff-rate diagnosis |
| ADM-02 | Medium | Console | No role-based navigation, no identity in the shell, no shell logout | P2 | M | CLOSED | Wave 9 (`d55aaef`): role-aware sidebar nav, identity + Logout in the shell (`admin-web/lib/components/sidebar.tsx` header cites ADM-02) |
| ADM-03 | Medium | Console | Refresh cookie JS-readable, not Secure, 30 days | P2 | S | CLOSED | Wave 8–11 (PR #22) |
| ADM-04 | Medium | Console | Open redirect via ?redirect= | P1 | S | CLOSED | Wave 8–11 (PR #22) |
| ADM-05 | Medium | Console | Impersonation lifecycle untracked; curl hint prints proxy path | P2 | S | CLOSED | Wave 9 (`d55aaef`) |
| ADM-06 | Medium | Console | Feature-flag toggle: no confirm, swallows errors | P2 | S | CLOSED | Wave 9 (`d55aaef`) |
| ADM-07 | Medium | Console | Missing confirmations/reasons for suspend, cancel, OTA approve, quarantine | P2 | S | CLOSED | Wave 9 (`d55aaef`) |
| ADM-08 | Medium | Console | No pagination; audit log lacks filters and actor/target columns | P2 | M | CLOSED | Wave 8–11 (PR #22) |
| ADM-09 | Medium | Console | No console Dockerfile/CI; nginx limits static; no CSP | P2 | M | CLOSED | Wave 8–11 (PR #22) |
| ADM-10 | Medium | Console | No lint config, no typecheck, zero tests | P1 | S | CLOSED | PR #18 (lint, rules to error) + CI lint/typecheck/vitest |
| FW-04 | Medium | Firmware | OTA robustness gaps around the signature path | P2 | S | CLOSED | PR #52 (strict payload validation) + bench battery 44/44 + real OTA (PR #54 evidence) |
| FW-05 | Medium | Firmware | relay_test cycles every load, leaves all relays OFF | P2 | S | CLOSED | Wave 8–11 (PR #22) |
| FW-06 | Medium | Firmware | Relay/scene/rule/schedule state mutated from multiple tasks unlocked | P2 | M | CLOSED | PR #13 (`b9d07f7` mutex) + 48-toggle bench proof (PR #17) |
| FW-07 | Medium | Firmware | PoP in retained config; no LAN brute-force throttle; weak defaults | P2 | M | CLOSED | PoP persistence confirmed by decision D1 (ADR-015, 2026-12-03). Per-source 401 backoff: `auth_backoff.c` (pure C99) + gate wired into all 15 PoP sites in local_ctrl/local_ext; 9-case host battery + dual-stack peer-key regression in CI (`Firmware host checks`, production code extracted VERBATIM); real 5.1.4 build green. Device bench on board `10061cae5328` exposed the IPv4-mapped-IPv6 peer-key bug; after fix the FULL 6-CHECK BENCH PASSED on hardware (429 retry_after 29/30 then 59/60; correct PoP cannot skip lock; 200 after expiry). Corrected image flashed via USB with NVS preserved; OTA health cause (duplicate 7.9 KB config publish) fixed and TERMINAL OTA SUCCESS captured at +510 s (`pre-f01-203-gbd3d77c-dirty`) with one config publish and ~40 KB heap through the 300 s health window; bench repeated 6/6 on the OTA-committed image |
| FW-08 | Medium | Firmware | Broker hijack via unauthenticated LAN discovery persisted to NVS | P2 | M | PARTIAL | TLS gate landed (PRs #52/#53). The rogue-host session is now an executable checklist — `docs/bench/FW08-ROGUE-HOST-BENCH-CARD.md` (healthy rogue host rejected, wrong-SAN certificate rejected, real backend still adopted, no-gate path refuses). Remaining: run it once on the bench and attach the serial log |
| FW-09 | Medium | Firmware | Remote factory_reset and reboot lack a confirmation step | P2 | S | CLOSED | Wave 11 (two-step reboot/factory_reset); firmware live via OTA 2026-12-03 |
| INF-03 | Medium | Infra/CI | EMQX_KEY_PASSWORD missing from .env.example | P1 | S | CLOSED | Wave 8–11 (PR #22) |
| INF-05 | Medium | Infra/CI | V3-DEVELOPER-SETUP.md describes a different repository | P1 | M | CLOSED | Wave 8–11 (PR #22) |
| INF-06 | Medium | Infra/CI | Ops runbook deploy/rollback describe a topology that was never real | P1 | S | CLOSED | Wave 2b rewrite + runbook corrections (v2 runbook, Dec 1) |
| INF-07 | Medium | Infra/CI | Staging acceptance runbook unversioned; nightly chaos job unscheduled | P1 | S | CLOSED | Wave 8–11 (PR #22) |
| INF-08 | Medium | Infra/CI | Actions tag-pinned not SHA-pinned; shellcheck no checksum | P2 | S | CLOSED | Wave 9 (`19b6b57`) + dependabot.yml (dynamic pinning PRs since) |
| INF-09 | Medium | Infra/CI | Deploy job failure modes (cancel-in-progress, permissions, split versions) | P1 | M | CLOSED | INF-09 fix in ci.yml (concurrency, rollback steps) — Wave 8–11 |
| INF-10 | Medium | Infra/CI | CA scripts prod guard unreachable; backup contradicts offline intent | P2 | M | CLOSED | Wave 12 (PR #34) |
| INF-11 | Medium | Infra/CI | Compose binds all ports on all interfaces; default creds; MinIO root | P2 | M | CLOSED | Wave 9 127.0.0.1 binds; EMQX containers recreated on new compose 2026-12-02 |
| INF-12 | Medium | Infra/CI | 19/58 env vars undocumented; staging migration creds have no default | P0 | S | CLOSED | Wave 12 closeout; full env manifest re-verified against application.yml in STAGING-DEPLOY-KIT (Round 3) |
| INF-14 | Medium | Infra/CI | Spec drift: API paths and eleven undocumented error codes | P2 | M | CLOSED | Wave 8–11; V3-ERROR-CODES §14 curated to 0 undocumented (PR #14) |
| MOB-06 | Medium | Mobile | Device PoPs stored in plaintext Hive; 'encrypted cache' claim false | P2 | S | CLOSED | Wave 8–11 (PR #22) |
| MOB-07 | Medium | Mobile | Logout does not clear PoPs, queued commands, board registry | P2 | S | CLOSED | PR #12 (`39da1b3` SecureStorage.clearSession) |
| MOB-08 | Medium | Mobile | No env/flavour mechanism; dev cleartext URL is the release default | P2 | S | CLOSED | Wave 8–11 (PR #22) |
| MOB-09 | Medium | Mobile | No global error handling or crash reporting | P2 | S | CLOSED | Wave 8–11 (PR #22) |
| MOB-10 | Medium | Mobile | firebase_messaging declared, never used; push not implemented | P2 | S | CLOSED | Wave 8–11 (PR #22) |
| MOB-11 | Medium | Mobile | Local-store sync client unauthenticated, swallows 401s | P2 | S | CLOSED | Wave 8–11 (PR #22) |
| MOB-12 | Medium | Mobile | Tests cover only voice NLU and payments; security paths untested | P2 | M | CLOSED | Wave 8–11 (PR #22) |
| QUA-03 | Medium | Backend | OTA events for unknown MACs may broadcast to every WebSocket tenant | P1 | S | CLOSED | Wave 8–11 (PR #22) |
| QUA-04 | Medium | Backend | Error contract drift: 29 undocumented codes, 400 vs 422, catch-all 500s | P2 | M | CLOSED | PR #13 (`78aaa38` 422 alignment) + §14 curation (PR #14) |
| QUA-05 | Medium | Backend | Blocking MQTT/HTTP calls inside request threads and transactions | P2 | M | CLOSED | Wave 8–11 (PR #22) |
| QUA-06 | Medium | Backend | Single long transaction around sweeps with per-item catch | P2 | M | CLOSED | Wave 8–11 (PR #22) |
| QUA-07 | Medium | Backend | MQTT ingest robustness gaps | P1 | M | CLOSED | Wave 8–11 (PR #22) |
| QUA-08 | Medium | Backend | WebSocket sends not thread-safe | P1 | S | CLOSED | Wave 8–11 (PR #22) |
| QUA-09 | Medium | Backend | Insecure defaults reach staging and prod; dead settings | P1 | S | CLOSED | Wave 8–11 (PR #22) |
| QUA-10 | Medium | Backend | Destructive migration V28 without guards; referenced runner missing | P2 | S | CLOSED | Wave 9 (`d55aaef` V28 guards); local dev DB checksum repaired 2026-12-03 |
| QUA-11 | Medium | Backend | Payment path: no audit row; retry loads all tenant payments | P2 | S | CLOSED | Wave 8–11 (PR #22) |
| SEC-03 | Medium | Security | Password reset/disable don't revoke sessions; reset-token use non-atomic | P1 | S | CLOSED | Wave 8–11 (PR #22) |
| SEC-04 | Medium | Security | PLATFORM_ADMIN bypasses RLS in user management incl. SUPER_ADMIN | P2 | M | CLOSED | Wave 8–11 (PR #22) |
| SEC-05 | Medium | Security | KEK bound but never used; TOTP secrets plaintext | P2 | M | CLOSED | Wave 8–11 (PR #22) |
| SEC-07 | Medium | Security | Actuator exposure: loggers/metrics reachable by any authenticated user | P1 | S | CLOSED | Wave 8–11 (PR #22) |
| SEC-08 | Medium | Security | Audit coverage/integrity gaps in privileged paths | P2 | M | CLOSED | Wave 8–11 (PR #22) |
| SEC-09 | Medium | Security | Login throttling keyed on spoofable X-Forwarded-For; lockout inconsistent | P1 | S | CLOSED | Wave 8–11 (PR #22) |
| SEC-15 | Medium | Security | Unsupported Spring Boot line; no SCA in CI | P2 | M | CLOSED | PR #33 Boot 3.5.16 + dependabot maven/npm ecosystems + registry triage |
| SEC-11 | Low | Security | MQTT ACL does not verify tenant/home topic segments | P2 | M | CLOSED | Wave 9 (`d55aaef`) |
| SEC-10 | Low | Security | Insecure credential defaults in base yml; non-constant-time internal compare | P1 | S | CLOSED | Wave 8–11 (PR #22) |
| SEC-12 | Low | Security | Payment webhook hardening gaps | P2 | S | CLOSED | Wave 8–11 (PR #22) |
| SEC-13 | Low | Security | OAuth account linking ignores email_verified | P2 | S | CLOSED | Wave 8–11 (PR #22) |
| SEC-14 | Low | Security | Error and log leakage | P2 | S | CLOSED | Wave 8–11 (PR #22) |
| ADM-11 | Low | Console | Middleware gate is cookie-presence only | P3 | S | CLOSED | Sprint-3 pr60 (PR #60): middleware gate validates the refresh JWT (shape/claim/exp/Ed25519 via session-gate.ts, 20 tests) instead of cookie presence |
| ADM-12 | Low | Console | Accessibility basics missing on forms and modals | P3 | M | CLOSED | Sprint-3 pr60 (PR #60): login form labels + Modal dialog semantics. Closed 2026-12-16: every remaining form surface associated (`htmlFor`/`id` pairs across tenants, tenant branding, settings profile + password reset + MFA confirm, users role modal, billing mark-paid, OTA batch form, device revoke/quarantine reasons, API-key modal, audit-log and energy filter selects, range/rollout inputs) and a static ratchet (`admin-web/scripts/a11y-check.mjs`, wired into the CI admin-web job) fails the build when a control loses its accessible-name source — a manual screen-reader pass cannot regress silently again |
| ADM-13 | Low | Console | href built from API data | P3 | S | CLOSED | Sprint-3 pr60 (PR #60): lib/safe-url.ts sanitizes API-sourced hrefs (5 tests) |
| ADM-14 | Low | Console | Hardcoded localhost fallbacks and dead code | P3 | S | CLOSED | Sprint-3 pr60 (PR #60): localhost fallbacks + dead exports removed |
| ADM-15 | Info | Console | Raw backend errors displayed; dashboard reads public actuator health | P3 | S | CLOSED | Sprint-3 pr60 (PR #60): error normalization + health via authenticated channel |
| FW-10 | Low | Firmware | Wi-Fi event loop blocked; reconnect cap never resets | P3 | S | PARTIAL | Sprint-3 pr61 (PR #61): backoff deferred out of the event loop + retry cap resets on association. The soak is now an executable checklist — `docs/bench/FW10-11-SOAK-CARD.md` Part A (console responsive during backoff, cap resets on association, 5/5 reconnect cycles). Remaining: one 24 h run with the serial log attached |
| FW-11 | Low | Firmware | Small leaks and NULL-log sites | P3 | S | PARTIAL | Sprint-3 pr61 (PR #61): LWT-topic leak, topic-builder OOM and NULL-log sites fixed. The soak is now an executable checklist — `docs/bench/FW10-11-SOAK-CARD.md` Parts B/C (heap drift < 5% over 24 h, no OOM lines, one-status-one-config after a broker restart). Remaining: one 24 h run with the heap table attached |
| FW-12 | Low | Firmware | Stray artifacts and ignore-rule traps | P3 | S | CLOSED | Sprint-3 pr61 (PR #61): serial captures untracked, ignore rules fixed |
| FW-13 | Info | Firmware | Documentation and code drift | P3 | S | CLOSED | Sprint-3 pr61 (PR #61): firmware README + V3-FIRMWARE aligned with master |
| INF-13 | Medium | Infra/CI | ~35 bench/diagnostic dumps tracked; machine-specific files at root | P3 | S | CLOSED | Sprint-3 pr61 (PR #61): ~30 dumps untracked and git-ignored (files stay on disk) |
| INF-15 | Low | Infra/CI | Lock manifest and phase sign-offs are stale | P3 | S | CLOSED | Sprint-3 pr62 (PR #62): LOCK-MANIFEST rows amended for PRs #55/#56/#57, ADR drift surfaced |
| INF-16 | Low | Infra/CI | Shell posture and wrong-host hazards | P3 | S | CLOSED | Sprint-3 pr61 (PR #61): shell posture shellcheck-clean, smoke-test targets parameterized |
| MOB-13 | Low | Mobile | i18n framework exists but UI ~93% hardcoded English | P3 | M | PARTIAL | Round-2 pr64 (PR #64): all screens wired to AppLocalizations, 807-key en+am ARB pair; `am` is an English scaffold pending native-Amharic review (Phase-4 gate) — that review is the named remainder |
| MOB-14 | Low | Mobile | Static credentials handled loosely | P3 | S | CLOSED | Round-2 pr64 (PR #64): 26 debugPrint sites -> debug-gated appLogger.d; no ad-hoc logging in release; credential audit clean |
| MOB-15 | Info | Mobile | Code hotspots: 2095-line dashboard, 267 untyped maps, 99 swallow-alls | P3 | L | CLOSED | Final-set pr68 (PR #68): dashboard 2116 → 513 lines (screen + 7 widget modules); raw Map<String,dynamic> 273 → 147, every read path typed; swallow-alls 117 → 0 (appLogger or explicit justification). Reported-not-fixed follow-ups: offline_automations.flushPending has no retry cap; active_home probe loop silent on systemic failure |
| QUA-12 | Low | Backend | Layering drift: five controllers inject repositories; role guard in controller | P3 | M | CLOSED | Round-2 pr65 (PR #65): controllers take services/DTOs only (AdminDeviceService etc.); role guards in Spring Security |
| QUA-13 | Low | Backend | Hand-built response maps and a 16-dependency service | P3 | M | CLOSED | Round-2 pr65 (PR #65): MqttSubscriberService split into catalog/monitoring/ota/local-mirror ingest services; maps -> DTOs wire-identical |
| QUA-14 | Low | Backend | 17 TODOs (some security-relevant), unused imports, split test config | P3 | S | CLOSED | Sprint-3 pr62 (PR #62): 17 TODOs triaged (5 security fixes), unused imports dropped, unified test config |
| QUA-15 | Info | Backend | @Scheduled scattered across five types incl. a controller; unbounded map | P3 | S | CLOSED | Sprint-3 pr62 (PR #62): @Scheduled consolidated, maps bounded, CRL verify-only service |
| SEC-16 | Info | Security | Configuration and comments that do not match behaviour | P3 | S | CLOSED | Sprint-3 pr62 (PR #62): config/comments aligned, dead keys dropped, bcrypt-cost wired |

### 2026-12-15 re-review (post PR #95/#96)

Two new findings from the production-readiness re-review of master `c082223`.
They are tracked outside the original 90-row register above (which was audited
against a different review); same format for continuity.

| ID | Severity | Area | Finding | Phase | Effort | Status | Resolution |
|---|---|---|---|---|---|---|---|
| ADM-16 | Critical | Console | PR #95's nonce CSP blanks every console page: the middleware builds a per-request nonce, but statically prerendered routes ship scripts with `nonce=undefined`, so `script-src 'nonce-…' 'strict-dynamic'` blocks the whole bundle — `/login` renders no form (verified headless: 14 CSP violations, 0 scripts loaded) | P0 | S | FIXED (PR #97, merged e679184) | `export const dynamic = 'force-dynamic'` in the root layout (`admin-web/app/layout.tsx`); verified against `next build && next start`: 0 violations, 14/14 scripts carry the header nonce, form hydrated. Guarded in CI by a production build + `admin-web/scripts/csp-nonce-smoke.mjs` (fails on the pre-fix build, passes on the fix) |
| INF-17 | High | Infra/CI | Console had no reproducible deployment path: the spec's `docker build` referenced a Dockerfile that did not exist, compose defined no admin-web/nginx frontend service, and the CI deploy job ships only the backend jar | P1 | S | FIXED (PR #97, merged e679184) | `admin-web/Dockerfile` (multi-stage, non-root, HEALTHCHECK on `/login`) + `admin-web` compose service reaching the host-run backend via `she-backend:host-gateway` (same mechanism as EMQX) + runbook step 4 (build, health-check, nonce verification) + `V3-ADMIN-WEB-APP.md` §6 deploy claims corrected to match reality |
| MOB-16 | Medium | Mobile | Latent: `SecureStorage.clearSession()` deletes while iterating `readAll()`'s key set — on any platform whose `readAll` returns a live map the session wipe aborts with ConcurrentModificationError mid-way (caught by the new logout regression test's in-memory platform) | P1 | S | FIXED (PR #98, merged 9679c5b) | Iterate `values.keys.toList()` (a copy) in `secure_storage.dart`; new `mobile/test/auth_logout_session_test.dart` drives the real AuthService through login → logout → second login with the in-memory secure storage + temp Hive, asserting the server-side revocation carries the REAL refresh token, storage/queue wipe, Remember-me survival, epoch bumps and exact HTTP traffic |


## Count

- **CLOSED:** 86 · **PARTIAL:** 4 (FW-08, FW-10, FW-11, FW-01 — all four
  await device/bench evidence, not code) · **OPEN:** 0.
  Rows: 90, matching the review's P0=2 / P1=20 / P2=48 / P3=20 split.
- Closed-or-partial scoreboard: **90/90** (86 fully closed, 4 partial with
  hardware evidence pending). **No OPEN findings remain.**
- 2026-12-16 closures: SEC-01 + SEC-02 (in-repo regression tests replaced the
  uncommitted-closeout evidence), QUA-02 (tranche 2 — 30 behavioural tests
  across HomeServiceImpl, the device-claim path and the tenant-scoped
  repositories), ADM-12 (all form surfaces associated + a CI accessibility
  ratchet).
- 2026-12-03 closures: MOB-04 (decision D3), FW-07 (per-source 401 backoff,
  PR #58), MOB-02 (device-cert pinning, PR #59), then the sprint-3 patch
  series (PRs #60/#61/#62): ADM-11/13/14/15 + FW-12/13 + INF-13/15/16 +
  QUA-14/15 + SEC-16 CLOSED; ADM-12 + FW-10/11 PARTIAL (device soak or
  remaining surface named in each row); then the round-2 patch series
  (PRs #64/#65/#66): MOB-14 + QUA-12 + QUA-13 CLOSED, MOB-13 + FW-01
  PARTIAL (named remainders in each row); then the final-set pr68
  (PR #68): MOB-15 CLOSED.
- Round-2 patches provenance: applied from the `SHE-V3-round2-patches`
  package (built on master `f0773e0`); pr64/pr65 applied with two
  both-intents conflict resolutions against the merged pr62 (QUA-15 map
  bound re-applied in MqttCatalogIngestService; CRL check moved into
  AdminDeviceService); pr66's mbedtls/vfs drift fixed against the real
  5.1.4 toolchain (details in the PR #66 description); pr67's register
  diff reworked by hand against the audited register.
- Sprint-3 patches provenance: applied verbatim from the
  `SHE-V3-sprint3-patches` package (developed against master `0a96952`).
  Its pr58 (FW-07) and pr59 (MOB-02) were SUPERSEDED by this repo's PRs
  #58/#59 (different implementations of the same findings, both landed and
  verified first); pr63's register diff was reworked by hand against the
  audited 90-row register. The package's FW-07 device-bench idea was
  adopted as `scripts/fw07-lan-backoff-bench.py`, recalibrated to the
  PR-#58 policy (limit 5/60 s, lock 30 s×2^burst, 429 body retry_after).
- Remaining open: **none** — SEC-06 closed 2026-12-04 by product decision
  (the owner directed enforcement on; every feature now resolves per the
  customer's paid plan). All other findings are CLOSED or PARTIAL with
  device-side evidence pending on the PARTIAL rows: FW-08 bench, FW-01
  factory-floor run, FW-10/11 device soak, ADM-12 remaining surfaces,
  MOB-13 native-Amharic review, QUA-02 tranches. FW-07's full 6-check
  escalation bench passed on hardware (twice — after USB recovery and again
  after the OTA), and the duplicate MQTT config-publish fix passed a terminal
  OTA health check.
  MOB-15 reported-not-fixed follow-ups (flushPending retry cap, active_home
  systemic-failure surfacing) are tracked in the row.
- Post-closure follow-ups (not register rows): keep an eye on
  `/api/admin/entitlements/shadow-report` after the ENFORCE default ships —
  any surprise 403s can be diagnosed by running the affected point in
  `shadow` for a window (env var, seconds, no deploy) before returning it to
  `enforce`.
