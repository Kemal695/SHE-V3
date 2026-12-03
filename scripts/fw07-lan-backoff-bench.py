#!/usr/bin/env python3
"""FW-07 bench: per-source 401 backoff on the LAN control API (ADR-015).

Run from any machine on the same LAN as the flashed board:

    python3 scripts/fw07-lan-backoff-bench.py <device-ip> <correct-pop> [--http]

With the factory cert in place the server is HTTPS on :443 (self-signed ->
certificate verification intentionally relaxed for the bench). --http targets
the DevKit plain-HTTP fallback.

Checks are calibrated to the firmware policy in
firmware/v3/main/auth_backoff.c: limit 5 failures / 60 s window, lock
30 s x 2^(burst-1), cap 1 h; the 429 body is
{"error":"auth_backoff","retry_after":N}. NOTE the first LOCK fires on the
5th failure, which itself still answers 401 — the 429 appears on the NEXT
request.

The transcript this prints is the device-side bench evidence for
FINDINGS-REGISTER FW-07; paste it into docs/FIX-REPORT.md under FW-07 and
flip the row to bench-confirmed.
"""
import argparse
import http.client
import json
import ssl
import sys
import time
import urllib.parse

PASS, FAIL = "ok  ", "FAIL"
failures = 0
_CONN = None       # one HTTPS connection; the board is heap-fragile


def check(name, cond, detail=""):
    global failures
    if cond:
        print(f"{PASS} {name}  {detail}")
    else:
        failures += 1
        print(f"{FAIL} {name}  {detail}")


def fresh_conn(base, ctx):
    """(Re)open one HTTPS connection; the board is heap-fragile."""
    global _CONN
    if _CONN is not None:
        try:
            _CONN.close()
        except Exception:
            pass
    parts = urllib.parse.urlsplit(base)
    if parts.scheme == "http":
        _CONN = http.client.HTTPConnection(parts.hostname, parts.port or 443,
                                          timeout=10)
    else:
        _CONN = http.client.HTTPSConnection(parts.hostname, parts.port or 443,
                                            timeout=10, context=ctx)
    return _CONN


def get(base, ctx, pop, retry_5xx=False):
    """One HTTP GET; retry only failures that cannot change auth state.

    The board's local HTTPS server is heap-constrained and can drop a
    connection before the HTTP response. Retrying a pre-response drop cannot
    double-count a PoP attempt. A 5xx is retried only for correct-PoP calls
    (the baseline and the post-lock checks), where the gate either clears
    state or returns 429 before any new failure can be counted. Wrong-PoP
    calls are never retried on an HTTP status.
    """
    global _CONN
    transient = None
    for attempt in range(8):
        try:
            conn = _CONN if _CONN is not None else fresh_conn(base, ctx)
            conn.request("GET", "/she/info", headers={"X-SHE-PoP": pop})
            r = conn.getresponse()
            status = r.status
            body = r.read().decode("utf-8", "replace")[:256]
            if retry_5xx and 500 <= status < 600:
                transient = RuntimeError(f"HTTP {status}: {body[:80]}")
                fresh_conn(base, ctx)   # drop the possibly-poisoned connection
            else:
                return status, body
        except (http.client.HTTPException, OSError) as e:
            transient = e
            fresh_conn(base, ctx)
        if attempt == 7:
            raise transient
        print(f"     transient local-server failure; retry {attempt + 1}/7",
              flush=True)
        time.sleep(0.8)
    raise AssertionError("unreachable")


def wrong_pop_sequence(base, ctx, count):
    """Send `count` wrong-PoP requests; return list of (code, body)."""
    out = []
    for _ in range(count):
        out.append(get(base, ctx, "000000000"))
        time.sleep(0.3)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ip")
    ap.add_argument("pop")
    ap.add_argument("--http", action="store_true",
                    help="target the DevKit plain-HTTP fallback")
    a = ap.parse_args()

    scheme = "http" if a.http else "https"
    base = f"{scheme}://{a.ip}:443"
    ctx = ssl._create_unverified_context() if scheme == "https" else None
    print(f"FW-07 LAN backoff bench against {base} (pop={'*' * len(a.pop)})")

    # 1. baseline: the correct PoP works (also clears any prior state)
    code, body = get(base, ctx, a.pop, retry_5xx=True)
    check("1 correct PoP -> 200", code == 200, f"got {code}")

    # 2. failures 1-4: plain 401s, no lock yet
    seq = wrong_pop_sequence(base, ctx, 4)
    check("2 wrong PoP x4 -> 401 invalid_pop",
          all(c == 401 and "invalid_pop" in b for c, b in seq),
          f"got {[c for c, _ in seq]}")

    # 3. the 5th failure arms the lock — but still answers 401
    code, body = get(base, ctx, "000000000")
    check("3 wrong PoP #5 -> 401 (lock armed on this fail)",
          code == 401 and "invalid_pop" in body, f"got {code}")

    # 4. the NEXT request is rate-limited, even with the correct PoP
    code, body = get(base, ctx, a.pop, retry_5xx=True)
    retry = 0
    try:
        retry = int(json.loads(body).get("retry_after", 0))
    except Exception:
        pass
    check("4 next request -> 429 auth_backoff (right PoP does NOT skip it)",
          code == 429 and "auth_backoff" in body and 25 <= retry <= 35,
          f"got {code} retry_after={retry}")

    # 5. wait out the first lock; the fresh window allows a full ladder again
    print(f"     sleeping {retry + 3}s for the lock to expire ...")
    time.sleep(retry + 3)

    # burst 2: 5 fresh failures re-arm, then the 6th request shows the
    # ESCALATED lock (30 x 2^1 = 60 s) — proof the ladder grows
    wrong_pop_sequence(base, ctx, 5)
    code, body = get(base, ctx, a.pop, retry_5xx=True)
    retry2 = 0
    try:
        retry2 = int(json.loads(body).get("retry_after", 0))
    except Exception:
        pass
    check("5 escalation: burst 2 -> retry_after ~60 (2x base)",
          code == 429 and 55 <= retry2 <= 70, f"got {code} retry_after={retry2}")

    # 6. wait out the escalated lock; the correct PoP is accepted again
    print(f"     sleeping {retry2 + 3}s ...")
    time.sleep(retry2 + 3)
    code, body = get(base, ctx, a.pop, retry_5xx=True)
    check("6 correct PoP after expiry -> 200", code == 200, f"got {code}")

    if failures == 0:
        print("FW-07 BENCH: ALL 6 CHECKS PASSED — paste this transcript into "
              "docs/FIX-REPORT.md and mark FW-07 bench-confirmed.")
        return 0
    print(f"FW-07 BENCH: {failures} check(s) FAILED")
    return 1


if __name__ == "__main__":
    sys.exit(main())
