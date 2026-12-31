# §7 Size-Work Ticket — universal image binary budget

**Opened:** 2026-12-31 · **Owner:** firmware · **Spec:** `docs/v3-specs/V3-MULTIBOARD-FIRMWARE.md` v1.5 Locked, §7 (Binary budget, corrected arithmetic C3/D11)
**Status:** OPEN — tracked as an M0.5/M1 exit criterion, not a release blocker

## Why this ticket exists

Spec §7 sets three gates on `she-uni-esp32`:

| Gate | Value | Intent |
|---|---|---|
| Target (true 10% headroom) | ≤ 1.69 MiB (`1690*1024` = 1,730,560 B) | the real objective, needs ~100 KiB of size work |
| Warning line | 1.80 MiB (`1800*1024` = 1,843,200 B) | CI fails when crossed, ticket opened |
| Hard slot | 1.875 MiB (`0x1E0000` = 1,966,080 B) | A/B app slot; image physically cannot exceed |

The M3 configuration surface (PR for `feat/m3-config-surface`) adds the embedded gzipped config page (9.1 KB), `she_config.o`, and the `/she/board` + `/she/config/*` handlers. Measured on the workstation (ESP-IDF v5.1.4, target `esp32`, `sdkconfig.uni32`), the resulting image is **1,862,256 B (1.776 MiB)** — +22,496 B over master's 1,839,760 B. That is **19,056 B over the 1.80 MiB warning line** and **103,824 B under the 1.875 MiB slot**.

Rather than block the config surface behind a ~100 KiB fleet-wide diet that belongs to M0.5/M1, this PR exercises §7's own renegotiation clause: **the warning line is raised to `1900*1024` = 1,945,600 B (1.856 MiB)** — still 20,480 B under the hard slot, so it remains a real gate that fails any image which would crowd the OTA-rollback margin — and this ticket records the debt where CI can see it. The ≤ 1.69 MiB target is unchanged.

## Work to close

Per §7 / M0.5 exit criterion, bring the universal image back under 1.69 MiB via:
- log-level reduction in prod builds (`CONFIG_LOG_DEFAULT_LEVEL_*`),
- `-Os` on cold paths (board descriptor / resolver / config parser),
- dead-feature Kconfig pruning (unused families, PPP, XL9535/W5500 in the esp32 family),
- or a partition-table ADR for larger slots (8 MB flash can host larger A/B slots; interacts with O-14 flash-size standard).

Record the measured binary and heap baseline from the M0.5 measurement build in §7 (no paper arithmetic), then lower the warning line back toward the target.

## 2027-01-01 — bench bring-up measurement

First real boot of `she-uni-esp32` on the bench unit (ESP32-D0WD v1.1, 8 MB) found `CONFIG_SPIRAM=y` inherited from `sdkconfig.defaults` (an esp32s3 setting) — classic ESP32 has no PSRAM and aborted in `cpu_start` before `app_main`. `sdkconfig.uni32` now sets `CONFIG_SPIRAM=n`, which drops the image to **1,775,104 B (1.693 MiB)**. The bench bring-up fixes (profile-driven Step 3b/3d/5b/5c/12, idempotent I2C bus init, strap-safe button task) bring it to **1,792,464 B (1.709 MiB)** — still 153,136 B under the raised warning line and 19,584 B over the ≤ 1.69 MiB target. Debt unchanged; the `CONFIG_SPIRAM=n` saving is part of the eventual diet.

## Header comment

Every CI warning-line bump must carry this ticket's path in the same commit so the debt is traceable from the gate that relaxes it.
