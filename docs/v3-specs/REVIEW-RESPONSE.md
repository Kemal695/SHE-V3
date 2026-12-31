# Review Response — v1.0 → v1.1, the v1.2 owner-direction addendum, the v1.3 external-review addendum, the v1.4 deep-review addendum, and the v1.5 O-13 decision addendum

**Status:** Locked (v1.5, 2026-12-31) — locked together with `V3-MULTIBOARD-FIRMWARE.md` and ADR-018
**Date:** 2026-12-31 (v1.5 addendum; the v1.3 and v1.4 addenda of the same day are carried) · **Review answered:** "SHE-V3 firmware review: fix before lock" (29 December 2026, baseline 6a435fa)
**Purpose:** one row per review point → where v1.1 fixes it, and what v1.1 did *not* adopt (with reason). The reviewer's verdict was "do not lock v1.0" — v1.1 is the revision the review asked for ("Revise the draft as v1.1 with sections for wall switches and offline operation").

## v1.5 addendum — the owner's 31 December O-13 decision (added before re-review)

The owner answered open item **O-13** (*"which config fields are cloud-managed vs LAN-only"*) with: **"use LAN config fields."** The decision, incorporated as v1.5:

| # | Decision | v1.5 change | Where |
|---|---|---|---|
| O-13 | Function configuration is managed **over the LAN only** | §5.7's **cloud config channel is removed**: the local web interface and the versioned `she-config.json` file are the only editors, both on the `/she/*` LAN API (PoP-authenticated, per-source 401 backoff, validation + last-known-good loader — all already specified and tested). **All function-config fields are LAN-managed; nothing is cloud-managed.** The cloud keeps OTA by image lineage (§4.5), telemetry/status and fleet inventory — never configuration. A cloud config path, if ever wanted, is a new ADR | spec §0.5, §5.7, §13 O-13; ADR-018 v1.5 Decision point 5 |
| — | Fleet-workflow consequence, accepted | Per-device configuration is set at commissioning over the LAN (embedded page or JSON import) and migrates with the device (versioned schema `func_cfg_v1`); a site's config is cloned by exporting one board's JSON and importing it on the next. Remote reconfiguration requires being on the site LAN (or a VPN) — the accepted trade-off, consistent with §5.6's offline requirements | spec §0.5 |

No architecture decision changes: profile table, universal image, resolution/verification sequence and the lock scope are unchanged.

## v1.2 addendum — the owner's 30 December direction (added before re-review)

After the v1.1 revision was produced, the owner issued an architecture direction: **use ESP-IDF with a configuration-driven modular architecture rather than separate firmware per KinCony board; flash the same compatible firmware binary onto multiple controllers; configure their functions through a web interface or a configuration file; and a KinCony KC868-A16S (16 relays + 16 DI + 4G) will be purchased for the fleet in the future.** The package now carries this as **v1.2**; every v1.1 review fix below is unchanged in substance. What v1.2 adds and where:

| # | Owner direction (30 Dec) | v1.2 change | Where |
|---|---|---|---|
| D1 | Same compatible firmware binary on multiple controllers — no per-board firmware | The board catalogue compiles into the image as a **profile table**; **one universal image per chip family** (`she-uni-esp32`: bench24, vendor A24, A16S, A8, DevKit; esp32s3 family reserved for M5). The build matrix collapses from per-board to per-family; board identity resolves at boot | spec §4.2/§4.3, §8, ADR-018 v1.2 |
| D2 | Configure functions through a web interface or configuration file | New **function & board configuration surface**: channel roles, groups, wall-switch modes/mappings, sensor enables, restore policy — versioned NVS, local web UI + **JSON export/import** + cloud channel; **pin maps stay firmware data, never web-editable** | spec §5.7, §6 Step 5h, §9 `test_func_config.c` |
| D3 | Future purchase: **KC868-A16S** | New catalogue entry from the official ESPHome config (verified 2026-12-30: PCF8574 `0x24`/`0x25` out, `0x22`/`0x23` in, SDA 4/SCL 5, LAN8720, RS485 32/33, 4G UART 13/15, 4 analog) — profile slot reserved now, bring-up **M7** when purchased | spec §3.4, Appendix A.3, §10 M7 |
| D4 | Use ESP-IDF | Confirmed — ESP-IDF v5.1.4 → v5.5.x at M0.5 unchanged | spec §2, §10 |
| D5 | v1.1 ADR-018 had rejected runtime autodetection | ADR-018 revised to v1.2: the owner decision is adopted **with the two safety conditions** — profiles are reviewed data tables (the resolver never invents pin maps), and the boot verification (presence probe → all-off write → loud refusal) guards the resolved profile | ADR-018 v1.2 (Decision point 3), spec §4.4 |
| D6 | Universal image under the binary budget | §7 gates bind the universal image (family-bounded driver set: no XL9535/W5500 in the esp32 image; PPP Kconfig-off until hardware); measured at M0.5; fleet app-slot standard is open item **O-14** | spec §7, §4.3 |

