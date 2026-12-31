/* =============================================================================
 * SHE V3 firmware — board/board_devkit.c
 * =============================================================================
 * Classic ESP32 DevKit baseline (development profile).
 *
 * Provenance: `bench` — the direct-GPIO fallback is runtime-proven on the
 * bench. This profile is a DEVELOPMENT profile: the GA she-uni-esp32 artifact
 * excludes it (§4.3), and a field controller cannot resolve as DevKit because
 * the production table does not reference it (SHE_BOARD_INCLUDE_DEVKIT=0 in
 * the production build). Measurement builds compile it so the development path
 * keeps working.
 * ==========================================================================*/

#include "she_board.h"

#define SHE_BRD_DEVKIT_RELAY_COUNT   4u
#define SHE_BRD_DEVKIT_GROUP_ALL     0x0000000Fu

const she_board_desc_t SHE_PROFILE_DEVKIT = {
    .profile_id  = SHE_PROF_DEVKIT,
    .key         = "devkit",
    .sku         = "SHE-DEVKIT",
    .model       = "Classic ESP32 DevKit (direct GPIO)",
    .provenance  = "bench",
    .chip_target = SHE_CHIP_ESP32,

    .relay_count   = SHE_BRD_DEVKIT_RELAY_COUNT,
    .group_lights  = 0x00000000u,
    .group_sockets = 0x00000000u,
    .group_all     = SHE_BRD_DEVKIT_GROUP_ALL,
    /* No output expanders: the relay layer drives GPIO directly. */
    .out_chips     = NULL,
    .out_chip_n    = 0,

    .in_chips     = NULL,
    .in_chip_n    = 0,
    .switch_count = 0,
    .buttons      = NULL,
    .button_n     = 0,

    .thermo_count = 0,
    .thermo       = NULL,

    .sensors      = 0,
    .sensor_pins  = NULL,
    .sensor_pin_n = 0,

    .status_led   = 2,      /* onboard LED on most DevKit boards */
    .buzzer       = 0,
    .out_polarity = SHE_OUT_ACTIVE_HIGH,

    .net_caps = SHE_NET_WIFI,
    .eth      = NULL,

    .i2c_buses    = NULL,
    .i2c_bus_n    = 0,
    .i2c_devices  = NULL,
    .i2c_device_n = 0,

    .partitions = "partitions.csv",
};
