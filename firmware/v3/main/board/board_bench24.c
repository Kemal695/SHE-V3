/* =============================================================================
 * SHE V3 firmware — board/board_bench24.c
 * =============================================================================
 * Our measured bench unit (identity UNRESOLVED — open item O-1).
 *
 * Provenance: every value below was measured on the unit and is runtime-proven
 * (`bench`). This is the living example of §3.8: an owner-relevant board whose
 * map was measured pin by pin, never assumed.
 *
 * The unit is NOT identified as a vendor A24: it differs on almost every point
 * (3 × PCF8574 outputs vs 2 × PCF8575; 4 × PCF8574 inputs vs 2 × PCF8575; two
 * I2C buses vs one; different addresses). The file is therefore named
 * board_bench24.c and will not be renamed until KinCony identifies the model.
 * ==========================================================================*/

#include "she_board.h"

/* ---- Measured macros (the compile-time layer asserts on these) -----------*/
#define SHE_BRD_BENCH24_RELAY_COUNT   24u
#define SHE_BRD_BENCH24_OUT_CHIP_N    3u
#define SHE_BRD_BENCH24_IN_CHIP_N     4u
#define SHE_BRD_BENCH24_SWITCH_N      16u
#define SHE_BRD_BENCH24_FEEDBACK_N    16u
#define SHE_BRD_BENCH24_I2C_BUS_N     2u
#define SHE_BRD_BENCH24_I2C_DEV_N     8u

/* Relay groups (channel map: 0-7 Light 1-8, 8-15 Socket 1-8, 16-23 Light 9-16). */
#define SHE_BRD_BENCH24_GROUP_LIGHTS   0x00FF00FFu
#define SHE_BRD_BENCH24_GROUP_SOCKETS  0x0000FF00u
#define SHE_BRD_BENCH24_GROUP_ALL      0x00FFFFFFu

static const she_i2c_bus_t s_buses[SHE_BRD_BENCH24_I2C_BUS_N] = {
    { .sda = 15, .scl = 13, .freq_hz = 100000 },   /* bus 0: outputs */
    { .sda = 4,  .scl = 5,  .freq_hz = 100000 },   /* bus 1: inputs + DS3231 */
};

/* Outputs, in CHANNEL order — the addresses are deliberately NOT ascending:
 * the middle bank is 0x26, not 0x25. Do not "tidy" this (ADR-017). */
static const she_out_chip_t s_out[SHE_BRD_BENCH24_OUT_CHIP_N] = {
    { .bus = 0, .addr = 0x24, .kind = SHE_EXP_PCF8574, .bits = 8,
      .relay_slots = 0x00FF, .preserve_mask = 0x0000, .first_ch = 0 },
    { .bus = 0, .addr = 0x26, .kind = SHE_EXP_PCF8574, .bits = 8,
      .relay_slots = 0x00FF, .preserve_mask = 0x0000, .first_ch = 8 },
    { .bus = 0, .addr = 0x25, .kind = SHE_EXP_PCF8574, .bits = 8,
      .relay_slots = 0x00FF, .preserve_mask = 0x0000, .first_ch = 16 },
};

/* Inputs on bus 1. Array order is the board's, not alphabetical. */
static const she_in_chip_t s_in[SHE_BRD_BENCH24_IN_CHIP_N] = {
    { .bus = 1, .addr = 0x20, .kind = SHE_EXP_PCF8574, .bits = 8, .line_mask = 0x00FF },
    { .bus = 1, .addr = 0x21, .kind = SHE_EXP_PCF8574, .bits = 8, .line_mask = 0x00FF },
    { .bus = 1, .addr = 0x22, .kind = SHE_EXP_PCF8574, .bits = 8, .line_mask = 0x00FF },
    { .bus = 1, .addr = 0x23, .kind = SHE_EXP_PCF8574, .bits = 8, .line_mask = 0x00FF },
};

/* Every device the exact-set probe expects, per bus. Bus 0 carries only the
 * three output expanders; bus 1 carries the four input expanders and the
 * DS3231 at 0x68. An unexpected device on either bus fails the probe. */
static const she_i2c_device_t s_devs[SHE_BRD_BENCH24_I2C_DEV_N] = {
    { .bus = 0, .addr = 0x24, .required = true, .what = "relay bank 1 (Light 1-8)" },
    { .bus = 0, .addr = 0x25, .required = true, .what = "relay bank 3 (Light 9-16)" },
    { .bus = 0, .addr = 0x26, .required = true, .what = "relay bank 2 (Socket 1-8)" },
    { .bus = 1, .addr = 0x20, .required = false, .what = "DCIN1" },
    { .bus = 1, .addr = 0x21, .required = false, .what = "DCIN2" },
    { .bus = 1, .addr = 0x22, .required = false, .what = "ACIN1" },
    { .bus = 1, .addr = 0x23, .required = false, .what = "ACIN2" },
    { .bus = 1, .addr = 0x68, .required = false, .what = "DS3231 RTC" },
};

