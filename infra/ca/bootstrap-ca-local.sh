#!/usr/bin/env bash
# =============================================================================
# SHE V3 — RETIRED (INF-10, 2026-12)
# =============================================================================
# This script is the "stale twin" of infra/ca/bootstrap-ca.sh. It produced a
# DIFFERENT local CA (P-256 defaults, no jq) than the one the compose stack
# actually bootstraps, and boards/certs provisioned from it failed mTLS against
# the running broker — the trap is documented in firmware/v3/README.md and
# scripts/verify-phase0.sh.
#
# It now refuses to run. Use infra/ca/bootstrap-ca.sh (executed inside the
# step-ca container on first boot via the compose entrypoint).
# =============================================================================
set -euo pipefail

echo "ERROR: bootstrap-ca-local.sh is retired (INF-10)." >&2
echo "       It produced a CA that does not match the running stack." >&2
echo "       Use infra/ca/bootstrap-ca.sh (the compose step-ca bootstrap)." >&2
exit 1
