# Firmware M1 — Board Profile Package (implementation record)

**Date:** 2026-12-31
**Spec:** `docs/v3-specs/V3-MULTIBOARD-FIRMWARE.md` v1.5 (§4, §5.1, §5.5, §9.1)
**ADR:** `docs/ADRs/018-board-descriptor-bsp.md` v1.5
**Status:** M1 slice landed and rebased onto master `6a435fa` — host batteries green (191 checks); ESP-IDF family build and bench cards are the next gates.

This is the first development increment after the owner directed development to start. It lands the parts of M1 that can be proven without the bench: the board profile table, the resolver with the required/optional exact-set probe, the profile-driven relay layer, the wall-switch state contract, the diagnostics surface, and the host batteries that gate them.

## What landed

| Area | Files | What it does |
|---|---|---|
| Board descriptor | `main/board/she_board.h` | Descriptor types: out/in chips (8/16-bit, per-chip capacity, preserve mask), thermocouple CS as a resource ref, sensor pins, buttons, I2C buses, the exact-set fingerprint with a **required/optional class per device**, resolver and probe APIs |
| Board data (annex layer) | `main/board/board_bench24.c`, `board_a24.c`, `board_a16s.c`, `board_kc868a8.c`, `board_devkit.c` | The five esp32-family profiles with provenance (`bench` / `doc`). The A24 carries the corrected CS bits 13/14/15 = ports P15/P16/P17 and a `0xF000` preserve mask (CS bits + idle bit 12); the bench unit keeps its measured 0x24/0x26/0x25 map. No unmeasured button table ships |
| Registry + resolver | `main/board/board_registry.c` | Profile table, `she_board_resolve()` (user override > factory > loud refusal; no scan), `she_board_probe()` (**required-output vs optional-input/clock classes**: a required chip absent or an unexpected device refuses; an optional device absent degrades and never disables the outputs), `she_board_desc_validate()` |
| Relay layer | `main/relay_profile.c/h` | Instantiates from the descriptor: PCF8574 + PCF8575, per-chip shadow + preserve mask, one mutex per chip, cold-boot all-off (preserve bits idle-high) / warm read-back, verify, CS-bit writes, `relay_profile_sync()` to reconcile the shadow after an observation, write-then-commit shadow on relay writes |
| Legacy dispatch | `main/relay_driver.c` | The public `relay_*` functions dispatch to the profile layer when it is active; the legacy per-SKU path is untouched for R4/R8/R16/DevKit |
| Wall-switch contract | `main/switch_state.c/h` | Debounce, boot baseline, momentary toggle, **latching level-follow** (the v1.4 correction), 2-way SET, bypass observation, and the per-channel `cmd`/`obs`/`reported` contract (mismatch, reconcile, race, feedback loss). The observation contract documents the caller rule: call only on the accepted OBSERVE event and sync the relay shadow |
| Boot integration | `main/main.c` | Step 1c resolution; Step 3a bus init + required/optional probe + profile relay init; refusal path (relays undriven, all-off on every refusal branch, LED blink when the pin is known, `/she/info` reason); optional devices absent degrade with a warning |
| Diagnostics surface | `main/local_ctrl.c` | `GET /she/diag/profiles`, `GET /she/diag/probe`, `POST /she/diag/select`, `POST /she/diag/clear` — FW-07 auth gate, `confirm:true` required, the pick must match the factory SKU and pass the exact-set probe before it is persisted; a wrong override can be cleared |
| Host batteries | `firmware/v3/host-verify/` (section 8 of `run.sh`) | `test_board_desc` (80 checks), `test_profile_table` (54), `test_switch_modes` (57) — 191 checks, all green |
| Build wiring | `main/CMakeLists.txt`, `main/Kconfig.projbuild`, `sdkconfig.uni32` | `SHE_UNIVERSAL_IMAGE`, `SHE_BOARD_INCLUDE_DEVKIT`, `SHE_REFUSAL_LED_GPIO`, the family defaults chain; the board sources compile only into the universal image |
| CI | `.github/workflows/ci.yml` | The existing `firmware-host-checks` job runs `host-verify/run.sh`, which now includes the three batteries (no duplicate job) |

