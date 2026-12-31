/* =============================================================================
 * SHE V3 firmware — board/she_board.h
 * =============================================================================
 * Board profile table and resolver (ADR-018 v1.4, V3-MULTIBOARD-FIRMWARE §4).
 *
 * Every board of a chip family compiles into the universal image as a reviewed
 * descriptor. The resolver selects the entry this controller runs as from the
 * factory NVS value (mandatory) or a diagnostics-set user override; it never
 * invents a pin map and never scans uninvited. Every boot then verifies the
 * resolved profile with an exact-address-set probe per I2C bus.
 *
 * This header is deliberately free of ESP-IDF includes so the whole table can
 * be compiled and asserted in the host battery (tests/host/test_board_desc.c,
 * test_profile_table.c).
 * ==========================================================================*/

#ifndef SHE_BOARD_H
#define SHE_BOARD_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ---- Limits ---------------------------------------------------------------
 * Bounded by the widest board in the family. The host battery asserts the
 * shipped table stays inside them; the macros are also what the registry's
 * compile-time checks use (GCC 13 rejects _Static_assert on const-struct
 * members — reviewer B5 — so the checks run on these macros and on the real
 * objects in the host battery).
 */
#define SHE_MAX_OUT_CHIPS      4u   /* bench24 uses 3; A24 uses 2 */
#define SHE_MAX_IN_CHIPS       4u   /* bench24 uses 4 */
#define SHE_MAX_I2C_BUSES      2u   /* bench24 is the only two-bus board */
#define SHE_MAX_I2C_DEVICES    12u  /* every expected address on every bus */
#define SHE_MAX_THERMO         3u
#define SHE_MAX_BUTTONS        24u
#define SHE_MAX_SENSOR_PINS    8u
#define SHE_MAX_RELAYS         32u  /* ADR-015: masks are 32-bit */
#define SHE_PROFILE_KEY_MAX    16u

/* ---- Enumerations ---------------------------------------------------------*/
typedef enum {
    SHE_CHIP_ESP32 = 0,      /* classic ESP32 — the she-uni-esp32 family */
    SHE_CHIP_ESP32S3 = 1,    /* ESP32-S3 — the she-uni-esp32s3 family */
} she_chip_target_t;

typedef enum {
    SHE_EXP_PCF8574 = 0,     /* 8-bit output/input expander */
    SHE_EXP_PCF8575 = 1,     /* 16-bit output/input expander */
    SHE_EXP_XL9535 = 2,      /* 16-bit, esp32s3 family only */
} she_exp_kind_t;

typedef enum {
    SHE_ETH_NONE = 0,
    SHE_ETH_LAN8720 = 1,     /* RMII */
    SHE_ETH_W5500 = 2,       /* SPI */
} she_eth_type_t;

typedef enum {
    SHE_CS_GPIO = 0,         /* CS line is a plain GPIO */
    SHE_CS_EXPANDER = 1,     /* CS line is a bit on an output expander */
} she_cs_kind_t;

typedef enum {
    SHE_BTN_BYPASS = 0,      /* hardware path: the button flips the coil itself */
    SHE_BTN_DI = 1,          /* DI-mediated: the firmware drives the relay */
} she_button_wiring_t;

typedef enum {
    SHE_SENSOR_DHT22 = 0,
    SHE_SENSOR_MQ135 = 1,
    SHE_SENSOR_SOIL = 2,
    SHE_SENSOR_DS3231 = 3,
    SHE_SENSOR_COUNT = 4
} she_sensor_id_t;

/* Bit positions for she_board_desc_t.sensors (1u << she_sensor_id_t). */
#define SHE_SENSOR_BIT_DHT22   (1u << SHE_SENSOR_DHT22)
#define SHE_SENSOR_BIT_MQ135   (1u << SHE_SENSOR_MQ135)
#define SHE_SENSOR_BIT_SOIL    (1u << SHE_SENSOR_SOIL)
#define SHE_SENSOR_BIT_DS3231  (1u << SHE_SENSOR_DS3231)

/* Bit positions for she_board_desc_t.net_caps. */
#define SHE_NET_WIFI   0x01u
#define SHE_NET_ETH    0x02u
#define SHE_NET_PPP    0x04u

/* Output polarity, one place (the ADR-015 rule). */
#define SHE_OUT_ACTIVE_LOW   0u
#define SHE_OUT_ACTIVE_HIGH  1u

/* ---- Descriptor sub-structs -----------------------------------------------*/

/* One output expander. Capacity is PER-CHIP-BITS (reviewer B5c): the vendor
 * A24 carries 12 relays on each 16-bit PCF8575, which an "8 per chip" assert
 * would have rejected. relay_slots and preserve_mask must be disjoint; the
 * host battery asserts it. */
typedef struct {
    uint8_t  bus;            /* index into she_board_desc_t.i2c_buses[] */
    uint8_t  addr;           /* 7-bit I2C address */
    uint8_t  kind;           /* she_exp_kind_t */
    uint8_t  bits;           /* 8 or 16 */
    uint16_t relay_slots;    /* bit mask owned by relays on this chip */
    uint16_t preserve_mask;  /* bits NOT owned by relays (CS lines etc.) */
    uint8_t  first_ch;       /* first relay channel served by this chip */
} she_out_chip_t;

