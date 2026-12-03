#!/usr/bin/env bash
# =============================================================================
# SHE V3 — Back up the CA root key to an encrypted offline store
# =============================================================================
# Runs ONCE after bootstrap-ca.sh, on the CA host. The root CA private key is
# the most sensitive asset in the platform — its compromise requires re-issuing
# every device cert in the fleet (catastrophic).
#
# Canonical references:
#   V3-OPS-RUNBOOK §7.3 — CA key backup procedure
#   V3-SECURITY-MODEL §8.2 — secrets inventory (root CA: never rotated)
#   P0-2 — root CA: RSA 4096, 20 years
#
# INF-10 remainder (2026-12) — offline-intent rework. The previous revision
# quietly defeated its own purpose: it encrypted the "offline" copy with the
# ONLINE provisioner password (infra/ca/step-ca-provisioner-password.txt — the
# same secret the step-ca container mounts read-only), so anyone with host
# access held both the blob and its key. Now:
#
#   * the KEK passphrase comes from the OPERATOR (interactive prompt) or from
#     an explicitly offline-held --passphrase-file — never from this host, and
#     the provisioner password is refused outright;
#   * the destination must be a real mountpoint (removable media) unless
#     --allow-non-mountpoint is passed (CI/testing escape hatch);
#   * the backup is PROVEN restorable before success is reported — it is
#     decrypted again and byte-compared with the source key;
#   * --remove-source deletes the root key from the step-ca volume after a
#     VERIFIED backup, making the documented strategy (the online CA keeps
#     only the intermediate) actually achievable.
#
# Usage:
#   ./backup-root-key.sh [options] /path/to/usb_mount
#
# Options:
#   --passphrase-file F    read the KEK passphrase from F's first line; F must
#                          live OFFLINE (USB in the safe), not on this host —
#                          the provisioner password file is rejected
#   --remove-source        after a VERIFIED backup, remove the root key from
#                          the step-ca volume
#   --allow-non-mountpoint accept a destination that is not a mountpoint
#                          (CI/testing only — an offline backup written to the
#                          same disk as the key it protects is not offline)
#   -h, --help             show this help
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROVISIONER_PW_FILE="${SCRIPT_DIR}/step-ca-provisioner-password.txt"
# The root key lives in the step-ca docker volume; the air-gapped prod CA
# bootstrap can point this elsewhere.
ROOT_KEY="${SHE_ROOT_CA_KEY_PATH:-/var/lib/docker/volumes/she-v3_she-stepca-data/_data/certs/root_ca_key.pem}"

usage() {
    sed -n '2,48p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

# -----------------------------------------------------------------------------
# Arguments
# -----------------------------------------------------------------------------
DEST_DIR=""
PASSPHRASE_FILE=""
REMOVE_SOURCE=0
ALLOW_NON_MOUNTPOINT=0

while [ "$#" -gt 0 ]; do
    case "$1" in
        --passphrase-file)
            if [ "$#" -lt 2 ]; then
                echo "ERROR: --passphrase-file needs a value" >&2
                exit 2
            fi
            PASSPHRASE_FILE="$2"
            shift
            ;;
        --remove-source)        REMOVE_SOURCE=1 ;;
        --allow-non-mountpoint) ALLOW_NON_MOUNTPOINT=1 ;;
        -h|--help)              usage; exit 0 ;;
        --*)
            echo "ERROR: unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
        *)
            if [ -n "${DEST_DIR}" ]; then
                echo "ERROR: unexpected extra argument: $1" >&2
                exit 2
            fi
            DEST_DIR="$1"
            ;;
    esac
    shift
done
DEST_DIR="${DEST_DIR:-/mnt/secure-usb}"

# -----------------------------------------------------------------------------
# Destination: must exist, and by default must be a mountpoint. The entire
# value of an offline copy is that it leaves this host: a "backup" written to
# the same disk as the key it protects survives exactly the compromise it is
# meant to survive.
# -----------------------------------------------------------------------------
if [ ! -d "${DEST_DIR}" ]; then
    echo "ERROR: destination directory ${DEST_DIR} does not exist" >&2
    echo "Mount the USB stick first:  mount /dev/sdX1 ${DEST_DIR}" >&2
    exit 1
