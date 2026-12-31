# V3 — Multi-Board Production Firmware (A24 GA · universal image · A32 Pro / KC868-A8 / KC868-A16S reserved)

**Status:** Locked (v1.5, 2026-12-31) — architecture and module contracts (§4–§12) immutable per `docs/LOCK-MANIFEST.md` §5; the annex layer (board values §3 / Appendix A, open items §13) stays revisable by dated annex revisions without a new ADR. O-1 remains the only GA gate; O-13 closed (configuration is LAN-only).
**Date:** 2026-12-31
**Supersedes:** v1.3 draft (31 December 2026 — the external-review revision carrying the v1.1 fixes and the owner direction; v1.2 of 30 December and v1.1 of 30 December are superseded in turn). v1.4 incorporates the **deep review** of v1.3 and answers the owner's wall-switch requirement: **Kincony DI wall switches and the custom-PCB bypass + feedback wall switches must both work seamlessly with the mobile app** — the two-family architecture and the per-channel state contract are §5.5, the correction table is §0.4, the full disposition is `REVIEW-RESPONSE.md` (v1.4 addendum). The v1.1 review fixes and the v1.3 external-review fixes remain carried unchanged. The review's structural recommendation stays adopted: **lock scope = architecture and module contracts; board pin maps and open items live in the revisable annex layer** (Appendix A, §3 values, §13).
**Baseline:** master `6a435fa` (PR #145 merged; findings register 85 CLOSED / 5 PARTIAL / 0 OPEN)
**Author:** Firmware engineering
**Governing docs:** `V3-FIRMWARE.md`, `V3-HARDWARE.md`, `V3-DEVICE-MODEL.md`, `V3-ERROR-CODES.md`, ADR-015, ADR-016, ADR-018 (this package)
**Lock procedure:** per `docs/LOCK-MANIFEST.md` §5 — on lock, the **architecture and module contracts** (§4–§12) and ADR-018 become immutable, changes through a new ADR; the **annex layer** (board data Appendix A, §3 values, §13 open items) stays revisable by dated annex revisions as measurements land — the 31 Dec review's recommendation, adopted in v1.3 and unchanged.

---

## 0. Revision notes

### 0.1 v1.1 (what the 29 Dec owner review changed)

Kept from the v1.1 draft — the review's blockers and corrections, unchanged in v1.2:

| # | v1.0 defect (review finding) | v1.1 fix |
|---|---|---|
| B1 | Momentary wall switches unsupported; §4.2 kept the 2-way wall XOR relay rule as the only wall-switch behavior | New **§5.5 Wall switches**: per-input modes `2way_mains` / `latching` / `momentary` / `disabled`, stored on the device, editable over the local network |
| B2 | Bench board assumed to be the vendor A24; file named `board_a24.c` | **Board identity is unresolved (O-1)**: vendor map differs on nearly every point; interim name `board_bench24.c`; vendor-documented A24 becomes its own table (§3.1); bench unit moved to §3.2 |
| B3 | 1 s input poll claimed to meet the 500 ms budget (worst case 1,000 ms; a short press falls between reads) | **10 ms input scan in its own task** (§5.4, §5.5); the v1.0 claim is retracted |
| B4 | Thermocouple design wrong twice: CS assumed ESP32 GPIOs; open circuit placed on D2 | CS lines are **expander pins** on the vendor A24 (§5.3 `thermo_cs_t`); fault bits corrected: **D0 open, D1 short-to-GND, D2 short-to-VCC** |
| B5 | `_Static_assert` on const-struct members does not compile (GCC 13.3); board file `#include`-d as `.c`; capacity assert assumed 8 relays per chip | **Macro-based asserts + host-test invariants** (Appendix C); **CMake selects board files**; capacity math is **per-chip bits** (12 relays per PCF8575 on the vendor A24) |
| B6 | SKU-mismatch rule compared two labels only; refusal did not de-energize; error was MQTT-only | **Hardened boot check** (§4.4): label + I2C presence probe + **explicit all-off write** + local LED signal + `/she/info` message + local recovery path |
| B7 | Observe-mode socket presses invisible; M3 card required all 24 to report | Requirement **narrowed honestly** (§5.4): lights report observed state; sockets report commanded state; hardware-bypass socket presses are a recorded limitation unless a feedback signal is found |
| C1 | No offline requirement or test | New **§5.6 Offline operation**: six requirements, no-router decision (O-12), local update/recovery, power-cut state per channel, and a dedicated offline bench card |
| C2 | ESP-IDF 5.1.4 treated as LTS (EOL since Dec 2025) | **M0.5 toolchain gate**: upgrade to supported **v5.5.x**, full-matrix rebuild, heap re-baseline (§7, §10) |
| C3 | Binary budget arithmetic: 1.85 MiB in a 1.875 MiB slot claimed ~10% headroom (actually ~1.3%) | **Gate ≤ 1.69 MiB** for true 10% headroom; warning at 1.80 MiB (§7); the size work to reach it is an M0.5/M1 exit criterion |
| C4 | Boiling test at 98–100 °C fails a good sensor in Addis Ababa (~92 °C); +1500 °C test vector above K-type range | Boil point **measured with a reference thermometer on bench day**; test vectors restricted to K-type ITS-90 and module limits (§9.2, §9.1) |

Items deliberately kept open for the owner (they are installation decisions, not engineering): O-1 board identity/supply, O-11 switch modes used by the installations, O-12 no-router requirement.

### 0.2 v1.1 → v1.2 (what the owner's 30 December direction changes)

The owner's direction (30 December 2026): use ESP-IDF with a **configuration-driven modular architecture** rather than separate firmware per board; flash **the same compatible firmware binary onto multiple controllers**; configure their **functions** through a **web interface or a configuration file**; a **KinCony KC868-A16S** (16-relay, 4G) board will be purchased for the fleet. v1.2 incorporates it:

| # | Owner direction (30 Dec) | v1.2 change |
|---|---|---|
| D1 | "Flash the same compatible firmware binary onto multiple controllers" — no per-board firmware | §4.2/§4.3: the board catalogue compiles into the image as a **profile table**; **one universal image per chip family** (classic-ESP32 family: bench24, vendor A24, KC868-A16S, KC868-A8, DevKit); board identity resolves **at boot** (§4.4); the build matrix collapses from per-board to per-family (§8) |
| D2 | "Configure their functions through a web interface or configuration file" | New **§5.7 Function & board configuration surface**: channel roles, groups, wall-switch modes/mappings, sensor enables, restore policy — versioned NVS on the device, edited via the local web interface or the cloud config channel, with **JSON export/import** as the configuration file; the board *pin map itself stays firmware data, never web-editable* (safety, §4.4). *(v1.5: the cloud channel was later removed — configuration is LAN-only, O-13 closed; see §0.5)* |
| D3 | Future purchase: **KC868-A16S** (16 relays + 16 DI + 4G) | New **§3.4 catalogue entry** (official ESPHome config verified 2026-12-30); profile slot reserved in the universal image now; bring-up at **M7** when the hardware lands; its 4G modem is the PPP path's first classic-ESP32 user (§5.2) |
| D4 | "Use ESP-IDF" | Confirmed — unchanged from v1.1: ESP-IDF is the framework; the v5.1.4 → v5.5.x toolchain gate stays M0.5 (§10) |
| D5 | ADR-018 v1.1 had *rejected* runtime autodetection (its alternative b) | ADR-018 revised to v1.2 with the owner decision **and the two safety conditions** that answer the v1.1 objections: profiles remain reviewed, provenance-tagged data tables (never free-form runtime pin maps), and the boot verification (presence probe → all-off write → loud refusal) guards the **resolved** profile; images are per chip family so the driver set stays bounded (§4.3, §4.4) |
| D6 | Universal image under the binary budget | §7: the esp32-family universal image ≈ today's binary + PCF8575 16-bit support + the profile table (small const data + resolver); XL9535/W5500 live only in the esp32s3 family image; PPP stays Kconfig-gated off until its hardware exists; the ≤ 1.69 MiB gate is unchanged and is **measured on the universal image at M0.5** |

### 0.3 v1.2 → v1.3 (what the 31 December external review changed)

The v1.2 package was externally reviewed on 31 December 2026 with the verdict *"don't lock v1.2 yet — the design is sound, but fix four items, resolve the contradictions, and fill the missing topics."* All of it is incorporated below; the full disposition (including what was independently re-verified against vendor sources on 2026-12-31) is in `REVIEW-RESPONSE.md`, v1.3 addendum.

**Fix-first items**

| # | Review finding | v1.3 fix | Where |
|---|---|---|---|
| R1 | Thermocouple CS notation wrong: ESPHome `number: 13/14/15` are **bit indices** on the PCF8575 whose physical ports are **P15/P16/P17** — not P13–P15; on the vendor A24 relay 12 occupies bit 11 = port **P13**, so a "P13" CS encoding would toggle relay 12 on every CS1 read. The earlier "factual note back" is withdrawn | CS recorded as **bit indices 13/14/15 = ports P15/P16/P17** on `0x21`; relays 1–12 = bits 0–11 (ports P00–P07, P10–P13) per chip, bit 12 (P14) idle in the vendor config; descriptors store **bit indices**, human tables show both notations; §3.7 gains the convention as rule 8; the host battery asserts CS bits ∩ relay bits = ∅ | §3.1, §3.7 rule 8, §5.3, Appendix A.1, REVIEW-RESPONSE withdrawal |
| R2 | Presence probe can pass the wrong board: the A8's {`0x22`, `0x24`} is a **subset** of the A16S's {`0x22`, `0x23`, `0x24`, `0x25`} on the same bus pins — an A16S mis-provisioned as an A8 passes the v1.2 "every expected address present" check; a broken A16S missing exactly `0x23`+`0x25` could persist as an A8 | Presence probe is **exact set equality per bus**: the found set must equal the expected set — expected-absent **and** unexpected-present both fail; host-batteried (the subset case is a named vector) | §4.4 step 2, §9.1 `test_profile_table.c` |
| R3 | Auto-detect scanning is not electrically harmless: probing other boards' candidate pin pairs drives lines wired to other things — on the A16S GPIO 15/13 are the GSM UART and GPIO 16 the 433 MHz receiver, and all are candidate I2C pins for other boards; a blind scan is a hazard, and a subset match can persist the wrong profile | **Auto-detect removed.** Factory provisioning is mandatory (`fctry:she_profile` written at flashing); an unprovisioned board refuses loudly (`FW-BR-04`) and recovers through **explicit operator selection on the authenticated LAN/USB diagnostics surface** (list → pick → exact-set probe verifies → persist). A scan *report* may be shown in that operator-initiated flow as a hint only — never executed at boot, never auto-persisted | §4.4 resolution order, ADR-018 condition 1, §9.1, O-15 closed |
| R4 | The vendor A24 and A16S **have no RTC** (no DS3231 in either official config) — offline schedules after a power cut depend on one | Verified against both official configs (fetched 2026-12-31). New **§5.6 rule 7**: with time unknown, schedules **do not fire** (fail-safe, `FW-TM-01`, visible on `/she/info`), everything else works; on first NTP sync the existing catch-up policy applies; an external DS3231 module on the board's I2C bus is profile-supported; decision **O-16** (incl. the vendor's B24 — a different 24-relay board that does carry DS3231 — as a procurement alternative) | §5.6 rule 7, §3.1/§3.4/Appendix A RTC rows, O-16 |

**Contradictions resolved**

| # | Contradiction | Resolution in v1.3 |
|---|---|---|
| X1 | §4.4 "factory beats user" vs §9.1 "user beats factory" | One rule, stated once: **user override (diagnostics-set) > factory value**, and either dies in verification if wrong; §4.4 and `test_profile_table.c` now state the same precedence |
| X2 | §4.4 "profile settable over the LAN config surface" vs §5.7 "the web surface can't" | The profile is settable only on the **diagnostics surface** (`/she/diag/*`, authenticated, USB console equivalent) — separate from the §5.7 function-config web surface; §4.4's wording fixed |
| X3 | Corrupt switch config → all inputs disabled (FW-SW-02) vs §5.7 last-known-good (FW-CF-01) | One policy for both stores: **last-known-good snapshot, defaults only when none exists, loud either way** (FW-SW-02 text corrected) — a corrupt config never silently kills every wall switch |
| X4 | §5.2 "Ethernet primary" vs `SHE_ETH_PRIMARY`/`SHE_ETH_ENABLE` default-off | Precedence is a **runtime function-config field** (default: Ethernet primary when enabled); LAN8720+`esp_eth` are **compiled into the esp32 family image** (bounded driver set) and enabled per profile + installation; the Kconfig gates survive only as measurement-build symbols |
| X5 | Vendor A24 has no AC feedback, yet GA requires feedback + observed-state reporting | GA acceptance is **board-conditional** (§5.4): observed-state applies to channels the O-11 allocation gives a feedback line; channels without one report commanded state with the documented-limitation honesty already used for sockets |

**Missing topics added** (new or extended clauses): partial failure / degraded modes — a dead input expander or RTC never disables outputs; only an output-path fault does (§4.4, §5.8); runtime health — I2C bus recovery, watchdogs, brownout behavior, periodic output read-back vs shadow (§5.8); concurrency — per-chip shadow-register mutex for relay writes vs CS toggles (§5.1); OTA rollback — a new image that refuses the board's profile is marked unhealthy and rolls back automatically (§4.5); OTA targeting by **image lineage**, not chip, for the same-chip S3 family (§4.5); restore behavior — warm-reboot read-back (no blink) and cold-boot staggered restore (§5.6 rule 6); security pointers — secure boot, flash encryption, anti-rollback, TLS, login rate limiting, factory reset live in ADR-013/V3-SECURITY-MODEL and are consumed, not re-specified (§4.5); field migration — unprovisioned existing units and the partition-table constraint (§4.5); DevKit profile excluded from production images (§4.3).

**Plan and budget**: §7 now enumerates every GA feature in the counted set and adds the mandatory **M0.5 measurement build** (a throwaway image with everything linked, measured — the v1.2 arithmetic was paper math); the milestone order is corrected (M1 delivers the LAN **diagnostics** surface so FW-BR-04 recovery exists from M1; LAN OTA upload lands M2; mDNS re-verified M1 — §10); the toolchain gate retargets to **ESP-IDF v6.1.x** with v5.5.x as the recorded fallback (v1.2's "supported v5.5.x" was stale — see §2); GA-on-unconfirmed-hardware stays gated on O-1.

**Smaller items**: the A24's input expanders expose **32 bit positions** (the vendor yaml's own comment: "input channel 17-32"; 24 named — whether 25–32 reach terminals is O-17); the descriptor gains **status-LED, sensor-pin, button-map, input-allocation and polarity fields** (§4.2); the Word sign-off sheet's D1–D6 now matches §0.2 and "custom boards" are scoped by the new §3.8; §5.5's F24 reference fixed to §3.6; the stale "CMake appends exactly one board file" response wording corrected.

### 0.4 v1.3 → v1.4 (the 31 December deep review and the wall-switch architecture)

The owner asked for a last deep review of v1.3 and for the wall-switch behavior to be understood in both of the fleet's wiring scenarios: **Kincony wall switches use digital inputs as switches**, while the **custom PCB connects the wall switch directly to the relay and senses the result with a feedback circuit** — and in both, the lights must turn on and off from the wall switch and the mobile app seamlessly. The deep review found the wall-switch contract underspecified and one behavior wrong; every finding is incorporated below (full disposition in `REVIEW-RESPONSE.md`, v1.4 addendum).

**The wall-switch architecture (new §5.5.1–§5.5.3):**

| Family | Wiring | What the switch is | Modes |
|---|---|---|---|
| **A — Kincony DI** | dry contact on an opto-isolated digital input; carries no load current | a **command/position source** — the relay is driven only by the firmware | `momentary` (toggle on press), `latching` (**level-follow**, v1.4 correction), `2way_mains` (physical XOR), `disabled` |
| **B — custom PCB** | wall switch **directly on the relay** (coil or load side) + a per-channel **feedback circuit** | an **out-of-band actuator** — the feedback line is the truth | `bypass_feedback` (observe and reconcile; commands are requests verified against the feedback) |

The **per-channel state contract** (§5.5.2) is the seamless-control guarantee: `cmd` (what the firmware wrote), `obs` (what the feedback line saw), `reported` = `obs` when a feedback line exists, else `cmd`. Observations never write the relay; commands are verified against the feedback and never auto-retried; races resolve to the observed state; boot reconciliation is defined per mode; the app always displays `reported`.

**Deep-review corrections (full disposition in `REVIEW-RESPONSE.md`, v1.4 addendum):**

| # | Finding | v1.4 fix | Where |
|---|---|---|---|
| D1 | `latching` specified "every accepted change toggles" — after an app command, flipping the rocker toward the current state inverts the light (wall plate and app disagree) | `latching` is **level-follow**: the channel takes the switch level; a flip toward the current state re-syncs without a change, a flip away follows the switch | §5.5.1 |
| D2 | The custom-PCB wall switch (direct relay + feedback) had no mode — only on-board buttons had bypass semantics | New Family B + **`bypass_feedback`** mode and the per-channel state contract | §5.5.1–§5.5.2 |
| D3 | Feedback lines stayed on the 1 s cadence, so the ≤ 500 ms publish budget was false for bypass channels | Feedback lines join the **10 ms** input scan; the 1 s cadence survives only on legacy boards | §5.4, §5.5.2 rule 6 |
| D4 | §5.4's "state truth rules (both modes)" applied bypass semantics to DI-mediated buttons | Rules split by wiring mode; mode (b) uses `momentary` command-edge semantics | §5.4 |
| D5 | Boot reconciliation was undefined (switch position vs restore policy) | Per-mode boot rules: `latching` takes the switch level, `bypass_feedback` reports the feedback, `momentary` restores `cmd` | §5.5.2 rule 4 |
| D6 | "Two switches can drive one lamp" was ambiguous for latching switches | Qualified: `momentary` (any number) or `2way_mains`; **one latching switch per light** | §5.5.3 |
| D7 | No per-input polarity | `{mode, polarity, target}` entries; polarity defaults from the profile | §5.5.3 |
| D8 | A mode the hardware cannot support could be configured | Capability validation against the resolved profile (`FW-SW-02`, last-known-good) | §5.5.3, §5.7 |
| D9 | `input_alloc` was `uint16_t` — the A24 exposes 24 named DI / 32 bit positions | `uint32_t` | §4.2 |
| D10 | Step 5g enabled the switch subsystem only when `switch_count > 0`; a feedback-only custom board would never scan | Enable on **any input source** (`in_chip_n > 0 || button_n > 0`) | §6 |
| D11 | §7 said "~98 KiB" of size work; the arithmetic gives 102,896 B = **100.5 KiB** | Corrected | §7 |
| D12 | `FW-SW-03` described the toggle-on-both-edges signature | Reworded as the **blip signature** (a `latching` input returning to its prior level within ~250 ms twice in a row) | §5.5.4, Appendix D |
| D13 | Journal entries "replayed as commands" could double-apply toggles | Journal records **absolute states**; replay is idempotent | §5.5.4 |
| D14 | No error code for a command that did not reach the load, or for a dead feedback line | **`FW-SW-04`** (command/feedback mismatch), **`FW-SW-05`** (feedback line absent/stuck) | §5.5.4, Appendix D |
| D15 | Risks and the degradation ladder did not cover the new failure modes | R16/R17; `FW-SW-05` is input-side (reporting degrades, outputs keep working) | §11, §5.8 |
| D16 | The custom PCB's feedback topology was unrecorded | Open item **O-18** (series/parallel, AC/DC sense, per-channel, settle time) | §13, §3.8 |

