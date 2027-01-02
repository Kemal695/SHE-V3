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
| `main/local_ctrl.c` | `local_ctrl_param_notify()`: record the changed channel in a bitmask on switch/schedule/rule/delay writes (not HTTP/MQTT/restore); `local_ctrl_take_params_publish_mask()` lets the main loop pick it up. (The first version used a dedicated 2 KB `params_publish_task`; see the crash section below — it was removed.) |
| `main/main.c` | Main loop wakes every 200 ms: if the heap has room, takes the changed-channel mask and calls `mqtt_publish_params_local_channels()` — a delta `params/local` containing only the flipped `esp.device.switch` device(s). Full `sample_diagnostics()` + `mqtt_publish_params_local()` stays on a 60 s cadence (retried every 2 s while the heap is busy). |
| `main/she_mqtt.c` / `she_mqtt.h` | `mqtt_publish_params_local_channels(node, ch_mask)`: partial `params/local` for the masked relay channels only. The backend merges per device/param (`MqttCatalogIngestService.handleParamsLocal`), so a flip costs a ~200 B cJSON tree instead of the full ~8 KB node snapshot. |
| `host-verify/test_switch_runtime.c` | §10k: a latching DI on a channel with a board feedback line suppresses `has_obs`, drives the relay via `she_out_apply`, reports `cmd`, and accepts OFF; a channel with no DI switch keeps its feedback line. |

`bypass_feedback` and `2way_mains` channels (and channels with no DI switch)
keep their AC feedback line authoritative, so Family B / 2-way-mains wiring is
unchanged.

## Why this delivers two-way sync
For a `latching` DI channel, `reported = cmd` and every app/LAN/MQTT write goes
through the single `she_out_apply()` path. Wall switch → `she_out_apply(...,
SRC_SWITCH)` → `on_change` → `local_ctrl_param_notify()` → `Power` param +
channel bit in the publish mask → main-loop 200 ms tick → delta
`mqtt_publish_params_local_channels()` → app (≤500 ms). App → `she_out_apply()`
→ relay → same `on_change` chain, clean OFF, and `params/local` republish. No
dead AC sense line can swallow a command or desync the reported state.
`bypass_feedback` / `2way_mains` channels keep the AC feedback absolute-write
path and `reported = obs`.

## Latching semantics: toggle on EVERY flip (owner decision 2027-01-02)

Bench report after the crash fix: "close the latch switch → light ON, turn OFF
in the app, press the latch switch again (it opens) → the light must turn ON".
The v1.4 `latching` mode was **level-follow** (`SET(level)`), so the open edge
sent `SET(off)` and the wall plate could not bring the light back after an app
command while the rocker stayed closed.

Change (`switch_state.c` / `switch_state.h`):
- `event_for(SHE_SW_LATCHING, level)` now emits `SHE_SW_EVT_TOGGLE` on both
  accepted edges. `she_out_scan()` already turns TOGGLE into
  `she_out_apply(target, !relay, SRC_SWITCH)`, so every rocker flip toggles
  the light:
  `close → ON · app OFF · open → ON · app OFF · close → ON · open → OFF`.
- `she_sw_boot()` keeps a one-time power-up alignment: a closed rocker at boot
  sets the channel ON (physical position wins over a stale command once); every
  flip after that toggles.
- `momentary` (toggle on press), `2way_mains` (wall XOR relay) and
  `bypass_feedback` (observe only) are unchanged.
- The v1.4 "toggle desyncs the app" argument no longer applies: every relay
  write, including `SHE_OUT_SRC_SWITCH`, now converges the param store
  (`local_ctrl_param_notify`) and publishes a `params/local` delta (M6).

Tests: `test_switch_modes.c` latching block rewritten to TOGGLE/TOGGLE (and the
momentary-on-latching blip now expects TOGGLE/TOGGLE); `test_switch_runtime.c`
§10g updated and **§10l** added for the exact sequence above (close → app OFF →
open → ON, then app OFF → close → ON → open → OFF, app ON → close → OFF).
Bench verification (image 1,860,272 B / 0x1c60b0, flashed over COM3 2027-01-02):
host §10 runtime 303/303, switch_modes 52/52; app ON/OFF 4/4 in ~0.8 s per
command; board online (`is_online=t`), heap_free ~25 KB at boot.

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

## Offline after a latch-switch flip — 2 KB task stack overflow

Bench symptom (after the first fix landed): "after turning on the light using
the latch switch the device is getting offline" — the relay switched, then the
board vanished from the app.

Serial capture of the panic:

```
***ERROR*** A stack overflow in task params_pub has been detected.
Rebooting...
rst:0xc (SW_CPU_RESET),boot:0x17 (SPI_FAST_FLASH_BOOT)
```

Root cause: the deferred-publish helper was a dedicated `xTaskCreate(...,
"params_pub", 2048, ...)` task calling `mqtt_publish_params_local()`. The first
wall-switch flip overflowed the 2048-byte stack → panic reboot → MQTT LWT
"offline" → the app could no longer control the light. The reboot also raced
the MQTT TLS connect against an HTTPS handshake from the open admin page and
left the heap at ~400 B, so the board stayed offline after coming back.