## How to build

### Host batteries (no toolchain needed)

```bash
bash firmware/v3/host-verify/run.sh "$PWD"
```

Section 8 of the script compiles and runs the three batteries against the real shipped profile objects.

### Universal esp32-family image

```bash
cd firmware/v3
idf.py set-target esp32
idf.py -DSDKCONFIG_DEFAULTS="sdkconfig.defaults;sdkconfig.uni32;sdkconfig.prod" build
```

Factory provisioning writes `fctry:she_profile` (the profile key: `bench24`, `a24`, `a16s`, `kc868a8`) next to `fctry:device_sku`. An unprovisioned board refuses loudly (`FW-BR-04`) and recovers on `/she/diag/select`.

## What the host batteries prove

- Every shipped profile validates: per-chip capacity (12 relays on a 16-bit chip), `relay_slots ∩ preserve_mask = ∅`, exact relay coverage, chip addresses present in the fingerprint with the right class.
- The A24 thermocouple CS bits sit in the preserve mask (`0xF000`, CS bits 13-15 + idle bit 12) and never collide with relay bits (review R1).
- The probe classes: a required output chip absent refuses; an optional input/RTC absent degrades; an unexpected device refuses; the A8/A16S subset case fails in both directions.
- Resolver precedence: override > factory, unknown override dies, unprovisioned refuses, label mismatch refuses.
- Wall switch: debounce, baseline, held press, the momentary-as-latching blip, latching level-follow, 2-way, bypass observation, polarity, and the channel contract (mismatch after 2 s, observation reconciles, race resolves to observed, feedback loss degrades to commanded).

## Deliberately not in this slice

- **ESP-IDF compile of the family image.** This environment has no ESP-IDF toolchain; the target-only files (`relay_profile.c`, `main.c`, `local_ctrl.c`) follow the existing driver's IDF 5.x APIs and must be compiled by the M0.5 toolchain gate. The pure-C logic is compiled and tested with `-Wall -Wextra -Werror`.
- **ESP-IDF v6.1 I2C migration.** `relay_profile.c` uses the legacy `driver/i2c.h` API, which the M0.5 toolchain gate (v6.1.x) deprecates; the migration to `i2c_master` is part of M0.5.
- **Bench measurement (M0).** `board_bench24.c` leaves the on-board button source and the thermocouple CS wiring at `TBD`/0 until they are measured (O-2, O-3). Unmeasured values never ship.
- **The 10 ms input scan task, the NVS switch-mode store and the wall-switch integration into `input_monitor.c`** (M3). The state machine is landed and host-tested; the integration must call `relay_profile_sync()` on each accepted OBSERVE event so the relay shadow follows the physical truth.
- **The thermocouple driver (M2)** and the `relay_profile_write_bits()` consumer.
- **The A32 Pro / esp32s3 family image (M5)** — the table and the resolver are family-keyed and ready; the XL9535/W5500 drivers are not.
- **The A16S/A8 device-model entries.** `profile_build_for_sku()` still knows only the legacy SKUs (R4/R8/R16/R24); the A16S (`SHE-A16S`) and A8 (`SHE-A8`) node profiles are M6/M7 bring-up work. The board table and the resolver already carry those profiles.

## Next gates

1. **M0 bench session** — identify the bench board (O-1), measure the button mode (O-3) and the thermocouple CS wiring (O-2); fill `board_bench24.c` with `bench` provenance.
2. **M0.5 toolchain gate** — ESP-IDF v6.1.x (v5.5.x fallback), the I2C API migration, full-matrix rebuild, heap re-baseline, the §7 measurement build.
3. **M1 bench card** — `BENCH-BSP-CARD`: required/optional probe on hardware, refusal paths, warm-reboot read-back, `relay_selftest`.
