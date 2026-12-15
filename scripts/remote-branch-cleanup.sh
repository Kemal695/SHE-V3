#!/usr/bin/env bash
# =============================================================================
# SHE V3 — merged remote branch cleanup
# -----------------------------------------------------------------------------
# The repo accumulates merged branches: every PR leaves its head branch behind
# once it is merged (GitHub's "delete branch after merge" is off by default),
# and 62 were lying around at the 2026-12-16 review. Stale branches are not
# dangerous, but they make `git branch -r` useless for finding real work and
# they show up in every clone.
#
# This script lists remote branches that are fully merged into origin/master
# and deletes them — dry-run by default, --apply to actually delete.
#
# Usage:
#   bash scripts/remote-branch-cleanup.sh              # list what would go
#   bash scripts/remote-branch-cleanup.sh --apply      # delete on origin
#
# Safety:
#   - never touches master, main, release/*, or dependabot/* (Dependabot
#     manages its own branches; deleting them out from under an open PR
#     closes the PR);
#   - only deletes branches whose tip is an ancestor of origin/master, i.e.
#     every commit is already in master;
#   - requires a clean working tree and an up-to-date origin fetch.
# =============================================================================
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT" || exit 1

APPLY=0
[[ "${1:-}" == "--apply" ]] && APPLY=1

if [[ -n "$(git status --porcelain)" ]]; then
  echo "error: working tree is not clean — commit or stash first" >&2
  exit 2
fi

echo "Fetching origin (prune)…"
git fetch --prune origin >/dev/null || { echo "error: fetch failed" >&2; exit 2; }

mapfile -t candidates < <(
  git branch -r --merged origin/master \
    | sed 's/^ *//; s#^origin/##' \
    | grep -vE '^(master|main|HEAD|release/|dependabot/)' \
    || true
)

if [[ ${#candidates[@]} -eq 0 ]]; then
  echo "No merged branches to clean."
  exit 0
fi

echo "Merged into origin/master (${#candidates[@]}):"
printf '  %s\n' "${candidates[@]}"

if [[ $APPLY -eq 0 ]]; then
  echo
  echo "Dry run. Re-run with --apply to delete these on origin."
  exit 0
fi

echo
echo "Deleting on origin…"
branches=()
for b in "${candidates[@]}"; do branches+=(":refs/heads/$b"); done
git push origin --delete "${branches[@]}"
echo "Deleted ${#candidates[@]} branches."