New open items from the direction: **O-13** (which config fields are cloud-managed vs LAN-only), **O-14** (fleet partition standard / flash sizes), **O-15** (auto-detect scope). New error codes: `FW-BR-04/05` (profile unresolved / fingerprint ambiguous), `FW-CF-01/02` (function-config invalid / version). New host batteries: `test_profile_table.c`, `test_func_config.c`; new bench cards: `BENCH-CONFSURFACE-CARD`, `A16S-BRINGUP-CARD`.

**Section renumbering in v1.2** (the matrix below still cites v1.1 numbers where the content moved): A16S inserted as §3.4 → KC868-A8 is now §3.5, F24 §3.6, pin-truth procedure §3.7. The v1.1 "SKU-mismatch policy" inside §4.2 is now **§4.4 Profile resolution and verification** (the hardened sequence itself is unchanged). Wall-switch §5.5 and offline §5.6 keep their numbers; §5.7 is new.

---

## v1.3 addendum — the 31 December external review (added before re-review)

The v1.2 package was externally reviewed on 31 December 2026; the verdict — **"don't lock v1.2 yet: the overall design is sound (boards as data, pins not editable from the web, explicit all-off), but there is a relay pin error, some safety holes and several missing topics; the Word copy matches the Markdown"** — is answered below. v1.3 incorporates **all** of it; nothing was rejected except where a row says so. Where a value was independently re-verified against vendor sources on 2026-12-31, the row says so.

### Fix-first items

