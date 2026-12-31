# M0 — Board identification ask to KinCony (O-1, O-14, O-17)

**Purpose:** the only lock blocker (O-1) plus two annex questions ride one email. This file holds the email text, the attachments checklist, and our measured map. Action: photograph the bench board, attach, send, and record the answer as a dated annex revision (`docs/v3-specs/V3-MULTIBOARD-FIRMWARE.md` §3.2 / Appendix A.2).

**To:** KinCony support (sales@kincony.com / support contact on kincony.com)
**Subject:** Board identification request — 24-relay ESP32 controller (custom install base, fleet purchase pending)

---

## Email body (ready to send)

Hello KinCony team,

We are deploying a smart-home fleet in Ethiopia on your ESP32 relay controllers, and we need your help identifying one unit before we standardize on it.

**Our bench unit, measured pin by pin** (meter + I2C scan, runtime-proven — details attached):

- 24 × 10 A relays, driven through **3 × PCF8574** output expanders on I2C bus 0 (**SDA GPIO 15 / SCL GPIO 13**, 100 kHz): `0x24` = channels 1–8, `0x26` = channels 9–16, `0x25` = channels 17–24.
- Input expanders: **4 × PCF8574** on I2C bus 1 (**SDA GPIO 4 / SCL GPIO 5**): `0x20`, `0x21` (dry-contact "DCIN" terminals), `0x22`, `0x23` (AC-sense "ACIN" terminals).
- DS3231 RTC at `0x68` on bus 1; DHT22 on GPIO 27; two ADC inputs on GPIO 32 / 33.
- Module: ESP32-D0WD, 8 MB flash.
- The two bus pin pairs (15/13 and 4/5) match the **original KC868-A32** layout we know from your older documentation, but the expander addresses and counts do not match any current product page we can find.

**Questions:**

1. **Which KinCony model is this board?** Photos of the silkscreen, relay count and the measured map are attached. If it is a discontinued or regional variant of the A24/A32 family, we would like the model name, its official pin define page (ESPHome or Arduino), and whether its I2C map above is correct per your records.
2. **A24 input lines 25–32** — the official A24 ESPHome config comments "input channel 17–32" on the second input expander (`0x25`), but only 24 inputs are named. Do input lines **25–32 reach physical terminals** on the current A24, or are they internal only?
3. **Flash sizes / partition standard** — we want **one app-slot layout across the fleet** so a single binary per chip family is valid on every board. Please confirm the flash IC size on the current **A24**, **KC868-A8**, and **KC868-A16S** (and A32 Pro when available), and whether the app partition offset is identical across them.
4. **Supply** — the A24 shop page showed variants sold out when we checked. Is the A24 in production, what is the current SKU/variant to order, and is the **B24** (the 24-relay board with on-board DS3231) a drop-in alternative you would recommend for installs that need offline schedules after power cuts?

Context: our firmware is ESP-IDF based and ships as **one universal image per chip family** with the board map selected at boot from factory provisioning — so once this unit is identified, adding its profile is a data entry, not a porting effort. We expect to purchase A16S units (16 relays + 16 DI + 4G) for the fleet this quarter, and we will send bench reports back for any board you identify.

Thank you!

## Attachments checklist (owner action)

- [ ] Top-side photo of the PCB (silkscreen readable: board name/revision near the relay header).
- [ ] Bottom-side photo (expander chips + addresses readable if silkscreened).
- [ ] Close-up of the relay terminal block showing the relay count (24).
- [ ] Close-up of the module can (ESP32-D0WD marking).
- [ ] `MEASURED-MAP.txt` (export below) attached as text.
- [ ] This email sent; answer recorded in §3.2 / Appendix A.2 as a dated annex revision; descriptor renamed `board_a24.c` **only if KinCony confirms the model**.

## Measured map export (attach as `MEASURED-MAP.txt`)

```text
SHE bench unit — measured map (meter + I2C scan + runtime-proven toggles)
Measured on master 6a435fa firmware, bench bring-up history: docs/R24-WORKING.md

Module:        ESP32-D0WD, 8 MB flash (partitions_esp32.csv, 1.875 MiB app slots)
Relays:        24 x 10 A, outputs ACTIVE-LOW on PCF8574
  I2C bus 0    SDA GPIO 15 / SCL GPIO 13, 100 kHz
    0x24  Light 1-8   (channels 0-7)
    0x26  Socket 1-8  (channels 8-15)
    0x25  Light 9-16  (channels 16-23)   <- middle bank is 0x26, NOT 0x25
Inputs:        4 x PCF8574, all 8 lines populated per chip
  I2C bus 1    SDA GPIO 4 / SCL GPIO 5, 100 kHz
    0x20  DCIN1 (dry contact)
    0x21  DCIN2 (dry contact)
    0x22  ACIN1 (AC feedback)
    0x23  ACIN2 (AC feedback)
  Usable DI for wall switches: 16 (DCIN1 + DCIN2); ACIN1/2 carry AC feedback
RTC:           DS3231 @ 0x68 on bus 1
Environment:   DHT22 GPIO 27; MQ-135 GPIO 32 (ADC1 ch4); soil GPIO 33 (ADC1 ch5)
Ethernet:      not fitted on this unit
Thermocouples: 3 x MAX31855 K-type fitted; CS wiring TBD (our measurement, M0)
Manual buttons: present, one per channel; wiring mode (hardware bypass vs
               DI-mediated) is our M0 measurement
```

## What closes when the answer lands

| Item | Closure |
|---|---|
| **O-1** (board identity — the lock blocker) | KinCony names the model → §3.2 rewritten, descriptor renamed from `board_bench24.c`, GA target-board decision re-confirmed with owner, supply question answered |
| **O-17** (A24 DI lines 25–32) | §3.1 input row gains the answer; `input_alloc` / wall-switch allocation finalized with O-11 |
| **O-14** (flash sizes / fleet partition standard) | §7 partition standard decided before M1 exits; one app-slot layout recorded for the family images |
| Supply / B24 alternative | O-16 (no-RTC offline schedules) gains a procurement option; GA target-board decision re-confirmed |