### 0.5 v1.4 → v1.5 (the owner's 31 December O-13 decision — configuration is LAN-only; and the required/optional probe split)

This revision carries two changes, both dated 31 December 2026:

**(a) The owner answered open item O-13: "use LAN config fields."** The function & board configuration surface (§5.7) is therefore **LAN-only** — edited through the local web interface and the versioned JSON configuration file, both on the `/she/*` LAN API — and the **cloud config channel is removed** from the design:

- **What changed:** §5.7's third channel ("cloud config channel — the existing MQTT config path carries the same function map") is deleted; §1 in-scope item 9 and the §0.2 D2 record are corrected to LAN-only; §13 **O-13 is closed** (all function-config fields are LAN-managed; nothing is cloud-managed).
- **Why it fits the architecture:** configuration now has exactly one source of truth, on the device, reachable only where the device is — the same property §5.6 demands for control (wall switches, relays, LAN control work with no router, broker or cloud). It also keeps the whole config surface behind the mechanisms this spec already specifies and tests: PoP-authenticated `/she/*` endpoints, per-source 401 backoff (FW-07), the validation/last-known-good loader (§5.7), and the diagnostics-surface separation (X2).
- **What the cloud keeps:** OTA delivery (§4.5, by image lineage), telemetry/status, and fleet inventory — **not** configuration. Remote reconfiguration would require being on the site LAN (or a VPN), which is the accepted operational trade-off of this decision; if a cloud config path is ever wanted, it is a new ADR, not a revival of the deleted channel.
- **Practical consequence for the fleet workflow:** per-device configuration is set at commissioning (embedded web page or `she-config.json` import over the LAN) and migrates with the device through firmware updates (versioned schema `func_cfg_v1`). A site's config can be cloned by exporting one board's JSON and importing it onto the next — no cloud round-trip.

**(b) The presence probe gains the required/optional device classes (§4.4 step 2)** — the correction the M1 implementation forced: the v1.3/v1.4 text required *every* fingerprint device to answer, which made a dead DS3231 or a dead input expander refuse the whole board — contradicting step 6 and §5.8 ("an input-side or clock fault never disables outputs"). §4.4 step 2 now splits the fingerprint into **required** (output-path) and **optional** (input-side/RTC) devices: required-absent or unexpected-present refuses (`FW-BR-02`); optional-absent degrades (`FW-SW-01`/`FW-TM-01`) with outputs unaffected. The shipped profiles carry the class flags, `she_board_desc_validate()` enforces them, and `test_profile_table.c` batteries both degrade cases. The same revision also fixes two stale items found in re-review: the §6 task table's AC-feedback row (10 ms on profile-table boards, matching §5.5.2 rule 6) and the §2 findings-register baseline (85 CLOSED / 5 PARTIAL incl. MOB-13).

---
## 1. Scope and objectives

Deliver a production-ready, **configuration-driven firmware that ships as one universal image per chip family** and runs on four Kincony boards plus the existing bench/DevKit hardware from that single code base and single binary:

| Priority | Board | Firmware SKU | Status |
|---|---|---|---|
| P0 — first release | **Kincony A24 per vendor documentation** (24 relays) — pending board-identity resolution O-1 | `SHE-R24` (existing) | GA target of this spec |
| P1 — architecture reserved | **Kincony A32 Pro** (32 relays + 4G, ESP32-S3) | `SHE-R32` (new, name pending O-1/O-6) | esp32s3 family image — no hardware yet; profile slot + build slot reserved |
| P1 — architecture reserved | **KinCony KC868-A8** (8 relays + 8 DI) | `SHE-A8` (new, name pending O-6) | profile slot in the esp32 family image — no hardware yet |
| P2 — future purchase | **KinCony KC868-A16S** (16 relays + 16 DI + 4G) | `SHE-A16S` (new, name pending O-6) | profile slot reserved in the esp32 family image (§3.4); board to be purchased (owner, 30 Dec); bring-up M7 |
| Evaluation | **KinCony F24** (24 relays + 24 opto DI, ESP32-S3) | — | Not in the plan (§3.6); candidate for wall-switch-heavy installs (O-11) |

**In scope**