fi

if [ "${ALLOW_NON_MOUNTPOINT}" -eq 0 ]; then
    if command -v mountpoint >/dev/null 2>&1; then
        if ! mountpoint -q "${DEST_DIR}"; then
            echo "ERROR: ${DEST_DIR} is not a mountpoint — an offline backup must target removable media." >&2
            echo "       --allow-non-mountpoint exists for CI/testing only." >&2
            exit 1
        fi
    elif ! awk -v d="${DEST_DIR}" '$2 == d { found = 1 } END { exit !found }' /proc/mounts 2>/dev/null; then
        echo "ERROR: ${DEST_DIR} is not listed in /proc/mounts — an offline backup must target removable media." >&2
        echo "       --allow-non-mountpoint exists for CI/testing only." >&2
        exit 1
    fi
fi

# -----------------------------------------------------------------------------
# Source key
# -----------------------------------------------------------------------------
if [ ! -f "${ROOT_KEY}" ]; then
    echo "ERROR: root key not found at ${ROOT_KEY}" >&2
    echo "Run the CA bootstrap first, or set SHE_ROOT_CA_KEY_PATH if the key" >&2
    echo "lives elsewhere (air-gapped prod bootstrap)." >&2
    exit 1
fi

# -----------------------------------------------------------------------------
# KEK passphrase — operator-held, never the online provisioner password.
# -----------------------------------------------------------------------------
if [ -n "${PASSPHRASE_FILE}" ]; then
    if [ ! -f "${PASSPHRASE_FILE}" ]; then
        echo "ERROR: passphrase file not found: ${PASSPHRASE_FILE}" >&2
        exit 1
    fi
    RESOLVED_PP="$(readlink -f "${PASSPHRASE_FILE}" 2>/dev/null || echo "${PASSPHRASE_FILE}")"
    RESOLVED_PROV="$(readlink -f "${PROVISIONER_PW_FILE}" 2>/dev/null || echo "${PROVISIONER_PW_FILE}")"
    if [ "${RESOLVED_PP}" = "${RESOLVED_PROV}" ] \
        || [ "$(basename "${RESOLVED_PP}")" = "provisioner-password.txt" ]; then
        echo "ERROR: refusing to encrypt the offline backup with the step-ca provisioner password." >&2
        echo "       That file lives on this host and is mounted into the step-ca container —" >&2
        echo "       an attacker with host access would hold both the encrypted blob and its" >&2
        echo "       passphrase. Enter the passphrase interactively, or pass --passphrase-file" >&2
        echo "       pointing at a file kept OFFLINE (USB in the safe)." >&2
        exit 1
    fi
    OPENSSL_PASS_ARGS=(-pass "file:${PASSPHRASE_FILE}")
    echo "== Using offline passphrase file: ${PASSPHRASE_FILE} =="
else
    echo "== Enter the KEK passphrase for the offline backup =="
    echo "   Requirements: at least 16 characters, NOT the provisioner password."
    echo "   Keep it offline — in production it is split via Shamir's secret"
    echo "   sharing (3 of 5 Lead Engineers, V3-OPS-RUNBOOK §7.3)."
    if ! read -r -s -p "Passphrase: " PASS_1; then
        echo "ERROR: no passphrase entered" >&2
        exit 1
    fi
    echo >&2
    if ! read -r -s -p "Repeat:     " PASS_2; then
        echo "ERROR: no passphrase entered" >&2
        exit 1
    fi
    echo >&2
    if [ "${PASS_1:-}" != "${PASS_2:-}" ]; then
        echo "ERROR: passphrases do not match" >&2
        exit 1
    fi
    if [ "${#PASS_1}" -lt 16 ]; then
        echo "ERROR: passphrase must be at least 16 characters" >&2
        exit 1
    fi
    OPENSSL_PASS_ARGS=(-pass "stdin")
fi

# -----------------------------------------------------------------------------
# Encrypt (AES-256-CBC + PBKDF2 600k iterations — OWASP 2023 guidance)
# -----------------------------------------------------------------------------
TS="$(date -u +%Y%m%dT%H%M%SZ)"
ENC_FILE="${DEST_DIR}/she-root-ca-key-${TS}.enc"

