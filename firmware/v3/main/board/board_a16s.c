/* =============================================================================
 * SHE V3 firmware — board/board_a16s.c
 * =============================================================================
 * KinCony KC868-A16S (SKU SHE-A16S, P2 — future purchase, bring-up M7).
 *
 * Provenance: `doc` — the vendor's official ESPHome configuration and product
 * pages, retrieved 2026-12-30. Every value is reconfirmed on hardware at M7
 * before the profile may carry `bench` provenance.
 *
 * Fingerprint: {0x22, 0x23, 0x24, 0x25} on bus (SDA 4 / SCL 5). The KC868-A8's
 * {0x22, 0x24} is a SUBSET of this set on the same pins — the exact-set probe
 * (§4.4 step 2) is what refuses an A16S mis-provisioned as an A8, and a broken
 * A16S missing exactly 0x23+0x25.
 * ==========================================================================*/

#include "she_board.h"

#define SHE_BRD_A16S_RELAY_COUNT   16u
#define SHE_BRD_A16S_OUT_CHIP_N    2u
#define SHE_BRD_A16S_IN_CHIP_N     2u
#define SHE_BRD_A16S_SWITCH_N      16u
#define SHE_BRD_A16S_I2C_BUS_N     1u
#define SHE_BRD_A16S_I2C_DEV_N     4u

#define SHE_BRD_A16S_GROUP_ALL     0x0000FFFFu

static const she_i2c_bus_t s_buses[SHE_BRD_A16S_I2C_BUS_N] = {
    { .sda = 4, .scl = 5, .freq_hz = 100000 },
};

static const she_out_chip_t s_out[SHE_BRD_A16S_OUT_CHIP_N] = {
    { .bus = 0, .addr = 0x24, .kind = SHE_EXP_PCF8574, .bits = 8,
      .relay_slots = 0x00FF, .preserve_mask = 0x0000, .first_ch = 0 },
    { .bus = 0, .addr = 0x25, .kind = SHE_EXP_PCF8574, .bits = 8,
      .relay_slots = 0x00FF, .preserve_mask = 0x0000, .first_ch = 8 },
};

static const she_in_chip_t s_in[SHE_BRD_A16S_IN_CHIP_N] = {
    { .bus = 0, .addr = 0x22, .kind = SHE_EXP_PCF8574, .bits = 8, .line_mask = 0x00FF },
    { .bus = 0, .addr = 0x23, .kind = SHE_EXP_PCF8574, .bits = 8, .line_mask = 0x00FF },
};

static const she_i2c_device_t s_devs[SHE_BRD_A16S_I2C_DEV_N] = {
    { .bus = 0, .addr = 0x22, .required = false, .what = "input expander 1 (DI 1-8)" },
    { .bus = 0, .addr = 0x23, .required = false, .what = "input expander 2 (DI 9-16)" },
    { .bus = 0, .addr = 0x24, .required = true, .what = "relay expander 1 (relay 1-8)" },
    { .bus = 0, .addr = 0x25, .required = true, .what = "relay expander 2 (relay 9-16)" },
};

static const she_eth_t s_eth = {
    .type = SHE_ETH_LAN8720, .mdc = 23, .mdio = 18, .clk = 17, .phy_addr = 0,
};

const she_board_desc_t SHE_PROFILE_A16S = {
    .profile_id  = SHE_PROF_A16S,
    .key         = "a16s",
    .sku         = "SHE-A16S",
    .model       = "KinCony KC868-A16S",
    .provenance  = "doc",
    .chip_target = SHE_CHIP_ESP32,

    .relay_count   = SHE_BRD_A16S_RELAY_COUNT,
    .group_lights  = 0x00000000u,
    .group_sockets = 0x00000000u,
    .group_all     = SHE_BRD_A16S_GROUP_ALL,
    .out_chips     = s_out,
    .out_chip_n    = SHE_BRD_A16S_OUT_CHIP_N,

    .in_chips     = s_in,
    .in_chip_n    = SHE_BRD_A16S_IN_CHIP_N,
    .switch_count = SHE_BRD_A16S_SWITCH_N,
    /* On-board buttons: hardware path documented, source pins unmeasured. */
    .buttons      = NULL,
    .button_n     = 0,

    .thermo_count = 0,
    .thermo       = NULL,

    .sensors      = 0,
    .sensor_pins  = NULL,
    .sensor_pin_n = 0,

    .status_led   = 0xFF,
    .buzzer       = 0,
    .out_polarity = SHE_OUT_ACTIVE_LOW,

    .net_caps = SHE_NET_WIFI | SHE_NET_ETH | SHE_NET_PPP,
    .eth      = &s_eth,

    .i2c_buses    = s_buses,
    .i2c_bus_n    = SHE_BRD_A16S_I2C_BUS_N,
    .i2c_devices  = s_devs,
    .i2c_device_n = SHE_BRD_A16S_I2C_DEV_N,

    .partitions = "partitions_esp32.csv",
};
