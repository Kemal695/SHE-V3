# Firmware M6 — two-way wall switch / app sync on DI latch configs

Bench date: 2027-01-02. Follow-up to PR #159
(`docs/FIRMWARE-M6-CONFIG-CATALOG-AND-TLS.md`) and the 16-latch-switch config
applied to `SHE-24-AE5328`.

## Symptom
All 16 DI latch switches turn their lights ON, but the mobile app could not turn
a light OFF after the wall switch turned it ON; the web page and app also showed
a state that disagreed with the relay. The operator wanted two-way
communication between the wall switches and the mobile app.

## Root cause (reproduced live)
The 16 DI inputs (`0x20` DCIN1, `0x21` DCIN2) were configured as `latching`
(Family A, Kincony DI — level-follow, relay is the only actuator). But bench24
also declares 16 AC feedback lines (`0x22` ACIN1, `0x23` ACIN2 mapped to the 16
light channels), so `input_monitor_ac_feedback_enabled()` returned `true`
(board-level `feedback_line_n > 0`). Two consequences:

1. `she_out_init()` seeded `has_obs = true` on all 16 light channels from
   `board->feedback_lines`, so `reported = obs` (the AC sense line), which on
   this bench reads "lamp OFF" even with the relay energised.
2. All three app-facing write paths (`handle_params_remote` in `she_mqtt.c`,
   `handler_relay` in `she_parity.c`, `handler_ctrl` in `local_ctrl.c`) gated
   the AC-feedback absolute-write branch on the **board** flag alone, so light
   commands went through `input_monitor_set_light_absolute()` (lamp = wall XOR
   relay). That function reads `sensed_ac(li)` and refuses to pulse the relay
   when `sensed_ac == on`:

   ```
   app ON  -> "Light 1 -> ON (lamp was OFF) — pulsing relay ch 0"  cmd[0]=True reported[0]=False
   app OFF -> "Light 1 already OFF — relay left alone"             (no write, no publish)
   ```

   The app's OFF command became a no-op and `params/local` was never republished.

The two wiring families (spec §5.5.1) were conflated: a per-channel switch mode
must decide the family, not the board's `feedback_line_n`.

## Fix

| File | Change |
| --- | --- |
| `main/io/she_out.c` | `she_out_init()`: compute `di_direct[ch]` from configured `latching`/`momentary` DI inputs; skip seeding `obs_line[]`/`has_obs` from `board->feedback_lines` for those channels. Add `she_out_channel_has_feedback(o, ch)` returning `o->ch[ch].has_obs`. |
| `main/io/she_out.h` | Declare `she_out_channel_has_feedback()`. |
| `main/she_mqtt.c` | `handle_params_remote()`: gate the AC absolute-write branch on `she_out_channel_has_feedback(out, d->channel)`; `latching`/`momentary` DI channels go through `she_out_apply()`. |
| `main/parity/she_parity.c` | `handler_relay()`: same channel-level gate on `is_ac_light`. |
| `main/local_ctrl.c` | `handler_ctrl()`: same channel-level gate (under `CONFIG_SHE_UNIVERSAL_IMAGE`). |
| `main/local_ctrl.c` | `local_ctrl_param_notify()`: set a pending flag on switch/schedule/rule/delay changes (not HTTP/MQTT/restore); a 100 ms `params_publish_task` coalesces rapid flips and calls `mqtt_publish_params_local()` so a wall-switch flip reaches the phone app within the §5.5.2 ≤500 ms budget instead of the 60 s main loop. |
| `host-verify/test_switch_runtime.c` | §10k: a latching DI on a channel with a board feedback line suppresses `has_obs`, drives the relay via `she_out_apply`, reports `cmd`, and accepts OFF; a channel with no DI switch keeps its feedback line. |

`bypass_feedback` and `2way_mains` channels (and channels with no DI switch)
keep their AC feedback line authoritative, so Family B / 2-way-mains wiring is
unchanged.

## Why this delivers two-way sync
For a `latching` DI channel, `reported = cmd` and every app/LAN/MQTT write goes
through the single `she_out_apply()` path. Wall switch → `she_out_apply(...,
SRC_SWITCH)` → `on_change` → `local_ctrl_param_notify()` → `Power` param +
publish flag → 100 ms `params_publish_task` → `mqtt_publish_params_local()` →
app (≤500 ms). App → `she_out_apply()` → relay → same `on_change` chain, clean
OFF, and `params/local` republish. No dead AC sense line can swallow a command
or desync the reported state. `bypass_feedback` / `2way_mains` channels keep the
AC feedback absolute-write path and `reported = obs`.

## Verification (2027-01-02, bench 192.168.1.18, image 1,859,616 B / 0x1c5fe0)
Host battery §10: 286/286 checks (was 276, +10 for §10k); §10 switch_modes
57/57. uni32 build 1279/1279, 5% free.

App `params/remote` ON/OFF cycle on Light 1 (ch 0) with the 16-latch config and
AC-feedback board:
```
app True  -> /she/io relays[0]=True  cmd[0]=True  | backend Power=True
app False -> /she/io relays[0]=False cmd[0]=False | backend Power=False
app True  -> /she/io relays[0]=True  cmd[0]=True  | backend Power=True
app False -> /she/io relays[0]=False cmd[0]=False | backend Power=False
```
(previously `app OFF` produced "Light 1 already OFF — relay left alone" with
`relays[0]=False cmd[0]=True` and no cloud update).

### Follow-up (environmental)
The Chrome admin/parity page open on the PC polls `/she/io` with
`keep_alive=false` (a fresh TLS handshake every 1 s). With `IN_CONTENT_LEN=5120`
(~5.5 KB dynamic RX per session, PR #159), repeated aborted handshakes
fragment the heap into a TLS-retry stall (`httpd_accept_conn: session creation
failed`, `largest_block` ~2000 B). Power-cycle clears it; closing the Chrome
tab stops the storm. `params_publish_task` skips building the ~8 KB publish
tree while MQTT is offline so it does not add heap churn during a stall.