echo "== Encrypting root CA key with AES-256-CBC + PBKDF2 (600k iterations) =="
if [ -n "${PASSPHRASE_FILE}" ]; then
    openssl enc -aes-256-cbc -salt -pbkdf2 -iter 600000 \
        -in "${ROOT_KEY}" -out "${ENC_FILE}" "${OPENSSL_PASS_ARGS[@]}"
else
    printf '%s\n' "${PASS_1}" | openssl enc -aes-256-cbc -salt -pbkdf2 -iter 600000 \
        -in "${ROOT_KEY}" -out "${ENC_FILE}" "${OPENSSL_PASS_ARGS[@]}"
fi
chmod 0400 "${ENC_FILE}"

# -----------------------------------------------------------------------------
# Verify the backup RESTORES before reporting success. A backup nobody has
# decrypted is a hope, not a backup.
# -----------------------------------------------------------------------------
VERIFY_TMP="$(mktemp)"
cleanup() {
    if [ -f "${VERIFY_TMP}" ]; then
        shred -u "${VERIFY_TMP}" 2>/dev/null || rm -f "${VERIFY_TMP}"
    fi
}
trap cleanup EXIT

echo "== Verifying restorability (decrypt + byte-compare with the source key) =="
if [ -n "${PASSPHRASE_FILE}" ]; then
    openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 \
        -in "${ENC_FILE}" -out "${VERIFY_TMP}" "${OPENSSL_PASS_ARGS[@]}"
else
    printf '%s\n' "${PASS_1}" | openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 \
        -in "${ENC_FILE}" -out "${VERIFY_TMP}" "${OPENSSL_PASS_ARGS[@]}"
fi
if ! cmp -s "${VERIFY_TMP}" "${ROOT_KEY}"; then
    echo "FATAL: the restored copy does not byte-match the source key." >&2
    echo "       DO NOT rely on ${ENC_FILE} — removed." >&2
    rm -f "${ENC_FILE}" "${ENC_FILE}.sha256"
    exit 1
fi

# Integrity manifest for the ledger (sha256 of the ENCRYPTED blob)
SHA="$(sha256sum "${ENC_FILE}" | awk '{print $1}')"
printf '%s  %s\n' "${SHA}" "${ENC_FILE}" > "${ENC_FILE}.sha256"
chmod 0400 "${ENC_FILE}.sha256"

# -----------------------------------------------------------------------------
# Optional: remove the root key from the online volume. The running CA signs
# with the INTERMEDIATE only; the root key's correct home after this backup is
# the safe. Only ever done after the verification above succeeded.
# -----------------------------------------------------------------------------
if [ "${REMOVE_SOURCE}" -eq 1 ]; then
    echo ""
    echo "== --remove-source: removing the root key from the step-ca volume =="
    echo "   ${ROOT_KEY}"
    echo "   The CA keeps running (it signs with the intermediate); the root key"
    echo "   now exists only in the verified offline copy."
    rm -f "${ROOT_KEY}"
fi

echo ""
echo "================================================================"
echo "  Root CA key backup complete (verified restorable)"
echo "================================================================"
echo "  Encrypted file: ${ENC_FILE}"
echo "  SHA-256:        ${SHA}"
echo ""
echo "  NEXT STEPS:"
echo "  1. Verify the backup on a DIFFERENT machine:"
echo "     openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -in <copy-of-${ENC_FILE##*/}> -out /tmp/test.key -pass stdin"
echo "     step certificate fingerprint /tmp/test.key   # compare to the step-ca root"
echo "  2. Physically secure the USB stick in the safe."
echo "  3. In production: split the passphrase via Shamir's secret sharing"
echo "     (3 of 5 Lead Engineers needed to reconstruct)."
echo "  4. Optional secondary copy of the ENCRYPTED blob to MinIO bucket"
echo "     she-ca-backup (read-only after write) — the blob only, NEVER the"
echo "     passphrase, and never unencrypted."
echo "  5. If --remove-source was not passed, schedule it: the online volume"
echo "     should not keep the root key once the offline copy is verified."
echo "================================================================"

# Scrub the interactive passphrase from the environment
unset PASS_1 PASS_2 2>/dev/null || true