Fix (this PR): delete `params_publish_task`; the wall switch only sets a
channel bitmask, and the main loop (main task, which already runs the 60 s full
publish) publishes a **delta** `params/local` for the changed relay(s) within
200 ms. A 200 B delta needs ~40× less heap than the full ~8 KB snapshot, so it
does not churn the heap while MQTT/TLS are under pressure. A heap guard
(free > 10 KB and largest block > 2.8 KB) defers the publish to a later tick if
a TLS handshake is in flight.

Bench verification (2027-01-02, image 1,860,256 B / 0x1c60a0):
- Board stayed up across the whole session (`uptime_s` 387 s after flash, no
  panic/reboot in serial; `heap_free` 32,652 / `heap_largest` 14,848).
- App `params/remote` ON/OFF cycle on Light 1: 4/4, `reported_value` follows
  the relay (`true→false→true→false`).
- Deferred delta path (SRC_DELAY via `PUT /she/settings/outputs`
  `delay_s=6`): relay auto-off at ~6 s, backend `reported_value=false` and
  `last_value=false` at +7.5 s — i.e. the delta publish, not the 60 s loop.
- Host battery §10: 286/286 checks.

### Follow-up (environmental)
The Chrome admin/parity page open on the PC polls `/she/io` with
`keep_alive=false` (a fresh TLS handshake every 1 s). With `IN_CONTENT_LEN=5120`
(~5.5 KB dynamic RX per session, PR #159), repeated aborted handshakes
fragment the heap into a TLS-retry stall (`httpd_accept_conn: session creation
failed`, `largest_block` ~2000 B). Power-cycle clears it; closing the Chrome
tab stops the storm. The main-loop publish is heap-guarded so it never adds
churn during a stall (the delta stays pending and goes out once the heap
recovers).

## Live switch-config re-apply — momentary mode had no effect until reboot (2027-01-02)

Symptom: after changing an input from `latching` to `momentary` on the web
config page and pressing Apply, the input kept toggling on both edges — it
still behaved like a latching rocker. The page itself showed `momentary`
because `she_config_import()` updates the in-RAM `s_cfg` immediately, but the
switch state machines in `she_out` were only built at boot:

- `she_out_init()` (called once from `she_out_target_boot()` → `main.c` Step 5j)
  derives the per-line `she_sw_config_t`, the `di_direct` feedback suppression,
  `obs_line[]`, `bypass[]` and `has_obs` from the config that was loaded at
  boot.
- `handler_config_import()` (`POST /she/config/import`) validated, committed
  and returned `ok: true` without asking `she_out` to re-derive anything, so
  the new mode only took effect after a power cycle — and the toast ("Functions
  applied") gave no hint that a reboot was needed.

Fix:

- `io/she_out.c`: the config-derivation block of `she_out_init()` is extracted
  into `derive_line_config()` and shared with the new
  `she_out_apply_config(o, board, cfg)`. The new entry point rebuilds every
  per-line state machine, the `di_direct` / feedback mapping, `bypass[]`,
  `has_obs` and the restore policy from the new config **without touching the
  relays**: `cmd`, `last_source` and a running `auto_off_at` timer are kept, and
  every input re-baselines on the next scan (`she_sw_input_init` clears
  `baseline`, so the first `she_sw_feed()` after the change is never an event).
  For channels that regain a feedback line (`momentary` → `disabled`), `obs`
  is re-seeded from the line level the same way `she_out_init()` does.
- `io/she_out_target.c`: `she_out_target_config_changed()` sets a pending flag;
  the 10 ms `she_input_scan` task runs `she_out_apply_config()` on its next
  tick (before `she_out_scan()`), so the re-config never races the scan over
  the per-line state machines and never adds stack to the httpd task.
- `local_ctrl.c` `handler_config_import()`: calls
  `she_out_target_config_changed()` when `she_config_import()` returns
  `SHE_CFG_OK`.

Result: changing an input's mode (latching ↔ momentary ↔ 2way_mains ↔
bypass_feedback ↔ disabled), polarity, target or debounce on the config page
takes effect at the next 10 ms scan with no reboot and no relay glitch. A
`momentary` input toggles on the accepted press only, release ignored, held
button = one toggle, and keeps the two-way app sync (the delta publish path is
unchanged).

Host tests: `test_switch_runtime.c` new **§10m** — latching → momentary
re-config writes no relay, keeps `cmd` and an armed auto-off timer, the first
scan is a baseline, press toggles / release is ignored / app OFF then press
toggles ON; a feedback channel switched to momentary becomes Family A
(`has_obs=false`, app OFF via `she_out_apply`) and switching it back to
`disabled` restores `has_obs` and re-seeds `obs` from the line. 331/331 checks
(both char-signedness passes), `test_switch_modes` 52/52, `test_func_config`
108/108.
