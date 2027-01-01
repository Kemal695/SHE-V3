# SHE V3 — KinCony-parity Step 5g / M5 firmware slice (single relay write path + 10 ms input scan)

Status: host-battery green, target build green, 2027-01-01. Baseline:
master `75731e9` (after PR #155, M4 complete). Design reference:
`SHE-V3-KINCONY-PARITY-DESIGN.md` v1.1 §4.4, §4.10, §5, §6, §7 (M5 row),
`docs/v3-specs/V3-MULTIBOARD-FIRMWARE.md` §5.4/§5.5, and the §10f
single-writer battery contract added in design v1.1.

## 1. What this slice is

M5 turns the M4 live-I/O contract into real hardware I/O. It delivers two
interlocking pieces:

1. **Step 5g** — the switch-mode resolution engine (`she_input_scan`) that
   reads every configured input line on a 10 ms cadence, debounces it through
   `she_sw_feed()` (`switch_state.c`), and resolves an accepted event into a
   relay command through **the single relay write path**.
2. **M5** — the `/she/io` and `/she/relay/{ch}` HTTP endpoints and the
   per-output `delay_s` / `interlock` semantics that make the embedded Monitor
   page live.

The architectural center is `she_out_apply(ch, on, source)` in `main/io/she_out.c`.
Design §4.10 enumerates every writer in the firmware; **all of them funnel
through this one function** (or will, as the remaining protocol writers are
migrated in M6–M8). `source` is retained for the audit trail. The host battery
`test_switch_runtime.c` (§10f) runs one test per `she_out_source_t` value and
asserts interlock and auto-off delay outcomes are identical across all 11
sources.

`she_out.c` is pure C behind a `she_out_io_t` vtable — the exact discipline
M4 used for `she_auth` / `she_settings`: no ESP-IDF includes, no allocation,
no FreeRTOS primitives, all state in a caller-owned `she_out_t`. The host
battery compiles the same source the ESP-IDF image compiles.

Files (paths as they land in the repo):

| File | Content |
|---|---|
| `main/io/she_out.h` + `she_out.c` | `she_out_source_t` (11 writers), `she_out_status_t`, `she_out_io_t`, `she_out_t`; `she_out_init`, `she_out_reload`, `she_out_apply` (bypass truth, interlock fan-out, auto-off delay arm, cmd/audit/save), `she_out_tick` (mismatch timers + delay expiry through `SHE_OUT_SRC_DELAY`), `she_out_scan` (10 ms debounce + switch-mode resolution / observation), `she_out_boot` (descending restore replay + §5.5.2 rule 4 per-mode boot reconciliation), `she_out_observe`, and `/she/io` view helpers |
| `main/io/she_out_target.h` + `she_out_target.c` | ESP-IDF target glue: binds `she_out_io_t` to `relay_set`/`relay_get`/`relay_profile_poll_inputs`/`relay_profile_sync`/`relay_save_state`/`esp_timer_get_time`, reads `SHE_NVS_KEY_RELAY_STATE` from `SHE_NVS_NAMESPACE`, boots `she_out_boot()` (Step 5j) after Step 5h config and Step 5i settings/auth, and starts the `she_input_scan` FreeRTOS task (priority 2, 2048 B stack, 10 ms cadence) when `line_n > 0` |
| `main/relay_profile.h` + `relay_profile.c` (hunk) | `relay_profile_poll_inputs()` — reads every present `in_chips[]` expander in one `i2c_master_read_from_device` transaction per chip, flattens `line_mask` bits into `lines[]`, normalizes active-low PCF8574/PCF8575 inputs so `true` means asserted |
| `main/switch_state.c` (hunk) | `she_ch_set_cmd()` no longer sets `mismatch=true` immediately on a new command; `FW-SW-04` is raised only by `she_ch_tick()` after 2 s of persistent `cmd != obs` |
| `main/main.c` (hunk) | Step 5j calls `she_out_target_boot(s_board)` under `CONFIG_SHE_UNIVERSAL_IMAGE` after Step 5i; Step 4's unconditional `relay_restore_state()` is guarded out on universal images so restore replay happens config-aware in Step 5j |
| `main/parity/she_parity.c` (hunk) | `GET /she/io` (`{ts, relays[], inputs[], sensors}` with `FW-AU-07` 2 req/s per session, PoP exempt) and `POST /she/relay/*` (`{on:true\|false\|"toggle"}` → `she_out_apply(..., SHE_OUT_SRC_APP)` → `{ok, relays[]}`, `403 FW-SW-02` on bypass, `500 FW-SW-06` on I/O error); settings PUT/import call `she_out_target_refresh()` so `delay_s`/`interlock` apply live |
| `main/CMakeLists.txt` (hunk) | adds `io/she_out.c`, `io/she_out_target.c` to the universal-image component |
| `host-verify/test_switch_runtime.c` | §10f battery: 258 checks, fake hardware vtable, 4-relay/4-line fixture with feedback line, interlock group and delay; one test per writer plus bypass, observations, restore replay, boot reconciliation, debounce, mismatch, settings reload, bounds, I/O error |
| `host-verify/run.sh` (hunk) | new §10: battery in two ABI passes (`-O1`, `-O2 -funsigned-char`) + 1500 B stack-frame ceiling gate on `io/she_out.c` |

The embedded parity page (`parity/web/parity_page.html`) already calls `/she/io`
and `/she/relay/{ch}` and tolerated their absence via `jgetSafe` in M4; with
these routes registered, the Monitor page becomes live without page edits.
`max_uri_handlers = 48` and `uri_match_fn = httpd_uri_match_wildcard` (both
landed in M4) cover the two new routes including the `/she/relay/*` wildcard.

## 2. Contract traceability (design §4.4 / §4.10 / §5 → battery check)

| Contract | Where enforced | Battery assertions |
|---|---|---|
| One write path (§4.10) | `she_out_apply()` — every writer enters here | `10c`: loop over all 11 `she_out_source_t` values asserting identical interlock (ch 0 on → ch 1 on turns ch 0 off) and 5 s auto-off (ch 2 off at t=6000 with `last_source=DELAY`), `saved_mask`, `writes` unchanged |
| `bypass_feedback` truth (FW-SW-02) | `she_out_apply()` refuses `o->bypass[ch]`; `handler_relay()` maps `SHE_OUT_BYPASS` → 403 | `10d`: bypass channel never driven, `SHE_OUT_BYPASS`; observations via `she_out_observe()` call `sync_obs` (shadow only) and never `write_relay` |
| Interlock | `she_out_apply()` turns off every other non-bypass member of the channel's non-zero group before writing | `10c` (all 11 sources) + `10e` restore replay |
| Auto-off delay | `she_out_apply()` arms `auto_off_at[ch] = now + delay_s*1000` (capped at `SHE_OUT_DELAY_MAX_MS`); `she_out_tick()` fires expiry via `she_out_apply(..., SHE_OUT_SRC_DELAY)` | `10c` (all 11 sources), `10i` bounds |
| Descending restore replay (§4.10) | `she_out_boot()` replays `restore_mask` from high channel to low, applying `restore_policy=off` and `force_off_mask` first | `10e`: interlock groups end with the lowest-numbered member on; policy `off` and `force_off` bits force off |
| Boot reconciliation (§5.5.2 rule 4) | `she_out_boot()` applies `she_sw_boot()` per line after the replay so observed physical truth wins over a stale command | `10f`: momentary/latching/2way boot outcomes, observation reconciliation |
| 10 ms scan + debounce + switch modes (Step 5g) | `she_out_scan()` → `she_sw_feed()` → `SHE_SW_EVT_TOGGLE`/`SET` → `she_out_apply(..., SHE_OUT_SRC_SWITCH)`; `SHE_SW_EVT_OBSERVE` → `she_out_observe()` | `10g`: 10 ms cadence, 3-read debounce, momentary toggle, latching level-follow, 2way inversion (`lamp = wall XOR relay`) |
| `cmd`/`obs`/`reported` + FW-SW-04 | `switch_state.c` `she_ch_tick()` raises `mismatch` after `SHE_CH_MISMATCH_MS` 2000 ms of persistent `cmd != obs`; `she_out_relay()` returns `reported` | `10h`: mismatch raised after 2 s, cleared on observation reconciliation, `obs_lost` degrades to `cmd`; `test_switch_modes.c` 57/57 |
| Live settings reload | `she_out_reload()` re-reads `delay_s`/`interlock` from `she_settings_t`; called by `she_out_target_refresh()` on settings PUT/import | `10i`: reload changes delay/interlock without disturbing active timers |
| `GET /she/io` | `handler_io()`; `FW-AU-07` via `she_auth_io_allow()` | httpd layer + battery view helpers |
| `POST /she/relay/{ch}` | `handler_relay()`; `SHE_OUT_SRC_APP`; 404 `FW-SW-03`, 422 `FW-SW-03`, 403 `FW-SW-02`, 500 `FW-SW-06` | `10c` (APP source) + live acceptance |

## 3. Decisions taken in this slice (within the approved design)

1. **Restore replay relocated to Step 5j on the universal image.** §4.10 says
   the replay runs after the function-config load and the settings load (the
   write path is config-aware: `restore_policy`, `force_off_mask`, `delay_s`,
   `interlock` all come from Step 5h/Step 5i). Step 4's unconditional
   `relay_restore_state()` is therefore guarded out under
   `CONFIG_SHE_UNIVERSAL_IMAGE`, and `she_out_target_boot()` replays the saved
   NVS mask in Step 5j with the cold-boot all-off write still first (Step 3a).
   This is the "relocation is documented in the slice's decision 3" note in
   design §4.10.
2. **The input scan task is the only Step 5g poller.** `she_input_scan`
   (priority 2, 2048 B stack, 10 ms) polls the profile expanders once per chip
   via `relay_profile_poll_inputs()`, then calls `she_out_scan()` and
   `she_out_tick()` in that order. It starts only if `line_n > 0`; on a board
   with no scanned input lines the task is not created and the log says so.
3. **Electrical normalization happens once, at the expander read.**
   `relay_profile_poll_inputs()` returns `true` when a PCF8574/PCF8575 input
   bit is cleared (active-low contact asserted); `cfg.inverted` in
   `she_sw_feed()` is the only remaining polarity transform in the core, so
   the battery and target see identical normalized levels.
4. **Observations never write the relay.** A feedback line produces
   `SHE_SW_EVT_OBSERVE`, which calls `she_out_observe()` — it updates `obs`
   and the shadow via `sync_obs()` (no I2C write to the output expander) and
   performs an idempotent `save_state()`. Commanded state is only ever changed
   by `she_out_apply()`.
5. **`she_ch_set_cmd()` restarts the mismatch window.** A new command clears
   `mismatch` / `mismatch_ms` immediately; `FW-SW-04` is only raised by
   `she_ch_tick()` after 2 s of persistent `cmd != obs`. This matches the
   `she_ch_init` comment and prevents a false positive on every relay toggle.
6. **`she_out_t` lives in static storage on target.** The singleton `S_OUT`
   plus `S_LINES[SHE_OUT_IN_MAX]` and `S_BOARD` are module statics in
   `she_out_target.c`, never stack or heap allocations. The 4 KiB httpd
   workers hold no `she_out_t` on their stacks.
7. **`/she/io` rate budget applies to sessions, not machine PoP.** `FW-AU-07`
   (2 req/s) is enforced on session-authenticated requests via
   `she_auth_io_allow()`; PoP machine requests are exempt so existing tooling
   keeps working.

## 4. Memory shape (§6 budget check)

- `she_out_t`: 32 channels × (`she_ch_state_t` + `delay_s` + `auto_off_at` +
  `interlock` + `last_source`) + 32 lines × (`she_sw_input_t` + `inputs` +
  `obs_line`) ≈ 3.4 KB, one module static on target (DRAM, not the 44 KB
  heap pool).
- `she_input_scan` task: 2048 B stack (design §6 scan task 3 KB).
- Frames: xtensa `-fstack-usage` measured on the target compiler with the
  actual uni32 flags, all far below the 1500 B ceiling (§8c):
  `io/she_out.c` 64 B, `io/she_out_target.c` 80 B, `relay_profile.c` 80 B,
  `switch_state.c` 64 B, `parity/she_parity.c` 352 B, `main.c` 336 B.
  Host-ABI proxy `io/she_out.c` 160 B (ceiling 1500).

## 5. Verification performed

- **Host battery (`run.sh` §10, w64devkit gcc 16.2.0):** 258 checks, 0
  failures in both `-O1 -std=gnu17 -Wall -Wextra -Werror` and
  `-O2 -funsigned-char` passes; `io/she_out.c: max frame 160 B (ceiling 1500)`.
- **Existing `switch_state.c` battery:** `test_switch_modes.c` 57/57 green
  after the mismatch-window fix.
- **ESP-IDF v5.1.4 `uni32` target build (local, `scripts/run-idf.py`, CI-equivalent
  with `SHE_COMPONENT_MANAGER=1` so `espressif__mdns` is included):**
  1242/1242 steps, clean link (`she-firmware.bin` 0x1c5640 = **1,857,088 B**) —
  **+6,064 B** over M4's 1,851,024 B (design §6 estimated ~7 KB for Step 5g),
  leaving **88,512 B (86.4 KiB)** under the 1,945,600 B warning line and
  108,992 B under the 1,966,080 B app slot. Only pre-existing legacy
  ADC deprecation and SNTP redefinition warnings; zero warnings from the new
  Step 5g/M5 sources.
- **CI:** `host-verify/run.sh` §10 and `firmware-uni32` size gate run on
  ubuntu-24.04 / `espressif/idf:v5.1.4`.

Reproduce locally (host battery):
`gcc -O1 -std=gnu17 -Wall -Wextra -Werror -I firmware/v3/main -I firmware/v3/host-verify -o test_switch_runtime firmware/v3/host-verify/test_switch_runtime.c firmware/v3/main/io/she_out.c firmware/v3/main/switch_state.c && ./test_switch_runtime`
(the same commands are in `run.sh` §10).
