/* =============================================================================
 * SHE V3 firmware — auth_backoff.h
 * =============================================================================
 * FW-07 (P2): per-source 401 backoff for the LAN control plane.
 *
 * Decision D1 (ADR-015, docs/v3-specs/V3-SECURITY-MODEL.md §12) keeps the LAN
 * PoP persistent in fctry NVS; this module is the companion requirement: a
 * brute-force throttle in front of every PoP check, so an attacker cycling
 * guesses at a 6-digit PoP does not get an unbounded number of tries.
 *
 * Policy (see auth_backoff.c for the reasoning behind each constant):
 *   - failures are counted per source IPv4 inside a sliding window;
 *   - reaching the limit locks the source out with an escalating duration;
 *   - a successful PoP clears the source's state entirely;
 *   - the table is RAM-only and small — it survives as long as the boot does,
 *     which matches the LAN threat model (the attacker is on the same LAN).
 * ==========================================================================*/
#ifndef SHE_AUTH_BACKOFF_H
#define SHE_AUTH_BACKOFF_H

#include <stdint.h>
#include <stdbool.h>

/* Record a failed PoP attempt from src_ip at time now_s. */
void auth_backoff_fail(uint32_t src_ip, uint32_t now_s);

/* Clear a source's state after a successful PoP. */
void auth_backoff_clear(uint32_t src_ip, uint32_t now_s);

/* True while src_ip is locked out (must be refused without a PoP compare). */
bool auth_backoff_locked(uint32_t src_ip, uint32_t now_s);

/* Seconds remaining in the current lockout (0 when not locked). */
uint32_t auth_backoff_retry_after(uint32_t src_ip, uint32_t now_s);

#endif /* SHE_AUTH_BACKOFF_H */
