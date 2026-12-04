# V3 — Staging Acceptance Runbook

**Status:** Active (versioned in-repo since 2026-12-02; supersedes the
out-of-repo PDF runbook of the same name)
**Owner:** Lead Engineer
**Companion script:** `infra/staging-acceptance-run.sh`
**Applies to:** the first staging deploy and every deploy thereafter

---

## 0. Scope

This is the acceptance procedure a staging deploy must pass, and the smoke
check that runs after each subsequent deploy. It exercises every entitlement
enforcement point once and prints the shadow/diff report.

Since the SEC-06 graduation (product decision, 2026-12-04) all seven
enforcement points ship in ENFORCE as the default: every feature resolves
per the customer's paid plan, and a denial returns 403 `ENTITLEMENT_LOCKED`.
The acceptance run therefore verifies the OPPOSITE of the old shadow drill:
that the gates actually fire on a Free account and that the plan the customer
is on is visible to them.

## 1. Preconditions

1. The deploy pipeline has shipped a jar and
   `https://staging.she.et/actuator/health` returns `UP`
   (see `docs/v3-specs/V3-OPS-RUNBOOK.md` §2.1 for the deploy gates:
   `DEPLOY_ENABLED=true` + staging environment reviewers).
2. All seven enforcement points run in ENFORCE — this is the shipped default
   since the 2026-12-04 product decision (`ent.check.<point>.mode = enforce`
   in `application.yml`; per-point override via `ENT_CHECK_<POINT>_MODE`,
   including `shadow` for diff-rate diagnosis). An unknown mode value fails
   the point (fail-closed, SEC-06 fix) — if the app is up, the modes are valid.
3. You hold two staging accounts:
   - a plain USER account (no special role), and
   - a PLATFORM_ADMIN or SUPER_ADMIN account (needed for the shadow report).
4. The first SUPER_ADMIN comes from the audited bootstrapper
   (`SHE_BOOTSTRAP_SUPERADMIN_EMAIL` / `_PASSWORD`, Wave 4b) — never from SQL.
5. The staging host env file sets `SPRING_PROFILES_ACTIVE=staging` (NOT
   `local` — the local profile turns the reset-token echo gate back on and
   makes it decorative).

## 2. Running the acceptance script

```bash
SHE_BASE_URL=https://staging.she.et \
SHE_USER_EMAIL=...     SHE_USER_PASSWORD=... \
SHE_ADMIN_EMAIL=...    SHE_ADMIN_PASSWORD=... \
./infra/staging-acceptance-run.sh
```

What it does:

| Step | Call | Enforcement point exercised |
|---|---|---|
| 1 | `POST /api/v3/homes` | `homes` |
| 2 | `POST /api/v3/homes/{id}/members` | `members` |
| 3 | `POST /api/v3/homes/{id}/scenes` | `scenes` |
| 4 | `POST /api/v3/homes/{id}/automations` | `automations` |
| 5 | `POST /api/v3/auth/claim-token` → `POST /api/v3/nodes/claim` | `devices`, `devices_per_home` |
| 6 | `GET /api/v3/homes/{id}/energy/summary` | `energy` |
| 7 | `GET /api/admin/entitlements/shadow-report` | — (admin; prints the table) |

Notes on reading the output:

- The script does NOT try to make each call succeed — the guard runs BEFORE
  payload validation on every point, so a 4xx still counts as an evaluation.
  Only connection errors and 5xx are failures.
- With ENFORCE as the default, 403 `ENTITLEMENT_LOCKED` is EXPECTED on a
  Free plan once its quotas are exhausted (e.g. the second run's home
  create, since `homes.max_homes=1` on Free): that is the gate working, not
  a regression. A 403 on an action the plan clearly allows is the failure
  mode to investigate.
- It creates one home (`acceptance-<timestamp>`) and deliberately leaves it
  behind: the list is auditable and `homes.max_homes` is itself a guarded
  point. Delete manually if you care.
- Exit code 0 = all points exercised and the report parsed; anything else is
  a failure to investigate before proceeding.

## 3. The diff report and diagnosing a wrong denial

The report at `/api/admin/entitlements/shadow-report` still shows per point:
mode, evaluations, shadow denials, shadow-diff rate. With all points in
ENFORCE it reads as a denial log (`ent.enforce.denials`), which is how an
unexpected 403 is triaged:

1. Find the point and the entitlement key in the report (or the backend
   log's `ENT-ENFORCE` lines).
2. Check what the customer's plan actually says:
   `GET /api/v3/me/entitlements` (as that customer) — the `plan` block names
   the tier, its status, and `effectiveTier` (what the engine applies now:
   an expired paid plan reports `FREE`).
3. If the plan is wrong, fix the data (subscription row, override via the
   console's Entitlements page) — not the mode.
4. If you need the old would-it-deny diff view for a point, flip just that
   point to shadow on the staging host env file:

```
ENT_CHECK_HOMES_MODE=shadow
```

and restart via the normal deploy path. Restore to `enforce` the same way —
no code change, no rebuild.

## 4. After each subsequent deploy

Re-run §2 once per deploy. Expect: all seven points exercised, evaluations
incrementing. 403 `ENTITLEMENT_LOCKED` responses are expected where the
Free plan's quotas are exhausted — an UNEXPECTED 403 (an action the plan
allows) is the investigate-immediately case; §3 is the triage path.

## 5. Related documents

- `docs/v3-specs/V3-OPS-RUNBOOK.md` §2 — deploy and rollback (the real
  topology: scp jar → systemd → health-wait → `.prev` rollback)
- `infra/chaos/README.md` — the nightly chaos schedule (staging host timer)
- `docs/RELEASE-CHECKLIST.md` — the go-live gate this feed into
