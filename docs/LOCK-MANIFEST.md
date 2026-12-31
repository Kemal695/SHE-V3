# SHE V3 — Documentation Lock Manifest

**Status:** LOCKED
**Lock date:** 2025-Q1
**Locked by:** Lead Engineer
**Authority:** `CANONICAL-DECISIONS.md` (single source of truth; supersedes all other docs on conflict)

This manifest certifies that **all V3 documentation and ADRs are reviewed, complete, and locked**. Per V3-ROADMAP §2 (Phase 0 — Foundation, weeks 1–4), this is a required Phase 0 exit criterion. No V3 doc may be modified after lock; future changes must go through a new ADR.

---

## 1. V3 documentation set (45 files)

All files live under `docs/v3-specs/` (copied into the repo for self-containment).
Every file header carries `**Status:** Locked`.

| # | File | Purpose | Status |
|---|---|---|---|
| 1 | `V3-README.md` | Top-level navigation, status legend, what's new in finalization | Locked |
| 2 | `V3-OVERVIEW.md` | Platform vision, tech stack, team allocation, open-question resolutions | Locked |
| 3 | `CANONICAL-DECISIONS.md` | Single source of truth for P0/P1/P2 issue resolutions | Locked |
| 4 | `V3-ROADMAP.md` | 52-week phased delivery plan (Phases 0–5) | Locked |
| 5 | `V3-ARCHITECTURE.md` | System diagram, component overview, data flows, production infra | Locked |
| 6 | `V3-DEVICE-MODEL.md` | RainMaker hierarchy (Node/Device/Service/Param/Attr) | Locked |
| 7 | `V3-DATABASE-DESIGN.md` | Schema (V1–V28), RLS policies, hypertables, indexes | Locked |
| 8 | `V3-API-SPECIFICATION.md` | REST + WebSocket + Internal endpoint catalog | Locked |
| 9 | `V3-MQTT-STANDARDS.md` | Topic namespace `she/{tenant}/{home}/{room}/{mac}/{direction}`, QoS, ACL | Locked |
| 10 | `V3-SECURITY-MODEL.md` | JWT (EdDSA), 10-role RBAC, X.509, Secure Boot v2, threat model. Amended (D1, 2026-12-03, PR #57): added §12 “ADR-015 — LAN PoP stays persistent in `fctry` NVS” — the brute-force risk is closed by the per-source 401 backoff (FW-07 half 2), not by an ephemeral PoP; decision text in `docs/DECISIONS-2026-12-03.md` | Locked |
| 11 | `V3-CONFIGURATION.md` | Env var catalog, step-ca setup, secret generation, rotation schedule | Locked |
| 12 | `V3-HARDWARE.md` | Custom ESP32 relay controller (SHE-R4/R8/R16), BOM, schematic | Locked |
| 13 | `V3-FIRMWARE.md` | ESP-IDF firmware: RainMaker hierarchy, FreeRTOS tasks, OTA, voice | Locked |
| 14 | `V3-FACTORY-OPS.md` | Factory flashing workflow, cert generation, QC, packaging | Locked |
| 15 | `V3-MOBILE-APP.md` | Flutter app: dark-mode Bento UI, BLE provisioning, offline cache | Locked |
| 16 | `V3-ADMIN-PLATFORM.md` | Platform admin roles, admin API endpoints, impersonation | Locked |
| 17 | `V3-ADMIN-WEB-APP.md` | Next.js admin console (9 screens) | Locked |
| 18 | `V3-DESIGN-SYSTEM.md` | Brand colors, typography, Bento grid, micro-interactions | Locked |
| 19 | `V3-B2B-WHITELABEL.md` | Multi-tenant architecture, white-label branding, B2B pricing | Locked |
| 20 | `V3-ENERGY-MONITORING.md` | PZEM sensor, TimescaleDB, ETB tariff, anomaly detection | Locked |
| 21 | `V3-VOICE-MATTER.md` | Picovoice offline voice, Matter-over-Wi-Fi (V3.1) | Locked |
| 22 | `V3-PAYMENTS.md` | Telebirr via Chapa, B2B billing, B2C freemium + family | Locked |
| 23 | `V3-I18N.md` | Amharic first UI, Ethiopian calendar, cultural adaptations | Locked |
| 24 | `V3-UNIT-ECONOMICS.md` | BOM cost, manufacturing, shipping, CAC, LTV, payback | Locked |
| 25 | `V3-GO-TO-MARKET.md` | Sales strategy, partnerships, distribution channels | Locked |
| 26 | `V3-SUPPORT-RMA.md` | Warranty, RMA process, support tiers, SLA | Locked |
| 27 | `V3-OPS-RUNBOOK.md` | Deploy, monitor, on-call diagnostics, incident response | Locked |
| 28 | `V3-PRIVACY-COMPLIANCE.md` | Ethiopia PDPP, PII inventory, subprocessors, breach response | Locked |
| 29 | `V3-DPIA.md` | Data Protection Impact Assessment (cross-border transfer analysis) | Locked |
| 30 | `V3-DEVELOPER-SETUP.md` | Engineer onboarding: prerequisites, build/run, workflows | Locked |
| 31 | `V3-ERROR-CODES.md` | Error code catalog (~100 codes) with HTTP status + debugging. Amended (FW-04, 2026-12): added the device-originated `OTA_INVALID_PAYLOAD` to §8 — an addition, not a rename, so the §12.1 stability policy (codes are never renamed, only deprecated) holds | Locked |
| 32 | `V3-INTEGRATION-TEST-PLAN.md` | Test strategy, load test, chaos test, device testing | Locked |
| 33 | `V3-SUCCESS-METRICS.md` | KPIs: reliability, performance, adoption, security | Locked |
| 34 | `../FINDINGS-REGISTER.md` | Production-readiness review — all 90 findings with per-wave status + evidence and the closed-or-partial scoreboard. Added (INF-15, 2026-12-03, PR #56) as a POST-LOCK governance record: it tracks review findings, it does not modify any locked decision | Post-lock record |
| 35 | `../DECISIONS-2026-12-03.md` | Owner decisions D1–D4 (FW-07 remainder, MOB-02, MOB-04, FW-01) that unblocked register rows; MOB-04 closed as a product decision → scoreboard 65/90. Added (INF-15, 2026-12-03, PR #57) | Post-lock record |
| 36 | `V3-MULTIBOARD-FIRMWARE.md` | Multi-board production firmware spec v1.5 (board profile table, universal image per chip family, boot resolution + required/optional exact-set probe, two-family wall-switch state contract, offline operation, LAN-only function configuration — O-13 closed, runtime health, OTA by lineage, host batteries). Locked 2026-12-31 (PR #146): **architecture and module contracts §4–§12 immutable**; board values (§3, Appendix A) and open items (§13) are a **revisable annex layer** — dated annex revisions, no new ADR. O-1 (bench board identity) is the only GA gate | Locked |
| 37 | `REVIEW-RESPONSE.md` | Point-by-point disposition of the 29 Dec owner review, 30 Dec owner direction, 31 Dec external review, 31 Dec deep review and the 31 Dec O-13 decision (added with the spec, PR #146) | Locked |

**Total:** 33 locked root docs (V3-README + 32 V3-* docs; `CANONICAL-DECISIONS.md` is the 34th root-level file), plus rows 36–37 (the multi-board firmware spec + its review response, locked 2026-12-31). Rows 34–35 are post-lock operational records, not part of the locked set (amended, INF-15, 2026-12-03).

## 2. Architecture Decision Records (18 ADRs)

All ADRs live under `docs/ADRs/` (copied into the repo for self-containment).
Every ADR contains the required sections: `## Context`, `## Decision`, `## Alternatives Considered`, `## Consequences`. Every ADR header carries `**Status:** Locked`.

*(INF-15 amendment, 2026-12-03: the header count is now stale — 17 files live under `docs/ADRs/`; rows 015–017 below were added post-lock but were never listed. All three are firmware/component ADRs in `Proposed` status, i.e. not locked decision records yet. Row 018 was added and locked 2026-12-31.)*

| ADR | File | Decision | Date | Status |
|---|---|---|---|---|
| 001 | `001-day1-self-hosted.md` | Fully self-hosted device cloud (no third-party IoT cloud) | 2024-Q4 | Locked |
| 002 | `002-custom-hardware.md` | Build own ESP32 relay controller with feedback circuit | 2024-Q4 | Locked |
| 003 | `003-multi-tenant-rls.md` | Multi-tenant isolation via Postgres Row-Level Security | 2024-Q4 | Locked |
| 004 | `004-cert-based-mqtt-auth.md` | X.509 client certs (own CA) for device authentication | 2024-Q4 | Locked |
| 005 | `005-telebirr-via-chapa.md` | Chapa payment aggregator for Telebirr/CBE Birr | 2024-Q4 | Locked |
| 006 | `006-picovoice-offline-voice.md` | Offline voice via Picovoice (no cloud dependency) | 2024-Q4 | Locked |
| 007 | `007-matter-over-wifi.md` | Matter-over-Wi-Fi per-device (no central Border Router) | 2024-Q4 | Locked |
| 008 | `008-addis-ababa-hosting.md` | Host in Addis Ababa data center (Ethio Telecom Cloud) | 2024-Q4 | Locked |
| 009 | `009-bento-dark-mode.md` | Dark-mode first, Bento grid dashboard design | 2024-Q4 | Locked |
| 010 | `010-ethiopia-only-scope.md` | Target Ethiopia exclusively for V3 | 2024-Q4 | Locked |
| 011 | `011-rainmaker-hierarchy.md` | Adopt RainMaker Node/Device/Service/Param/Attr data model | 2024-Q4 | Locked |
| 012 | `012-esp32-chip-selection.md` | ESP32-C3 for R4, ESP32-S3 for R8/R16 | 2024-Q4 | Locked |
| 013 | `013-firmware-security.md` | Secure Boot v2 + Flash Encryption + anti-rollback eFuses | 2025-Q1 | Locked |
| 014 | `014-factory-flashing.md` | Pre-flash certs at factory via own CA + Admin CLI | 2025-Q1 | Locked |
| 015 | `015-32bit-relay-mask-and-expander-layer.md` | Widen the relay mask to 32 bits + reusable I2C expander layer (R24 board) | 2026-09 | Proposed |
| 016 | `016-digital-i2c-input-expanders.md` | Digital feedback inputs via PCF8574 expanders on a second I2C bus | 2026-09 | Proposed |
| 017 | `017-object-storage-image-replacement.md` | Object-storage-backed image replacement after the minio/minio image removal | 2026-09 | Proposed |
| 018 | `018-board-descriptor-bsp.md` | Board profile table, universal firmware image per chip family, factory provisioning + boot-time resolution with exact-set probe (ADR-018 v1.5); locked 2026-12-31 with `V3-MULTIBOARD-FIRMWARE.md` (PR #146). Board pin values and open items stay in the revisable annex layer | 2026-12-31 | Locked |

*(INF-15 note, 2026-12-03: decision D1 (PR #57) is ALSO recorded as “ADR-015 — LAN PoP stays persistent” inside `V3-SECURITY-MODEL.md` §12, which collides with the file-based ADR-015 above. The collision predates D1 (row 015 landed 2026-09-20); renumbering the in-spec ADR is a governance call for the next ADR wave, recorded here so nobody cites the wrong one silently.)*

## 3. Canonical decision references for Phase 0

The following canonical decisions from `CANONICAL-DECISIONS.md` directly govern Phase 0 implementation. Every line of code in this repository must respect them; any deviation is a defect.

| ID | Topic | Decision |
|---|---|---|
| P0-1 | Device private key | ESP32 generates ECDSA P-256 keypair on-chip via mbedTLS; private key never leaves device. Factory workstation NEVER sees private key. BLE provisioning does NOT issue certs. |
| P0-2 | Device cert type | Root CA: RSA 4096-bit, 20 yr. Intermediate CA: RSA 4096-bit, 10 yr. Device cert: ECDSA P-256, 5 yr. |
| P0-3 | eFuse burn sequence (S3) | BLOCK_KEY0=Secure Boot digest, BLOCK_KEY1=Flash Enc HMAC, BLOCK_KEY2=Ed25519 OTA pubkey, SECURE_VERSION=0x01, then DIS_PAD_JTAG, DIS_DOWNLOAD_JTAG, DIS_DOWNLOAD_MODE, SECURE_BOOT_EN, FLASH_ENCRYPTION. |
| P0-4 | Anti-rollback math | `SECURE_VERSION` 32-bit field with popcount semantics. Max 32 versions. Burn 1 bit per major security release. |
| P0-5 | RLS bypass mechanism | Custom GUC `app.is_platform_admin` checked by RLS policy itself. NOT `BYPASSRLS` role. `she_app` Postgres role does NOT have `BYPASSRLS`. |
| P1-3 | BLE provisioning endpoint | `POST /api/v3/nodes/claim` (NOT `/devices/claim`). |
| P1-4 | WebSocket | Path `/ws/v3`, subprotocol `bearer.<jwt>` (dot separator). |
| P1-6 | JWT algorithm | EdDSA (Ed25519) with `kid` header for multi-key rotation. Replaces HS256/`JWT_SECRET`. |
| P1-10 | Backend MQTT superuser | Removed. Spring Boot uses client cert + explicit ACL — no blanket bypass, no `is_superuser=true`. |
| P1-11 | EMQX auth cache TTL | 300s (5 min, not default 60s). |
| P1-13 | LWT payload | JSON `{"status":"offline"}` (NOT plain string). |
| P1-19 | Audit log | TimescaleDB hypertable (NOT pg_partman). 30d raw + 2yr compressed + 7yr CSV archive. Hash chain (`hash`+`prev_hash`). |
| P1-20 | Energy table | `device_energy_readings`. Power column = `power_w`. Time column = `time`. |
| P1-21 | Energy retention | 365 days. |
| P1-22 | CRL refresh | Every 6 hours. Revocation SLA < 6 hours. |
| P1-23 | Root CA | RSA 4096-bit, 20 years (NOT 25). |
| P1-24 | Intermediate CA | HSM-backed (YubiHSM 2) in production. NOT merely KEK-encrypted. |
| P1-25 | Java version | 21 LTS (NOT 17). |
| P1-29 | Alerting | PagerDuty (NOT Telegram). |
| P1-31 | Office VPN CF rule | Public NAT egress IP `197.156.78.42/32` (NOT private `10.88.0.0/16`). |
| P1-32 | EMQX authorization config | HOCON `authorization { sources = [...] }` via `EMQX_AUTHORIZATION__SOURCES` JSON env var. NOT flattened 4.x-style env vars. |

## 4. Phase 0 exit criteria mapping

| Exit criterion | Source | Implementation artifact |
|---|---|---|
| EMQX cluster running with cert-based mTLS auth — `openssl s_client -connect she.et:8883` succeeds with device cert | V3-ROADMAP §2 | `infra/emqx/` (cluster config + ACL), `infra/ca/bootstrap-ca.sh` (device cert issuance) |
| CA operational — can issue + revoke device certs via step-ca; CRL endpoint serves | V3-ROADMAP §2 | `infra/ca/bootstrap-ca.sh`, `infra/ca/revoke-device.sh`, `infra/ca/serve-crl.nginx.conf`, `backend/src/main/java/et/she/v3/ca/StepCaClient.java` |
| Spring Boot MVP deployed to staging — `/actuator/health` returns UP | V3-ROADMAP §2 | `backend/` (full Spring Boot app), `backend/Dockerfile`, `.github/workflows/ci.yml` |
| CI/CD pipeline builds + deploys backend automatically on merge | V3-ROADMAP §2 | `.github/workflows/ci.yml` (build → test → Docker build → push → deploy on `main`). Amended (QUA-02/INF-01, 2026-12, PR #55): ci.yml now also runs `admin-web` (lint + typecheck + vitest), `mobile-analyze` (flutter analyze + test), `lint-shell`, and the `firmware-host-checks` job (Wave-13 host-verify harness) — CI covers all four codebases, not just the backend |
| All V3 docs + ADRs locked | V3-ROADMAP §2 | This manifest (you are reading it) |

## 5. Documentation governance

After this lock:

- **No V3 doc may be edited.** To change a decision, write a new ADR (ADR-015+) that supersedes the prior one, and update `CANONICAL-DECISIONS.md` with a new P-numbered entry pointing to the new ADR.
- **Exception — the multi-board firmware annex layer (locked 2026-12-31, PR #146).** For `V3-MULTIBOARD-FIRMWARE.md` and ADR-018, the **architecture and module contracts** (spec §4–§12, ADR-018) are immutable like every other locked decision (change via a new ADR), but **board pin values (spec §3 / Appendix A) and open items (§13) live in a revisable annex layer**: a measured pin value or a KinCony answer is recorded as a **dated annex revision**, not a new ADR. This is why O-1 (board identity) does not block the lock itself, only the GA target-board decision.
- **Migration files are forward-only.** A Flyway migration, once merged to `main`, may not be edited — write a new migration that reverses the change.
- **Error codes are part of the public API contract.** Once shipped, an error code cannot be renamed — only deprecated with a 12-month sunset per `V3-ERROR-CODES.md §12.1`.
- **Schema names, env var names, and topic namespace segments are part of the public API contract.** Renames require a new ADR.

---

## 6. Phase 0 bug-fix changelog

The following fixes were applied during local environment setup + verification. They are tracked here so they are not lost when Phase 1 begins. Each fix links to the canonical decision it respects.

| # | Fix | Files changed | Canonical decision | Verification |
|---|---|---|---|---|
| 1 | EMQX 5.x file authz: dev uses allow-all (deferred from inline rules) | `infra/docker-compose.yml` (dev only) | P1-32 — production MUST use HOCON `authorization { sources = [...] }` via `EMQX_AUTHORIZATION__SOURCES` JSON env var | Smoke test confirms prod config in `infra/emqx/cluster-override.conf` has the correct HOCON rules |
| 2 | EMQX cluster discovery: single-node for local dev | `infra/docker-compose.yml` (dev only) | V3-ARCHITECTURE §6 — production uses 3-node DNS discovery | Production config `cluster-override.conf` retains 3-node mesh |
| 3 | step-ca bootstrap: P-256 dev shortcut + prod-guard | `infra/ca/bootstrap-ca.sh` | P0-2, P1-23 — production root + intermediate MUST be RSA 4096-bit | Prod-guard (INF-10 remainder, 2026-12): profile resolved from `SHE_CA_KEY_PROFILE` (passed by compose, default local) falling back to `SPRING_PROFILES_ACTIVE`; `prod` → RSA 4096 enforced and verified post-generation; `local`/`staging`/`dev` → ECDSA P-256; unset/unknown → the bootstrap REFUSES to run (the old guard read an env the container never received and failed open) |
| 4 | Flyway: removed `GRANT ... ON SEQUENCE` for non-existent sequences | `backend/src/main/resources/db/migration/V1__tenants.sql`, `V2__users.sql`, `V3__device_certs.sql` | V3-DATABASE-DESIGN §2 — forward-only migrations | Migrations now run cleanly on fresh DB (sequence grants handled by `ALTER DEFAULT PRIVILEGES` in `01-bootstrap-roles.sql`) |
| 5 | TenantContextInterceptor: fixed principal retrieval via SecurityContextHolder | `backend/src/main/java/et/she/v3/security/TenantContextInterceptor.java` | P0-5 — RLS GUC must be set per request from JWT claims | Smoke test confirms `/auth/me` returns correct user (RLS working) |
| 6 | JwtService: fixed JWT_SIGNING_KEY_ID env var resolution | `backend/src/main/resources/application.yml` | P1-6 — EdDSA with `kid` header | Smoke test confirms JWT `kid=2025q1` |
| 7 | Jackson Instant serialization: registered JavaTimeModule | `backend/src/main/java/et/she/v3/config/JacksonConfig.java` (new), `SheConfig.java` | V3-API-SPECIFICATION §1 — timestamps are ISO-8601 UTC | Smoke test confirms `created_at` serializes as ISO-8601 |
| 8 | JSONB mapping: added `@JdbcTypeCode(SqlTypes.JSON)` to `User.totpRecoveryCodes` | `backend/src/main/java/et/she/v3/entity/User.java` | V3-DATABASE-DESIGN §4.2 — `totp_recovery_codes` is JSONB | User CRUD operations now work without JDBC type errors |
| 9 | CRL endpoint 404: fixed double `ca/` path in docker-compose volume mount | `infra/docker-compose.yml`, `infra/nginx/crl-server.conf` | V3-SECURITY-MODEL §3.3, P1-22 — CRL endpoint must serve | After fix, `GET /ca/{intermediate_id}/crl.pem` returns 200 |
| 10 | ADRs + V3 docs copied into repo (were external references) | `docs/ADRs/` (14 files), `docs/v3-specs/` (33 files) | V3-ROADMAP §2 — docs must be locked + in-repo | `docs/LOCK-MANIFEST.md` references now resolve within the repo |

---

**Lock signature:** Lead Engineer, SHE V3 — 2025-Q1