| # | Review finding | v1.3 disposition | Where |
|---|---|---|---|
| R1 | Thermocouple CS notation wrong: ESPHome `number: 13/14/15` are **bit indices** on the PCF8575 whose physical ports are **P15/P16/P17** — not P13–P15; on the vendor A24 relay 12 occupies bit 11 = port **P13**, so a "P13" CS encoding would toggle relay 12 on every CS1 read | **Adopted, and the v1.1 "factual note back" is withdrawn** (below). Descriptors store **bit indices**; human tables show both notations; §3.7 rule 8 codifies the conversion; the host battery asserts CS bits ∩ relay bits = ∅ per chip | spec §3.1, §3.7 rule 8, §5.1, §5.3, Appendix A.1 |
| R2 | Presence probe can pass the wrong board: the A8's {`0x22`, `0x24`} is a **subset** of the A16S's {`0x22`, `0x23`, `0x24`, `0x25`} on the same bus pins — an A16S mis-provisioned as an A8 passes the v1.2 "every expected address present" check | **Adopted**: the probe is **exact set equality per bus** — expected-absent **and** unexpected-present both fail; the subset case is a named host vector | spec §4.4 step 2, §9.1 |
| R3 | Auto-detect scanning is not electrically harmless: probing other boards' candidate pin pairs drives lines wired to other things (A16S: GPIO 15/13 = GSM UART, GPIO 16 = 433 MHz RX — all candidate I2C pins elsewhere); a blind scan is a hazard and a subset match can persist the wrong profile | **Adopted in full — auto-detect removed.** Factory provisioning is mandatory; an unprovisioned board refuses loudly (`FW-BR-04`) and recovers through **explicit operator selection on the authenticated LAN/USB diagnostics surface** (list → pick → exact-set probe verifies → persist); a scan may be shown in that flow as a hint only — never at boot, never auto-persisted. **O-15 closed** | spec §4.4, ADR-018 v1.3, §9.1, §13 |
| R4 | The vendor A24 and A16S **have no RTC** (no DS3231 in either official config) — offline schedules after a power cut depend on one | **Adopted** — re-verified against both official configs on 2026-12-31. New §5.6 rule 7: with time unknown, **schedules do not fire** (fail-safe, `FW-TM-01`, visible on `/she/info`); catch-up on the first NTP sync; an external DS3231 module on the I2C bus is profile-supported; decision **O-16** (incl. the vendor's **B24** — a different 24-relay board that does carry DS3231 — as a procurement alternative) | spec §5.6 rule 7, §3.1/§3.4, Appendix A.1/A.3, O-16 |

### Contradictions resolved

| # | v1.2 contradiction | v1.3 resolution |
|---|---|---|
| X1 | §4.4 "factory beats user" vs §9.1 "user beats factory" | One rule, stated once: **user override (diagnostics-set) > factory value**, and either dies in verification if wrong; §4.4 and `test_profile_table.c` assert the same precedence |
| X2 | §4.4 "profile settable over the LAN config surface" vs §5.7 "the web surface can't" | The profile is settable only on the **diagnostics surface** (`/she/diag/*`, authenticated, USB-console equivalent) — deliberately separate from the §5.7 function-config web surface; §4.4's wording fixed |
| X3 | Corrupt switch config → all inputs disabled (FW-SW-02) vs §5.7 last-known-good (FW-CF-01) | One policy for both stores: **last-known-good snapshot, defaults only when none exists, loud either way** — a corrupt config never silently kills every wall switch; FW-SW-02 text corrected |
| X4 | §5.2 "Ethernet primary" vs `SHE_ETH_PRIMARY`/`SHE_ETH_ENABLE` Kconfig default-off | Precedence is a **runtime function-config field** (§5.7); LAN8720 + `esp_eth` are **compiled into the esp32 family image** (bounded driver set) and enabled per profile + installation; the Kconfig symbols survive as measurement-build switches only (Appendix B) |
| X5 | Vendor A24 has no AC feedback, yet GA requires feedback + observed-state reporting | GA acceptance is **board-conditional** (§5.4): observed-state reporting applies to channels the O-11 allocation gives a feedback line; channels without one report commanded state with the documented-limitation honesty already used for sockets |

### Missing topics — all added in v1.3

Partial failure / degraded modes (§4.4 step 6, §5.8 ladder — an input-side or clock fault **never** disables outputs; only an output-path fault does); runtime health — I2C bus recovery (9 clocks + STOP + re-write from shadow), watchdogs, brownout behavior, 60 s output read-back vs shadow (§5.8, `FW-HL-01`, `BENCH-HEALTH-CARD`); concurrency — the per-chip shadow-register mutex shared by relay writes and CS toggles (§5.1); OTA — automatic rollback on profile refusal + **image-lineage targeting** for the same-chip S3 family (§4.5, §9.3 rollback gate); restore behavior — warm-reboot read-back (no blink) and cold-boot staggered restore (§4.4 step 3, §5.6 rule 6); security pointers — secure boot / flash encryption / anti-rollback / TLS / rate limiting / factory reset consumed from ADR-013 + V3-SECURITY-MODEL, not re-specified (§4.5); field migration — unprovisioned existing units + the partition-table constraint (§4.5); the DevKit profile excluded from production images (§4.3).

### Plan / budget corrections

§7 now **enumerates the counted set** and adds the mandatory **M0.5 measurement build** — a throwaway image with everything linked, sized and heap-profiled on the bench (the v1.2 arithmetic was paper math). Milestone order corrected: **M1 delivers the LAN diagnostics surface** so the `FW-BR-04` recovery path exists from the first family image; **LAN OTA upload lands M2**; mDNS re-verified M1. Toolchain gate retargets to **ESP-IDF v6.1.x** (v5.5.x recorded fallback) — v1.2's "supported v5.5.x" was stale: v5.5 left its 12-month service window ~July 2026 (verified 2026-12-31 against the Espressif versions page). GA-on-unconfirmed-hardware stays gated on O-1.

### Smaller items

The A24's input expanders expose **32 bit positions** (the vendor yaml's own comment "input channel 17-32"; 24 named — whether lines 25–32 reach terminals is **O-17**); the descriptor gains **status-LED, sensor-pin, button-map, input-allocation and polarity fields** (§4.2); the Word sign-off sheet's D1–D6 now matches §0.2 and "custom boards" are scoped by the new **§3.8**; §5.5's F24 reference fixed to §3.6; the stale "CMake appends exactly one board file" response wording corrected (row B5b below now says what v1.2/v1.3 actually do — all family board files compile into the image).

