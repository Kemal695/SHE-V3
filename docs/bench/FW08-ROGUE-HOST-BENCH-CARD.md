# FW-08 — rogue-host bench card

**Purpose:** close the last evidence gap on FW-08 ("broker hijack via
unauthenticated LAN discovery persisted to NVS"). The code landed in PRs
#52/#53 (`net_discovery.c`'s mTLS gate); what is missing is the bench run
that proves a hostile host on the LAN is **not** adopted. This card is the
exact procedure — run it once, attach the serial log, and flip the row to
CLOSED with the log path.

**Threat being tested:** before the gate, any host on the /24 that answered
`GET /actuator/health` with `"status":"UP"` was adopted as the backend and
persisted to NVS — so a rogue access point could point every board on the
LAN at an attacker's broker. The gate adds a full mTLS handshake on 8883
that must chain to the embedded SHE CA, be valid for the exact adopted
address (SAN), and accept the device certificate. There is deliberately no
ungated mode (`net_discovery_probe` refuses without certificate material).

## Setup

| Item | Requirement |
|---|---|
| Board | any SHE board with the post-#53 image, serial console attached |
| Rogue host | a second machine or phone hotspot on the same /24, serving `/actuator/health` → `{"status":"UP"}` on 8080 |
| Rogue TLS | the same host listening on 8883 with **any** certificate (self-signed is the point) |
| Real backend | the real stack running on the bench (or stopped — see case 3) |

The rogue host must answer the health probe (that is step 1 of the gate) and
fail the mTLS step (that is the fix). A plain HTTP server is enough:

```bash
# on the rogue host — health endpoint only
python3 -m http.server 8080   # then add a file named actuator/health containing {"status":"UP"}
```

## Checklist

### 1. Healthy rogue host is rejected (the core claim)

1. Boot the board on the bench LAN with the rogue host serving health on 8080
   and a self-signed TLS listener on 8883.
2. Watch the serial log. Expected, in order:
   - `[net_discovery] health UP from 192.168.x.y` (the plaintext filter passes);
   - a TLS-gate failure line (handshake rejected: certificate not chained to
     the SHE CA / SAN mismatch);
   - **no** `adopting backend 192.168.x.y` line and **no** config publish to
     the rogue address.
3. Power-cycle the board and confirm it still boots with the previous
   backend address (the rogue address was never persisted to NVS).

**Pass:** rogue address never adopted, never persisted.

### 2. Healthy host with a CA-signed but wrong-SAN certificate is rejected

1. Serve a certificate chained to the SHE CA but issued for a different
   address (or a different name) on 8883.
2. Confirm the gate rejects it (SAN check), and again nothing is persisted.

**Pass:** chain alone is not enough; the address must match.

### 3. The real backend is still adopted

1. Start the real stack on the bench (health UP on 8080, mTLS on 8883 with
   the real server certificate and the device cert accepted).
2. Confirm the board adopts the real address and the MQTT session comes up.

**Pass:** the gate does not block the legitimate backend (no over-blocking).

### 4. No-gate build refuses to run discovery

1. Flash a build with the gate material compile-time removed (or call the
   probe with an empty `net_discovery_gate_cfg_t` from a test harness).
2. Confirm `net_discovery_probe` returns `ESP_ERR_INVALID_ARG` and no scan
   result is adopted.

**Pass:** there is no "ungated" fallback path.

## Evidence to attach

- Serial log covering cases 1–3 (one boot each, with timestamps).
- The rogue host's HTTP/TLS setup lines (one screenshot or shell transcript).
- The board's NVS `backend_host` value before and after case 1 (should be
  unchanged).
- Result line per case: PASS/FAIL with the operator's name and date.

## Closure

When cases 1–4 pass, update `docs/FINDINGS-REGISTER.md` row FW-08 from
PARTIAL to CLOSED, citing the serial-log path (same convention as the FW-07
bench evidence in `docs/FIX-REPORT.md`).
