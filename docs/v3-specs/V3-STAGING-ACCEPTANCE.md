# V3 — Staging Acceptance Runbook

**Status:** Active (versioned in-repo since 2026-12-02; supersedes the
out-of-repo PDF runbook of the same name)
**Owner:** Lead Engineer
**Companion script:** `infra/staging-acceptance-run.sh`
**Applies to:** the first staging deploy and every deploy thereafter

---

## 0. Scope

This is the acceptance procedure a staging deploy must pass before the
entitlement checkpoints may graduate from SHADOW to ENFORCE, and the smoke
check that runs after each subsequent deploy. It exercises every entitlement
enforcement point once and prints the shadow report, so the graduation clock
starts on real evaluations instead of waiting for organic traffic.

## 1. Preconditions

1. The deploy pipeline has shipped a jar and
   `https://staging.she.et/actuator/health` returns `UP`
   (see `docs/v3-specs/V3-OPS-RUNBOOK.md` §2.1 for the deploy gates:
   `DEPLOY_ENABLED=true` + staging environment reviewers).
2. All seven enforcement points run in SHADOW — this is the shipped default
   (`ent.check.<point>.mode = shadow` in `application.yml`; per-point override
   via `ENT_CHECK_<POINT>_MODE`). An unknown mode value fails startup
   (fail-closed, SEC-06 fix) — if the app is up, the modes are valid.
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
- It creates one home (`acceptance-<timestamp>`) and deliberately leaves it
  behind: the list is auditable and `homes.max_homes` is itself a guarded
  point. Delete manually if you care.
- Exit code 0 = all points exercised and the report parsed; anything else is
  a failure to investigate before proceeding.

## 3. The shadow report and graduation to ENFORCE

After the run, the shadow report shows per point: mode, evaluations,
shadow denials, shadow-diff rate, and `candidateForEnforce`.

**Graduation rule (all must hold):**

1. A clean window of at least one week of real traffic (the acceptance run
   plus organic use) — evaluations > 0 on the point, and
2. zero shadow denials in that window, and
3. no deploy in the window that you cannot account for: **every backend
   restart resets the in-memory shadow counters** (a deploy restarts the
   backend), so the clock effectively restarts on each deploy. Record the
   deploy timestamp alongside any graduation decision.

Then, per point, set on the staging host env file:

```
ENT_CHECK_HOMES_MODE=enforce
ENT_CHECK_MEMBERS_MODE=enforce
ENT_CHECK_DEVICES_MODE=enforce
# ... one point at a time, not all seven at once
```

and restart via the normal deploy path. Rollback is the same variable set
back to `shadow` (or `off`) — no code change, no rebuild.

Graduate one point at a time, starting with the ones the acceptance run
exercises most (homes, devices). Watch the shadow report and the error rate
for a day between flips.

## 4. After each subsequent deploy

Re-run §2 once per deploy. Expect: all seven points exercised, evaluations
incrementing, shadow denials still zero for graduated points (a denial on an
ENFORCE point would have returned 403 `ENTITLEMENT_LOCKED` — investigate
immediately).

## 5. Related documents

- `docs/v3-specs/V3-OPS-RUNBOOK.md` §2 — deploy and rollback (the real
  topology: scp jar → systemd → health-wait → `.prev` rollback)
- `infra/chaos/README.md` — the nightly chaos schedule (staging host timer)
- `docs/RELEASE-CHECKLIST.md` — the go-live gate this feed into
