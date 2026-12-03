# Decisions D1–D4 — recorded 2026-12-03 (owner confirmed via Round-3 DECISION-MEMO)

All four recommendations from `SHE-Round3-NextMoves/decisions/DECISION-MEMO.md`
were accepted by the owner on 2026-12-03. One reply cleared four register
blockers.

## D1 — LAN PoP stays persistent (`A`) → ADR-015

FW-07 half 2 resolved: the PoP stays in `fctry` NVS behind flash encryption;
the brute-force risk is closed by the per-source 401 backoff. Recorded as
**ADR-015** in `docs/v3-specs/V3-SECURITY-MODEL.md` §12.
**Unblocks:** FW-07's remainder is now pure code — the backoff patch lands as
its own wave with a host-verifiable harness (QUA-02 pattern).

## D2 — MOB-02: pin the device cert, TOFU grandfather (`A`)

The mobile `badCertificateCallback = (_, __, ___) => true` MITM window closes
by verifying the device's factory certificate (carried in provisioning/claim
data), with a user-confirmed TOFU fallback for pre-existing boards. No
firmware change (the device already serves the right cert,
`local_ctrl.c:524-528`).
**Effort:** M (backend node-payload field + mobile verification + fallback UX).
**Unblocks:** MOB-02 implementation.

## D3 — MOB-04: hybrid voice — on-device default, opt-in cloud for hold-to-talk (`C`)

**MOB-04 is CLOSED as a product decision.** Wake word stays on-device
(Picovoice path when R16 is benched); cloud STT is a per-user toggle applied
to hold-to-talk commands only, never continuous; UI states the Android limits
honestly (force-stop kills the recognizer, Doze suspends it, mic is
exclusive — `robi-phase4-wake-word.md`). Any future voice work scopes against
this decision.

## D4 — FW-01: implement the canonical on-chip key flow (`A`)

Firmware generates its ECDSA P-256 keypair on-chip; the factory sees only the
CSR and step-ca signs; the private key never leaves the device
(`V3-FACTORY-OPS.md` §3). **Sequenced after FW-08 closes and the FW-07 backoff
wave lands** (the backoff wave is the natural vehicle to start it). Final
closure requires one unit provisioned through the new flow passing QC on the
factory floor — evidence, per the register's rule.
**Effort:** L (firmware + factory tooling + process docs).

## Scoreboard effect

- MOB-04 CLOSED → scoreboard **65/90** closed-or-partial.
- FW-07 remainder and MOB-02 are now unblocked code work (no decision pending).
- FW-01 is scheduled (post-FW-08), no longer decision-blocked.
