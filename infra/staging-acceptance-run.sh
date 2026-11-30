#!/usr/bin/env bash
# =============================================================================
# SHE V3 — staging acceptance run (Wave 2, P0-4 companion)
# =============================================================================
# Exercises every entitlement enforcement point once (they all run in SHADOW
# after Wave 2) and prints the shadow-diff report, so the graduation clock
# starts on real evaluations instead of waiting for organic traffic.
#
# It does NOT try to make each call succeed — the guard runs BEFORE payload
# validation on every point (e.g. NodeServiceImpl.claim checks the devices
# quota before the MAC is even normalized), so a 4xx still counts as an
# evaluation. Only connection errors and 5xx are failures.
#
# Usage:
#   SHE_BASE_URL=https://staging.she.et \
#   SHE_USER_EMAIL=... SHE_USER_PASSWORD=... \
#   SHE_ADMIN_EMAIL=... SHE_ADMIN_PASSWORD=... \
#   ./staging-acceptance-run.sh
#
# The USER account needs no special role. The ADMIN account must be
# PLATFORM_ADMIN or SUPER_ADMIN (P0-6) to read the shadow report.
#
# Creates one home ("acceptance-<timestamp>") and leaves it behind — the
# list is auditable and homes.max_homes is itself a guarded point; delete
# manually if you care.
# =============================================================================
set -uo pipefail

BASE="${SHE_BASE_URL:-https://staging.she.et}"
FAIL=0

log() { printf '%s\n' "$*"; }
ok()  { printf '  [%s] %s\n' "$1" "$2"; }

# login <email> <password> -> echoes the access token
login() {
  local resp
  resp=$(curl -sS -X POST "$BASE/api/v3/auth/login" \
    -H 'Content-Type: application/json' \
    -d "{\"email\":\"$1\",\"password\":\"$2\"}") || { log "LOGIN FAILED (connection)"; exit 1; }
  printf '%s' "$resp" | jq -r '.data.access_token // .access_token // empty'
}

USER_TOKEN=$(login "$SHE_USER_EMAIL" "$SHE_USER_PASSWORD")
ADMIN_TOKEN=$(login "$SHE_ADMIN_EMAIL" "$SHE_ADMIN_PASSWORD")
[ -n "$USER_TOKEN" ]  || { log "No user token — check SHE_USER_EMAIL/PASSWORD"; exit 1; }
[ -n "$ADMIN_TOKEN" ] || { log "No admin token — check SHE_ADMIN_EMAIL/PASSWORD (and platform_role, see P0-6)"; exit 1; }
auth_u() { curl -sS -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $USER_TOKEN" "$@"; }
body_u() { curl -sS -H "Authorization: Bearer $USER_TOKEN" "$@"; }

STAMP=$(date +%Y%m%d-%H%M%S)

# ── homes ───────────────────────────────────────────────────────────────────
code=$(auth_u -X POST "$BASE/api/v3/homes" -H 'Content-Type: application/json' \
  -d "{\"name\":\"acceptance-$STAMP\",\"address\":\"shadow-run\"}")
ok "$code" "POST /homes                       (point: homes)"

HOME_ID=$(body_u "$BASE/api/v3/homes" | jq -r --arg n "acceptance-$STAMP" '.data[] | select(.name==$n) | .id // .homeId // empty' | head -1)
if [ -z "$HOME_ID" ]; then
  log "Could not resolve the created home id — remaining home-scoped points skipped"
  FAIL=1
fi

if [ -n "$HOME_ID" ]; then
  # ── members ───────────────────────────────────────────────────────────────
  code=$(auth_u -X POST "$BASE/api/v3/homes/$HOME_ID/members" -H 'Content-Type: application/json' \
    -d '{"email":"acceptance-shadow@she.et","role":"VIEWER"}')
  ok "$code" "POST /homes/$HOME_ID/members           (point: members)"

  # ── scenes ────────────────────────────────────────────────────────────────
  code=$(auth_u -X POST "$BASE/api/v3/homes/$HOME_ID/scenes" -H 'Content-Type: application/json' \
    -d '{"name":"acceptance-scene","icon":"home","actions":[]}')
  ok "$code" "POST /homes/$HOME_ID/scenes            (point: scenes)"

  # ── automations ───────────────────────────────────────────────────────────
  code=$(auth_u -X POST "$BASE/api/v3/homes/$HOME_ID/automations" -H 'Content-Type: application/json' \
    -d "{\"name\":\"acceptance-rule-$STAMP\",\"enabled\":false}")
  ok "$code" "POST /homes/$HOME_ID/automations       (point: automations)"

  # ── devices + devices_per_home ────────────────────────────────────────────
  # claim-token is a real 10-min JWT; the claim itself will fail validation
  # (no such device cert) — AFTER the quota guard has run. That is the point.
  CLAIM_TOKEN=$(body_u -X POST "$BASE/api/v3/auth/claim-token" | jq -r '.data.claim_token // .claim_token // empty')
  if [ -n "$CLAIM_TOKEN" ]; then
    code=$(auth_u -X POST "$BASE/api/v3/nodes/claim" -H 'Content-Type: application/json' \
      -d "{\"mac\":\"AA:BB:CC:DD:EE:$(printf '%02X' $((RANDOM % 256)))\",\"claim_token\":\"$CLAIM_TOKEN\",\"sku\":\"SHE-R8\",\"home_id\":\"$HOME_ID\"}")
    ok "$code" "POST /nodes/claim                (points: devices, devices_per_home)"
  else
    ok "skip" "POST /auth/claim-token returned no token (point: devices NOT exercised)"
    FAIL=1
  fi

  # ── energy ────────────────────────────────────────────────────────────────
  code=$(auth_u "$BASE/api/v3/homes/$HOME_ID/energy/summary")
  ok "$code" "GET  /homes/$HOME_ID/energy/summary    (point: energy)"
fi

# ── the shadow report ───────────────────────────────────────────────────────
log ""
log "Shadow report (GET /api/admin/entitlements/shadow-report):"
report=$(curl -sS -H "Authorization: Bearer $ADMIN_TOKEN" \
  "$BASE/api/admin/entitlements/shadow-report")
if printf '%s' "$report" | jq -e . >/dev/null 2>&1; then
  # Summary first, then the table. (The packaged version closed the jq filter
  # with `',` and passed a second bare string as another jq argument, which jq
  # reads as an input filename — it errored and the rows printed twice.)
  printf '%s' "$report" | jq -r '
    "window: \(.window)",
    "totalEvaluations: \(.totalEvaluations)  totalShadowDenials: \(.totalShadowDenials)"'
  log ""
  printf '%s\n' "point	mode	evals	shadow-denials	rate	candidate"
  printf '%s' "$report" | jq -r '.points[] | [.point, .mode, (.evaluations|tostring), (.shadowDenials|tostring), (.shadowDiffRate // "-" | tostring), (.candidateForEnforce|tostring)] | @tsv' | column -t -s$'\t' 2>/dev/null || \
  printf '%s' "$report" | jq -r '.points[] | [.point, .mode, (.evaluations|tostring), (.shadowDenials|tostring), (.shadowDiffRate // "-" | tostring), (.candidateForEnforce|tostring)] | @tsv'
  log ""
  log "Graduation: a point may go to ENT_CHECK_<POINT>_MODE=enforce only after a"
  log "week of real traffic shows evaluations > 0 and zero shadow denials."
else
  log "FAILED to fetch shadow report: $report"
  FAIL=1
fi

exit $FAIL
