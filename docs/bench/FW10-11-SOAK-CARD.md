# FW-10 / FW-11 — device soak card

**Purpose:** close the two remaining Low firmware rows with the one thing
they still lack — a device soak. The code landed in PR #61 (FW-10: reconnect
backoff deferred out of the Wi-Fi event loop + retry cap that resets on
association; FW-11: LWT-topic leak, topic-builder OOM and NULL-log sites).
The host-verify harness proves the logic; this card proves it survives a
long run on a real board. Run the soak, attach the logs, flip both rows to
CLOSED.

## Setup

| Item | Requirement |
|---|---|
| Board | any SHE board with the post-#61 image, serial console attached |
| Duration | 24 h minimum (the heap/leak claims only mean something over a long run) |
| Network | an AP you can drop and restore at will (unplug the router, or `ip link set wlan0 down` on a software AP) |
| MQTT | the bench broker running, plus a way to watch retained messages |

## Part A — Wi-Fi event loop + retry cap (FW-10)

1. Boot the board and let it connect once. Confirm `Retrying Wi-Fi connect`
   lines are absent while the link is up (no busy retry loop).
2. Drop the AP. Expected, in order, on every attempt:
   - one `Retrying Wi-Fi connect (n/5) in <backoff>ms` line per attempt, with
     backoff 500 → 1000 → 2000 → 4000 → 8000 ms (cap 10 s);
   - the console stays responsive during the backoff (type a command in the
     factory console, or confirm the HTTP local-control endpoint still
     answers within a second) — the event loop is NOT blocked;
   - after 5 failed attempts the board stops retrying and logs the give-up
     line once (not a tight loop).
3. Restore the AP. Expected: the board reconnects within one retry cycle —
   the retry cap has RESET on association (this is the second half of the
   FW-10 fix). Confirm the next `Retrying Wi-Fi connect` counter starts at
   1/5 again, not continuing from a stale 5/5.
4. Repeat steps 2–3 five times. The board must reconnect every time.

**Pass:** console responsive during backoff; cap resets on association;
reconnect succeeds in 5/5 cycles.

## Part B — leaks and NULL-log sites (FW-11)

1. Note the free heap after boot (`heap` in the factory console, or the
   first heap log line). Write it down.
2. Leave the board running for 24 h with normal traffic: a scene toggle every
   10 min and one OTA status publish per hour is enough.
3. Every 4 h, record: free heap, MQTT session age, and whether any
   `topic_builder`/`cJSON` OOM line has appeared.
4. Expected after 24 h:
   - free heap drift < 5% from the post-boot value (the LWT-topic leak and
     the topic-builder leak would show as a steady downward stair);
   - MQTT session stays up (or reconnects cleanly on the broker restart
     below — a reconnect is fine, a leak is not);
   - zero NULL-dereference reboots (check `Guru Meditation` / reset reason in
     the boot log).

**Pass:** heap drift < 5% over 24 h, no OOM lines, no crash reboots.

## Part C — broker restart during the soak (both rows)

1. Restart the broker once in the middle of the 24 h window.
2. Expected: the board reconnects and republishes its status/config exactly
   once per MQTT connect (the FW-03 one-status-one-config contract), with no
   duplicate LWT topic registration and no topic-builder allocation failure.

**Pass:** one status + one config publish after reconnect; no OOM lines.

## Evidence to attach

- The full serial log (or a `grep` of it for `Retrying Wi-Fi`, `heap`,
  `Guru Meditation`, `OOM`, `LWT`) covering the whole soak.
- The 4-hourly heap table (heap, session age, OOM lines).
- The reconnect-cycle count for Part A (5/5 expected).
- Result line per part: PASS/FAIL with the operator's name and date.

## Closure

When Parts A–C pass, update `docs/FINDINGS-REGISTER.md` rows FW-10 and FW-11
from PARTIAL to CLOSED, citing the log path (same convention as the FW-07
bench evidence in `docs/FIX-REPORT.md`).
