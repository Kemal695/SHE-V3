/* =============================================================================
 * SHE V3 firmware — board/board_a24.c
 * =============================================================================
 * Kincony A24 per vendor documentation (SKU SHE-R24, P0 target of record).
 *
 * Provenance: `doc` — the vendor's official ESPHome configuration and product
 * page, retrieved 2026-12-30. Every value is confirmed on hardware when a
 * positively identified A24 reaches the bench (M0 / O-1).
 *
 * Two notation rules matter here (§3.7):
 *   - On a 16-bit PCF8575 the port names are P00-P07 and P10-P17 for BIT
 *     INDICES 0-15: bit 11 = P13, bit 13 = P15, bit 15 = P17.
 *   - ESPHome's `number:` is the BIT INDEX, so the MAX31855 CS lines
 *     (`number: 13/14/15` on the 0x21 hub) are bits 13/14/15 = ports
 *     P15/P16/P17 — NOT P13-P15. Relay 12 sits on bit 11 = port P13, so a
 *     "P13" CS encoding would toggle relay 12 on every CS1 read (review R1;
 *     the v1.1 "factual note back" is withdrawn).
 * ==========================================================================*/

#include "she_board.h"

#define SHE_BRD_A24_RELAY_COUNT   24u
#define SHE_BRD_A24_OUT_CHIP_N    2u
#define SHE_BRD_A24_IN_CHIP_N     2u
#define SHE_BRD_A24_SWITCH_N      24u   /* 24 named DI; lines 25-32 = O-17 */
#define SHE_BRD_A24_I2C_BUS_N     1u
#define SHE_BRD_A24_I2C_DEV_N     4u
#define SHE_BRD_A24_THERMO_N      3u

/* Relay groups are an installation decision on this board (O-11): the vendor
 * config names 24 channels without a light/socket split. "all" is the only
 * group the hardware justifies; the config surface can define the rest. */
#define SHE_BRD_A24_GROUP_ALL      0x00FFFFFFu

static const she_i2c_bus_t s_buses[SHE_BRD_A24_I2C_BUS_N] = {
    { .sda = 16, .scl = 5, .freq_hz = 400000 },
};

/* 12 relays on each 16-bit PCF8575. Bit 12 (P14) is idle in the vendor config
 * and bits 13/14/15 (P15/P16/P17) are the MAX31855 CS lines; both are
 * preserve-masked so relay writes never disturb them and the cold-boot all-off
 * leaves them idle-high (§5.1). */
static const she_out_chip_t s_out[SHE_BRD_A24_OUT_CHIP_N] = {
    { .bus = 0, .addr = 0x21, .kind = SHE_EXP_PCF8575, .bits = 16,
      .relay_slots = 0x0FFF, .preserve_mask = 0xF000, .first_ch = 0 },
    { .bus = 0, .addr = 0x22, .kind = SHE_EXP_PCF8575, .bits = 16,
      .relay_slots = 0x0FFF, .preserve_mask = 0x0000, .first_ch = 12 },
};

/* 32 input bit positions on 2 × PCF8575: 0x24 lines 1-16, 0x25 lines 17-32.
 * The config names 24 entities; whether lines 25-32 reach terminals is O-17. */
static const she_in_chip_t s_in[SHE_BRD_A24_IN_CHIP_N] = {
    { .bus = 0, .addr = 0x24, .kind = SHE_EXP_PCF8575, .bits = 16, .line_mask = 0xFFFF },
    { .bus = 0, .addr = 0x25, .kind = SHE_EXP_PCF8575, .bits = 16, .line_mask = 0xFFFF },
};

static const she_i2c_device_t s_devs[SHE_BRD_A24_I2C_DEV_N] = {
    { .bus = 0, .addr = 0x21, .required = true, .what = "output expander 1 (relay 1-12 + CS1-3)" },
    { .bus = 0, .addr = 0x22, .required = true, .what = "output expander 2 (relay 13-24)" },
    { .bus = 0, .addr = 0x24, .required = false, .what = "input expander 1 (DI 1-16)" },
    { .bus = 0, .addr = 0x25, .required = false, .what = "input expander 2 (DI 17-32)" },
};

static const she_thermo_t s_thermo[SHE_BRD_A24_THERMO_N] = {
    { .host = 0, .sck = 14, .miso = 12,
      .cs = { .kind = SHE_CS_EXPANDER, .gpio = 0xFF,
              .exp = { .bus = 0, .addr = 0x21, .bit = 13 } } },  /* port P15 */
    { .host = 0, .sck = 14, .miso = 12,
      .cs = { .kind = SHE_CS_EXPANDER, .gpio = 0xFF,
              .exp = { .bus = 0, .addr = 0x21, .bit = 14 } } },  /* port P16 */
    { .host = 0, .sck = 14, .miso = 12,
      .cs = { .kind = SHE_CS_EXPANDER, .gpio = 0xFF,
              .exp = { .bus = 0, .addr = 0x21, .bit = 15 } } },  /* port P17 */
};

static const she_eth_t s_eth = {
    .type = SHE_ETH_LAN8720, .mdc = 23, .mdio = 18, .clk = 17, .phy_addr = 0,
};

/* 24 manual buttons, one per channel, hardware path (work with the firmware
 * dead). The A24 has no AC-feedback expander, so a bypass press is observed
 * only where the O-11 allocation gives the channel a feedback line — the
 * documented limitation of §5.4. */
const she_board_desc_t SHE_PROFILE_A24 = {
    .profile_id  = SHE_PROF_A24,
    .key         = "a24",
    .sku         = "SHE-R24",
    .model       = "Kincony A24 (vendor-documented)",
    .provenance  = "doc",
    .chip_target = SHE_CHIP_ESP32,

    .relay_count   = SHE_BRD_A24_RELAY_COUNT,
    .group_lights  = 0x00000000u,
    .group_sockets = 0x00000000u,
    .group_all     = SHE_BRD_A24_GROUP_ALL,
    .out_chips     = s_out,
    .out_chip_n    = SHE_BRD_A24_OUT_CHIP_N,

    .in_chips     = s_in,
    .in_chip_n    = SHE_BRD_A24_IN_CHIP_N,
    .switch_count = SHE_BRD_A24_SWITCH_N,
    /* On-board buttons: the hardware path is vendor-documented, but the
     * source pins are not measured. No unmeasured button table ships (§3.7). */
    .buttons      = NULL,
    .button_n     = 0,

    .thermo_count = SHE_BRD_A24_THERMO_N,
    .thermo       = s_thermo,

    .sensors      = 0,
    .sensor_pins  = NULL,
    .sensor_pin_n = 0,

    .status_led   = 0xFF,   /* not documented; confirm at M0 */
    .buzzer       = 0,
    .out_polarity = SHE_OUT_ACTIVE_LOW,

    .net_caps = SHE_NET_WIFI | SHE_NET_ETH,
    .eth      = &s_eth,

    .i2c_buses    = s_buses,
    .i2c_bus_n    = SHE_BRD_A24_I2C_BUS_N,
    .i2c_devices  = s_devs,
    .i2c_device_n = SHE_BRD_A24_I2C_DEV_N,

    .partitions = "partitions_esp32.csv",
};