### Lock scope (the review's structural recommendation — adopted)

Lock = the **architecture and module contracts** (spec §4–§12) + ADR-018. The **revisable annex layer** = board values (§3, Appendix A) and open items (§13) — answerable after lock by **dated annex revisions**, not ADRs. O-15 is closed by v1.3; new items **O-16** (offline time source for the no-RTC boards) and **O-17** (A24 DI lines 25–32) join the list; **O-1 remains the one lock blocker**.

## v1.4 addendum — the 31 December deep review and the wall-switch architecture (added before re-review)

The owner asked for a last deep review of v1.3 and for the wall-switch behavior to be understood in both of the fleet's wiring scenarios: **Kincony wall switches use digital inputs as switches**, while the **custom PCB connects the wall switch directly to the relay and senses the result with a feedback circuit** — and in both, the lights must turn on and off from the wall switch and the mobile app seamlessly. The deep review found the wall-switch contract underspecified and one behavior wrong (the `latching` toggle). Everything below is incorporated in v1.4; the spec's own revision table is §0.4.

### The wall-switch architecture (the owner's two scenarios)

| Family | Wiring | What the switch is | Modes |
|---|---|---|---|
| **A — Kincony DI** | dry contact on an opto-isolated digital input (no load current); the vendor's own wall-switch lesson wires a **momentary** panel to the DI ports | a **command/position source** — the relay is driven only by the firmware | `momentary` toggle-on-press; `latching` **level-follow**; `2way_mains` physical XOR; `disabled` |
| **B — custom PCB** | wall switch wired **directly to the relay** (coil or load side) + a **per-channel feedback circuit** | an **out-of-band actuator**; the feedback line is the truth | `bypass_feedback` — observe and reconcile; commands are requests verified against the feedback |

**Why this delivers "seamless" in both families.** The per-channel state contract (§5.5.2) gives every channel `cmd` (what the firmware wrote), `obs` (what the feedback line saw) and `reported` (= `obs` when a feedback line exists, else `cmd`). An observation — a wall switch flipped, an on-board button pressed — never writes the relay; it updates `obs`/`reported` and is published within the ≤ 500 ms budget. A command writes the relay, waits a 300 ms settle window, samples the feedback, and reports the observed state; a persistent mismatch raises `FW-SW-04` and is never auto-retried. A race resolves to the observed state. The app always displays `reported`. In Family A (no feedback on the vendor A24) the app displays `cmd`, which is exact because the firmware is the only actuator; in Family B the feedback makes the app tell the truth even when the wall switch holds the channel.

**The `latching` correction (D1).** v1.3's "every accepted change toggles the relay" is the 2-way alternator behavior and it breaks app + wall-switch sync: with the app having turned the light on and the rocker off, the user's flip to **on** would toggle the light **off**. Level-follow makes every physical action land the light in the position the switch shows; the app's command holds until the next physical flip. Toggle semantics stay where they are correct — `momentary` (edge = toggle) and `2way_mains` (physical XOR).

### Deep-review findings

