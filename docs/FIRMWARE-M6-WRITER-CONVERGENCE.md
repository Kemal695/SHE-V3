# FIRMWARE-M6-WRITER-CONVERGENCE — bench desync + toggle fix

Bench findings (2027-01-02, board 192.168.1.18, image after PR #157):

1. **Web page cannot apply changes reliably** — after several automated logins
   the device hits the 4-session device-wide cap (`POST /she/login` →
   `429 FW-AU-06 {"reason":"session limit reached"}`); the page showed the
   misleading "Wrong username or password" toast because it had no
   FW-AU-06 branch.
2. **App ↔ web bidirectional desync** — two divergent relay write authorities:
   * `POST /she/ctrl` (mobile app LAN path) wrote `relay_set()` directly,
     **bypassing she_out** — the web page's `/she/io` never saw app toggles.
   * Web/MQTT writes through `she_out_apply` never updated the device param
     store (`last_value`/`dirty`), so the app's `/she/info` and telemetry
     never saw web toggles.
3. **Light tile works once then goes silent** — light channels 0–7/16–23 have
   `has_obs=true` from the bench24 AC feedback lines; with no lamp wired the
   observation never asserts, so `toggle = !reported` recomputed `!false =
   true` on every press (relay flipped invisibly) and the tile stayed OFF.

## Fix

| Change | File |
|---|---|
| `she_out_adopt_cmd()` — adopt an externally-driven relay state (cmd/audit/`on_change`/save, **no** hardware write, bypass refused) | `io/she_out.{c,h}` |
| `she_out_poll_channel()` — fresh observation of one channel's feedback line before a handler answers | `io/she_out.{c,h}` |
| `she_out_cmd()` — commanded-state accessor for toggle writers | `io/she_out.{c,h}` |
| `she_out_target_set_change_cb()` + `target_on_change` vtable wiring (passes `relay_get(ch)` post-write) | `io/she_out_target.{c,h}` |
| `local_ctrl_param_notify(ch, on, src)` mirrors channel changes into every writable bool param of the bound device; registered as the she_out change callback in `local_ctrl_start()` | `local_ctrl.{c,h}` |
| `handler_ctrl`: app LAN writes route through `she_out_apply(SHE_OUT_SRC_APP)` (interlock, auto-off, bypass truth, audit); AC-feedback lights keep absolute lamp semantics then **adopt** the resulting shadow | `local_ctrl.c` |
| `handler_relay`: toggle target = `!she_out_cmd()` for non-feedback channels (always alternates the relay); AC-feedback lights toggle = lamp flip via `input_monitor_set_light_absolute` + adopt; fresh `she_out_poll_channel()` before the response; response adds `cmd[]` array | `parity/she_parity.c` |
| `/she/io` adds `cmd[]` array | `parity/she_parity.c` |
| Page: FW-AU-06 distinct toast; `cmd`-vs-`relays` mismatch renders a dashed amber outline (`tile.pend`) with a tooltip pointing at lamp/ACIN wiring | `parity/web/parity_page.html` |
| §10j host battery: adopt_cmd (no hw write, hook fires, persisted, bypass refused), poll_channel fresh obs, cmd accessor, OOB no-ops — 276 checks green on both ABI passes, max frame 160 B | `host-verify/test_switch_runtime.c` |

## Truth-model notes

* Feedback channels report **physical truth**. On a real install the lamp
  follows within one 10 ms scan and the tile updates. On a bench with no lamp
  wired the tile correctly stays OFF while the relay alternates — the page now
  makes that state *visible* via the `pend` outline instead of looking dead.
* MQTT `params/remote` single-device writes still bypass she_out (follow-up);
  group writes already reconcile via `sync_group_params`. The local paths
  (web + app), which the bench symptoms came from, are fully converged.

## Verification

* Host battery §10: 276/276 checks, both `-O1 gnu17` and `-O2 unsigned-char`
  passes; `io/she_out.c` max stack frame 160 B (ceiling 1500).
* uni32 build: see PR description for the image size and step count.