1. A **board profile table** (ADR-018 v1.2) — every board of the chip family compiles into the universal image as reviewed data (descriptor structs with provenance tags); a boot-time **profile resolver** replaces the scattered `#ifdef` board conditionals. Modules read the resolved descriptor through the unchanged `she_board_get()` API.
2. **One universal firmware image per chip family** — the same binary is flashed on every controller of the family; board identity is resolved at boot from factory NVS with I2C-fingerprint verification (§4.3, §4.4). "The same binary" is per **chip family**: a classic-ESP32 image and an ESP32-S3 image are different binaries (stated plainly in §4.3).
3. **A24 GA**: everything the board runs today must keep working identically after the refactor — relays, groups, AC feedback, sensors, DS3231, schedules/scenes/rules, LAN control, MQTT, OTA — plus the new subsystems below.
4. **GPIO/relay parameterization** by board data (24 / 32 / 16 / 8 channels; per-board group masks; per-chip bits and preserve masks).
5. **MAX31855 K-type thermocouple driver** (3 channels on A24; CS lines may be expander pins).
6. **On-board manual-button state synchronization** (out-of-band flip source, hardware bypass path).
7. **Wall-switch subsystem** — the two wiring families (Kincony DI switches; the owner's custom-PCB bypass + feedback switches), per-input modes (`2way_mains` / `latching` / `momentary` / `bypass_feedback` / `disabled`), and the per-channel state contract that keeps the wall switch and the mobile app in sync in both families (§5.5).
8. **Offline operation** — wall switches and relays work with no router, no broker and no cloud; boot never blocks on network; LAN control survives WAN loss; local update/recovery (§5.6).
9. **Function & board configuration surface (the owner's 30 Dec direction; LAN-only per the owner's 31 Dec O-13 decision)** — channel roles, group definitions, wall-switch modes and mappings, sensor enables, per-channel restore policy: versioned NVS on the device, edited through the **local web interface** or the **JSON configuration file** over the LAN — **no cloud config channel** (O-13 closed, §0.5); validated on-device before commit (§5.7).
10. **Network abstraction seam** — Wi-Fi today, optional LAN8720 Ethernet on A24/A8/A16S (W5500 on the A32 Pro/A8v3 family), PPP/4G reserved for A32 Pro and KC868-A16S. Reservation only: no speculative PPP code before hardware.
11. **Runtime health and fault containment** (new, v1.3) — watchdogs, brownout behavior, I2C bus recovery, periodic output read-back vs shadow, and a **degradation ladder**: an input-side or clock fault never disables outputs; only an output-path fault does (§5.8).
12. **OTA by image lineage with automatic rollback** (new, v1.3) — family-image lineage checking (not chip-target alone) and a new image that refuses the board's profile is marked unhealthy and rolls back (§4.5).
13. **Per-family build matrix** with family sdkconfigs, CI build job, and heap re-verification.
14. **Production-grade documentation set** (§12).

**Out of scope** (explicitly): Matter (V3.1), voice control beyond existing R16 path, energy monitor beyond existing PZEM path, mobile/backend changes other than error-code and device-model additions, CD4051/ADC feedback path removal (stays for R4/R8/R16), F24 procurement (evaluation only), hardware modifications to add socket feedback, a full web-application framework on the device (the config surface is the existing `/she/*` local HTTP server grown by config endpoints and one embedded configuration page — not a web app platform, §5.7), **re-specifying firmware security** (secure boot, flash encryption, anti-rollback, TLS, login rate limiting, factory reset are owned by ADR-013 and `V3-SECURITY-MODEL.md`; this document consumes them — §4.5 pointer).

**Custom / self-built boards (new, v1.3 — §3.8):** the owner's own future boards join the fleet as **profiles through the same §3.7 procedure** (measured values, `bench` provenance, exact-set fingerprint, reviewed table entry) — never through bespoke firmware. `board_bench24.c` is the living example: an owner-relevant board whose values were measured, not assumed.

**Definition of "production-ready"** (each milestone closes against this): builds green in CI for every board in the matrix; the named bench card passes on hardware with the serial log attached; OTA e2e terminal success on the target board; heap budget of §7 met on the re-baselined toolchain; findings-register-style evidence recorded in the closeout PR.

---

## 2. Baseline — what is verified today (master `6a435fa`)

| Fact | Value | Source |
|---|---|---|
| Toolchain | ESP-IDF v5.1.4, pinned — **end-of-life since December 2025**. v1.2's planned move to "supported v5.5.x" was **stale** (verified 2026-12-31): v5.5 was released July 2025, its 12-month service period ended ~July 2026, maintenance runs to 21 January 2028 — Espressif's policy recommends in-service branches for new projects. v6.0 was released 27 March 2026 (supported through 20 September 2028) and the latest stable is **v6.1.1 (16 November 2026)**. The M0.5 toolchain gate therefore retargets: **v6.1.x default, v5.5.x as the recorded fallback** (§10) | Espressif versions page + support policy; v6.0 release announcement; release feed |
| Firmware size | `main/` 14,237 LOC, ~30 modules; binary 1,872,368 B ≈ 1.785 MiB of a 1.875 MiB slot (~5% headroom) | measured |
| Board conditionals | **48 sites across 11 files** (R24: 15, DevKit: 18, R16: 8, R4: 5, R8: 2) | measured (§4) |
| Bench relay proof | all 24 channels, 48 toggles, no hang/reset/drop | `docs/FIX-REPORT.md`, PR #17 |
| Bench OTA proof | Ed25519 verified, terminal OTA success +510 s, health window green, ~40 KB heap through window | FW-07 row, findings register |
| Heap (classic ESP32) | ~38 KB free post-boot; largest block ~16 KB; no PSRAM — **provisional until the M0.5 re-baseline (v6.1.x default, v5.5.x fallback — toolchain row above; §7 measurement build)** | FW-03 closure (30-min flat curve) |
| CI | backend Maven + admin-web + mobile + firmware host checks + shell lint + hygiene + docker (7 jobs) | `.github/workflows/ci.yml` |
| Firmware CI | **host-verify batteries only** (fw01, fw04, backoff, peer_key, wiring) — **no per-board firmware compile job** | gap this spec closes |
| A24/R24 sdkconfig | **missing** — R24 build settings live only in `R24-WORKING.md` §4; `sdkconfig.r4/r8/r16` exist | gap this spec closes |
| `group_set` masks | hardcoded `RELAY_GROUP_*_R24` in `relay_driver.h` + `she_mqtt.c` | ADR-015 §2 implementation record |
| Findings register | 85 CLOSED / 5 PARTIAL (FW-01, FW-08, FW-10, FW-11, MOB-13 — all awaiting bench/native evidence) / 0 OPEN | `FINDINGS-REGISTER.md` |
| Vendor A24 supply | shop page variants showed **sold out / unavailable** at review time | review O-1; confirm with KinCony |

The four PARTIAL rows are all **evidence**, not code: this spec's bench-card machinery (§9) is the vehicle that closes them.

---

## 3. Board catalogue

Hardware facts carry a provenance tag. **`bench`** = measured on our unit and runtime-proven. **`doc`** = from the vendor's published documentation (kincony.com product pages, the official ESPHome configuration at devices.esphome.io). **`TBD`** = must be measured at bring-up before the value may ship in a descriptor (procedure in §3.7). No unmeasured value ever ships in a descriptor.

### 3.1 Kincony A24 (vendor-documented) — SKU `SHE-R24` (P0, target of record)

Values below are from the vendor's official ESPHome reference and product page (retrieved 2026-12-30). Each is confirmed on hardware when a positively identified A24 reaches the bench (M0/O-1).

| Property | Value | Provenance |
|---|---|---|
| Module | classic ESP32 (variant esp32), DC 12 V supply | doc |
| I2C | **one bus**: SDA 16 / SCL 5, 400 kHz | doc |
| Relays | 24 × 10 A as **12 + 12 on 2 × PCF8575 (16-bit)**: `0x21` channels 1–12 = **bit positions 0–11 (ports P00–P07, P10–P13)**, `0x22` channels 13–24 = bit positions 0–11; outputs active-low; bit 12 (port P14) idle in the vendor config | doc |
| MAX31855 CS | **CS1–CS3 are expander bit positions 13/14/15 on the `0x21` output expander — physical ports P15/P16/P17 — not ESP32 GPIOs** (on a 16-bit expander, bit 13 = port P15; the v1.2 "P13/P14/P15" reading was a mis-conversion of ESPHome's `number:` and is corrected — §3.7 rule 8) | doc |
| MAX31855 SPI | **SCK GPIO 14, MISO GPIO 12** (no MOSI); GPIO 12 is the MTDI boot-strap pin — see §3.7 rule 6 | doc |
| Inputs | **32 input bit positions on 2 × PCF8575**: `0x24` lines 1–16, `0x25` lines 17–**32** (the vendor yaml's own comment: "for a24–input channel 17-32"); the config names **24** input entities — whether lines 25–32 reach physical terminals is a KinCony question (**O-17**, rides the O-1 ask) | doc |
| Manual buttons | 24, one per relay channel; operate **even if the firmware is dead** (hardware path) | doc |
| Ethernet | LAN8720: MDC GPIO 23, MDIO GPIO 18, CLK GPIO17_OUT, PHY addr 0 | doc |
| Serial / modem | GSM module option; vendor pages document RS485 on GPIO 32/33 and 4G modem UART on GPIO 13/4 (reconfirm on a confirmed unit) | doc (unconfirmed pins) |
| Other IO | 0–10 V output; 0–5 V / 4–20 mA analog input | doc |
| RTC | **none on board** — no DS3231/time component in the official config, product page silent. Offline schedules after power cuts therefore depend on the §5.6 rule 7 unknown-time policy, an external DS3231 module on the I2C bus, or the vendor's **B24** (a different 24-relay board that does carry DS3231) — decision **O-16** | doc (verified 2026-12-31) |
| AC feedback | **no dedicated AC-feedback expander exists** — the (up to 32) DI lines are the only input lines; input allocation (wall switches vs feedback, and whether lines 25–32 are usable) is decided with O-1/O-11/O-17 | doc |

### 3.2 Bench unit (measured) — identity UNRESOLVED, open item O-1 (blocker)

Everything below is measured and runtime-proven on our unit. **The unit is not identified as a vendor A24**: it differs from the vendor map on almost every point (3 × PCF8574 outputs vs 2 × PCF8575; 4 × PCF8574 inputs vs 2 × PCF8575; two I2C buses vs one; different addresses). Its two bus pin pairs (SDA 15/SCL 13 and SDA 4/SCL 5) match the original KC868-A32, but the expander addresses do not — **more likely a different model than a small revision** (owner review, blocker 2).

| Property | Value | Provenance |
|---|---|---|
| Module | classic ESP32-D0WD, 8 MB flash, `partitions_esp32.csv` (1.875 MiB app slots) | bench |
| Relays | 24 × 10 A, via **3 × PCF8574** output expanders, I2C **bus 0** (SDA 15 / SCL 13): `0x24` Light 1–8, `0x26` Socket 1–8, `0x25` Light 9–16 | bench |
| Input expanders | **4 × PCF8574**, I2C **bus 1** (SDA 4 / SCL 5): `0x20` DCIN1, `0x21` DCIN2, `0x22` ACIN1, `0x23` ACIN2 | bench |
| Usable DI lines | **16** (DCIN1 + DCIN2) for 24 relays — not every channel can carry a wall switch on this unit; ACIN1/2 carry AC feedback | bench |
| Channel map | ch 0–7 Light 1–8 · ch 8–15 Socket 1–8 · ch 16–23 Light 9–16 (lights NOT contiguous) | bench |
| Environmental | DHT22 GPIO 27, MQ-135 GPIO 32 (ADC1 ch4), soil GPIO 33 (ADC1 ch5) | bench |
| RTC | DS3231 @ 0x68 on bus 1 (kit pass 6, P10) | bench |
| Thermocouples | 3 × MAX31855, K-type — CS wiring and SPI pins **TBD at M0** (O-2); if this unit follows the vendor pattern they are expander pins | TBD |
| Manual buttons | present, one per channel; wiring mode (hardware-bypass vs DI-mediated) is the M0 measurement (O-3) | TBD |
| Ethernet | not fitted on our unit | bench |

> **O-1 resolution path (M0, gating).** Photograph the PCB silkscreen and relay count; send the photos and the measured map to KinCony and ask them to identify the model; only then name the descriptor file. Until that: the interim descriptor is `board_bench24.c`, SKU stays `SHE-R24` (the factory NVS value already on the unit), and the vendor A24's own descriptor slot (§4.2) stays reserved and `doc`-provenance. If the unit proves to be an A32-family board or another model, the GA target board for this spec is re-decided with the owner, and supply of a confirmed A24 is confirmed with KinCony before committing to it (shop variants showed sold out at review time).

### 3.3 Kincony A32 Pro — SKU `SHE-R32` (P1, reserved)

| Property | Value | Provenance |
|---|---|---|
| Module | **ESP32-S3-WROOM-1U (N16R8)** — chip target `esp32s3`, 16 MB flash / 8 MB PSRAM | doc |
| Relays | 32 outputs on **XL9535 16-bit expanders** (not PCF8574/8575) | doc |
| Inputs | **40 digital inputs** (per vendor page; reconfirm at M5) | doc (unconfirmed count) |
| Ethernet | **W5500 SPI Ethernet** (not LAN8720 RMII) | doc |
| I2C | SDA 11 / SCL 10 | doc |
| Cellular | 4G module — SIM7600 series, planned as PPP over UART | doc |
| Other | 32 manual buttons (hardware path), RS485, LCD, 2 × DC 0–10 V dimmer outputs, 4 × analog inputs, 2 × 1-wire GPIOs | doc |
| Hardware on bench | none — bring-up scheduled at M5 | — |

Descriptor impact: the A32 Pro needs **new chip target, expander driver family, bits per chip and Ethernet type** — exactly the descriptor fields added in §4.2 so this board does not reintroduce the conditionals the BSP is removing (review: KinCony boards table).

### 3.4 Kincony KC868-A16S — SKU `SHE-A16S` (P2, future purchase)

Values from the vendor's product pages and the official ESPHome configuration (devices.esphome.io KinCony KC868-A16S, retrieved 2026-12-30). The board is a **future purchase** (owner direction, 30 December 2026): its profile slot is reserved in the universal esp32-family image now, and every value is reconfirmed on hardware at the M7 bring-up before the profile may carry `bench` provenance.

| Property | Value | Provenance |
|---|---|---|
| Module | classic ESP32 (variant esp32) | doc |
| Relays | 16 × 10 A AC 250 V on **2 × PCF8574**: `0x24` channels 1–8, `0x25` channels 9–16 | doc |
| Inputs | 16 DI on **2 × PCF8574**: `0x22` inputs 1–8, `0x23` inputs 9–16 | doc |
| I2C | **one bus: SDA 4 / SCL 5** | doc |
| Analog | 4 inputs: GPIO 36 / 34 / 35 / 39 | doc |
| Ethernet | LAN8720: MDC 23, MDIO 18, CLK GPIO17_OUT, PHY addr 0 | doc |
| RS485 | RXD GPIO 32 / TXD GPIO 33 | doc |
| 4G modem | GSM/4G module (**SIM7600 or 2G**) on UART: RXD GPIO 15 / TXD GPIO 13 — the PPP path's first classic-ESP32 user | doc |
| Other | 1-wire GPIO 14; 433 MHz RX GPIO 16 | doc |
| RTC | **none on board** — no DS3231/time component in the official config (verified 2026-12-31); after a power cut the board has no time until NTP over Wi-Fi/Ethernet/4G → §5.6 rule 7 policy, O-16 decision (external DS3231 on the I2C bus is profile-supported) | doc (verified 2026-12-31) |

- **16 DI for 16 relays — the clean one-switch-per-relay fit** inside the esp32 family (the F24's property, §3.6, on a classic part); input allocation still rides O-11.
- **Fingerprint is distinct — with the subset caution (v1.3).** Expected I2C addresses {`0x22`, `0x23`, `0x24`, `0x25`} on bus (SDA 4/SCL 5) vs the vendor A24 {`0x21`, `0x22`, `0x24`, `0x25`} on bus (SDA 16/SCL 5) vs the bench unit's 7 addresses across two buses — all three are pairwise distinguishable **by exact address-set comparison per bus** (§4.4), and the uniqueness invariant is host-tested (`test_profile_table.c`, §9.1). The caution: the KC868-A8's set {`0x22`, `0x24`} is a **subset** of this board's set on the same bus pins — a subset match would pass the wrong board (an A16S mis-provisioned as an A8, or a broken A16S missing exactly `0x23`+`0x25`), which is one reason v1.3 requires **exact set equality** and removed boot-time auto-detect entirely (§4.4).
- **No blind scanning on this board (v1.3):** GPIO 15/13 are its GSM UART and GPIO 16 its 433 MHz receiver — all three are candidate I2C pins for other boards of the family. A boot-time candidate-bus sweep would drive a live modem and receiver line; this is why the resolver never scans uninvited (§4.4, review item R3).
- Status: profile slot reserved now (`doc` provenance, §3.7 rule 2 — vendor config is the source until a purchased unit is measured); no hardware yet; bring-up at **M7** when the board is purchased. No board-specific code exists before then — the profile table entry is data, and PPP stays a §5.2 reservation.

### 3.5 KinCony KC868-A8 — SKU `SHE-A8` (P1, reserved)

| Property | Value | Provenance |
|---|---|---|
| Module | classic ESP32, DIN-rail mount | doc |
| Relays | 8 × 10 A 220 V on PCF8574 at **`0x24`** | doc |
| Digital inputs | 8 × opto-isolated dry contact on PCF8574 at **`0x22`** | doc |
| I2C | **one bus: SDA 4 / SCL 5** | doc |
| Ethernet | **LAN8720: MDC GPIO 23, MDIO GPIO 18, CLK GPIO17_OUT, PHY addr 0** (capability added per official ESPHome config) | doc |
| Analog | 2 × 0–5 V (GPIO 34/35) | doc |
| Other | 1-wire GPIO 13/14/32/33; 433 MHz RX/TX GPIO 15/2; RS485 | doc |
| Variant note | **A8v3 is a separate board**: ESP32-S3-WROOM-1U (N16R8), W5500 SPI Ethernet, SDA 8 / SCL 18, OLED, DS3231, SD over SPI — one descriptor per board if both ship | doc |

### 3.6 KinCony F24 — evaluation only (not in the plan)

| Property | Value | Provenance |
|---|---|---|
| Module | ESP32-S3-WROOM-1U (N16R8) | doc |
| Relays | 24 removable OMRON 16 A relays | doc |
| Inputs | **24 opto-isolated dry-contact inputs — one input per relay, the clean wall-switch fit** | doc |
| Manual buttons | 24, hardware path (work with firmware dead) | doc |
| Other | 4 × 1-wire GPIOs, 2 free GPIOs | doc |

The review's assessment is adopted: worth evaluating when the installations demand one wall switch per relay. Procurement is **not** committed by this spec; the decision rides O-11 (which switch modes/wiring the installations actually use).

### 3.7 Pin-truth procedure (for every `TBD` value)

No unmeasured value ships in a descriptor. The repo already has the culture (`sensors.h` `SHE_PINMAP_MODE`, `R24-WORKING.md` §1 "find the real pins — do NOT guess"). Codified:

1. **Never guess a pin.** Get it from the vendor pin-define page, the board's official ESPHome configuration, or a meter.
2. If documentation conflicts with the bench (as §3.1 vs §3.2 shows), **the bench wins for our unit, the vendor config wins for the vendor board** — and the conflict is recorded, not silently resolved.
3. A blind pin sweep only proves something about the pairs actually tried — meter continuity beats sweeps.
4. GPIO 6–11 belong to SPI flash on classic ESP32; touching them hard-resets with no panic. Every new pin choice carries a compile-time `#error` guard while under measurement.
5. New pin choices must not collide with the board's fitted pins. Vendor A24 fitted pins: I2C 16/5, SPI 14/12, ETH 23/18/17, RS485 32/33, modem UART 13/4 (doc — reconfirm on a positive ID). Bench unit fitted: I2C 15/13 and 4/5, DHT22 27, MQ-135 32, soil 33.
6. **Strapping pins are special.** GPIO 12 (MTDI) selects flash voltage at reset — the vendor A24 routes SPI MISO there; it is acceptable as an input after boot, but nothing may pull it high at reset (bench-verify on the confirmed unit). GPIO 0/2/15 are boot-strap inputs; GPIO 45/46 strap on S3 targets. Any descriptor use of a strap pin carries a comment and a bench check. (The A16S routes its GSM UART RXD on GPIO 15 — a strap pin the vendor uses as a UART input after boot; same rule, reconfirm at M7.)
7. **Expander pins are pins.** A CS (or any control) line may live on an I2C expander output — the descriptor models both GPIO and expander-pin sources (`thermo_cs_t`, §4.2), and relay writes on shared chips preserve non-relay bits (`preserve_mask`).
8. **Bit index vs port name (v1.3, from review R1).** On 16-bit expanders the port names are P00–P07 and P10–P17 for **bit indices 0–15**: bit 8 = P10, bit 11 = **P13**, bit 13 = **P15**, bit 15 = P17. ESPHome's `number:` is the bit index, so `number: 13/14/15` on the A24's `0x21` hub means **ports P15/P16/P17** — not P13–P15. The v1.2 package mis-converted this and recorded "P13/P14/P15" (REVIEW-RESPONSE withdraws the earlier "factual note back"); on the vendor A24 relay 12 sits on bit 11 = port P13, so a "P13" CS encoding would toggle relay 12 on every CS1 read. **Descriptors store bit indices**; human-facing tables show both notations side by side; the host battery asserts CS bits ∩ relay bits = ∅ on every profile (`test_board_desc.c`).

### 3.8 Custom / self-built boards (new, v1.3)

The owner's own future boards are first-class fleet members, and they join exactly the way this package treats the bench unit: as **profiles**, never as bespoke firmware.

1. **Same procedure as any board (§3.7):** measured values (`bench` provenance — meter and runtime proof, not assumption), exact-set I2C fingerprint, `#error` guards while values are unmeasured, a reviewed table entry, one bring-up bench card. `board_bench24.c` is the living precedent — an owner-relevant board whose map was measured pin by pin.
2. **Same limits as any board:** one profile per hardware revision; a board whose fingerprint collides with an existing profile cannot merge until the collision is resolved (bus/pin-pair difference or provisioning discipline — the `test_profile_table.c` invariant).
3. **What "custom" does not mean:** no special build flag, no `#ifdef CUSTOM`, no separate image — the board's difference is data in the family image, factory-provisioned like every other board. If a custom board introduces a genuinely new capability (a new sensor class, a new transport), that lands as a module plus a new ADR, not as board-specific conditionals.
4. **Custom wall-switch wiring is a profile capability, not a fork (v1.4).** The owner's custom PCB wires its wall switches **directly to the relay** and senses the result with a **feedback circuit** (§5.5 Family B). That board joins as a profile whose `in_chips[]`/input allocation carry the feedback lines; the per-input `bypass_feedback` entries are configuration on the §5.7 surface. The measured topology is open item **O-18**; no `#ifdef` and no separate image.

---

## 4. Architecture — board profile table and universal image (ADR-018 v1.2)

### 4.1 The problem, with numbers

Board differences are currently expressed as **48 preprocessor sites across 11 files** (`main.c`, `she_mqtt.c`, `relay_driver.c`, `feedback_monitor.c`, `device_profiles.c`, `local_ctrl.c`, `schedule_store.c`, `button_task.c`, `voice_control.c/h`, `ble_provisioning.c`). Two independent audits already proved the failure mode:

- **Wave 6 brace bug** — a stray `}` in `she_mqtt.c` compiled clean on every board we build routinely (devkit, R24) and broke only the rarely-built variants. Board-specific `#ifdef` walls hide code from the compiler for years at a time.
- **ADR-015 implementation record** — `SHE-R24` missing from the SKU→channel-count map: the profile existed, the driver refused channels ≥ 8. "The profile existing is not what enables channels — the count passed to `relay_driver_init()` is." Two places to keep in step, both missed.

Adding A32 Pro, KC868-A8 and KC868-A16S under the current regime means ~25 more conditional sites across the same 11 files, each one a place to be wrong per-board — and per-board firmware builds, which the owner's 30 December direction explicitly rules out.

### 4.2 The design — profile table, resolution, and one binary per chip family

All board difference becomes **data**: a **board profile table compiled into the firmware image**, one entry per board, each a reviewed descriptor struct with provenance tags. A boot-time **profile resolver** selects the entry this controller runs as (§4.4). Modules read the **resolved** descriptor through `she_board_get()` — the API is unchanged from v1.1; the difference is that the descriptor returned is chosen at boot, not at compile time. Modules still stop knowing board names.

```
main/board/
├── she_board.h          # descriptor struct + resolver API + verification policy
├── board_bench24.c      # our measured unit (INTERIM NAME — O-1 pending identification)
├── board_a24.c          # reserved: vendor-documented A24 (doc provenance, confirmed at M0)
├── board_a16s.c         # reserved: KC868-A16S (doc provenance, P2 — future purchase, M7)
├── board_a32pro.c       # reserved — filled at M5 bring-up (esp32s3 family image)
├── board_kc868a8.c     # reserved — filled at M6 bring-up
├── board_devkit.c       # classic ESP32 DevKit baseline (direct-GPIO fallback)
└── board_registry.c     # the profile table + resolver + fingerprint fn + macro asserts
```

**Every board file of the chip family compiles into the family image — none is `#include`-d** (the reviewer correction B5, carried): each `board_<x>.c` is its own translation unit, appended by CMake unconditionally within the family; `board_registry.c` references them through the table. A `.c` file pulled in by `#include` is hidden from the compiler's unit boundaries — the brace-bug lesson in miniature. The universal image strengthens the same lesson: **there are no rarely-built boards at all** — every profile compiles on every PR.

Descriptor contents (draft, final form in Appendix C):

```c
typedef struct {
    uint8_t            profile_id;    /* SHE_PROF_BENCH24 | SHE_PROF_A24 | SHE_PROF_A16S | … */
    const char        *sku;            /* "SHE-R24" — the fctry NVS device_sku this profile serves */
    const char        *model;          /* vendor model string, exact after O-1 */
    /* relays */
    uint8_t            relay_count;    /* 24 / 16 / 8 */
    uint32_t           group_lights;   /* 0x00FF00FFu — ch 0-7 + 16-23 (bench unit) */
    uint32_t           group_sockets;  /* 0x0000FF00u — ch 8-15 */
    const pcf_out_t   *out_chips;  uint8_t out_chip_n;
    /* inputs, wall switches, buttons */
    const pcf_in_t    *in_chips;   uint8_t in_chip_n;    /* DI + AC-feedback table */
    uint8_t            switch_count;   /* DI lines usable as wall-switch inputs */
    /* thermocouples */
    uint8_t            thermo_count;   /* 3 */
    const thermo_t    *thermo;         /* {spi_host, sck, miso, cs, name} — cs is a resource ref */
    /* environment */
    uint32_t           sensors;        /* bitmask: DHT22 | MQ135 | SOIL | DS3231 */
    const sensor_pin_t *sensor_pins;    /* per-sensor pin table: DHT22 27, MQ-135 32, soil 33 … */
    /* signalling, buttons, allocation, polarity (v1.3) */
    uint8_t            status_led;      /* GPIO of the LED used by loud-refusal / config states; 0xFF absent */
    uint8_t            buzzer;          /* fitted flag — loud refusal where present (§4.4 step 4) */
    uint8_t            out_polarity;    /* EXP_ACTIVE_LOW | ACTIVE_HIGH — expander polarity, one place */
    const button_t    *buttons;    uint8_t button_n;   /* on-board button map: channel, source pins, wiring mode (O-3) */
    uint32_t           input_alloc;     /* default DI-allocation hint: switch vs feedback lines (O-11 decides) — 32-bit because the A24 exposes 32 input bit positions (v1.4 width fix) */
    /* network + chip target */
    const i2c_bus_t  *i2c_buses;  uint8_t i2c_bus_n;  /* bus table: {sda, scl, freq} — also the fingerprint scan set */
    uint8_t            net_caps;       /* WIFI always; ETH | PPP_4G optional */
    uint8_t            chip_target;    /* CHIP_ESP32 | CHIP_ESP32_S3 — family image key */
    const eth_t       *eth;            /* {type: LAN8720 | W5500, pins}, NULL when absent */
    const char        *partitions;    /* "partitions_esp32.csv" */
} she_board_desc_t;

typedef struct {                 /* one output expander — capacity is PER-CHIP-BITS */
    uint8_t  bus;                /* index into i2c_buses[] */
    uint8_t  addr;               /* 0x21 */
    uint8_t  kind;               /* EXP_PCf8574 (8-bit) | EXP_PCf8575 | EXP_XL9535 (16-bit) */
    uint8_t  bits;               /* 8 or 16 */
    uint16_t relay_slots;        /* bitmask of bits owned by relays */
    uint16_t preserve_mask;      /* bits NOT owned by relays (CS1-CS3 etc.) — RMW-protected */
    uint8_t  first_ch;           /* relay-channel base on this chip */
} pcf_out_t;

typedef struct {                 /* a CS line is a resource ref, wherever it lives */
    uint8_t  kind;               /* CS_GPIO | CS_EXPANDER */
    uint8_t  gpio;               /* when CS_GPIO */
    struct { uint8_t bus, addr, bit; } exp;  /* when CS_EXPANDER: bus 0, addr 0x21, BIT INDEX 13 = port P15 (§3.7 rule 8) */
} thermo_cs_t;

/* board_registry.c — the table and the resolver entry points */
extern const she_board_desc_t SHE_PROFILE_BENCH24, SHE_PROFILE_A24, SHE_PROFILE_A16S,
                             SHE_PROFILE_KC868A8, SHE_PROFILE_DEVKIT;
const she_board_desc_t *she_profile_by_id(uint8_t profile_id);
const she_board_desc_t *she_profile_by_fingerprint(const i2c_scan_t *scan);   /* diagnostics candidate hint ONLY — never called at boot (§4.4, R3) */
const she_board_desc_t *she_board_get(void);      /* the RESOLVED profile, set once at boot */
```

**The four descriptor fields the review required** — `chip_target`, per-chip `kind`/`bits`, `eth` type — exist from M1 so the ESP32-S3 + XL9535 + W5500 A32 Pro and the S3/W5500 A8v3 land as **data**, not as the return of the conditionals this refactor removes. `profile_id` and the explicit `i2c_buses[]` table are added by v1.2: the id is the factory NVS handle, and the bus table is what the **exact-set probe** walks (§4.4) — and what the operator-initiated diagnostics scan reports as a hint. v1.3 adds the fields the loud-refusal, runtime-health and button clauses require: `status_led`/`buzzer` ("loud everywhere" needs to know where the LED is), `sensor_pins`, `buttons[]` + `input_alloc` (O-3/O-11 become descriptor data), and `out_polarity` (single-place polarity, already the ADR-015 rule).

**What deliberately does NOT change**

- The factory `device_sku` in `fctry` NVS stays the runtime truth for OTA targeting. The resolved profile is the **hardware** truth for pins and channels — set at factory flashing, verified at every boot, and **never editable through the web surface** (functions are configurable, pins are not — §5.7).
- `relay_driver`'s chip layer (ADR-015) stays; it instantiates from `out_chips[]` instead of compile-time ifdefs.
- 32-bit masks (ADR-015), set-not-toggle semantics, single-place polarity: unchanged.
- CD4051/ADC feedback path stays for R4/R8/R16; the descriptor's `in_chips` empty on those boards selects it.

### 4.3 Universal image and chip families — what "the same binary" means, stated plainly

The owner's requirement is "flash the same compatible firmware binary onto multiple controllers." ESP-IDF builds **per chip target**: a classic-ESP32 image cannot boot an ESP32-S3 and vice versa. The design therefore ships **one universal image per chip family**, and that is the honest ceiling of "same binary":

| Family image | Chip target | Profiles compiled in | Status |
|---|---|---|---|
| `she-uni-esp32` | `esp32` | bench24, vendor A24, **KC868-A16S**, KC868-A8 — **DevKit in measurement builds only** (v1.3, bullet below) | GA with this spec — the binary flashed on every classic-ESP32 controller |
| `she-uni-esp32s3` | `esp32s3` | A32 Pro, A8v3, F24 | reserved — activates at M5 when A32 Pro hardware lands |

- **One binary, many controllers, per family**: every classic-ESP32 controller in the fleet runs the same `she-uni-esp32` artifact; board identity is factory NVS + boot resolution (§4.4). This is exactly the owner's workflow: flash the same binary, then configure the board's functions (§5.7).
- **Driver set bounded per family**: the esp32 image carries PCF8574/8575 expanders, LAN8720, DS3231, DHT22/ADC sensors — the parts its family uses. XL9535 and W5500 drivers exist only in the esp32s3 image; PPP stays Kconfig-gated off in both until its hardware exists (§5.2 reservation). This is the answer to the v1.1 objection that one binary "blows the budget with three boards' drivers linked in" — the family cut keeps the linked set bounded (§7).
- **Partition standard (fleet-wide)**: the app-slot offset and size are identical in every partition CSV across the family — fixed at the current **1.875 MiB** standard — so one app binary is valid on every flash size variant (4/8/16 MB); larger flash simply gains bigger OTA/data regions. Flash sizes per board are confirmed with KinCony as **O-14** before M1 freezes the standard.
- **OTA simplifies**: the backend serves the image **by chip family** (derived from the device SKU); one version number per family; a wrong image is now the coarse wrong-family error, which the chip itself rejects at boot — the B6 wrong-image failure class collapses. Factory flashing (ADR-014) = universal image + per-device `fctry` NVS (`device_sku`, `she_profile`, certs).
- **R4/R8/R16 legacy boards** are different chip targets (c3/s3) and keep their existing per-board builds as the regression guard; migrating them is the later hygiene wave (§4.5 field migration), not part of the universal program.
- **DevKit is a development profile, excluded from the production artifact (v1.3).** The GA `she-uni-esp32` binary **drops `board_devkit.c`** (a CMake filter under the production family config), so a field controller cannot resolve as DevKit and the shipped table stays production-only. CI still compiles it in the **measurement build** and the host table-invariant battery covers it there — the development path keeps working; the production image does not carry it. `test_profile_table.c` runs against the table each image actually ships.

### 4.4 Profile resolution and verification at boot

**Resolution order (v1.3 — provisioning first, no heuristics; the external review's fix-first item R3):**

1. **Factory value (mandatory, authoritative).** `fctry:she_profile` written at factory flashing (ADR-014 flow). One image + per-device NVS is the owner's "flash the same binary, then configure" workflow. Factory provisioning is **part of flashing** — an unprovisioned board is never a candidate for guessing.
2. **User override (diagnostics).** `she/profile` in the user NVS namespace — settable **only on the authenticated diagnostics surface** (`/she/diag/*` on the LAN, or the USB-console equivalent), never through the §5.7 function-config web surface (X2 resolved: two surfaces, one rule). Precedence is stated once for both stores: **a user override beats the factory value, and either dies in the verification below if wrong** (X1 resolved; `test_profile_table.c` asserts the same precedence).
3. **Unprovisioned → loud refusal, never a scan.** No factory value and no override → `FW-BR-04`, relays never energized, the refusal signalling below. Recovery is **explicit operator selection on the same diagnostics surface**: list profiles → pick one → the **exact-set probe verifies the pick** → persist. The surface *may* run a scan and show the fingerprint match as a **hint** — but the scan is operator-initiated, its result is never auto-persisted, and the persisted choice still has to pass the exact-set probe. The electrical reason is recorded in ADR-018 v1.3: probing other boards' candidate pin pairs drives lines wired to other things (on the A16S, GPIO 15/13 are the GSM UART and GPIO 16 the 433 MHz receiver — all candidate I2C pins elsewhere); a blind boot-time sweep is a hazard, and a subset match (an A16S missing `0x23`+`0x25` reads like an A8) could persist the wrong profile. O-15 is closed by this removal.

**Verification (every boot — the v1.1 hardened SKU-guard, now guarding the resolved profile).** v1.0 compared two labels; a wrong board provisioned with the right label passes that check, and "refusing driver init" de-energizes nothing because PCF8574/8575 outputs hold their state across an ESP32 reset or OTA. The boot-time sequence is:

1. **Label check** — `fctry:device_sku` ≠ the resolved profile's SKU → refusal path.
2. **Presence probe — exact address-set equality per bus, split into two device classes (v1.5; equality itself from v1.3 / review R2).** Every device in the profile's fingerprint table carries a class: **required** (output-path: relay expanders) or **optional** (input-side: DI expanders, the RTC). The probe walks the expected bus tables and compares **sets** per class: a **required** address absent → refusal (`FW-BR-02`), an **unexpected** address present → refusal; an **optional** address absent → **degrade, not refuse** (`FW-SW-01`/`FW-TM-01` — the feature the device serves degrades, the outputs keep working; §4.4 step 6 and §5.8 say the same thing). Subset matches are exactly the case the equality form closes: the KC868-A8's {`0x22`, `0x24`} is a subset of the A16S's {`0x22`, `0x23`, `0x24`, `0x25`} on the same bus pins, so an A16S mis-provisioned as an A8 — or a broken A16S missing exactly `0x23`+`0x25` — would pass the v1.2 "every expected address present" check and persist as the wrong board; the equality form fails both, and `she_board_desc_validate()` enforces the class rule itself (an output chip must be marked required, an input chip optional). Host-batteried with the subset case and both degrade cases as named vectors (`test_profile_table.c`, §9.1). This is still the check that actually discriminates boards: our bench unit, the vendor A24 and the A16S differ on every address set, so a mis-resolved profile fails here even if its NVS label is right.
3. **Explicit all-off write (cold boot) / output read-back (warm reboot) — v1.3.** Only after the probe confirms output chips are present. On a **cold boot** (power was cut — relays physically dropped) every output bit is written **off**: expanders keep outputs through ESP32 reboots and OTAs, so the firmware de-energizes deliberately, never implicitly. On a **warm reboot** (software reset, OTA, watchdog — outputs held), the driver instead **reads back every output register** (PCF8574/8575 are readable), logs the observed state, re-seeds the shadow registers from it and re-asserts the commanded state **without a blink** — the restore behavior the review asked to be defined (§5.6 rule 6). The refusal path always takes the all-off write. The one honest limit: when the profile is **unresolved** (`FW-BR-04`) the firmware does not yet know the chip addresses, so it cannot de-energize — an unprovisioned board's expanders may hold state until an operator provisions it. This is the accepted price of removing auto-detect (v1.3), stated so the runbook doesn't promise what the hardware cannot do; `CONFIG_SHE_REFUSAL_LED_GPIO` makes the refusal locally visible anyway.
4. **Refusal is loud everywhere** — not only over MQTT: error `FW-BR-02` (or `FW-BR-01` label mismatch, `FW-BR-04` unresolved profile) is published on `status`/`ota/status` when a link exists, written into `/she/info` (LAN), signalled **locally** (status-LED blink pattern; buzzer where fitted), and left in the boot log. **Local recovery**: set the correct profile on the authenticated **diagnostics surface** (§4.4 resolution order; USB-console equivalent), or flash over USB serial or the LAN OTA endpoint — never broker-dependent (§5.6).
5. After a successful check the boot proceeds; relay state restore (Step 4c) then re-energizes the commanded channels — which also defines the power-cut policy (§5.6).
6. **Partial failure degrades, never disables (v1.3).** The refusal path exists to keep a wrong board from being driven; an input-side fault is not that case and never triggers it. A dead **input** expander logs `FW-SW-01`/`FW-BT-01` and disables that input feature only; a missing or dead **RTC** (or a board with no RTC at all, §5.6 rule 7) degrades time-dependent features only — neither ever disables outputs. Only an **output-path fault** — an output chip absent at the probe, the all-off write failing (`FW-BR-03`), or an output chip dying at runtime (§5.8 read-back) — takes the safe-state path. The ladder is restated with its runtime side in §5.8.

`input_monitor`'s 2-way wall-switch absolute-set logic (lights `wall XOR relay`) **stops being an unconditional rule**: it becomes the `2way_mains` mode of the per-input switch configuration (§5.5), scoped to inputs configured that way.

**Kconfig shape** (reworked for the universal image; full list Appendix B): the `SHE_BOARD` choice is **removed for production images** — family images are selected by chip target (`she-uni-esp32` / `she-uni-esp32s3`); a `CONFIG_SHE_PROFILE_DEFAULT_<X>` choice exists only for **bring-up measurement builds** that pin one profile before its values are proven. Per-feature symbols stay as-is, retargeted to the family symbols. `CONFIG_SHE_R24` remains a deprecated alias for one release so existing build scripts don't break.

**Migration discipline (M1):** the bench unit + DevKit move onto the profile table first; R4/R8/R16 keep their existing paths untouched but **must keep building** in CI (the regression guard). Their migration is a later hygiene wave, not this release. The **field-migration and partition-table constraints** for existing fleet units are §4.5.

### 4.5 OTA by image lineage, automatic rollback, security posture, field migration (new, v1.3)

The universal image changes what OTA must check, and the review called out the gap: chip-target alone no longer identifies the right image, and a new image that cannot run this board's profile must not brick the controller.

- **Targeting by image lineage, not chip target.** Every ESP32-S3 device in the ecosystem — the legacy R8/R16 builds **and** the future `she-uni-esp32s3` family image — is an `esp32s3` chip target; a chip-target-only OTA rule would hand a legacy R8 the family image. The backend therefore targets by **image lineage**: the lineage of the image a device was enrolled with (family image vs legacy per-board build) is part of the device's enrollment record, and the OTA service matches **lineage + family** (`she-uni-esp32` / `she-uni-esp32s3` / legacy SKU builds) before version. A wrong lineage is refused **before download**; a wrong family is still the coarse error the chip itself rejects at boot (§4.3). `ota_batches` retargets per lineage — one version number per lineage.
- **Automatic rollback on profile refusal.** A new image that boots on a board whose resolved profile it does not carry — or that fails the §4.4 verification — marks itself **unhealthy** (IDF `esp_ota_mark_app_invalid_rollback_and_reboot`), and the bootloader rolls back to the previous slot at the next reset. The OTA e2e gate gains this case (§9.3): flashing a family image missing this board's profile must end in automatic rollback, not a bricked controller.
- **Security posture — consumed, not re-specified.** Secure boot, flash encryption, anti-rollback counters, TLS, login rate limiting and factory reset are owned by **ADR-013** and `V3-SECURITY-MODEL.md`; this spec consumes them. The v1.3 clauses that touch this seam: the §5.7/§4.4 surfaces sit behind the existing LAN credential auth and rate limits; the LAN OTA upload reuses the Ed25519 chain (§5.6 rule 5); the anti-rollback counter policy interacts with the image-lineage rule (a monotonic app version per lineage) — recorded here as a pointer, settled in ADR-013's own revision if the family image changes its assumptions.
- **Field migration.** Existing fleet units flashed under the old per-SKU scheme have **no `fctry:she_profile`**. Their path: the next maintenance window performs a **factory re-provision step** (USB or the signed LAN tool writes `she_profile`) together with the image change — or the unit stays on its legacy build until maintenance; nothing is auto-converted, and no OTA silently migrates a unit it cannot verify. The **partition-table constraint** applies: a unit whose partition CSV does not match the family app-slot standard (O-14) cannot take the universal image without a full flash re-partition — a deliberate, recorded operation, never an OTA.

---

## 5. Module specifications

### 5.1 Relay / GPIO parameterization

- `relay_driver_init()` signature becomes `relay_driver_init(const she_board_desc_t *b)`; channel count and expander instantiation come from `out_chips[]`. The existing `#if defined(CONFIG_SHE_R24) → SDA 15/SCL 13` branch walls in `relay_driver.c` are **deleted**, replaced by the I2C bus table in the descriptor.
- **Per-chip bits and preserve mask (B4/B5; notation corrected v1.3).** The vendor A24 carries **12 relays on each 16-bit PCF8575** and hosts the MAX31855 CS lines — **bit positions 13/14/15, ports P15/P16/P17 — on the same chip `0x21`** (§3.7 rule 8). Two consequences: capacity math is per-chip `bits` (v1.0 asserted "8 channels per chip" and would have failed the vendor A24); and every relay write on a chip whose `preserve_mask` is non-zero is a **read-modify-write against a per-chip shadow register** so CS bits idle high while relay bits change. The bench unit's 8-bit PCF8574 chips carry full-byte relay masks and an empty preserve mask — both boards exercise the same driver, only data differs.
- **One shadow register per chip, one lock (new, v1.3).** Every write to a chip with a preserve mask is a read-modify-write on that chip's **shadow register**, and two subsystems write the same chip: relay writes (this driver) and thermocouple CS toggles (§5.3). All chip access goes through one **per-chip mutex** (`she_out_lock[chip]`, FreeRTOS; taken around the RMW and around CS-toggling transactions, never from ISRs; created at `relay_driver_init`). The concurrency hole the review named — a CS toggle racing a relay write and corrupting both — is closed by construction; the §9.2 THERMO card toggles relays during a thermo read to prove it on hardware.
- Group intents become descriptor fields. `she_mqtt.c`'s `group_set` handler reads `board->group_lights / group_sockets / group_all` — the `RELAY_GROUP_*_R24` hardcoded masks are deleted. A32 Pro's groups get defined at its bring-up (O-8); KC868-A8 likely carries only `group_all` + one 4+4 split (reviewer to confirm).
- `device_profiles.c` builds its device list from the same descriptor — one place, one truth. Channel names stay cloud-contract ("Light 3"), not pin numbers.
- `relay_selftest()` stays the first tool on any new board; the bench card runs it as a gate.

### 5.2 Network abstraction — a seam, not a framework

Three transports eventually exist (Wi-Fi, Ethernet, PPP/4G) but **the code must not grow a general network abstraction before the hardware exists**. The seam is deliberately thin:

```
app_wifi.c (existing)  ─┐
esp_eth + LAN8720 (A24 / A8 / A16S, optional) ─┤─► both feed IP_EVENT / got_ip → existing
W5500 SPI (A32 Pro / A8v3, M5+) ─┘    connection/mqtt/ota logic unchanged
ppp_client (A32 Pro, M5 · A16S, M7) ─┘
```

- **No new module.** Wi-Fi keeps `app_wifi.c` (with its deferred-backoff reconnect, FW-10 fix). **Ethernet has two hardware types and one seam**: LAN8720 (RMII) on A24/A8/A16S via IDF's `esp_eth` driver; **W5500 (SPI)** on A32 Pro/A8v3 via IDF's SPI-Ethernet driver. Both register on the same event loop and raise the same got-ip path; the profile's `eth->type` selects the driver at init — a field, not an `#ifdef` (review: KinCony boards table).
- **Precedence (O-9; X4 resolved in v1.3):** if both Wi-Fi and Ethernet come up, the default is **Ethernet primary, Wi-Fi standby**; MQTT re-connects when the active link changes. Precedence is now a **runtime function-config field** (§5.7 table — per-installation, not per-build). `LAN8720 + esp_eth` are **compiled into the esp32 family image unconditionally** (the family's bounded driver set, §4.3) and enabled per profile + installation; the `SHE_ETH_ENABLE`/`SHE_ETH_PRIMARY` Kconfig symbols survive only as **measurement-build switches** (Appendix B) — they no longer gate what production code contains, which is what made §5.2 and Appendix B contradict each other in v1.2.
- **LAN8720 pins are `doc`-provenance only** (MDC 23 / MDIO 18 / CLK 17 / PHY 0, identical on A24, A8 and A16S). Before any Ethernet build is flashed, the fitted-unit confirmation is a bench-card item; pins cross-checked against §3.7 rule 5.
- **PPP/4G reservation (A32 Pro at M5; KC868-A16S at M7):** Kconfig `SHE_NET_PPP`, a UART-pin table slot in the profile (A16S: **RXD GPIO 15 / TXD GPIO 13**, doc; A32 Pro: vendor-documented modem pins reconfirmed at bring-up), an APN config entry in `/she/config` — and **nothing else until hardware exists**. No speculative code: a stub module would be dead code on every board in the family and an untested liability on the one that needs it. When the A16S lands, PPP becomes the first `PPP_4G` consumer in the esp32 family image — gated at M7 with its own bench card.

### 5.3 MAX31855 thermocouple driver (3 channels)

- **New module `main/max31855.c/h`** (driver) + integration in `sensors.c` (telemetry) + device params in `device_profiles.c`.
- **Wiring and CS lines (B4; notation corrected v1.3 — §3.7 rule 8).** On the vendor A24 the three CS lines are **bit positions 13/14/15 — physical ports P15/P16/P17 — on the `0x21` output expander, not ESP32 GPIOs**; SPI is **SCK GPIO 14, MISO GPIO 12** (no MOSI), mode 0, clock ≤ 5 MHz, read-only 32-bit frame per transaction. The descriptor models CS as a resource ref (`thermo_cs_t`) that is either a GPIO or an expander bit; our bench unit's CS wiring is measured at M0 (O-2) and may be either form — the driver supports both from day one. **Relay writes preserve the CS bits** (§5.1 `preserve_mask`) and both writers share the per-chip shadow lock (§5.1, v1.3); CS asserted per transaction, idle high.
- **GPIO 12 caution** (vendor wiring): MTDI strap selects flash voltage at reset; the part is an input after boot, but nothing may pull it high at reset — bench-verified on the positively identified board (§3.7 rule 6).
- **Frame decode (per datasheet, fault bits corrected):** D31–D18 thermocouple temperature (0.25 °C resolution, signed); D15–D4 internal cold-junction temperature (0.0625 °C); D16 fault flag; **D0 = open circuit (OC), D1 = short-to-GND (SCG), D2 = short-to-VCC (SCV)**. (v1.0 placed open circuit on D2 — corrected; the review is right per the datasheet and the fault strings follow: `open` / `short_gnd` / `short_vcc`.)
- **Behavior:** poll 1 s per chip (3 short transactions — cheaper than the existing DHT22 bit-bang); publish on ≥ 0.25 °C change or any fault transition; a faulted channel publishes its `Temp` param invalid with the fault string; after **3 consecutive faulted polls** the channel is faulted-persistent (`FW-TH-03`) but keeps polling — thermocouple wiring faults are field-serviceable and self-clear on repair. Cold-junction reading is diagnostics-only at DEBUG (the chip already compensates it into the thermocouple reading).
- **Telemetry contract:** a `Sensors` device gains per-channel params `Temp` (float, °C, PROP_READ | PROP_TIME_SERIES) and `Fault` (string, PROP_READ). MQTT shape unchanged (`params/local`); LAN `/she/info` reflects the same params.
- **Error codes (`FW-TH-xx`, Appendix D):** `FW-TH-01` SPI init failure, `FW-TH-02` frame read timeout, `FW-TH-03` persistent channel fault, `FW-TH-04` SPI bus conflict at init.
- **Out of scope for M2:** thermal-automation rules (thermocouple → relay cutoff) — a `thermo` trigger source stays a named M2b candidate with its own safety design, not committed by this spec (O-10 deferred, as the review recommends).
- **Memory:** ~2 KB code, 2,048-byte task stack, no DMA, no dynamic allocation after init; descriptor tables are compile-time constants.

### 5.4 On-board manual buttons (24 channels)

The board's on-board manual buttons **operate the relays even when the firmware is dead** (vendor-documented hardware path). That single fact drives the design:

> The on-board button is **not** a command input. It is an **out-of-band state-flip source** the firmware must *observe and reconcile*, never mirror-write.

This section covers **on-board buttons only**; wall switches (the electrician's switches in the room) are a separate subsystem in §5.5 — the review's blocker B1 and O-3 both demanded the separation.

- **Button wiring mode is a bring-up gate (O-3)**: (a) hardware-bypass — buttons wired to the relay coils, firmware observes the *result* on the input expanders / AC feedback; or (b) DI-mediated — buttons on digital inputs, firmware drives the relay. The M0 bench measurement decides; the descriptor's `buttons[]` table carries the mode and source pins either way.
- **Scan cadence (corrected per review B3; extended in v1.4).** Switch, button **and feedback** inputs are scanned **every 10 ms by a dedicated input-scan task** — the existing 1 s input poll is *not* the mechanism (v1.0's claim that it "meets the 500 ms budget at the boundary" is retracted: its worst case is 1,000 ms and a short momentary press can start and end between two reads). **Feedback lines join the same scan in v1.4**: a bypass channel's wall switch must reach the app inside the ≤ 500 ms budget, and a 1 s cadence cannot promise that (§5.5.2 rule 6). The 1 s cadence survives only on the legacy R4/R8/R16 boards that are not on the profile table.
- **Debounce:** 10 ms scan, **3 equal consecutive reads (~30 ms) to accept** a state change; applied to both button sources and wall-switch inputs (§5.5). Debounce state machine is host-testable pure C (§9.1).
- **Boot baseline:** the first reading after scan start is the baseline and is never treated as a press.
- **State truth rules (split by wiring mode — v1.4 correction):**
  1. The **lamp/relay truth** is the existing feedback design: the channel's feedback line where one exists (`input_monitor.c` / the per-channel feedback circuit), relay commanded state otherwise. The per-channel state contract that governs both is §5.5.2.
  2. **Hardware-bypass mode (a):** a button flip is **detected as a feedback change**, never a desired-state write; the flip propagates to `params/local` like any observed change, and the firmware never re-asserts the commanded state over it.
  3. **DI-mediated mode (b):** a button press is a **command edge** (toggle the channel, then let feedback confirm where it exists); it is never treated as an observation. Mode (b) uses the §5.5 `momentary` semantics — the same state machine, one implementation.
  4. Detection-to-publish budget: ≤ 500 ms — guaranteed by the 10 ms scan + debounce (~30 ms) + one publish, with margin (feedback included, v1.4).
  5. **Never fight the physical input.** If a cloud/app command and a wall switch or button race, last *observed* state wins; scenes and schedules write commanded state, feedback corrects within the scan budget.
- **Board-conditional observed-state acceptance (v1.3, X5).** GA acceptance for observed-state reporting is scoped per board and per the O-11 allocation: channels with a feedback line report observed state within budget; channels without one report commanded state with the documented-limitation honesty already used for sockets. The vendor A24 has **no dedicated AC-feedback expander** (§3.1), so on that board the O-11 allocation decides how many channels can honestly report observed state — GA no longer demands a property the GA board cannot have; the M3 card tests what the board can observe.
- **Socket visibility (blocker B7, narrowed honestly).** Sockets have no AC feedback; they report commanded state. If the on-board button path is hardware-bypass (mode a), **a socket button press changes the coil with no observable signal** — invisible to the firmware and to the app until some other read occurs. The M3 requirement is therefore narrowed: **light channels report observed state within budget; socket channels report commanded state; hardware-bypass socket presses are a recorded, documented limitation** (they are equally invisible to any dead firmware — the on-board path exists precisely for that regime). Two escapes exist and both stay open as options: measure at M0 whether the bench unit's buttons are actually DI-mediated (mode b — then all 24 report), or find a feedback signal for sockets in a later hardware revision (out of scope, §1). The M3 bench card tests what is observable and *records* the limitation rather than faking it.
- **Error codes (`FW-BT-xx`):** `FW-BT-01` button source absent (expander chip missing), `FW-BT-02` stuck input (> 60 s asserted against feedback — likely wiring fault).

### 5.5 Wall switches — two wiring families, per-input modes, and the state-reconciliation contract

Wall switches are the electrician's switches in the room. They are **not** the on-board buttons (§5.4) and **not** the cloud (§5.2). Two electrically different families exist in this fleet, and the firmware must handle both without the app ever showing a wrong state:

- **Family A — Kincony DI wall switches (the vendor boards).** The switch is a **dry contact on an opto-isolated digital input**; it carries no load current and cannot actuate a relay by itself. The relay is actuated **only by the firmware**. The switch is a **command/position source** — the vendor's own wall-switch lesson wires a **momentary** panel to the DI ports, and the same terminals accept a latching dry contact.
- **Family B — the owner's custom-PCB wall switches.** The switch is wired **directly to the relay** (coil or load side): it can actuate the channel **with the MCU dead**, and a **per-channel feedback circuit** lets the firmware observe the actual result. The switch is an **out-of-band actuator**; the feedback line is the **truth**. The firmware never drives the channel from the switch and never writes over the switch's effect — it observes and reconciles.

This is the owner's requirement stated as a contract: **in both families the light must turn on and off from the wall switch and from the mobile app, and the app must always show the physical truth.** The rest of this section is the design that delivers it.

#### 5.5.1 Per-input modes

| Mode | Family | Wiring | Behavior |
|---|---|---|---|
| `momentary` | A | Push button (momentary panel) on a DI | **Toggle on the accepted press** (edge after debounce); release ignored; a held button toggles once, never auto-repeats |
| `latching` | A | Latching dry contact (rocker) on a DI | **Level-follow**: after debounce the channel is **set to the switch level** — the switch position is the light state. An app command changes the light; the next physical flip sets the light to the new switch position (a flip toward the current state re-syncs without changing anything; a flip away follows the switch). **One latching switch per light** — see the mapping rule below |
| `2way_mains` | A | Latching switch in the existing 2-way mains circuit | Lamp = **wall XOR relay** (input_monitor's existing absolute-set logic, scoped to inputs configured this way); the physical 2-way circuit **works with the ESP32 dead**; the firmware reads the wall position and reconciles — it never re-asserts a stale commanded state over a physical flip |
| `bypass_feedback` | B | Wall switch directly on the relay coil/load; **per-channel feedback circuit** on an input line | The firmware **never drives this channel from the switch**; it observes the feedback line and reconciles. App/LAN/MQTT commands are **requests**: the relay is written, then the feedback is sampled and the reported state is the observed one. A command that the wiring does not let reach the load is reported as a mismatch, never as success |
| `disabled` | — | Unused input | Ignored |

**Why `latching` is level-follow, not toggle (v1.4 correction).** v1.3 specified "every accepted change toggles the relay". That is the 2-way alternator behavior, and it breaks the app: if the app turns a light **on** while the rocker is **off**, the user's next flip to **on** would toggle the light **off** — the wall plate and the light disagree, and the app shows a state the user did not ask for. Level-follow makes every physical action land the light in the position the switch shows; the app's command holds until the next physical flip. Toggle behavior remains where it is correct: `momentary` (edge = toggle) and `2way_mains` (physical XOR).

#### 5.5.2 The per-channel state contract (both families)

Every relay channel carries three values:

| Value | Meaning | Updated by |
|---|---|---|
| `cmd` | The last state the firmware wrote to the relay bit (the shadow register) | app/LAN/MQTT commands, scenes, schedules, restore |
| `obs` | The last state accepted from the channel's **feedback line** (only channels that have one) | the 10 ms input scan (§5.4) |
| `reported` | What the app and `/she/info` show: **`obs` when a healthy feedback line exists, else `cmd`** | derived |

Rules:

1. **An observation never writes the relay.** A feedback change — a wall switch flipped, an on-board button pressed, a coil held by the hardware path — updates `obs`/`reported` and is published within the **≤ 500 ms** budget. The firmware never "corrects" the physical input by re-asserting `cmd`: that would fight the wall switch (the §5.4 "never fight the button" rule, now applied to every observation source).
2. **A command is a request, verified against the feedback.** A command writes the relay and updates `cmd`; after a **300 ms settle window** the driver samples `obs`; the ack/report carries `reported` and the mismatch flag. A persistent mismatch (`cmd ≠ obs` for **2 s**) raises **`FW-SW-04`**; the command is **never auto-retried** against it (no fight, no relay chatter).
3. **Races resolve to the observed state.** If an observation and a command cross inside one scan window, the observation is applied after the command and `reported` is the observed state; the command's effect is visible only if the feedback confirms it. Last observed wins — the same rule as §5.4, stated once for both families.
4. **Boot reconciliation is per mode** (cold boot, after the §4.4 all-off write and the NVS restore):
   - `momentary` — no position truth; the channel restores `cmd` (the §5.6 rule 6 policy); no event at boot (baseline rule).
   - `latching` — the channel takes the **switch level** as its initial state: the physical position is the user's last explicit intent, and after a power cut the light must match the wall plate. (The restore policy applies to channels without a latching switch.)
   - `2way_mains` — the firmware reads the wall position and sets the relay so that lamp = wall XOR relay matches the restore state; the physical circuit is the final arbiter.
   - `bypass_feedback` — the restore writes `cmd`, then the feedback is sampled and `reported` is the observed state; a wall switch holding the channel off is reported as off (with `FW-SW-04` if the command asked for on).
   - **Warm reboot** — the §4.4 read-back re-seeds `cmd`; the feedback is sampled; `reported` is observed; no blink, no fight.
5. **The app displays `reported`, never a stale `cmd`.** On channels with a feedback line the app shows the physical truth; on channels without one (the vendor A24 has no AC-feedback expander) it shows `cmd` with the documented-limitation honesty of §5.4. A persistent `FW-SW-04` is exposed on `/she/info` and in the device model so the app can show a hint (e.g. "check the wall switch") — the wording is an app-side decision, the flag is the firmware contract.
6. **Feedback lines join the 10 ms scan (v1.4 correction).** v1.3 left AC-feedback rows on the 1 s cadence, which made the ≤ 500 ms publish budget false for Family B: a wall flip would reach the app up to 1 s late. On profile-table boards every input line — DI wall switch, on-board button, feedback — is scanned by `she_input_scan` at **10 ms** with the same 3-read debounce (~30 ms); event-to-publish is ~100 ms, inside the budget. The 1 s cadence survives only on the legacy R4/R8/R16 boards that are not on the profile table.

#### 5.5.3 Configuration, mapping, and validation

- **Per-input entry** (NVS `she_sw`, versioned, editable on the §5.7 LAN config surface): `{mode, polarity, target}` — mode from the table above, **polarity** (`normal` / `inverted`, default from the profile's input wiring), and **target** = a relay channel or a group id.
- **Mapping rules.** `momentary`: any number of buttons may map to one channel (each press toggles — this is the clean 2-way emulation). `latching`: **one switch per channel** — two latching switches on one light would need XOR semantics the app cannot join consistently; use `momentary` or `2way_mains` for multi-switch control. `2way_mains`: one wall-position input per channel. `bypass_feedback`: **exactly one feedback line per bypass channel**; the entry declares the channel hardware-bypass-driven, and the relay driver still accepts commands (whether a command can reach the load is a wiring fact the feedback reports).
- **Capability validation (new, v1.4).** The loader validates every entry against the **resolved profile**: the input line must exist in `in_chips[]`, the target channel must exist, a `bypass_feedback` entry must name a feedback-capable line, and a mode the hardware cannot support is rejected with `FW-SW-02` (last-known-good, never a silent fall-through to a wrong mode). A `bypass_feedback` entry on a board with no feedback line is a configuration error, not a runtime surprise.
- **Default mapping** is one-to-one (input n → channel n) where the counts allow; the LAN config surface edits it. The bench unit's 16 DI for 24 relays and the vendor A24's 24 DI (32 bit positions, O-17) are allocation facts decided per board with O-11.

#### 5.5.4 Behavior details (carried from v1.3, adjusted)

- **Debounce (both dry-contact types):** 10 ms scan, 3 equal consecutive reads to accept — the same state machine as §5.4, one implementation, host-tested.
- **Boot baseline:** the first reading of every switch/feedback input is the baseline and is never treated as an event — a switch left mid-position or already held at boot produces no toggle; the per-mode boot reconciliation above then sets the initial state.
- **Priority — act, then report:** a `momentary`/`latching`/`2way_mains` event acts on the relay **directly through the local relay API**, then reports; it never waits for network, MQTT, storage or the cloud. A `bypass_feedback` observation never acts — it only reports. NVS is written after the fact (best-effort journal); **journal entries are absolute states, not toggles**, so a replay on boot is idempotent and cannot double-apply a press.
- **Wiring reality:** `momentary` and `latching` (DI) modes need **low-voltage wiring** to the DI terminals; `2way_mains` keeps the mains 2-way circuit; `bypass_feedback` keeps the switch in the relay/load path and adds the feedback pair. **A momentary switch cannot replace a latching switch in a mains 2-way circuit** — the mode is a property of the wiring actually installed, which is why it is per-input configuration, not a firmware default.
- **Trade-off, stated plainly:** the DI modes stop working if the firmware is dead. On Kincony boards the on-board manual buttons remain the dead-firmware override; `2way_mains` and `bypass_feedback` also survive a dead ESP32 (the switch is in the power path). This is documented in the runbook and in `/she/info`'s per-input mode display.
- **Input count (O-1/O-11 gating):** the bench unit has **16 usable DI lines** (DCIN1+DCIN2) for 24 relays — a full one-switch-per-relay fit is not possible on that unit. The vendor A24 has 24 DI (32 bit positions — O-17); the F24 has 24 DI + 24 relays (§3.6). The input allocation (which channels get wall switches, which get feedback) is decided per board at M0 with the owner's O-11 answer.

**Error codes (`FW-SW-xx`, Appendix D):** `FW-SW-01` switch input source absent (expander missing); `FW-SW-02` invalid/corrupt switch configuration **or a mode the resolved profile cannot support** (last-known-good snapshot restored — defaults only when none exists; loud either way); `FW-SW-03` **blip signature** — a `latching` input that returns to its prior level within ~250 ms twice in a row (the fingerprint of a momentary button wrongly configured as latching; the channel blips once per press; logged as a config warning, not acted on); **`FW-SW-04` command/feedback mismatch** — a command did not reach the load (wall switch holding the channel, wiring fault) and the reported state is the observed one; **`FW-SW-05` feedback line absent or stuck** on a `bypass_feedback` channel (reporting degrades to commanded state, outputs keep working — §5.8 ladder).

**Host tests (`test_switch_modes.c`, §9.1):** bounce suppression; a press during boot (baseline rule); a held momentary button (exactly one toggle); a momentary button wrongly set to `latching` (the blip signature → `FW-SW-03`); **`latching` level-follow** — app command, then a flip toward the current state (no change) and a flip away (follows); **`bypass_feedback`** — a wall flip updates `obs`/`reported` with **no relay write**; an app command with a disagreeing feedback raises `FW-SW-04` and is not retried; a wall/app race resolves to the observed state; `2way_mains` XOR truth table; `momentary` release ignored; scan-deadline bound (state machine finishes in < 1 ms).

### 5.6 Offline operation (new, review's "Working without internet")

The v1.0 draft had the foundations (DS3231 clock, local rules and schedules, LAN control) but stated no offline requirement and tested none. The following are now **requirements with acceptance evidence**, not properties that fall out of the design:

1. **Wall switches and relays work with no router, no broker and no cloud.** Every §5.5 mode acts locally; `2way_mains` additionally works with a dead ESP32.
2. **Boot never blocks on network, time sync or MQTT.** The DS3231 (where fitted — the bench unit) restores time at Step 1b; boards with no RTC follow rule 7 until their first NTP sync; schedules and local rules run off known time immediately; Wi-Fi/MQTT come up whenever they come up (existing deferred-backoff behavior, FW-10). No boot step waits on a network event — verified by the offline bench card booting with the WAN down.
3. **LAN control works with the WAN unplugged** — including **device discovery and sign-in without any cloud service** (mDNS discovery on the local link; local credential auth; the existing `/she/*` local API). The mobile app's cloud path fails gracefully to the LAN path. The **configuration surface of §5.7 rides the same local API** — board functions stay configurable with the WAN down, which is part of the owner's web-configuration requirement.
4. **No router at all — decision O-12 (owner).** Proposed default: **a site router is an installation requirement** for LAN control and OTA; with no router the board still executes wall switches (§5.5), on-board buttons, local schedules and rules (DS3231-backed), and exposes the **SoftAP provisioning fallback** (credentials via the existing provisioning path) so a phone can reach it for configuration. If the owner's installations need full LAN control with no router, the alternative is a per-device access-point mode — that is an O-12 decision, not silently assumed.
5. **Updates and recovery work locally:** USB flashing (existing esptool path) and **signed LAN OTA upload** — the same Ed25519 verification chain, exposed on the LAN OTA endpoint, so a device can be updated or recovered with no broker and no cloud. (The OTA e2e gate §9.3 gains a broker-less variant.)
6. **Each channel's state after power events is defined — cold boot and warm reboot behave differently (v1.3).** Hardware truth: all relays drop at a **power cut**. Cold-boot policy: after the §4.4 checks, all outputs are written off (physically already true), then the **last commanded state is restored from NVS** (the existing Step 4c restore behavior) in **staggered groups** — lights first, then sockets, ~8 channels per step — limiting inrush on the 10 A supply; a power cut therefore ends with the installation in its pre-cut commanded state. **Warm reboot** (software reset, OTA, watchdog — expander outputs held): the §4.4 read-back re-seeds the shadow from the actual output registers and the commanded state is re-asserted **without a blink** — a firmware update must not visibly flicker the house. Per-channel override `force_off_on_restore` (safety-critical channels: e.g. a heater) is available in the same LAN config surface; default off.
7. **Boards with no RTC (new v1.3, review R4 — the vendor A24 and A16S carry no DS3231).** Verified against both official configs: neither board has a time source that survives a power cut. Policy — **fail-safe and visible**: while time is unknown, **schedules and time-based rules do not fire** (`FW-TM-01` on `/she/info`, boot log, and `status` cause when linked); everything else works — relays, wall switches, on-board buttons, LAN control, scenes. On the **first NTP sync** (Wi-Fi/Ethernet/4G, whichever comes up), the existing schedule catch-up policy applies: missed firings inside the catch-up window run once, then the schedule continues normally. An **external DS3231 module on the board's I2C bus** is profile-supported (`sensors` bit + `sensor_pins` entry, §4.2) for installations that need clock-backed schedules through outages. Decision **O-16** — the policy as default, external modules, or the vendor's B24 (a different 24-relay board that does carry DS3231) as a procurement alternative.

> **Acceptance — the offline bench card (`A24-OFFLINE-BENCH-CARD`, M3/M4).** Run switches, schedules and LAN control (1) with the WAN unplugged; (2) then with the router powered off entirely; (3) then cut power during the outage, restore it and verify: defined channel states per rule 6, clock intact where fitted (DS3231) — and on a no-RTC profile the rule-7 behavior verified (schedules silent while time unknown, `FW-TM-01` visible, catch-up after first NTP) — schedules firing on time where a clock exists, no network-blocking boot step, `FW-BR-*` silence, and the LAN OTA upload path signing off green.

### 5.7 Function & board configuration surface (new — the owner's 30 December direction)

The owner's requirement: after flashing the same binary, **configure each controller's functions through a web interface or a configuration file.** The surface deliberately separates two levels — this is a safety line, not a convenience:

- **Board identity (pins, expander addresses, transports)** — resolved at boot per §4.4 from the factory NVS profile; **not web-editable.** Pin maps are reviewed firmware data (provenance discipline §3.7); a wrong pin map on a mains relay board is a hazard class the web surface must not be able to create. Editing a board's *identity* means: set the profile over the LAN/USB **diagnostics path** (§4.4 resolution order), which then passes the same presence-probe verification, or ship a firmware image carrying a new profile table.
- **A separate diagnostics surface (X2 resolved, v1.3).** Board identity is settable on the **diagnostics surface** — `/she/diag/*` on the LAN (authenticated at the same strength as the config surface, with console-grade confirmation for the profile change itself) and its USB-console equivalent — so the rare, hazardous operation (profile selection, probe report, scan hint) never shares an endpoint with the function config a homeowner edits. The §5.7 web surface cannot set the profile (the `BENCH-CONFSURFACE-CARD` gate asserts the rejection); the diagnostics surface can, and everything it sets passes the §4.4 exact-set verification.
- **Function configuration (what the installation does with the hardware)** — fully web-editable and file-importable over the **LAN only** (owner decision 31 Dec 2026, O-13 closed — §0.5). This is the level the owner's "configure their functions" names:

| Configurable function | Field / knob | Where it lives |
|---|---|---|
| Channel roles & labels | light / socket / custom per channel; drives default group membership | NVS `she_func` |
| Groups | lights / sockets / all / custom group masks (within the ADR-015 32-bit mask model) | NVS `she_func` |
| Wall-switch inputs | per-input `{mode, polarity, target}` — modes `2way_mains` / `latching` / `momentary` / **`bypass_feedback`** / `disabled` (v1.4 adds the custom-PCB family), input→channel/group mapping, **feedback-line role** for bypass channels (§5.5) | NVS `she_sw` (schema versioned; `bypass_feedback` entries validated against the resolved profile) |
| Sensor enables | DHT22 / MQ-135 / soil / thermo channels on/off per installation | NVS `she_func` |
| Power-cut restore policy | global mode + per-channel `force_off_on_restore` (§5.6 rule 6) | NVS `she_func` |
| Network precedence | Ethernet primary vs Wi-Fi standby (O-9) | NVS `she_func` |

**Channels** — the existing local HTTP server (`local_ctrl`, the `/she/*` API that already serves `/she/info` and `/she/config`) grows the config surface, and serves **one embedded configuration page** (const flash HTML, no framework — the out-of-scope line in §1):

1. **Local web interface** — `GET /she/board` (resolved profile, provenance, probe status), function-map read/edit with inline validation, all over the existing LAN credential auth (§5.6 rule 3). Works with the WAN down (offline requirement, §5.6).
2. **Configuration file** — `GET /she/config/export` → `she-config.json`; `POST /she/config/import` validates (schema version, channel/input counts vs the resolved profile, group-mask legality) and commits atomically (write → verify → apply → reboot-safe). A file exported from a different board is rejected with the profile fingerprint comparison shown — the error tells the operator which board the file belongs to. The file is versioned (`func_cfg_v1`) so a config backup survives firmware updates and migrates forward.
3. **~~Cloud config channel~~ — removed (v1.5, owner decision 31 Dec 2026 / O-13 closed).** Configuration is **LAN-only**: the local web interface and the JSON configuration file are the only editors. The cloud keeps OTA (§4.5), telemetry/status and fleet inventory — never configuration. A cloud config path, if ever wanted, is a new ADR (§0.5).

**Validation and failure behavior:** the loader validates on every boot — schema, channel/input counts, group-mask legality, **and per-input capability against the resolved profile (v1.4): a mode the hardware cannot support (e.g. `bypass_feedback` without a feedback line, or a target channel that does not exist) is rejected with `FW-SW-02` and the last-known-good snapshot**; invalid or corrupt → loud `FW-CF-01`, **fall back to the last-known-good snapshot** (defaults if none), never to silence; a config version this firmware does not understand → `FW-CF-02` with export still readable (the operator is never locked out of their own data). Both are host-tested (`test_func_config.c`, §9.1).

**Memory shape (honest, per the 38 KB heap reality):** the JSON parser is a fixed-buffer token walker (jsmn-style, no DOM, no dynamic allocation); the page is served from ~12 KB const flash; edit buffers are fixed-size; the schema is bounded by the profile's channel/input counts. The import path is the only place that parses a full file, and it is bounded and host-tested — the same discipline as the switch-mode store.

### 5.8 Runtime health and fault containment (new, v1.3)

The review's missing topic, closed as a requirement: what the firmware does when the world misbehaves at **runtime**, not just at boot.

- **Degradation ladder (the load-bearing rule).** Faults are classified by what they touch. An **input-side** fault (dead input expander → `FW-SW-01`/`FW-BT-01`, stuck scan, dead input line, **a dead or stuck feedback line on a bypass channel → `FW-SW-05`**) or a **clock-side** fault (missing or dead RTC, no RTC at all — rule 7) degrades **only the feature it feeds** — that input feature is off, time-dependent features are dark, and relays, LAN and MQTT keep working. A bypass channel whose feedback line is dead keeps its relay under command control but reports commanded state with `FW-SW-05` visible; the outputs are never taken hostage by a sensing fault. An **output-path** fault — an output chip absent at the boot probe (§4.4 refusal), the all-off write failing (`FW-BR-03`), or an output chip failing at runtime (read-back below) — is the only class that takes the **safe-state path**: best-effort all-off, loud refusal, refusal signalling. Inputs never take outputs hostage; outputs failing is never silent.
- **I2C bus recovery.** A stuck bus (SDA held low by a confused slave — the classic field failure after electrical noise) is detected on NACK/timeout storms; the driver executes the standard recovery: up to **9 clock pulses on SCL + a STOP**, bus re-init, then a **full output re-write from the shadow** — the expanders may hold garbled state after a lockup; the shadow is truth. Three consecutive failed recoveries → the output-path safe state. The recovery state machine is host-batteried; the §9.2 health card gates it on hardware (SDA briefly shorted to GND on a **non-output** chip — non-destructive to relay state).
- **Periodic output read-back vs shadow.** Every **60 s** the driver reads back every output register and compares it against the shadow. Mismatch → **re-write the shadow value** and log `FW-HL-01` (first occurrence a warning, recurrence escalated on `/she/info`) — the outputs-re-verified-after-noise clause: expander registers are not sacred, the shadow is. Read-back never runs while a §5.3 transaction holds the chip lock, and is skipped in the same pass as the warm-reboot read-back (§4.4 step 3).
- **Watchdogs.** The IDF **task watchdog** subscribes the input-scan task and the MQTT loop — the two whose death is field-visible; a boot-time WDT covers the boot path; a TWDT trip resets the board (a warm-class reset → the §4.4 read-back path, no blink) and logs the offending task. The 10 ms input scan keeps its own host-tested deadline bound and reports misses on `/she/info`.
- **Brownout.** The ESP32 brownout detector stays enabled at the vendor default; a brownout reset is a warm-class reset (read-back path, no blink). The supply sag that precedes one is exactly why the cold-restore is staggered (§5.6 rule 6).
- **Error surface.** `FW-HL-01` (output read-back mismatch) and **`FW-SW-04`/`FW-SW-05`** (command/feedback mismatch, feedback line absent or stuck — v1.4) join `FW-BR-02/03`, `FW-SW-01`, `FW-BT-01` and `FW-TM-01` as the runtime-health lines — all visible on `/she/info`, all carried on `status` when linked.

---
## 6. Boot sequence adaptation

`main.c`'s numbered steps stay the contract; the changes are surgical:

| Step | Change |
|---|---|
| **Step 0 (new)** | `she_board_get()` → the resolved profile; macro-based compile-time asserts already ran (registry); log `board=%s sku=%s relays=%d resolve=%s` at first line |
| Step 1–1b | unchanged (NVS, DS3231 clock restore — time exists before any network) |
| **Step 1c (new)** | **profile resolution (§4.4):** read `fctry:she_profile` → user override; **no boot-time scan** (v1.3, R3) — unprovisioned → loud `FW-BR-04`, relays never energized, recovery on the diagnostics surface; resolution result logged and reported on `/she/board` |
| **Step 2** | Wi-Fi init unchanged; profile's `net_caps` logs available transports; **boot does not wait here** |
| **Step 3a (hardened)** | `relay_driver_init(board)` after the check of §4.4: label check → **exact-set presence probe** → **all-off write (cold boot) / output read-back (warm reboot)** → only then driver init. Refusal path: relays all-off, `FW-BR-01/02/04`, LED blink pattern, `/she/info` message, LAN/USB recovery — no broker dependency |
| Step 3b | CD4051 vs input-expander selection becomes `board->in_chip_n > 0` (was `#if CONFIG_SHE_R24`) |
| Step 3c | PZEM gated by descriptor feature bit (Kconfig symbol survives, `depends on` board) |
| **Step 3e (new)** | `input_scan_start()` — the 10 ms switch/button/**feedback** scan task starts **before network** whenever the profile has any input source (`in_chip_n > 0 || button_n > 0`), reading the baseline (§5.4/§5.5) |
| Step 3d–4c | sensors / restore / schedules / scenes / rules — unchanged, sensors table now descriptor-fed; **restore** re-energizes last commanded state after the all-off write (power-cut policy §5.6) |
| Step 5 | `profile_build_for_sku()` reads the descriptor — profile, driver, groups from one source |
| Step 5f (new) | `max31855_start()` when `board->thermo_count > 0` |
| Step 5g (new) | switch/config subsystem enable when the profile has **any input source** (`in_chip_n > 0 || button_n > 0`) — **not `switch_count > 0` (v1.4: a feedback-only custom board has no DI wall switches and must still load its `bypass_feedback` entries and scan)**; loads the NVS mode table, validates incl. capability (§5.5.3); corrupt → `FW-SW-02` + **last-known-good snapshot, defaults only when none exists** — the X3 policy, same as `FW-CF-01` |
| **Step 5h (new)** | function-config load (§5.7): validate `she_func`/`she_sw` against the resolved profile; invalid → `FW-CF-01`, fall back last-known-good/defaults; report config version on `/she/board` |
| Steps 6–12 | BLE provisioning, Wi-Fi, MQTT, local control, energy, voice, heartbeat — **unchanged**; none of the pre-network steps above waits on any of them |

Task table additions (full table stays in `firmware/v3/README.md`):

| Task | Priority | Stack | Cadence | Notes |
|---|---|---|---|---|
| `she_input_scan` | 2 | 2048 | **10 ms** | switch + button input scan (§5.4/§5.5); debounce state machine; starts pre-network |
| `she_thermo` | 3 | 2048 | 1 s | 3 SPI transactions + decode + publish-on-change |
| `she_out_verify` | 3 | 1024 | 60 s | output read-back vs shadow (§5.8); yields to the per-chip lock; skipped on the warm-reboot pass |
| AC-feedback rows | — | — | **10 ms** on profile-table boards (v1.4 §5.5.2 rule 6: feedback joins `she_input_scan`; the row above was stale in v1.3/v1.4) | feedback is a level, but Family B's ≤ 500 ms publish budget needs the scan cadence |

---

## 7. Memory budget and heap re-verification

Classic ESP32, no PSRAM; current free heap ~38 KB post-boot, largest block ~16 KB (FW-03 evidence) — **measured on IDF v5.1.4 and therefore provisional**: the M0.5 toolchain move (v6.1.x default, v5.5.x fallback — §2) re-baselines them (the review's next-step 3), and O-7 re-approval happens on the new numbers.

**Universal-image counted set (v1.3 — enumerated, then measured).** The v1.2 arithmetic was paper math; the review's correction is adopted: §7 now **enumerates every GA feature that lands in the binary** and requires a real measurement before the numbers mean anything. The esp32-family image (`she-uni-esp32`) is the current binary plus, in the counted set: PCF8575 16-bit + preserve-mask + **shadow/mutex** support in the existing chip layer (small — the ADR-015 layer already parameterizes width); the **profile table** (profiles × ~0.5 KB const data + registry/resolver/probe code); the §5.7 **config surface** (~12 KB const page + fixed-buffer JSON parser); the **input-scan task** + debounce + switch-mode store; the **MAX31855 driver**; the §5.8 **runtime-health layer** (bus recovery, read-back, watchdog subscriptions); **LAN8720 + esp_eth compiled in** (X4 — no longer optional content); the **diagnostics surface** (§4.4); the IDF OTA-rollback machinery. XL9535 and W5500 stay **excluded** — esp32s3-family drivers; PPP stays out until M5/M7 hardware. **M0.5 therefore gains a mandatory measurement build** — a throwaway image with **everything linked and enabled**, sized and heap-profiled on the bench before M1 freezes the table — and the gates below bind the *universal* image from M1 on, on **measured** M0.5 numbers (v6.1.x; v5.5.x fallback — §2), the same honest budget discipline as v1.1, applied to the binary the fleet actually ships.

**Binary budget, corrected arithmetic (reviewer correction C3).** The app slot is 1.875 MiB. The v1.0 statement "1.85 MiB keeps ~10% headroom" was wrong: 1.85 of 1.875 leaves **1.3%**. The current binary (1,872,368 B ≈ 1.785 MiB) sits at ~5% headroom. For genuine 10% headroom:

| Gate | Value | Action |
|---|---|---|
| Target (10% headroom) | **binary ≤ 1.69 MiB** (1.875 × 0.90 = 1.6875 MiB) | M0.5/M1 exit criterion — needs **~100 KiB** of size work (102,896 B = 100.5 KiB, corrected v1.4: log-level reduction in prod builds, `-Os` on cold paths, dead-feature Kconfig pruning) **or** a renegotiated gate with a partition-table ADR (8 MB flash can host larger slots; OTA both-slots constraint noted) |
| Warning | 1.80 MiB | CI flags, ticket opened |
| Hard reject | > app slot | CI build fails; never flashable |

| Image / build | Free heap after boot (min) | Largest block (min) | Binary (max) |
|---|---|---|---|
| `she-uni-esp32` (GA — bench24, A24, A16S, A8, DevKit profiles) | **30 KB** (re-approve at M0.5) | **12 KB** (re-approve at M0.5) | 1.69 MiB per the gates above |
| `she-uni-esp32s3` (M5+, PSRAM boards) | set at M5 | — | per its partition standard |
| R4/R8/R16 legacy builds | unchanged from today | — | unchanged |

- **Verification is the FW-03 pattern, not a one-off:** the 60 s heap-watch log line at every boot is compared per image in CI (`idf.py size` JSON gate against the table) and on the bench (30-minute flat-curve check for GA).
- MAX31855, switch subsystem, the 10 ms scan and the profile resolver have fixed, bounded footprints — no dynamic allocation after init; the scan task costs one 2,048-byte stack and ~0.4% CPU at 10 ms on a 100 kHz I2C bus; the resolver runs once at boot (a handful of I2C probes) and then never again.

---

## 8. Build matrix and CI

### 8.1 Family images and sdkconfigs (fixes today's gap)

The v1.1 per-board sdkconfig matrix collapses to **one build per chip family** — the owner's one-binary decision — plus the legacy regression guard:

| Build | Target | Defaults chain | Profiles compiled in | Partitions |
|---|---|---|---|---|
| `she-uni-esp32` (GA) | `esp32` | `sdkconfig.defaults; sdkconfig.uni32; sdkconfig.dev/prod` | bench24, a24, a16s, kc868a8 — **devkit excluded (§4.3 v1.3)** | `partitions_esp32.csv` (8 MB) / `_4mb.csv` — **same app-slot standard** (O-14) |
| `she-uni-esp32s3` (reserved, M5) | `esp32s3` | `sdkconfig.uni32s3` (stub) | a32pro, a8v3, f24 | set at M5 |
| Measurement builds (bring-up only) | per board | `…;sdkconfig.<board>;…` | `SHE_PROFILE_DEFAULT_<X>` pins one profile while its values are proven | per board |
| R4/R8/R16 | c3/s3/s3 | unchanged (legacy regression guard) | — | unchanged |

`sdkconfig.uni32` carries: target esp32, 8 MB, DEBUG/prod levels, `CONFIG_SHE_UNIVERSAL_IMAGE=y`, the family symbol set (Appendix B). Board-specific values (pins, addresses, groups) are **profile data, not sdkconfig** — that is the point of the collapse. **Naming (`bench24` vs `a24` vs `r24`) still waits for O-1 as the review directs (O-6).** The R24 build instructions living only in `R24-WORKING.md` §4 become a real tracked file — the doc-drift finding class (FW-13) closed properly.

### 8.2 CI — `firmware-matrix` job

1. Docker image `espressif/idf:v6.1.x` **pinned by digest** (v5.5.x recorded as the fallback toolchain — §2; INF-08 SHA-pinning policy), matching the local toolchain version exactly.
2. Builds: `she-uni-esp32` (GA) · `she-uni-esp32s3` (stub while reserved) · r4 / r8 / r16 legacy — via `idf.py -DSDKCONFIG_DEFAULTS=<chain> build`.
3. Gates per build: exit 0 · app binary ≤ the §7 gate for that image · `idf.py size` JSON captured as artifact · heap-budget assertion on the size report · **profile-invariant battery green on the shipped table** (`test_profile_table.c`).
4. Runs on PR touching `firmware/**` + nightly (catches IDF/docker drift).
5. The existing **host checks job stays** — host batteries run in minutes and gate every PR; the matrix is the slower compile gate.

This makes "a build only a rarely-built board can produce" (the Wave-6 brace-bug class) **structurally impossible** — and the universal image goes further: within the family there are no per-board builds at all; every profile compiles into the one binary on every PR.

### 8.3 Artifacts

Per family: `she-firmware-uni-esp32-<version>.bin` + `.elf`/`.map` + `flasher_args.json`, uploaded on tag builds. The OTA batch flow (backend `ota_batches`) retargets from per-SKU to **per-family** images (device SKU → family map; V3-FACTORY-OPS addendum §12). Factory flashing (ADR-014) = universal image + per-device `fctry` NVS (`device_sku`, `she_profile`, certs) — the owner's "flash the same binary everywhere" workflow, one artifact to version and sign per family.

---

## 9. Test and acceptance plan

Evidence culture stays: host batteries for logic, bench cards for hardware, register-style rows for closeouts.

### 9.1 Host-verify batteries (new, same harness as `test_backoff.c`)

| Battery | Cases |
|---|---|
| `test_board_desc.c` | descriptor invariants: group masks ⊆ relay_count; expander addresses unique; channel coverage = relay_count exactly; button map bijective to channels; **thermo CS resources distinct** (GPIO or expander chip+pin — no two thermos on one CS resource); **per-chip capacity**: Σ relay_slots per chip ≥ channels assigned; **preserve_mask ∩ relay_slots = ∅**; **CS bits ∩ relay bits = ∅ per chip (v1.3, R1 — the bit/port mis-conversion guard)** |
| `test_profile_table.c` (v1.2; cases re-cut in v1.3) | the resolver's preconditions, on the real shipped table: **fingerprint uniqueness** — no two profiles of one family share an I2C address-set-per-bus fingerprint (the diagnostics-hint precondition; a violating profile cannot merge); **exact-set probe equality (R2)** — expected-absent fails, unexpected-present fails, and the **subset case is a named vector** (the A8 set vs the A16S set); factory id → profile lookup; **override precedence stated once: user (diagnostics-set) > factory (X1)**; unprovisioned + no override → `FW-BR-04` **with no scan performed (R3)**; operator-selection flow — pick → probe verifies → persist; non-I2C profiles (DevKit) resolve by provisioned value only |
| `test_func_config.c` (new, v1.2) | the §5.7 store: schema validation against the resolved profile (channel/input counts, mask legality); version migration v1 → forward; corrupt blob → `FW-CF-01` + last-known-good fallback; wrong-board config file → rejected with fingerprint mismatch reported; atomic commit ordering (write → verify → apply) |
| `test_max31855_decode.c` | frame vectors: +25.00 °C, −10.25 °C, 0.00 °C, **+1372.00 °C (K-type ITS-90 upper limit)**, −200.00 °C and +1350.00 °C (module limits) — **the v1.0 +1500 °C vector is removed (above the K-type range)**; CJ decode; each fault bit → fault string (**D0 open / D1 short_gnd / D2 short_vcc**); three-strike counter; open-circuit latching |
| `test_switch_modes.c` (new; extended v1.4) | bounce suppression; a press during boot (baseline rule); a held momentary button (exactly one toggle); a momentary button wrongly set to `latching` (**blip signature → `FW-SW-03`**); **`latching` level-follow** (app command, then a flip toward the current state → no change; a flip away → follows); **`bypass_feedback`** (a wall flip updates `obs`/`reported` with **no relay write**; an app command with disagreeing feedback → `FW-SW-04`, no retry; a wall/app race → observed state wins); `2way_mains` XOR truth table; `momentary` release ignored; scan-deadline bound (state machine finishes in < 1 ms) |
| `test_button_debounce.c` | mode-b state machine: bounce vectors, lockout, stuck-input detection (kept from v1.0; shares the state machine with `test_switch_modes.c`) |
| `test_group_masks.c` | per-board group_set resolution: lights/sockets/all on each profile's descriptor |
| `test_sku_guard.c` (new) | label mismatch → refusal; **address-set probe matrix — exact equality: expected-absent, unexpected-present, subset (R2)**; all-off write emitted before restore (cold-boot case) and read-back path taken on warm reset; local signal raised (pure-C harness around the §4.4 boot check) |

**Where invariants live (reviewer B5).** `_Static_assert` cannot read const-struct members (GCC 13.3: "expression in static assertion is not constant"), so the build-time layer asserts **macros** (Appendix C) and the **host batteries carry the full invariant set** on the real profile objects — the profiles compile in the host harness exactly as shipped, including the whole table the firmware ships.

### 9.2 Bench cards (executable checklists, `docs/bench/`)

| Card | Gates |
|---|---|
| `M0-BOARD-ID-CARD` (new) | PCB silkscreen photographed + relay count recorded; KinCony identification request sent with photos + measured map; usable DI lines counted; A24 supply answer recorded; MAX31855 CS wiring measured (expander-pin or GPIO); button wiring mode measured (O-3) |
| `BENCH-BSP-CARD` (M1) | I2C scan matches the resolved profile (**exact set per bus — extra devices fail too**, R2); **profile resolution: factory value boots as bench24; cleared `fctry` → loud `FW-BR-04`, no scan performed, relays stay off; operator picks bench24 on the diagnostics surface → exact-set probe verifies → persists**; wrong profile override → probe refuses → all-off write → relays stay off, LED blink + `/she/info` + log, LAN/USB recovery; **warm reboot: no blink (read-back path); cold boot: staggered restore (§5.6 rule 6)**; `relay_selftest` walks 24 channels with correct physical clicks; `group_set` lights/sockets/all does the right physical subsets; relay state restore after reboot |
| `BENCH-THERMO-CARD` (M2) | 3 channels read plausible room temp (±2 °C vs reference); ice bath 0 ± 2 °C; **boil point measured on the bench day with a reference thermometer in the same vessel (Addis Ababa ≈ 92 °C at ~2,355 m; the v1.0 "98–100 °C" figure is removed) — acceptance: the MAX31855 tracks the reference within ± 2 °C**; open-TC → `FW-TH-03` within 3 polls + fault param on `/she/info`; unplugged CS → timeout path; **relay toggling during a thermo read corrupts nothing (preserve-mask proof)** |
| `BENCH-WALLSWITCH-CARD` (M3; extended v1.4) | **Both families on the bench.** Family A (Kincony DI): `momentary` toggle-on-press + release ignored; `latching` **level-follow** — switch on → light on, app off → light off, flip the switch off → no change (re-sync), flip on → on; `2way_mains` XOR with the ESP32 alive and **with the ESP32 held in reset** (lamp still toggles); boot with a switch held in each position. **Family B (custom PCB, `bypass_feedback`)**: wall flip → app/`/she/info` shows the new state ≤ 500 ms with **no relay write on the observation**; app command while the wall switch holds the channel → app shows the **observed** state + `FW-SW-04`, no retry; wall+app race → no phantom states; feedback line pulled → `FW-SW-05`, relay still commandable. Both: bounce torture (relays click once per human press); momentary-as-latching misconfiguration → `FW-SW-03`; input allocation map confirmed |
| `BENCH-MANUALBUTTON-CARD` (M3) | all on-board buttons: physical flip → `params/local` reflects observed state ≤ 500 ms for feedback channels; **socket presses recorded as the documented limitation in mode (a), or reported in mode (b) — whichever O-3 measures**; cloud toggle then button flip → truth wins; 60 s rapid-flip torture: zero phantom states; stuck-input wiring fault → `FW-BT-02` |
| `BENCH-OFFLINE-CARD` (M3/M4) | the §5.6 acceptance sequence: WAN unplugged → router off → power cut during the outage; defined channel states after restore; DS3231 schedules fire; LAN discovery + sign-in without cloud; **signed LAN OTA upload** green |
| `BENCH-ETH-CARD` (M4, only if a fitted unit exists) | PHY link up; MQTT over ETH; Wi-Fi↔ETH precedence per O-9; **unplug/recover cycles with MQTT and LAN control surviving link changes** (review O-4/O-9 recommendation) |
| `BENCH-CONFSURFACE-CARD` (new, v1.2 — M3) | the §5.7 surface end-to-end: web config edit → behavior changes without reflash; `she-config.json` export → wipe → import → functions restored; **wrong-board config file → rejected with fingerprint mismatch shown**; corrupt NVS config → `FW-CF-01` + fallback, `/she/info` loud; config survives firmware OTA update (version migration); profile is NOT editable through the web surface (attempt → rejected with pointer to the diagnostics path) |
| `A16S-BRINGUP-CARD` (M7, when purchased) | fingerprint reconfirm (16 relays, 16 DI walk); LAN8720 link; PPP/4G bring-up per §5.2 reservation (SIM7600 on UART 15/13, APN entry); 4 analog inputs; strap-pin reconfirm (GPIO 15); OTA e2e over the universal image |
| `BENCH-HEALTH-CARD` (new v1.3 — M3/M4) | §5.8 on hardware: SDA stuck low (on a **non-output** chip) → 9-clock recovery → outputs re-written from shadow, relay state preserved; output read-back detects a forced register change → `FW-HL-01` → shadow re-asserted; input expander pulled → relays keep working (degradation ladder); brownout sag → warm-class reset, no blink; watchdog trip (suspend the scan task) → reset + offending task logged |
| `FW-10/11 soak` (existing card, extended) | 24 h soak on the GA build with thermocouples + switches + buttons active — heap drift < 5 %, no OOM lines, one-status-one-config after broker restart |

### 9.3 OTA and release gates (per board before GA)

- `scripts/ota-e2e-test.py --board <sku>`: terminal OTA success, Ed25519 verified, 5-minute health window green, heap flat through window (FW-07 pattern) — **plus the broker-less variant: signed LAN OTA upload with no MQTT** (§5.6 rule 5).
- **Rollback gate (new v1.3 — §4.5):** flashing a family image that does not carry this board's profile must end in **automatic rollback** to the previous slot (image marked unhealthy), not a bricked controller — same for an image that fails §4.4 verification. Lineage targeting verified negative: a legacy-build device is never offered the family image (refused before download).
- 48-toggle relay proof re-run on the GA build (FW-06 pattern).
- Findings-register closeout row per milestone with serial logs attached as PR evidence.

### 9.4 Acceptance = milestone exit criteria (§10) all green + register rows closed.

---

## 10. Milestones and delivery plan

| M | Scope | Exit criteria |
|---|---|---|
| **M0** | **Review + lock of this document (v1.3)**; bench session: `M0-BOARD-ID-CARD` — identify the bench board (photos, relay count, KinCony answer), confirm A24 supply, count usable DI lines, measure MAX31855 CS wiring (O-2) and button mode (O-3) | owner lock recorded; measured values appended to Appendix A with provenance `bench`; O-1 resolved or explicitly deferred by the owner |
| **M0.5 (new)** | **ESP-IDF v6.1.x upgrade (v5.5.x recorded fallback — §2) + heap re-baseline + the §7 measurement build** (review next-step 3): toolchain move, family-image + legacy rebuild, host batteries green, **a throwaway everything-linked measurement image sized and heap-profiled on the bench** (the counted set, §7); size work toward **binary ≤ 1.69 MiB** (or renegotiated gate with partition ADR — interacts with O-14) | all images build on the chosen toolchain; **measured** heap/binary baseline recorded in §7 (no paper arithmetic); O-7 re-approved on real numbers |
| **M1** | **Profile table + resolver + universal image**: `board_registry.c` table with `board_bench24.c`/`board_a24.c`/`board_a16s.c`/`board_kc868a8.c`/`board_devkit.c` compiled into `she-uni-esp32` (devkit filtered from the production artifact — §4.3); relay/input/profile/group migration to the resolved descriptor; `sdkconfig.uni32`; `firmware-matrix` CI job; **hardened resolution + verification (§4.4)**; **the LAN diagnostics surface (`/she/diag/*`: profile list/select, probe report, scan hint) — delivered with M1 so the `FW-BR-04` recovery path exists from the first family image; mDNS re-verified on the family image (§5.6 rule 3)**; fctry schema gains `she_profile` (factory-ops addendum) | BSP bench card green (incl. resolution + refusal paths); 48-toggle + OTA regression green; family + legacy builds green in CI; host batteries green incl. `test_profile_table.c` |
| **M2** | MAX31855 driver + telemetry + error codes + docs (CS as expander bit or GPIO — both paths shipped); **signed LAN OTA upload endpoint delivered (§5.6 rule 5)** | THERMO bench card green; host decode battery green; broker-less OTA upload green |
| **M3** | **Wall-switch subsystem + on-board button sync + function configuration surface** (§5.5 + §5.4 + §5.7): input scan task, NVS mode + function stores, LAN web config surface + JSON export/import, offline card | WALLSWITCH + MANUALBUTTON + OFFLINE + **CONFSURFACE** bench cards green ×channels |
| **M4** | Network seam: ETH bring-up if fitted; PPP reservation (Kconfig + profile slot only); precedence per O-9 | ETH card (or recorded "not fitted" decision); no dead PPP code |
| **M5** | A32 Pro bring-up — **the esp32s3 family image activates** (esp32s3, XL9535, W5500, 4G PPP per vendor modem) | A32Pro bench card (written at bring-up); OTA e2e over 4G |
| **M6** | KC868-A8 bring-up (A8v3 = separate profile if shipped) | A8 bench card; 8+8 proof |
| **M7 (new, v1.2)** | **KC868-A16S bring-up when the board is purchased** (owner, 30 Dec): profile table entry already shipped (doc provenance) — hardware reconfirms values, PPP/4G first classic-ESP32 bring-up, analog inputs | `A16S-BRINGUP-CARD` green; fingerprint reconfirm; OTA e2e on the universal image |

M1–M4 are the bench/A24 GA train — sequential, one PR-wave each, register-row closeouts. M5/M6 start when hardware lands and can overlap M4; **M7 starts when the A16S is purchased** — its profile entry is already in the GA image, so the bring-up is measurement + PPP/4G, not porting. The reviewer's sequencing is honored: board identification and this revision precede lock; the ESP-IDF upgrade + heap baseline (M0.5) runs immediately after lock and before M1 — it is toolchain and measurement work, not feature development, and the owner may direct it to run before lock without violating the documentation-first rule. The final ZIP deliverable of the whole package is produced after lock + M1 (or on request at any milestone).

---

## 11. Risks and mitigations

| # | Risk | Sev | Mitigation |
|---|---|---|---|
| R1 | Bench unit is a different model than the vendor A24 (§3.2) — GA target board mis-identified, or a second descriptor needed | High | **M0 identity gate (blocker)**: photos + KinCony identification before any `board_a24.c` exists; two tables §3.1/§3.2 never conflated; supply confirmation before procurement |
| R2 | Wrong pin map energizes wrong circuit (mains board) | High | profile verification at boot: label + **presence probe** + all-off write (§4.4); pin maps are firmware data, never web-editable (§5.7); `#error` guards while pins unmeasured; relay selftest as first power-on ritual |
| R3 | Expander outputs persist through ESP32 reset/OTA — a "refusal" that de-energizes nothing | High | **explicit all-off write** after presence probe (§4.4 step 3); `test_sku_guard.c` asserts the write is emitted |
| R4 | Heap exhaustion on classic ESP32 as modules add; the M0.5 toolchain move shifts footprints | Medium | §7 gates on re-baselined numbers; CI size gates; FW-03 instrumentation on every bench card |
| R5 | MAX31855 SPI pins collide with fitted pins; GPIO 12 strap mis-used | Medium | §3.7 rules 5–7 (collision table + strap rules); measurement before code; compile-time guard |
| R6 | Regression on R4/R8/R16 during refactor | Medium | their paths untouched in M1; `firmware-matrix` compiles them on every PR |
| R7 | Wrong switch mode silently configured (momentary set as latching → double toggles) | Medium | `FW-SW-03` detection + host test asserting the signature (§5.5); mode is editable over LAN, never requires reflash |
| R8 | Offline regressions (boot blocking on network, LAN control cloud-coupled) | Medium | §5.6 as requirements + `BENCH-OFFLINE-CARD` as a GA gate; "boot never blocks" asserted by test |
| R9 | Vendor doc/bench conflicts confuse provisioning | Low | two-source provenance (§3.7 rule 2); conflicts recorded in the descriptor comment block |
| R10 | PPP/4G scope creep before hardware | Low | §5.2 hard reservation — stub-free; M5/M7 gates |
| R11 (v1.2) | Universal image grows past the binary budget (profile table + config surface + PCF8575 width) | Medium | §7 gates bind the universal image from M1; family cut excludes S3 drivers; Kconfig pruning; partition-ADR escape (O-14 decides the standard first) |
| R12 (v1.2) | Runtime profile mis-selection (wrong `fctry` value, stray override, subset fingerprint confusion) | Medium | **no boot-time auto-detect at all (v1.3, R3)** — factory value written only at flashing; operator selection verified by the **exact-set probe (R2)**; fingerprint **uniqueness invariant** host-tested per table (`test_profile_table.c`, subset case named); every boot verifies the resolved profile (§4.4) and refuses loudly |
| R13 (v1.2) | Function-config schema drift across fleet firmware versions strands a controller | Medium | versioned schema (`func_cfg_v1`) + forward migration + `FW-CF-02` never locks the operator out; import validates against the resolved profile; config survives OTA (bench card gate) |
| R14 (v1.3) | Electrical noise / stuck I2C bus corrupts expander output state at runtime | Medium | §5.8: bus recovery (9 clocks + STOP + full re-write from shadow), 60 s output read-back vs shadow, `FW-HL-01` — the shadow is truth, registers are re-asserted; `BENCH-HEALTH-CARD` gates it |
| R15 (v1.3) | No-RTC boards (A24, A16S): schedules dark after a power cut until first NTP | Low–Medium | §5.6 rule 7 fail-safe policy as default (`FW-TM-01`, visible); O-16 decides — accept, external DS3231 modules (profile-supported), or the B24 alternative |
| R16 (v1.4) | A latching DI switch treated as toggle-on-edge desyncs the app (a flip toward the current state inverts the light) | Medium | `latching` is **level-follow** (§5.5.1) — every physical action lands the light in the position the switch shows; the re-sync case is host-tested; the mode table and runbook state one-latching-switch-per-light |
| R17 (v1.4) | On a bypass channel an app command cannot reach the load (the wall switch holds the coil/load), and the app would show a state that is not physical | Medium | the per-channel state contract (§5.5.2): commands are requests verified against the feedback; the reported state is the observed one; `FW-SW-04` + the app hint; no auto-retry (no relay chatter); the bench card proves it on the custom PCB |

---

## 12. Documentation deliverables produced during development

| # | Doc | Wave |
|---|---|---|
| 1 | This spec + ADR-018 + REVIEW-RESPONSE (lockable package) | M0 |
| 2 | `firmware/v3/README.md` — family image matrix, task table additions, profile-table section | M1 |
| 3 | `docs/FIRMWARE-BUILD-FLASH.md` — family-image build matrix + **IDF v6.1.x upgrade record with new heap baseline (v5.5.x fallback noted; measurement-build numbers)** | M0.5/M1 |
| 4 | `docs/v3-specs/V3-FIRMWARE.md` — addendum §15 "Board support package" (new ADR, no in-place edits per lock governance) | M1 |
| 5 | Bench cards ×10 (§9.2 — the health card added in v1.3) | M0–M7 |
| 6 | `V3-ERROR-CODES` additions: `FW-TH-xx`, `FW-BT-xx`, **`FW-SW-xx`, `FW-BR-02/03`, `FW-BR-04/05`, `FW-CF-01/02`, `FW-TM-01`, `FW-HL-01`** (Appendix D) | M2/M3 |
| 7 | `V3-DEVICE-MODEL` additions: thermocouple device + params | M2 |
| 8 | `V3-FACTORY-OPS` — **family-image provisioning (universal image + per-device fctry NVS incl. `she_profile`)** + SKU/profile-mismatch local recovery runbook (LED pattern, `/she/info`, LAN/USB path) | M1 |
| 9 | **Wall-switch configuration guide** (the two wiring families, wiring per mode incl. `bypass_feedback` + feedback pair, the state contract, LAN config surface, input allocation table) | M3 |
| 10 | **Offline operation runbook** (no-router behavior, LAN OTA upload, power-cut policy) | M3/M4 |
| 11 | **Function-configuration & profile-resolver guide** (§5.7 schema, `she-config.json` format, LAN-only editing — the cloud channel was removed in v1.5 / O-13 closed, migration) | M3 |
| 12 | **Universal image & fleet OTA runbook** (one binary per family, factory flashing workflow, per-family versioning) | M1/M4 |
| 13 | M5/M6/M7 bring-up reports (A32 Pro, KC868-A8, KC868-A16S) | M5/M6/M7 |

---

## 13. Open items — reviewer decisions requested

These are the review's actual decision list plus the v1.2 owner-direction items and the v1.3 review items. The v1.1 column carries the reviewer's recommendation from 29 Dec; "default" is what happens if the owner simply says "proceed". Open items live in the **revisable annex layer** (§3 values, Appendix A, §13 — the 31 Dec review's lock-scope recommendation): they can be answered after lock by dated annex revisions, without an ADR.

| # | Question | Reviewer recommendation (v1.1 status) | Default if owner says proceed |
|---|---|---|---|
| **O-1** | **Board identity — BLOCKER, resolve before lock.** Photograph PCB silkscreen + relay count; KinCony identifies the model; confirm A24 supply (variants sold out at review) | Resolve before lock (adopted: §3.2, M0 card) | M0 board-ID session runs before lock; GA target re-decided if the unit is not an A24 |
| O-2 | MAX31855 SPI pins/CS wiring on our unit | Start from vendor values **only if the board proves to be an A24** (adopted: vendor values recorded §3.1; measured at M0 either way) | M0 measurement; `thermo_cs_t` supports both GPIO and expander pin |
| O-3 | On-board button wiring mode: hardware-bypass (observe) vs DI-mediated (drive) | Measure; **separate on-board buttons from wall switches** (adopted: §5.4 vs §5.5) | support both; M0 measurement decides |
| O-4, O-9 | Ethernet fitted? precedence when both links up | Defaults reasonable; **MQTT and LAN control must survive link changes** (adopted: ETH bench card gate) | Ethernet primary, Wi-Fi standby; card includes unplug/recover cycles |
| O-5 | A32 Pro module | Vendor documents **ESP32-S3** (verified: S3-WROOM-1U N16R8); verify on arrival at M5 | descriptor `chip_target=esp32s3`; field check at M5 |
| O-6 | SKU/file naming (`SHE-R32`/`SHE-A8`; `bench24` vs `a24` vs `r24`) | **Wait for O-1** (adopted) | interim `bench24`; final names after O-1 |
| O-7 | Heap budget (30 KB free / 12 KB largest) | **Re-approve after the toolchain upgrade** (adopted: M0.5 re-baseline) | re-approval on the **measured** M0.5 numbers (v6.1.x default — §2) |
| O-8 | A32 Pro `group_set` groups | Defer to M5 (adopted) | defined at M5 from its measured channel map |
| O-10 | Thermal automation (thermocouple → relay cutoff) | Defer as proposed (adopted: M2b candidate with its own safety design) | not committed by this spec |
| **O-11 (new)** | **Which switch modes and wiring do the installations use?** (drives input allocation, whether `2way_mains` is the norm or the exception, whether the custom PCB's `bypass_feedback` family is used, and whether F24 is procured) | Owner to answer | all five modes shipped; allocation table decided per board at M0 |
| **O-12 (new)** | **What must work with no router at all?** | Owner to answer | site router required for LAN control/OTA; no-router regime = wall switches + on-board buttons + DS3231 schedules + SoftAP provisioning fallback (§5.6 rule 4) |
| **O-13 (v1.2)** | **Function-config channel split** — which §5.7 fields are cloud-managed vs LAN-only (safety-flagged fields proposed LAN-only) | **CLOSED (v1.5)** — owner decision 31 Dec 2026: *"use LAN config fields."* **All function-config fields are LAN-only** (web interface + JSON file); the cloud config channel is removed from §5.7 (§0.5). Nothing is cloud-managed | closed — no split to draw |
| **O-14 (v1.2)** | **Fleet partition standard** — confirm flash sizes of A24/A16S vendor variants with KinCony; fix the app-slot standard fleet-wide before M1 freezes the universal image | Owner + KinCony | 1.875 MiB app slot standard on ≥4 MB parts, larger flash gains OTA/data regions |
| **O-15 (v1.2) — CLOSED in v1.3** | Auto-detect scope — closed by **removal**: no boot-time auto-detect exists in v1.3 (R3: blind scans drive other boards' lines — GSM UART, 433 MHz RX — and subset matches persist wrong profiles). The residual half is answered: measurement builds may pin a default profile; production images never do | closed by removal (review R3 adopted) | `SHE_PROFILE_DEFAULT_*` stands, measurement-build-only — never in production images |
| **O-16 (new, v1.3)** | **Offline time source for the no-RTC boards** (A24, A16S — verified: no DS3231): accept the rule-7 fail-safe (schedules dark while time unknown, catch-up after first NTP), procure external DS3231 modules (profile-supported, §4.2), or evaluate the vendor B24 (24 relays + DS3231) | Owner to answer | rule-7 fail-safe as shipped; external DS3231 where installations demand clock-backed schedules |
| **O-17 (new, v1.3)** | **A24 input lines 25–32** — the vendor yaml's own comment says "input channel 17-32"; 24 entities are named. Do lines 25–32 reach physical terminals? Rides the O-1 KinCony ask | Owner to answer | treated as 24 usable DI; lines 25–32 marked unusable until KinCony answers |
| **O-18 (new, v1.4)** | **Custom-PCB feedback wiring** — the owner's board wires the wall switch directly to the relay and senses the result with a feedback circuit: is the switch in series with the coil or in parallel with the relay contact, is the feedback an AC voltage sense or a DC coil/contact sense, is it per channel, and what is the settle time? | Owner + bench measurement | `bypass_feedback` supported from the profile/config surface; the measured topology is recorded in the custom board's profile comment block and the wall-switch guide; until then the entries carry `TBD` provenance and the settle window stays the 300 ms default |

---

## Appendix A — board maps (sources kept separate per §3.7 rule 2)

**A.1 Vendor-documented A24 (official ESPHome reference + product page, retrieved 2026-12-30) — `doc` provenance, confirmed at M0**

| Block | Bus | Pins / addr | Detail |
|---|---|---|---|
| Relays | I2C (one bus) | SDA 16 / SCL 5, 400 kHz | **12 + 12 on 2 × PCF8575 `0x21`/`0x22`**, outputs active-low |
| MAX31855 CS | I2C (same bus) | `0x21` **bit positions 13/14/15 = ports P15/P16/P17** | CS1/CS2/CS3 are expander bits, not GPIOs (§3.7 rule 8 — the v1.2 "P13–P15" row was the mis-conversion, corrected in v1.3) |
| MAX31855 SPI | SPI | **SCK GPIO 14, MISO GPIO 12** | no MOSI; GPIO 12 = MTDI strap (§3.7 rule 6) |
| Digital inputs | I2C | `0x24` lines 1–16, `0x25` lines 17–**32** | 24 named DI entities (the yaml's own comment: "input channel 17-32"); **lines 25–32 unconfirmed — O-17**; **no dedicated AC-feedback expander** |
| Ethernet | RMII | MDC 23 / MDIO 18 / CLK 17_OUT / PHY 0 | LAN8720 |
| Manual buttons | — | one per channel | hardware path, work with firmware dead |
| RTC | — | **none on board** | no DS3231/time component in the official config (verified 2026-12-31) — §5.6 rule 7 / O-16 |
| Vendor-documented other | — | RS485 GPIO 32/33; 4G UART GPIO 13/4 (reconfirm) | doc, unconfirmed pins |

**A.2 Bench unit (measured, runtime-proven) — `bench` provenance; identity unresolved (O-1)**

| Block | Bus | Pins / addr | Detail |
|---|---|---|---|
| 3 × PCF8574 out (relays) | I2C 0 | SDA 15 / SCL 13; `0x24` Light 1–8, `0x26` Socket 1–8, `0x25` Light 9–16 | middle bank is `0x26`, NOT `0x25` |
| 4 × PCF8574 in | I2C 1 | SDA 4 / SCL 5; `0x20` DCIN1, `0x21` DCIN2, `0x22` ACIN1, `0x23` ACIN2 | array order is the board's, not alphabetical |
| Usable DI lines | — | 16 (DCIN1 + DCIN2) | fewer than 24 relays — allocation gated on O-11 |
| DHT22 | GPIO | 27 | bit-banged 1-wire; 846 readings telemetry-proven |
| MQ-135 | ADC1 ch4 | 32 | 11 dB attenuation, R0 in-situ |
| Soil | ADC1 ch5 | 33 | capacitive probe, calibration endpoints settable |
| DS3231 | I2C 1 | `0x68` | exact restore through outages |
| Thermocouples | TBD | CS wiring + SPI pins at M0 (O-2) | may be expander-pins (vendor pattern) or GPIOs |
| BOOT button | GPIO 0 | strap | R24 disables button_task (`SHE_BUTTON_TASK_DISABLED`) |
| Reserved (doc, confirm before use) | — | ETH: MDC 23 / MDIO 18 / CLK 17_OUT / PHY 0 | §3.7 procedure |

Flash group (never touch): GPIO 6–11.

**A.3 Vendor-documented KC868-A16S (official ESPHome config + product pages, retrieved 2026-12-30) — `doc` provenance, reconfirmed at M7 when the board is purchased**

| Block | Bus | Pins / addr | Detail |
|---|---|---|---|
| Relays | I2C (one bus) | SDA 4 / SCL 5; `0x24` ch 1–8, `0x25` ch 9–16 | **2 × PCF8574 (8-bit)**, 16 × 10 A relays |
| Digital inputs | I2C | `0x22` in 1–8, `0x23` in 9–16 | 16 DI — one input per relay |
| Ethernet | RMII | MDC 23 / MDIO 18 / CLK 17_OUT / PHY 0 | LAN8720 (same pins as A24/A8) |
| RS485 | UART | RXD 32 / TXD 33 | doc |
| 4G modem | UART | **RXD 15 / TXD 13** | SIM7600 or 2G module — PPP path's first classic-ESP32 user; GPIO 15 is a strap pin (§3.7 rule 6) |
| Analog inputs | ADC | GPIO 36 / 34 / 35 / 39 | 4 channels |
| Other | — | 1-wire GPIO 14; 433 MHz RX GPIO 16 | doc |
| RTC | — | **none on board** | no DS3231 in the official config (verified 2026-12-31) — §5.6 rule 7 / O-16 |
| Fingerprint | I2C scan | {`0x22`, `0x23`, `0x24`, `0x25`} on bus (4, 5) | distinct from bench (7 addrs, 2 buses) and vendor A24 {`0x21`, `0x22`, `0x24`, `0x25`} on bus (16, 5) — **exact-set** probe target (§4.4, R2); a scan is a diagnostics hint only, never a boot path (R3) |

## Appendix B — proposed Kconfig symbols

| Symbol | Type | Applies to | Note |
|---|---|---|---|
| `SHE_UNIVERSAL_IMAGE` | bool, default y | family images | the v1.2 owner decision — replaces the v1.1 `SHE_SKU`/`SHE_BOARD` choice for production builds |
| `SHE_FAMILY` | choice: `ESP32` / `ESP32S3` | family images | selects the family image and the profile set compiled in (§4.3) |
| `SHE_PROFILE_DEFAULT_BENCH24` / `_A24` / `_A16S` / `_KC868A8` / `_DEVKIT` | choice, default none | **measurement builds only** | pins the default profile for bring-up while values are proven; production images resolve from NVS (§4.4) |
| `SHE_ETH_ENABLE` | bool, default n | measurement builds only | **v1.3 (X4): production compiles LAN8720 + `esp_eth` in unconditionally** (family driver set, §4.3); enabled per profile + installation — the symbol no longer gates code content |
| `SHE_ETH_PRIMARY` | bool, default n | measurement builds only | **v1.3 (X4): precedence is the §5.7 runtime function-config field (O-9)** — not a build decision |
| `SHE_NET_PPP` | bool, default n | A32 Pro / A16S | reservation only until M5/M7 hardware |
| `SHE_THERMO_POLL_MS` | int, default 1000 | A24 profile | |
| `SHE_INPUT_SCAN_MS` | int, default **10** | all with DI | the 10 ms switch/button scan (§5.4/§5.5) |
| `SHE_SWITCH_DEBOUNCE_N` | int, default 3 | all with DI | equal reads to accept (~30 ms at 10 ms) |
| `SHE_AC_FEEDBACK` | int, default 1 | bench/A24 | unchanged from `input_monitor.h`; **v1.4: on profile-table boards feedback lines join the 10 ms input scan** (§5.5.2 rule 6) — the symbol stays for the legacy CD4051/ADC path |
| `SHE_RESTORE_MODE` | int (0 = last commanded, 1 = all-off) | all | power-cut policy §5.6 rule 6; per-channel override in NVS |
| `SHE_RELAY_COUNT` | int | all | informational/derived; kept for build compat |

Existing `SHE_HAS_PZEM`, `SHE_HAS_VOICE`, `SHE_DS3231_*`, `SHE_REQUIRE_FACTORY_POP`, `SHE_SCHED_ALLOW_COARSE`: unchanged, retargeted `depends on` the family symbols. `CONFIG_SHE_R24` stays a deprecated alias for one release. The v1.0 `SHE_BUTTON_MODE`/`SHE_BUTTON_POLL_MS` symbols are superseded by `SHE_INPUT_SCAN_MS` + the NVS per-input mode store (§5.5). Function-config fields (§5.7) are **NVS data, not Kconfig** — they change per installation, not per build.

## Appendix C — profile registry pattern (corrected per reviewer B5, reworked for the profile table)

```c
/* CMakeLists.txt (main component) — ALL family board files compile in the
   family image; each is its own translation unit, never #included */
if(CONFIG_SHE_FAMILY_ESP32)
    list(APPEND SRCS board/board_bench24.c board/board_a24.c board/board_a16s.c
                        board/board_kc868a8.c board/board_devkit.c)
elseif(CONFIG_SHE_FAMILY_ESP32S3)   /* reserved until M5 */
    list(APPEND SRCS board/board_a32pro.c board/board_a8v3.c board/board_f24.c)
endif()
list(APPEND SRCS board/board_registry.c)
```

```c
/* board_bench24.c — each board defines its MACROS and its profile from them */
#define SHE_BRD_RELAY_COUNT   24
#define SHE_BRD_OUT_CHIP_N    3
#define SHE_BRD_GROUP_LIGHTS  0x00FF00FFu
#define SHE_BRD_GROUP_SOCKETS 0x0000FF00u
#define SHE_BRD_THERMO_N      3
#define SHE_BRD_SWITCH_N      16

const she_board_desc_t SHE_PROFILE_BENCH24 = {
    .profile_id = SHE_PROF_BENCH24,
    .sku = "SHE-R24", .model = "Kincony (bench, ID pending O-1)",
    .relay_count = SHE_BRD_RELAY_COUNT, /* ... from the macros ... */
};
```

```c
/* board_registry.c — the table, the resolver, and the asserts.
   Asserts operate on MACROS, never on const-struct members:
   GCC 13.3 rejects _Static_assert on struct members with
   "expression in static assertion is not constant" (reviewer B5, tested). */
#include "board_macros.h"   /* every board's macro header — all compiled in */

static const she_board_desc_t *const she_profiles_esp32[] = {
    &SHE_PROFILE_BENCH24, &SHE_PROFILE_A24, &SHE_PROFILE_A16S,
    &SHE_PROFILE_KC868A8, &SHE_PROFILE_DEVKIT, NULL };

_Static_assert(SHE_BRD_OUT_CHIP_N <= SHE_MAX_OUT_CHIPS, "chip table overflow");
_Static_assert(SHE_BRD_RELAY_COUNT <= 32, "mask width is 32 (ADR-015)");
/* per-chip capacity: 12 relays on a 16-bit PCF8575 is legal; 9 on an 8-bit
   PCF8574 is not — checked per-chip here and in full depth by the host battery */
```

The full invariant set (group tiling, address uniqueness, channel coverage, CS-resource uniqueness, per-chip capacity, preserve-mask disjointness, **fingerprint uniqueness across the family table**) runs in `test_board_desc.c`/`test_profile_table.c` **on the real profile objects — the whole table the firmware ships** — compiled in the host harness. That is the layer that cannot lie about the data.

## Appendix D — new error codes (V3-ERROR-CODES additions)

| Code | Meaning | Surfaced on |
|---|---|---|
| `FW-TH-01` | MAX31855 SPI init failure | boot log, `status` cause |
| `FW-TH-02` | thermocouple frame read timeout | `params/local` Fault=timeout |
| `FW-TH-03` | persistent thermocouple fault (open/short) | `params/local` Fault=open\|short_gnd\|short_vcc |
| `FW-TH-04` | SPI bus conflict at init | boot log, init refused |
| `FW-BT-01` | button source absent (expander missing) | boot warning |
| `FW-BT-02` | stuck input (60 s asserted vs feedback) | `params/local` + `ota/status` cause |
| `FW-SW-01` | switch input source absent (expander missing) | boot warning |
| `FW-SW-02` | invalid/corrupt switch configuration | loud boot error; **last-known-good snapshot restored — defaults only when none exists (X3: one policy with `FW-CF-01`, never a silent all-disabled)**; `/she/info` |
| `FW-SW-03` | blip signature — a `latching` input that returns to its prior level within ~250 ms twice in a row (a momentary button wrongly configured as latching) | `/she/info` config warning |
| `FW-SW-04` | command/feedback mismatch — a command did not reach the load (wall switch holding the channel, wiring fault); the reported state is the observed one, no auto-retry | `/she/info`, `status` cause when linked, app hint flag |
| `FW-SW-05` | feedback line absent or stuck on a `bypass_feedback` channel — reporting degrades to commanded state, outputs keep working (§5.8 ladder) | `/she/info`, boot warning |
| `FW-BR-01` | SKU label mismatch — relays disabled | loud boot error + LED + `status` cause + `/she/info` |
| `FW-BR-02` | board presence probe failed — expected I2C address absent | same as FW-BR-01 |
| `FW-BR-03` | explicit all-off write failed (expander not responding) | same as FW-BR-01; relays assumed live — treat as unsafe |
| `FW-BR-04` | profile unresolved — no factory value and no override (no scan is performed) | same as FW-BR-01; recovery = operator selection on the LAN/USB diagnostics surface, or re-flash with factory provisioning |
| `FW-BR-05` | diagnostics scan hint ambiguous — two profiles of the family match (operator-initiated flow only; never a boot path) | candidates named in the error; the operator picks explicitly; the pick still passes the exact-set probe |
| `FW-CF-01` | function configuration invalid/corrupt — fell back to last-known-good/defaults | loud boot error; `/she/info`; export still readable |
| `FW-CF-02` | function-configuration schema version not understood by this firmware | same as FW-CF-01 + migration note in the error string |
| `FW-TM-01` | time unknown — no RTC and no NTP yet (no-RTC boards after a power cut): schedules and time rules held, everything else works | `/she/info`, boot log, `status` cause when linked; clears at first NTP sync (§5.6 rule 7) |
| `FW-HL-01` | output read-back mismatch — expander register ≠ shadow (noise/interference); the shadow value is re-asserted | first occurrence warning, recurrence escalated on `/she/info` (§5.8) |

## Appendix E — references

- **Owner review**: "SHE-V3 firmware review: fix before lock", 29 December 2026 — the revision driver for v1.1 (response matrix in `REVIEW-RESPONSE.md`).
- **Owner direction** (30 December 2026): ESP-IDF with a configuration-driven modular architecture; **the same compatible firmware binary flashed onto multiple controllers**; **functions configured through a web interface or a configuration file**; a future **KinCony KC868-A16S** purchase — the revision driver for v1.2 (§0.2, ADR-018 v1.2).
- **External review** (31 December 2026): verdict *"don't lock v1.2 yet"* — the CS bit/port-notation error, exact-set probing, auto-detect removal, the no-RTC time policy, five contradictions, the missing design topics, and the plan/budget corrections — the revision driver for v1.3 (§0.3; disposition in `REVIEW-RESPONSE.md`, v1.3 addendum).
- Vendor sources retrieved 2026-12-30: devices.esphome.io **KinCony-A24** official ESPHome configuration (I2C SDA 16/SCL 5; PCF8575 `0x21`/`0x22` outputs; CS `number: 13/14/15` on `0x21` = **ports P15–P17** — §3.7 rule 8; SPI clk 14 / miso 12; inputs `0x24`/`0x25`; LAN8720 pins); kincony.com A24 product page; **KinCony-A32 Pro** page (ESP32-S3-WROOM-1U N16R8, XL9535, W5500, 4G); devices.esphome.io **KC868-A8** (PCF8574 `0x24`/`0x22`, SDA 4/SCL 5, LAN8720) and **KC868-A8v3** (S3, W5500, SDA 8/SCL 18); **KinCony F24** page (S3, 24 removable 16 A relays, 24 opto DI); **KinCony B24** page (24 relays, DS3231 RTC — the O-16 alternative; retrieved 2026-12-31).
- **KC868-A16S sources retrieved 2026-12-30**: devices.esphome.io **KinCony KC868-A16S** official ESPHome configuration (I2C SDA 4/SCL 5; relays PCF8574 `0x24`/`0x25`; inputs PCF8574 `0x22`/`0x23`; LAN8720 MDC 23/MDIO 18/CLK 17/PHY 0; RS485 RXD 32/TXD 33; GSM UART RXD 15/TXD 13; analog GPIO 36/34/35/39; 1-wire 14; 433 MHz RX 16) and kincony.com / shop.kincony.com A16S product pages (16 × 10 A relays, 16 DI, 4 analog inputs, RS485 + Ethernet + WiFi + BT + 4G SIM7600 or 2G).
- Espressif toolchain lifecycle (verified 2026-12-31): ESP-IDF v5.1 EOL December 2025; v5.5 (released July 2025) left its 12-month service period ~July 2026, maintenance to 21 January 2028; v6.0 (27 March 2026) supported through 20 September 2028; latest stable **v6.1.1 (16 November 2026)** — Espressif versions page, support policy, release feed.
- **Kincony wall-switch practice** (retrieved 2026-12-31): the vendor's wall-switch lesson wires a **momentary** switch panel to the controller's digital-input ports (kincony.com forum, "Lesson10 — install wall switch panel"); the vendor's dry-contact definition — "open/close, no voltage" (kincony.com forum, "What is a difference of Digital Input & Dry Contact?"). This is the Family A basis in §5.5; the custom-PCB Family B is the owner's own wiring (bypass + feedback), recorded as O-18.
- MAX31855 datasheet (Analog Devices/Maxim): fault bits D0 open circuit, D1 short-to-GND, D2 short-to-VCC; K-type ITS-90 range −270 … +1372 °C; module measurement range −200 … +1350 °C.
- Repo: `docs/LOCK-MANIFEST.md` (governance) · `docs/FINDINGS-REGISTER.md` (baseline evidence rows) · `docs/R24-WORKING.md` (bench bring-up history, pin-map provenance) · `docs/ADRs/015`, `016`, `018` (mask width, input expanders, this package's BSP ADR) · `docs/v3-specs/V3-FIRMWARE.md`, `V3-HARDWARE.md`, `V3-DEVICE-MODEL.md`, `V3-ERROR-CODES.md`, `V3-MQTT-STANDARDS.md`, `V3-FACTORY-OPS.md`.