static const she_sensor_pin_t s_sensor_pins[] = {
    { .sensor = SHE_SENSOR_DHT22,  .gpio = 27,   .adc_ch = 0xFF },
    { .sensor = SHE_SENSOR_MQ135,  .gpio = 0xFF, .adc_ch = 4 },
    { .sensor = SHE_SENSOR_SOIL,   .gpio = 0xFF, .adc_ch = 5 },
};

/* Per-channel AC feedback (Family B lines, §5.5): ACIN1 bit 0-7 report Light 1-8
 * (relay channels 0-7), ACIN2 bit 0-7 report Light 9-16 (channels 16-23).
 * Measured on this unit — the same lamp-side sense wiring the shipped R24
 * reference path (input_monitor.c) polls on 0x22/0x23 today. Sockets
 * (channels 8-15) have no feedback line: the AC sense PCB feeds the 16 lights
 * only. This is the bypass_feedback capability map §5.5.3 validates against. */
static const she_feedback_line_t s_feedback[SHE_BRD_BENCH24_FEEDBACK_N] = {
    { .bus = 1, .addr = 0x22, .bit = 0, .channel = 0 },
    { .bus = 1, .addr = 0x22, .bit = 1, .channel = 1 },
    { .bus = 1, .addr = 0x22, .bit = 2, .channel = 2 },
    { .bus = 1, .addr = 0x22, .bit = 3, .channel = 3 },
    { .bus = 1, .addr = 0x22, .bit = 4, .channel = 4 },
    { .bus = 1, .addr = 0x22, .bit = 5, .channel = 5 },
    { .bus = 1, .addr = 0x22, .bit = 6, .channel = 6 },
    { .bus = 1, .addr = 0x22, .bit = 7, .channel = 7 },
    { .bus = 1, .addr = 0x23, .bit = 0, .channel = 16 },
    { .bus = 1, .addr = 0x23, .bit = 1, .channel = 17 },
    { .bus = 1, .addr = 0x23, .bit = 2, .channel = 18 },
    { .bus = 1, .addr = 0x23, .bit = 3, .channel = 19 },
    { .bus = 1, .addr = 0x23, .bit = 4, .channel = 20 },
    { .bus = 1, .addr = 0x23, .bit = 5, .channel = 21 },
    { .bus = 1, .addr = 0x23, .bit = 6, .channel = 22 },
    { .bus = 1, .addr = 0x23, .bit = 7, .channel = 23 },
};

const she_board_desc_t SHE_PROFILE_BENCH24 = {
    .profile_id  = SHE_PROF_BENCH24,
    .key         = "bench24",
    .sku         = "SHE-R24",
    .model       = "Kincony (bench unit, identity pending O-1)",
    .provenance  = "bench",
    .chip_target = SHE_CHIP_ESP32,

    .relay_count   = SHE_BRD_BENCH24_RELAY_COUNT,
    .group_lights  = SHE_BRD_BENCH24_GROUP_LIGHTS,
    .group_sockets = SHE_BRD_BENCH24_GROUP_SOCKETS,
    .group_all     = SHE_BRD_BENCH24_GROUP_ALL,
    .out_chips     = s_out,
    .out_chip_n    = SHE_BRD_BENCH24_OUT_CHIP_N,

    .in_chips    = s_in,
    .in_chip_n   = SHE_BRD_BENCH24_IN_CHIP_N,
    .switch_count = SHE_BRD_BENCH24_SWITCH_N,
    .feedback_lines = s_feedback,
    .feedback_line_n = SHE_BRD_BENCH24_FEEDBACK_N,
    /* On-board buttons: wiring mode (hardware-bypass vs DI-mediated) is the M0
     * measurement (O-3). No unmeasured button source ships; the table is filled
     * at M0 with bench provenance. */
    .buttons   = NULL,
    .button_n  = 0,

    /* Thermocouples: 3 × MAX31855 are fitted, but the CS wiring and SPI pins
     * are measured at M0 (O-2). thermo_count stays 0 until then — an unmeasured
     * CS encoding must never ship (§3.7 rule 1). */
    .thermo_count = 0,
    .thermo       = NULL,

    .sensors      = SHE_SENSOR_BIT_DHT22 | SHE_SENSOR_BIT_MQ135 |
                    SHE_SENSOR_BIT_SOIL  | SHE_SENSOR_BIT_DS3231,
    .sensor_pins  = s_sensor_pins,
    .sensor_pin_n = sizeof(s_sensor_pins) / sizeof(s_sensor_pins[0]),

    .status_led   = 0xFF,   /* not identified on this unit */
    .buzzer       = 0,
    .out_polarity = SHE_OUT_ACTIVE_LOW,

    .net_caps = SHE_NET_WIFI,
    .eth      = NULL,        /* not fitted on our unit */

    .i2c_buses    = s_buses,
    .i2c_bus_n    = SHE_BRD_BENCH24_I2C_BUS_N,
    .i2c_devices  = s_devs,
    .i2c_device_n = SHE_BRD_BENCH24_I2C_DEV_N,

    .partitions = "partitions_esp32.csv",
};