| # | Finding | v1.4 disposition | Where |
|---|---|---|---|
| D1 | `latching` toggle-on-both-edges desyncs the app | **Adopted** — level-follow; the re-sync case is host-tested; one latching switch per light | §5.5.1, §5.5.3, §9.1 |
| D2 | No mode for the custom-PCB bypass + feedback wall switch | **Adopted** — Family B, `bypass_feedback`, the per-channel state contract | §5.5.1–§5.5.2 |
| D3 | Feedback at 1 s makes the ≤ 500 ms budget false | **Adopted** — feedback joins the 10 ms scan | §5.4, §5.5.2 rule 6 |
| D4 | §5.4 state rules conflated bypass and DI-mediated buttons | **Adopted** — rules split by mode | §5.4 |
| D5 | Boot reconciliation undefined | **Adopted** — per-mode boot rules | §5.5.2 rule 4 |
| D6 | Multi-switch mapping ambiguous for latching | **Adopted** — qualified (`momentary` or `2way_mains`; one latching switch per light) | §5.5.3 |
| D7 | No per-input polarity | **Adopted** — `{mode, polarity, target}` | §5.5.3 |
| D8 | No capability validation | **Adopted** — profile-capability check, `FW-SW-02` | §5.5.3, §5.7 |
| D9 | `input_alloc` too narrow (the A24 exposes 32 input bit positions) | **Adopted** — `uint32_t` | §4.2 |
| D10 | Step 5g missed feedback-only boards | **Adopted** — enable on any input source | §6 |
| D11 | "~98 KiB" arithmetic | **Adopted** — 102,896 B = 100.5 KiB | §7 |
| D12 | `FW-SW-03` described the wrong signature | **Adopted** — the blip signature | §5.5.4, Appendix D |
| D13 | Journal replay could double-apply toggles | **Adopted** — absolute states, idempotent replay | §5.5.4 |
| D14 | No mismatch/feedback-loss error codes | **Adopted** — `FW-SW-04`, `FW-SW-05` | Appendix D |
| D15 | Risks/ladder did not cover the new modes | **Adopted** — R16/R17; `FW-SW-05` is input-side | §11, §5.8 |
| D16 | Custom-PCB feedback topology unrecorded | **Adopted** — O-18 | §13, §3.8 |

### What did not change

The architecture and module contracts of v1.3 are unchanged: the profile table, the universal image per chip family, the resolution/verification sequence, OTA by lineage, the function-configuration surface and the runtime-health layer. The wall-switch work is a **module-contract refinement inside §5.5** plus a config-schema addition — no new ADR is required, and the v1.3 lock scope (§4–§12 + ADR-018) is unchanged.

---
## Blockers

