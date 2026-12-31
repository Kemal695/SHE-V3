# Bench trial — universal image (`she-uni-esp32`) on the 24-relay bench unit

**Date:** 2026-12-31 · **Image:** `she-uni-esp32.bin` = 1,862,256 B (master `d05a20f`, PR #150) · **Profile:** `bench24` (provenance `bench`, O-1 identity still pending)

> **Update 2027-01-01 — first bench boot fixes.** The first flash booted, resolved `bench24` and passed the exact-set probe, then exposed three firmware bugs fixed in the follow-up PR: (1) `CONFIG_SPIRAM=n` in `sdkconfig.uni32` (classic ESP32 has no PSRAM; boot aborted before `app_main`); (2) `rp_bus_init`/`input_monitor_init` treated the legacy driver's "already installed" `ESP_FAIL` as fatal → Step 3a refusal; now idempotent; (3) the universal build still used the `CONFIG_SHE_R24` compile gates (CD4051 Step 3b, sensors, input monitor, AC absolute-set) and left `button_task` armed on GPIO0 (a 5 s BOOT hold factory-reset the board). Steps 3b/3d/5b/5c/12 are now profile-driven and the button task is disabled on the universal image. Current image: **1,792,464 B (1.709 MiB)**.

This is the first boot of the universal image on the measured 24-relay bench unit. It is **USB-only** — §4.5 forbids OTA-migrating a legacy board to the universal image (no `fctry:she_profile`, and the partition CSV must match the family standard). After this flash, future universal→universal updates can go OTA.

## Safety — before you start

- **Disconnect all mains load from the relays.** A wrong pin map on a 10 A relay board is a real hazard; the first boot must be dry.
- **Back up the existing `fctry` partition** (`0x5C0000`, 64 KB). It holds the board's identity/PoP/cert. Read it out before overwriting:
  ```
  "C:\Espressif\python_env\idf5.1_py3.11_env\Scripts\python.exe" -m esptool --chip esp32 --port COM3 --baud 115200 read_flash 0x5C0000 0x10000 fctry-backup.bin
  ```
- The CH340 auto-reset on this board is flaky. **Manual download mode** is the reliable path: hold **BOOT (GPIO0)** → tap **EN/RST** once → release **BOOT**; the board sits silently in download mode (normal).

## Step 1 — Build the universal image (already done on this workstation)

The exact binary is at `C:\Espressif\uni32-build\build_esp32\she-firmware.bin` (1,862,256 B), built from `sdkconfig.defaults;sdkconfig.uni32` on ESP-IDF v5.1.4. To rebuild from the repo:
```
cd firmware/v3
idf.py -B build_uni32 -DSDKCONFIG_DEFAULTS="sdkconfig.defaults;sdkconfig.uni32" set-target esp32
idf.py -B build_uni32 -DSDKCONFIG_DEFAULTS="sdkconfig.defaults;sdkconfig.uni32" build
```
Flash files / offsets (`flasher_args.json`): `0x1000` bootloader, `0x8000` partition-table, `0x10000` she-firmware.bin, `0x5b0000` ota_data_initial.bin, `0x5C0000` fctry. `--flash_size detect` confirms 8 MB.

## Step 2 — Provision `fctry` with `she_profile=bench24`

`build-device-nvs.py` now has `--profile` (writes `fctry:she_profile`, the key Step 1c needs). Generate a fresh 9-digit CSPRNG PoP per board; keep the board's real MAC and cert/key (or use the on-chip FW-01 flow):
```
python scripts/build-device-nvs.py --mac <board MAC> --pop <9-digit PoP> --sku SHE-R24 --profile bench24 --out <tmp>
```
This writes `fctry.bin` (65,536 B) with `device_sku=SHE-R24` and `she_profile=bench24`. **Do NOT flash `nvs.bin`** — it wipes Wi-Fi credentials.

## Step 3 — Flash image + `fctry`

Put the board in manual download mode, then:
```
python scripts/flash-esp32.py --build-dir C:\Espressif\uni32-build\build_esp32 --port COM3 --wait 180
"C:\Espressif\python_env\idf5.1_py3.11_env\Scripts\python.exe" -m esptool --chip esp32 --port COM3 --baud 115200 write_flash 0x5C0000 <tmp>\fctry.bin
```
If the auto-reset link fails, `--wait 180` polls until the manual button dance lands, then flashes with `--before no_reset`. Re-apply download mode for the `fctry` write if needed.

## Step 4 — Verify on the serial log (115200 baud)

Look for:
- `Step 1c: profile bench24 (...) — resolved profile ... from factory value` (no `FW-BR-01/02/04`)
- `Step 3a: profile relay layer initialized (24 relays, cold boot — all-off written)`
- `Step 3a: optional device(s) absent` is acceptable (degraded, outputs stay on); any `REFUSAL` is not.

Exact-set probe expectations for `bench24`: **required** output chips `{0x24, 0x25, 0x26}` on bus 0 (SDA 15/SCL 13); **optional** `{0x20–0x23, 0x68}` on bus 1 (SDA 4/SCL 5). Any unexpected I2C device or missing required output chip refuses and de-energizes.

## Step 5 — Verify the config surface over LAN

The HTTPS server needs a device cert in `fctry` (canonical FW-01: run `scripts/factory-csr-flow.py --port COM3` after flashing if you omitted cert/key). Once the board is on Wi-Fi, find its IP (mDNS `_she_ctrl._tcp` or router), then:
```
curl -sk -H "X-SHE-PoP: <PoP>" https://<board-IP>/she/info
curl -sk -H "X-SHE-PoP: <PoP>" https://<board-IP>/she/board
curl -sk -H "X-SHE-PoP: <PoP>" https://<board-IP>/she/diag/probe
```
Open **`https://<board-IP>/she/config/ui`** in a browser (accept the self-signed cert, enter the 9-digit PoP at the sign-in modal). Overview shows the resolved profile, probe outcome, and config-store status (defaults applied on a fresh board — loud `FW-CF`/`used_defaults` flag).

- Export: `GET /she/config/export` → `she-config.json` (board fingerprint `bench24/SHE-R24`).
- Import: `POST /she/config/import` with the JSON, or use the page's Apply button — atomic, profile-validated, no reflash.
- Recovery from a wrong profile override: `POST /she/diag/select` (`{"key":"bench24","confirm":true}`) or `POST /she/diag/clear` (`{"confirm":true}`), then reboot.

## What is NOT active yet

- **Wall-switch inputs are all `disabled`** by default (O-11 not measured). Step 5g (10 ms input-scan task) and NVS switch-store wiring are the next M3 slice; `switch_state.c` is compiled but has no callers yet. So configuring a switch mode in the UI stores the config but does not yet drive relays.
- **Thermocouple SPI/CS integration** is gated on bench measurement O-2 (bench CS wiring).
- **O-1** (bench board identity) is still pending KinCony confirmation; `bench24` is the measured profile for this unit.
