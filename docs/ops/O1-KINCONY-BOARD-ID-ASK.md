# O-1 — KinCony board identification ask (M0, lock blocker)

**Purpose:** identify our bench controller, confirm A24 supply, and settle O-14 / O-17 in one message to KinCony. Nothing in the firmware can be named `board_a24.c` until KinCony answers O-1; `board_bench24.c` is the interim descriptor and `SHE-R24` stays the factory NVS SKU.

---

## 1. Photos to take before sending (attach all five)

1. **Top of the PCB, full board** — must show the silkscreen model/revision text and the total relay count (we count 24 relays × 10 A).
2. **Close-up of the silkscreen / label area** — exact model string and any rev/date code.
3. **Close-up of the I2C expander chips** — the small PCF8574/PCF8575 ICs (we read 3 output expanders + 4 input expanders), so the part numbers are legible.
4. **Terminal block / connector side** — to show how many DI terminals are physically wired out.
5. **Bottom of the PCB** (if any markings or test points are present).

## 2. Our measured I2C / pin map (runtime-proven on our unit)

| Item | Our unit (measured) | Vendor A24 (official ESPHome config) |
|---|---|---|
| MCU | classic ESP32-D0WD, 8 MB flash | classic ESP32 |
| I2C buses | **two**: bus 0 = SDA 15 / SCL 13 (outputs), bus 1 = SDA 4 / SCL 5 (inputs + RTC) | **one**: SDA 16 / SCL 5, 400 kHz |
| Output expanders | **3 × PCF8574 (8-bit)** on bus 0: `0x24` = relays 1–8 (Light 1–8), `0x26` = relays 9–16 (Socket 1–8), `0x25` = relays 17–24 (Light 9–16) | **2 × PCF8575 (16-bit)**: `0x21` = relays 1–12, `0x22` = relays 13–24 |
| Input expanders | **4 × PCF8574 (8-bit)** on bus 1: `0x20`, `0x21`, `0x22`, `0x23` (DCIN1, DCIN2, ACIN1, ACIN2) | **2 × PCF8575 (16-bit)**: `0x24`, `0x25` (32 bit positions, 24 named) |
| RTC | DS3231 at `0x68` on bus 1 | none on board |
| Sensor pins | DHT22 GPIO 27, MQ-135 GPIO 32, soil GPIO 33 | — |
| Ethernet | not fitted | LAN8720 (MDC 23, MDIO 18, CLK 17) |

The two bus pin pairs (15/13 and 4/5) match the original **KC868-A32**, but the expander addresses do not — so we believe this may be a different model or an earlier A32-family board rather than the documented A24.

## 3. Questions for KinCony (numbered so answers map to our open items)

- **O-1 ( blocker ) — Model identification:** "Please identify the exact model and hardware revision of the board in the attached photos. Is it a KC868-A24, a KC868-A32-family board, or another model? If it is an A24 variant, which revision, and what is the official pin/expander map for that revision?"
- **O-17 — A24 DI lines 25–32:** "On the KC868-A24's official ESPHome config, the input expanders expose 32 bit positions (`0x24` lines 1–16, `0x25` lines 17–32) but only 24 input entities are named. Do input lines 25–32 reach physical terminals on the A24, or are only 24 DI lines brought out?"
- **O-14 — Flash sizes / partition standard:** "What flash sizes ship on the A24, A16S and A8 (e.g. 4 MB / 8 MB), and do all variants share the same OTA app-slot offset and size? We want one firmware image per chip family to work across flash-size variants."
- **Supply:** "Are the KC868-A24 and KC868-A16S currently in stock (the shop page showed A24 variants sold out on 30 Dec)? What is the lead time and current unit price for a small fleet order?"
- **Optional, if confirmed A24:** "Can you confirm the exact MAX31855 CS connection on the A24 (our reading of the official config is expander bit positions 13/14/15 = ports P15/P16/P17 on `0x21`), and confirm that the A24 has no on-board RTC (DS3231)?"

---

## 4. Ready-to-send email

**Subject:** Board identification request — 24-relay KinCony controller (I2C map does not match A24)

> Hello KinCony team,
>
> We are integrating a 24-relay KinCony controller into our smart-home product and need to confirm the exact model before finalising our firmware. The board in the attached photos has 24 × 10 A relays, but its measured I2C layout differs substantially from the published KC868-A24 ESPHome configuration. Could you please identify it?
>
> Our measured layout:
> - Two I2C buses: bus 0 (SDA 15 / SCL 13) and bus 1 (SDA 4 / SCL 5).
> - Bus 0 has 3 × PCF8574 output expanders at 0x24, 0x26, 0x25 (24 relays).
> - Bus 1 has 4 × PCF8574 input expanders at 0x20–0x23, plus a DS3231 RTC at 0x68.
> - Classic ESP32-D0WD, 8 MB flash; no Ethernet fitted.
>
> By contrast, the published A24 config lists one bus (SDA 16 / SCL 5), 2 × PCF8575 outputs (0x21, 0x22) and 2 × PCF8575 inputs (0x24, 0x25), with no RTC. The bus pin pairs 15/13 and 4/5 match the original KC868-A32, so we suspect this may be a different model or an earlier A32-family variant.
>
> Questions:
> 1. What exact model and hardware revision is shown in the attached photos? If it is an A24 variant, which revision, and what is its official pin/expander map?
> 2. On the KC868-A24, do input lines 25–32 of the 32 input bit positions reach physical terminals, or only 24 DI lines?
> 3. What flash sizes ship on the A24, A16S and A8, and is the OTA app-slot offset/size the same across variants?
> 4. Are the A24 and A16S currently available, and what is the lead time and price for a small fleet order?
>
> Thank you for your help — the model identification is the last hardware detail blocking our firmware release.
>
> Best regards,
> [Name / Company]

---

*Once O-1 is answered, record the result as a dated annex revision to `docs/v3-specs/V3-MULTIBOARD-FIRMWARE.md` §3.2 / Appendix A (no ADR needed — board values live in the revisable annex layer), rename `board_bench24.c` if appropriate, and re-decide the GA target board with the owner if the unit is not an A24.*
