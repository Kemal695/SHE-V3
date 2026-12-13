#!/usr/bin/env bash
# =============================================================================
# SHE V3 — WAL archiving helper (V3.4 review H11)
# Called by Postgres via archive_command; copies one WAL segment into
# $BACKUP_DIR/archive so PITR works across the retention window.
# =============================================================================
set -euo pipefail
BACKUP_DIR="${SHE_BACKUP_DIR:-/var/lib/she/backups}"
mkdir -p "$BACKUP_DIR/archive"
cp "$1" "$BACKUP_DIR/archive/$2"
