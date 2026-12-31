/* =============================================================================
 * SHE V3 firmware — board/board_kc868a8.c
 * =============================================================================
 * KinCony KC868-A8 (SKU SHE-A8, P1 — reserved, bring-up M6).
 *
 * Provenance: `doc` — the vendor's official ESPHome configuration, retrieved
 * 2026-12-30. Fingerprint {0x22, 0x24} on bus (SDA 4 / SCL 5). This set is a
 * SUBSET of the A16S's set on the same pins; the exact-set probe is the check
 * that tells the two apart (§4.4 step 2, review R2).
 * ==========================================================================*/

#include "she_board.h"

#define SHE_BRD_A8_RELAY_COUNT   8u
#define SHE_BRD_A8_OUT_CHIP_N    1u
#define SHE_BRD_A8_IN_CHIP_N     1u
#define SHE_BRD_A8_SWITCH_N      8u
#define SHE_BRD_A8_I2C_BUS_N     1u
#define SHE_BRD_A8_I2C_DEV_N     2u

#define SHE_BRD_A8_GROUP_ALL     0x000000FFu

static const she_i2c_bus_t s_buses[SHE_BRD_A8_I2C_BUS_N] = {
    { .sda = 4, .scl = 5, .freq_hz = 100000 },
};

static const she_out_chip_t s_out[SHE_BRD_A8_OUT_CHIP_N] = {
    { .bus = 0, .addr = 0x24, .kind = SHE_EXP_PCF8574, .bits = 8,
      .relay_slots = 0x00FF, .preserve_mask = 0x0000, .first_ch = 0 },
};

static const she_in_chip_t s_in[SHE_BRD_A8_IN_CHIP_N] = {
    { .bus = 0, .addr = 0x22, .kind = SHE_EXP_PCF8574, .bits = 8, .line_mask = 0x00FF },
};

static const she_i2c_device_t s_devs[SHE_BRD_A8_I2C_DEV_N] = {
    { .bus = 0, .addr = 0x22, .required = false, .what = "input expander (DI 1-8)" },
    { .bus = 0, .addr = 0x24, .required = true, .what = "relay expander (relay 1-8)" },
};

static const she_eth_t s_eth = {
    .type = SHE_ETH_LAN8720, .mdc = 23, .mdio = 18, .clk = 17, .phy_addr = 0,
};

static const she_button_t s_buttons[SHE_BRD_A8_RELAY_COUNT] = {
    { .channel = 0, .wiring = SHE_BTN_BYPASS, .bus = 0, .addr = 0, .bit = 0, .gpio = 0xFF },
    { .channel = 1, .wiring = SHE_BTN_BYPASS, .bus = 0, .addr = 0, .bit = 0, .gpio = 0xFF },
    { .channel = 2, .wiring = SHE_BTN_BYPASS, .bus = 0, .addr = 0, .bit = 0, .gpio = 0xFF },
    { .channel = 3, .wiring = SHE_BTN_BYPASS, .bus = 0, .addr = 0, .bit = 0, .gpio = 0xFF },
    { .channel = 4, .wiring = SHE_BTN_BYPASS, .bus = 0, .addr = 0, .bit = 0, .gpio = 0xFF },
    { .channel = 5, .wiring = SHE_BTN_BYPASS, .bus = 0, .addr = 0, .bit = 0, .gpio = 0xFF },
    { .channel = 6, .wiring = SHE_BTN_BYPASS, .bus = 0, .addr = 0, .bit = 0, .gpio = 0xFF },
    { .channel = 7, .wiring = SHE_BTN_BYPASS, .bus = 0, .addr = 0, .bit = 0, .gpio = 0xFF },
};

const she_board_desc_t SHE_PROFILE_KC868A8 = {
    .profile_id  = SHE_PROF_KC868A8,
    .key         = "kc868a8",
    .sku         = "SHE-A8",
    .model       = "KinCony KC868-A8",
    .provenance  = "doc",
    .chip_target = SHE_CHIP_ESP32,

    .relay_count   = SHE_BRD_A8_RELAY_COUNT,
    .group_lights  = 0x00000000u,
    .group_sockets = 0x00000000u,
    .group_all     = SHE_BRD_A8_GROUP_ALL,
    .out_chips     = s_out,
    .out_chip_n    = SHE_BRD_A8_OUT_CHIP_N,

    .in_chips     = s_in,
    .in_chip_n    = SHE_BRD_A8_IN_CHIP_N,
    .switch_count = SHE_BRD_A8_SWITCH_N,
    .buttons      = s_buttons,
    .button_n     = SHE_BRD_A8_RELAY_COUNT,

    .thermo_count = 0,
    .thermo       = NULL,

    .sensors      = 0,
    .sensor_pins  = NULL,
    .sensor_pin_n = 0,

    .status_led   = 0xFF,
    .buzzer       = 0,
    .out_polarity = SHE_OUT_ACTIVE_LOW,

    .net_caps = SHE_NET_WIFI | SHE_NET_ETH,
    .eth      = &s_eth,

    .i2c_buses    = s_buses,
    .i2c_bus_n    = SHE_BRD_A8_I2C_BUS_N,
    .i2c_devices  = s_devs,
    .i2c_device_n = SHE_BRD_A8_I2C_DEV_N,

    .partitions = "partitions_esp32.csv",
};
