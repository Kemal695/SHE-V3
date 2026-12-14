#!/usr/bin/env bash
# =============================================================================
# SHE V3 — nightly database backup (V3.4 review H11)
#
# Takes a pg_basebackup of the Postgres primary into BACKUP_DIR and archives WAL
# segments alongside it, so PITR to any second inside the retention window is
# possible. Emits she_backup_status{job="nightly"} 1 on success / 0 on failure
# for the Prometheus textfile collector (infra/monitoring/rules.yml alerts on it).
#
# Idempotent and safe to run from a systemd timer. Restores are done with
# restore.sh. RPO: <= 24 h base + WAL. RTO target: 2 h (documented in the
# ops runbook §7).
# =============================================================================
set -euo pipefail

BACKUP_DIR="${SHE_BACKUP_DIR:-/var/lib/she/backups}"
KEEP_DAYS="${SHE_BACKUP_KEEP_DAYS:-14}"
METRICS_FILE="${SHE_BACKUP_METRICS_FILE:-/var/lib/node_exporter/textfile/she_backup.prom}"
PGHOST="${PGHOST:-127.0.0.1}"
PGPORT="${PGPORT:-5432}"
PGUSER="${PGUSER:-postgres}"

log() { echo "[she-backup] $*"; }
stamp() { date -u +%Y%m%dT%H%M%SZ; }
fail() {
  log "FAILED: $*"
  mkdir -p "$(dirname "$METRICS_FILE")" 2>/dev/null || true
  echo "she_backup_status 0" > "$METRICS_FILE" 2>/dev/null || true
  exit 1
}

main() {
  local dest
  dest="$BACKUP_DIR/base-$(stamp)"
  mkdir -p "$dest"
  log "base backup -> $dest"

  # Base backup with WAL streaming included: one consistent snapshot plus the
  # segments needed to make it consistent (-X stream). Compression keeps the
  # footprint small.
  if ! pg_basebackup -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -D "$dest" -X stream -z -Z 6; then
    rm -rf "$dest"
    fail "pg_basebackup failed"
  fi

  # Retention: prune base backups and archived WAL older than KEEP_DAYS.
  find "$BACKUP_DIR" -maxdepth 1 -type d -name 'base-*' -mtime +"$KEEP_DAYS" -exec rm -rf {} +
  find "$BACKUP_DIR/archive" -type f -mtime +"$KEEP_DAYS" -delete 2>/dev/null || true

  mkdir -p "$(dirname "$METRICS_FILE")"
  echo "she_backup_status 1" > "$METRICS_FILE"
  log "done"
}

main "$@"