/* One input expander (DI wall switches, AC feedback, on-board buttons). */
typedef struct {
    uint8_t  bus;
    uint8_t  addr;
    uint8_t  kind;           /* she_exp_kind_t */
    uint8_t  bits;           /* 8 or 16 */
    uint16_t line_mask;      /* bits that exist on this chip */
} she_in_chip_t;

/* A MAX31855 CS line is a resource ref, wherever it lives (§5.3). */
typedef struct {
    uint8_t kind;            /* she_cs_kind_t */
    uint8_t gpio;            /* when SHE_CS_GPIO */
    struct {
        uint8_t bus;
        uint8_t addr;
        uint8_t bit;         /* BIT INDEX on the expander (§3.7 rule 8) */
    } exp;                   /* when SHE_CS_EXPANDER */
} she_thermo_cs_t;

typedef struct {
    uint8_t      host;       /* SPI_HOST_* */
    uint8_t      sck;
    uint8_t      miso;
    she_thermo_cs_t cs;
} she_thermo_t;

typedef struct {
    uint8_t sensor;          /* she_sensor_id_t */
    uint8_t gpio;            /* GPIO number, or 0xFF when adc_ch is valid */
    uint8_t adc_ch;          /* ADC1 channel, or 0xFF when gpio is valid */
} she_sensor_pin_t;

typedef struct {
    uint8_t channel;         /* relay channel, 0xFF when the button is unmapped */
    uint8_t wiring;          /* she_button_wiring_t */
    uint8_t bus;             /* expander source (wiring == SHE_BTN_DI) */
    uint8_t addr;
    uint8_t bit;             /* bit index on the expander */
    uint8_t gpio;            /* GPIO source (wiring == SHE_BTN_DI), 0xFF otherwise */
} she_button_t;

/* A per-channel AC/feedback line (Family B, §5.5): where the lamp-side sense
 * for one relay channel lives. NULL until measured (same discipline as
 * buttons) — a bypass_feedback config entry may only target a channel that
 * one of these entries names (§5.5.3 capability validation). */
typedef struct {
    uint8_t bus;             /* index into she_board_desc_t.i2c_buses[] */
    uint8_t addr;            /* 7-bit I2C address of the input expander */
    uint8_t bit;             /* bit index on that expander */
    uint8_t channel;         /* the relay channel this line reports */
} she_feedback_line_t;

typedef struct {
    uint8_t  sda;
    uint8_t  scl;
    uint32_t freq_hz;
} she_i2c_bus_t;

typedef struct {
    uint8_t type;            /* she_eth_type_t */
    uint8_t mdc;             /* LAN8720 */
    uint8_t mdio;
    uint8_t clk;
    uint8_t phy_addr;
    uint8_t spi_cs;          /* W5500 */
    uint8_t spi_int;
    uint8_t spi_rst;
} she_eth_t;

/* One expected I2C device. The exact-set probe walks this table: every device
 * on the bus must be present AND no other device may answer. This is what
 * distinguishes the A8 ({0x22,0x24}) from the A16S ({0x22,0x23,0x24,0x25}) on
 * the same pins — a subset match fails (review R2). */
typedef struct {
    uint8_t bus;
    uint8_t addr;
    bool    required;        /* true: output chip — absent means refusal (FW-BR-02).
                              * false: input expander / RTC — absent degrades the
                              * feature only (FW-SW-01 / FW-TM-01), never the outputs
                              * (§4.4 step 6, §5.8). */
    const char *what;        /* human label for the diagnostics report */
} she_i2c_device_t;

/* ---- The board descriptor -------------------------------------------------*/
typedef struct {
    /* identity */
    uint8_t       profile_id;      /* SHE_PROF_* */
    const char   *key;             /* stable NVS/diagnostics key: "bench24" */
    const char   *sku;             /* factory device_sku this profile serves */
    const char   *model;           /* vendor model string */
    const char   *provenance;      /* "bench" | "doc" | "doc+bench" */
    uint8_t       chip_target;     /* she_chip_target_t — the family key */

    /* relays */
    uint8_t            relay_count;
    uint32_t           group_lights;
    uint32_t           group_sockets;
    uint32_t           group_all;
    const she_out_chip_t *out_chips;
    uint8_t            out_chip_n;

    /* inputs */
    const she_in_chip_t *in_chips;
    uint8_t            in_chip_n;
    uint8_t            switch_count;   /* DI lines usable as wall-switch inputs */
    const she_button_t *buttons;
    uint8_t            button_n;
    const she_feedback_line_t *feedback_lines;  /* per-channel AC feedback (Family B) */
    uint8_t            feedback_line_n;         /* 0 when the board has none (vendor A24) */

    /* thermocouples */
    uint8_t            thermo_count;
    const she_thermo_t *thermo;

    /* environment */
    uint32_t           sensors;        /* SHE_SENSOR_BIT_* */
    const she_sensor_pin_t *sensor_pins;
    uint8_t            sensor_pin_n;

    /* signalling and polarity */
    uint8_t            status_led;     /* GPIO, 0xFF when absent */
    uint8_t            buzzer;         /* 0 absent, 1 fitted */
    uint8_t            out_polarity;   /* SHE_OUT_ACTIVE_* */

    /* network */
    uint8_t            net_caps;       /* SHE_NET_* */
    const she_eth_t   *eth;            /* NULL when absent */

    /* I2C and the exact-set fingerprint */
    const she_i2c_bus_t    *i2c_buses;
    uint8_t                i2c_bus_n;
    const she_i2c_device_t *i2c_devices;
    uint8_t                i2c_device_n;

    const char        *partitions;     /* partition CSV name */
} she_board_desc_t;

