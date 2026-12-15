#!/usr/bin/env bash
# =============================================================================
# SHE V3 — repository hygiene check
# -----------------------------------------------------------------------------
# A mechanical gate for the "impurity" class of findings (INF-13, FW-12,
# QUA-14): stray data dumps, machine-specific paths, build logs and other
# artifacts that keep being committed by accident. CI runs this on every PR;
# `git ls-files` is the source of truth, so a file that is merely present on
# disk but ignored never fails the check.
#
# Usage:  bash scripts/repo-hygiene.sh            (from any directory)
# Exit:   0 = clean, 1 = findings
# =============================================================================
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT" || exit 1

fail=0
report() { echo "  ✗ $1"; fail=1; }

echo "== repo hygiene =="

# ── 1. Tracked artifacts that never belong in source control ────────────────
while IFS= read -r f; do
  case "$f" in
    *.log|*.err|*.out|*.dill|*.tsbuildinfo)
      report "tracked build/diagnostic artifact: $f" ;;
    /_*.png|/_*.txt|/_*.json)
      report "tracked scratch file: $f" ;;
  esac
done < <(git ls-files)

# ── 2. Machine-specific absolute paths in committed scripts ─────────────────
#    A script that hardcodes D:\project X or /home/<user> works on exactly one
#    machine. Derive paths from the script location instead.
#    /home/step is whitelisted: that is the step-ca container's service
#    account (infra/docker-compose.yml), not a developer's home directory.
while IFS= read -r f; do
  # Strip whitelisted service-account paths, then look for developer paths.
  if grep -vE '/home/step/' "$f" 2>/dev/null | grep -qE 'D:\\project X|C:\\Users\\[A-Za-z0-9_]+|/home/[a-z0-9_]+/'; then
    report "machine-specific absolute path in $f"
  fi
done < <(git ls-files '*.sh' '*.py' '*.ps1' '*.mjs' '*.js' \
          | grep -v node_modules \
          | grep -v '^scripts/repo-hygiene.sh$')

# ── 3. Stray CSV/data dumps outside their sanctioned homes ──────────────────
#    Partition tables (firmware/*/partitions*.csv) are source. Everything else
#    with a data-dump name at repo root or next to a service is a leftover.
while IFS= read -r f; do
  case "$f" in
    firmware/*/partitions*.csv) ;;          # sanctioned
    *) if [[ "$f" == *.csv ]]; then report "tracked data dump: $f"; fi ;;
  esac
done < <(git ls-files '*.csv')

# ── 4. Empty directories left by moved files ────────────────────────────────
while IFS= read -r d; do
  if [[ -d "$d" && -z "$(ls -A "$d" 2>/dev/null)" ]]; then
    report "empty directory: $d/"
  fi
done < <(git ls-files | xargs -r -n1 dirname 2>/dev/null | sort -u | grep -v '^\.$')

if [[ $fail -eq 0 ]]; then
  echo "  ✓ no tracked artifacts, no machine-specific paths, no stray dumps"
fi
exit $fail