| # | Review finding | v1.1 disposition | Where |
|---|---|---|---|
| B1 | Momentary wall switches unsupported; §4.2 kept the wall XOR relay rule (2-way, latching-only); §5.4 covered only on-board buttons | **Adopted.** New §5.5 "Wall switches": per-input modes `2way_mains` / `latching` / `momentary` / `disabled`, stored on the device in NVS, editable over the local network; debounce, boot baseline, mapping, priority, wiring and trade-offs all per the proposed design. The XOR rule is now scoped to inputs configured `2way_mains` (§4.2 note) | §5.5, §4.2, §9.1 `test_switch_modes.c`, §9.2 `BENCH-WALLSWITCH-CARD` |
| B2 | Bench board does not look like the vendor's A24 (every table row differs; more likely a different model — bus pairs match original KC868-A32, addresses do not) | **Adopted in full.** §3.1 is now the *vendor-documented A24* (from the official ESPHome config, values verified 2026-12-30); §3.2 is *our bench unit*, marked **identity UNRESOLVED (O-1)**; interim file name `board_bench24.c`; the file will not be named `board_a24.c` until the PCB is photographed, relay count recorded and KinCony identifies the model. O-1 is a **blocker gated on lock**; supply confirmation (variants sold out) added to O-1 | §3.1, §3.2, §4.2, §10 M0, §13 O-1, Appendix A.1/A.2 |
| B3 | 1 s input poll misses presses (worst case 1,000 ms; a short press falls between reads) | **Adopted.** Switch and button inputs are scanned **every 10 ms in a dedicated task** (`she_input_scan`, starts before network). The v1.0 claim that the 1 s poll "meets the 500 ms budget at the boundary" is **retracted and recorded** (§0 revision table). AC-feedback rows stay at 1 s (levels, not edges) | §5.4, §5.5, §6 (Step 3e + task table), §0 row B3 |
| B4a | CS lines are PCF8575 pins on the 0x21 expander, not ESP32 GPIOs (SCK 14, MISO 12) | **Adopted.** Vendor values recorded: CS = expander pins on `0x21`, SCK GPIO 14, MISO GPIO 12. `thermo_t` gains `thermo_cs_t` (GPIO **or** expander-bit resource); the "distinct CS" host test becomes "distinct CS **resources**". **Relay writes preserve CS bits** via per-chip `preserve_mask` + read-modify-write; a bench-card gate toggles relays during a thermo read to prove no corruption. *(v1.3 correction of this row's v1.1 recording: "P13/P14/P15" was the mis-conversion — the pins are bit positions 13/14/15 = ports P15/P16/P17; see the withdrawn note below)* | §4.2, §5.1, §5.3, §9.1, §9.2 THERMO card |
| B4b | Fault bits wrong: D0 open, D1 short-to-GND, D2 short-to-VCC (v1.0 put open circuit on D2) | **Adopted.** Frame decode corrected: D16 fault flag; **D0 = open (OC), D1 = SCG (short to GND), D2 = SCV (short to VCC)**; fault strings `open`/`short_gnd`/`short_vcc`; decode battery vectors assert the corrected mapping. v1.0's mislabeling recorded in the §0 revision table | §5.3, §9.1, §0 row B4 |
| B5a | `_Static_assert` on const-struct members fails (GCC 13.3, tested by reviewer) | **Adopted.** Appendix C rewritten: values as **macros**, descriptor initializes from macros, asserts on macros (the compile-safe subset); the **full invariant set** moves to the host battery running on the real descriptor objects | Appendix C, §9.1 `test_board_desc.c`, ADR-018 decision point 2 |
| B5b | Board files selected in CMake, not `#include`-d | **Adopted.** `CMakeLists.txt` appends the board `.c` files as their own translation units; `board_registry.c` references them through the table. *(v1.3 correction of this row's v1.1 wording — "exactly one board per Kconfig symbol" described the per-board-build era: under the universal image **all family board files compile into the image**, with only DevKit filtered from production artifacts; the B5 lesson — translation units, never `#include` — is family-strengthened)* | §4.2, Appendix C, ADR-018 decision point 1 |
| B5c | Capacity assert assumed 8 channels/chip; vendor A24 carries 12 per 16-bit chip | **Adopted.** Per-chip `bits` field; capacity check is **Σ relay_slots per chip** (12 on PCF8575 legal; 9 on PCF8574 illegal) in the host battery; macro-level bounds asserted at build | §4.2 `pcf_out_t`, §9.1, Appendix C |
| B6 | SKU-mismatch rule too weak: labels can agree; refusal de-energizes nothing (expanders hold outputs through reboot/OTA); error is MQTT-only | **Adopted in full** — §4.2 hardened sequence: label check → **I2C presence probe of every expected address** → **explicit all-off write** (only after addresses prove to be output chips) → loud refusal **everywhere**: MQTT-if-link, `/she/info`, **local LED blink/buzzer**, boot log, and a **local recovery path** (LAN OTA endpoint or USB serial, never broker-dependent). New codes `FW-BR-02` (probe fail) and `FW-BR-03` (all-off write fail, "treat as unsafe"); `test_sku_guard.c` added | §4.2, §6 Step 3a, §9.1, Appendix D, §10 M1, ADR-018 decision point 3 |
| B7 | Observe-mode socket presses invisible; M3 card required all 24 to report | **Requirement narrowed honestly** (the review's option 2): light channels report observed state; socket channels report commanded state; hardware-bypass socket presses are a **recorded limitation** (documented as equally invisible to any dead firmware). The two escapes stay open: M0 measures whether the bench unit's buttons are DI-mediated (mode b → all 24 report), or a socket feedback signal is found in a later hardware revision (out of scope). The M3 card tests what is observable and records the limitation rather than faking it | §5.4 "Socket visibility", §9.2 MANUALBUTTON card |

## Proposed wall-switch design — clause-by-clause adoption

| Review clause | v1.1 |
|---|---|
| Mode as a setting per input, stored on device, editable over local network | NVS namespace `she_sw`, LAN `/she/config` surface, validated + versioned (§5.5) |
| `2way_mains` — latching, existing 2-way circuit; lamp = wall XOR relay; works with ESP32 dead | mode table + bench gate "ESP32 held in reset" (§9.2) |
| `latching` — every accepted change toggles | mode table + host test |
| `momentary` — toggle on press, ignore release | mode table + host test |
| `disabled` | mode table |
| Debounce 10 ms / 3 equal reads, both types | §5.5 + `SHE_INPUT_SCAN_MS`/`SHE_SWITCH_DEBOUNCE_N` (Appendix B) |
| Boot baseline, never a press | §5.4/§5.5 + host test "press during boot" |
| Mapping: input → channel or group (two switches, one lamp) | §5.5 mapping clause |
| Priority: act on relay directly, then report; never wait for network/MQTT/storage | §5.5 priority clause |
| Wiring: momentary needs low-voltage wiring; cannot replace latching in mains 2-way | §5.5 wiring clause |
| Trade-off: DI modes die with firmware; vendor on-board buttons still work | §5.5 trade-off clause, runbook doc §12 #9 |
| Input count: DCIN1/DCIN2 = 16 lines for 24 relays — confirm usable count | **16 confirmed** for the bench unit (§3.2); vendor A24 = 24 DI (§3.1); F24 = 24+24 (§3.5); allocation decided with O-11 |
| Host tests: bounce, press during boot, held button, momentary-as-latching (double toggle) | `test_switch_modes.c` — all four + XOR truth table + scan-deadline bound (§9.1) |

## Working without internet — six requirements + decisions

| Review clause | v1.1 |
|---|---|
| Wall switches + relays work with no router/broker/cloud | §5.6 rule 1 |
| Boot never blocks on network, time sync or MQTT | §5.6 rule 2 + §6 (Step 1b DS3231, scan task pre-network) + offline card boot gate |
| LAN control with WAN unplugged incl. discovery and sign-in without cloud | §5.6 rule 3 (mDNS + local auth; app fails gracefully to LAN) |
| Decide the no-router case: device AP vs site router requirement | §5.6 rule 4 — **O-12, owner decision**; proposed default: site router required + SoftAP provisioning fallback |
| Updates and recovery work locally (USB or signed LAN upload) | §5.6 rule 5 — signed LAN OTA endpoint (same Ed25519 chain), broker-less OTA gate added §9.3 |
| Define each channel's state after power cut | §5.6 rule 6 — relays drop at cut; explicit all-off at boot; last-commanded-state restore; per-channel `force_off_on_restore` |
| Acceptance: WAN unplugged → router off → power cut during outage | `BENCH-OFFLINE-CARD` (§9.2), GA gate |

## KinCony board table — corrections adopted

| Board | Review fact | v1.1 |
|---|---|---|
| A24 | ESP32, 24 relays, manual buttons, 3 thermocouples, LAN8720 (MDC 23, MDIO 18, CLK 17); "your Ethernet pins match; the rest of the map does not" | §3.1 full vendor map (verified against official ESPHome config); bench map kept separately in §3.2 |
| A32 Pro | ESP32-S3, XL9535, W5500 SPI Ethernet, SDA 11/SCL 10, 40 inputs — "new chip target, expander driver, Ethernet type" | §3.3 updated (S3-WROOM-1U N16R8 verified); descriptor fields `chip_target`, expander `kind`/`bits`, `eth->type` (§4.2); 40-input count marked reconfirm-at-M5 |
| KC868-A8 | relays 0x24, inputs 0x22, SDA 4/SCL 5, LAN8720 — "add Ethernet to its capabilities" | §3.3 updated incl. LAN8720 row (verified against official ESPHome config) |
| KC868-A8v3 | ESP32-S3, W5500, SDA 8/SCL 18 — "treat as a separate board" | §3.3 variant note: one descriptor per board |
| F24 (not in plan) | ESP32-S3, 24 removable 16 A relays, 24 opto dry-contact inputs, 24 manual buttons — "worth evaluating: one input per relay for wall switches" | §3.5 new evaluation entry; decision rides O-11; not committed |
| Descriptor needs chip target / expander type / bits per chip / Ethernet type | — | §4.2 fields, ADR-018 decision point 1 |
| A24 shop variants sold out — confirm supply | — | §2 baseline row + §13 O-1 (blocker: resolve before lock, incl. supply) |

## Other corrections

| # | Review finding | v1.1 |
|---|---|---|
| C1 | ESP-IDF 5.1 EOL December 2025 — move to a supported release (5.5.x), re-measure heap before M1 | §2 baseline row corrected; **M0.5 milestone**: v5.5.x upgrade + full-matrix rebuild + heap re-baseline (§10); CI docker `espressif/idf:v5.5.x` (§8.2); O-7 re-approval on the new numbers; §7 marked provisional on 5.1.4 |
| C2 | Binary budget: 1.85 MiB in 1.875 MiB = 1.3% headroom, not 10%; for 10% cap near 1.69 MiB | §7 gates: **≤ 1.69 MiB target** (true 10%), 1.80 MiB warning, slot hard-reject; current 1.785 MiB called out as above-target (~98 KiB of size work, M0.5/M1 exit criterion or partition ADR) |
| C3 | Water boils ~92 °C in Addis Ababa; 98–100 °C check fails a good sensor | §9.2 THERMO card: boil point **measured on bench day with a reference thermometer** (≈92 °C at ~2,355 m); acceptance = tracks reference within ±2 °C; v1.0 figure removed |
| C4 | +1500 °C vector above K-type range; test K-type limits | §9.1 decode vectors: +1372.00 (K-type ITS-90 max), ±200/+1350 module limits; v1.0 vector removed; ranges recorded in Appendix E |

## Open items — reviewer recommendations adopted

O-1 blocker resolve before lock (adopted, M0 card `M0-BOARD-ID-CARD`) · O-2 vendor values only if A24 confirmed (adopted; measured at M0 either way) · O-3 measure + separate on-board buttons from wall switches (adopted: §5.4 vs §5.5) · O-4/O-9 defaults reasonable + MQTT/LAN survive link changes (adopted: ETH card gate) · O-5 vendor documents ESP32-S3, verify on arrival (adopted: §3.3 verified, M5 field check) · O-6 wait for O-1 (adopted) · O-7 re-approve after toolchain upgrade (adopted: M0.5) · O-8 defer to M5 (adopted) · O-10 defer (adopted) · **O-11 new** switch modes/wiring in the installations (§13, drives input allocation + F24) · **O-12 new** no-router requirement (§13, §5.6 rule 4).

## One factual note back to the reviewer — **WITHDRAWN in v1.3**

- **CS pin numbers**: the v1.1 response argued the CS lines were "P13/P14/P15" against the review's "P15–P17". **The reviewer was right and v1.1 was wrong; this note is withdrawn in full.** ESPHome's `number:` on a PCF8575 hub is the **bit index**, and on a 16-bit expander bit 13 = port **P15**, bit 14 = P16, bit 15 = P17 — the v1.1 note mis-converted the notation. v1.3 records CS = bit indices 13/14/15 = ports **P15/P16/P17** everywhere (spec §3.7 rule 8), notes the collision this mis-conversion would have caused — relay 12 sits on bit 11 = port P13, so a "P13" CS encoding would have toggled relay 12 on every CS1 read — and the host battery now asserts CS bits ∩ relay bits = ∅. (The v1.1 escape clause — "flag it and the value flips to `TBD`" — is exactly what happened: the 31 December external review flagged it.)

## Sequencing (review "next steps" vs the documentation-first rule)

1. Identify the bench board and count inputs → **owner-side M0 action** (photos + KinCony request), gated before lock as the review demands.
2. Revise the draft as v1.1 with wall-switch and offline sections → **this document**.
3. Upgrade ESP-IDF and record the heap baseline → **M0.5, immediately after lock, before M1**. The reviewer's sequence ran it before lock; under the owner's standing rule (documentation first, lock, then development) v1.1 records it as the first post-lock action — toolchain + measurement work, not feature development. If the owner prefers the reviewer's order (upgrade before lock so O-7 is decided on real numbers), that direction simply re-baselines §7 earlier; no other clause moves.
4. Lock, then start M1 → §13 defaults + `00-README-REVIEW-AND-LOCK.md` sign-off sheet.