/* Profile ids — stable values stored in fctry/she NVS. */
#define SHE_PROF_BENCH24   0u
#define SHE_PROF_A24       1u
#define SHE_PROF_A16S      2u
#define SHE_PROF_KC868A8   3u
#define SHE_PROF_DEVKIT    4u
#define SHE_PROF_COUNT     5u

/* ---- Resolver -------------------------------------------------------------
 * Resolution order (§4.4, v1.3/v1.4): user override (diagnostics-set) beats the
 * factory value; either dies in verification if wrong; unprovisioned is a loud
 * refusal, never a scan.
 */
typedef enum {
    SHE_RESOLVE_OK = 0,
    SHE_RESOLVE_UNPROVISIONED = 1,   /* FW-BR-04 */
    SHE_RESOLVE_LABEL_MISMATCH = 2,  /* FW-BR-01 */
    SHE_RESOLVE_UNKNOWN_KEY = 3      /* FW-BR-04 (bad override/provisioning) */
} she_resolve_result_t;

typedef struct {
    const char *factory_sku;      /* fctry:device_sku, NULL when absent */
    const char *factory_profile;  /* fctry:she_profile, NULL when absent */
    const char *user_profile;     /* she/profile override, NULL when absent */
} she_resolve_input_t;

typedef struct {
    she_resolve_result_t   result;
    const she_board_desc_t *profile;   /* NULL unless result == SHE_RESOLVE_OK */
    char                   reason[96]; /* human-readable, logged and shown */
} she_resolve_report_t;

/* Resolve the profile from the three NVS values. Pure: no hardware, no NVS —
 * the caller reads the strings and passes them in, which is what makes the
 * precedence host-testable. */
she_resolve_result_t she_board_resolve(const she_resolve_input_t *in,
                                       she_resolve_report_t *out);

/* ---- Exact-set probe ------------------------------------------------------*/
#define SHE_I2C_SCAN_FIRST  0x08u
#define SHE_I2C_SCAN_LAST   0x77u
#define SHE_PROBE_MAX_BUSES 4u
#define SHE_PROBE_MAX_EVENTS 8u

typedef struct {
    uint8_t bus;
    uint8_t expected_n;
    uint8_t found_n;
    uint8_t missing[SHE_PROBE_MAX_EVENTS];    /* required, expected but absent */
    uint8_t missing_n;
    uint8_t missing_optional[SHE_PROBE_MAX_EVENTS]; /* input/RTC, absent -> degrade */
    uint8_t missing_optional_n;
    uint8_t unexpected[SHE_PROBE_MAX_EVENTS]; /* present but not expected */
    uint8_t unexpected_n;
    bool    exact;      /* identity confirmed: no required missing, nothing unexpected */
    bool    degraded;   /* an optional input/clock device is absent */
} she_bus_probe_t;

typedef struct {
    uint8_t       bus_n;
    she_bus_probe_t bus[SHE_PROBE_MAX_BUSES];
    bool          exact;        /* true only when every bus confirmed the identity */
    bool          degraded;     /* an optional input/clock device is absent */
} she_probe_report_t;

/* Bus probe callback. Returns 0 (ESP_OK) and sets *present; any other value
 * aborts the probe. On target this wraps i2c_master_probe(); the host battery
 * supplies a fake, which is how the subset case is tested without hardware. */
typedef int (*she_i2c_probe_fn_t)(void *ctx, uint8_t bus, uint8_t addr, bool *present);

/* Walk every expected bus and compare address SETS. */
int she_board_probe(const she_board_desc_t *b, she_i2c_probe_fn_t probe_fn,
                    void *ctx, she_probe_report_t *report);

/* ---- Table access --------------------------------------------------------*/
const she_board_desc_t *const *she_board_table(uint8_t *count);
const she_board_desc_t *she_board_by_id(uint8_t profile_id);
const she_board_desc_t *she_board_by_key(const char *key);
const she_board_desc_t *she_board_by_sku(const char *sku);

/* The resolved profile, set once at boot by main.c. NULL before resolution. */
const she_board_desc_t *she_board_get(void);
void she_board_set_resolved(const she_board_desc_t *desc);

/* True when every value the probe needs is internally consistent. Used by the
 * host battery and by the diagnostics surface before it trusts a table entry. */
bool she_board_desc_validate(const she_board_desc_t *b, char *err, unsigned err_len);

#ifdef __cplusplus
}
#endif

#endif /* SHE_BOARD_H */
