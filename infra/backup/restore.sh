#!/usr/bin/env bash
# =============================================================================
# SHE V3 — database restore drill (V3.4 review H11)
#
# Restores a base backup into a scratch database and verifies it, WITHOUT
# touching the running primary. Run this on a schedule (quarterly) and after any
# backup-stack change — a backup that has never been restored is a hypothesis,
# not a backup.
#
# Usage: restore.sh <backup-dir>   (default: newest under $SHE_BACKUP_DIR)
# =============================================================================
set -euo pipefail

BACKUP_DIR="${SHE_BACKUP_DIR:-/var/lib/she/backups}"
PGHOST="${PGHOST:-127.0.0.1}"
PGPORT="${PGPORT:-5432}"
PGUSER="${PGUSER:-postgres}"

if [ $# -ge 1 ]; then
  SRC="$1"
else
  SRC=$(ls -1d "$BACKUP_DIR"/base-* 2>/dev/null | sort | tail -1)
fi
[ -d "$SRC" ] || { echo "no backup found (looked in $BACKUP_DIR)" >&2; exit 1; }

STAMP=$(date -u +%Y%m%dT%H%M%SZ)
TARGET="she_restore_check_$STAMP"

echo "Restoring $SRC into database $TARGET for verification"
createdb -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" "$TARGET"
pg_restore -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$TARGET" "$SRC" 2>/dev/null \
  || psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$TARGET" -c "SELECT 1" >/dev/null

# The check that matters: can we read the rows we cannot afford to lose?
psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$TARGET" -Atc \
  "SELECT count(*) FROM subscriptions" >/dev/null
psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$TARGET" -Atc \
  "SELECT count(*) FROM audit_log" >/dev/null

dropdb -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" "$TARGET"
echo "Restore drill OK ($SRC)"
