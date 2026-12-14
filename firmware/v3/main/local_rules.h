// =============================================================================
// SHE V3 firmware — Device-local rules (offline automations)
// =============================================================================
// WHY THIS EXISTS
// ---------------
// Automations with a NODE_STATE trigger ("when motion fires, turn the yard
// light on") are evaluated TODAY only in the backend — AutomationService
// .evaluateNodeState() runs from the MQTT ingestion path, so the rule dies
// with the internet. In a country where the link is down most evenings, a
// security light that needs the cloud is not a security light.
//
// This module is the device-side counterpart: a BOUNDED set of simple rules
// evaluated on the board, against data the board already has in RAM:
//
//   TRIGGER (one of)
//     INPUT   — an AC feedback line (i.e. a wall switch or the load itself)
//               reached a level. This covers "when the hallway switch turns
//               on, also turn the stair light on" with ZERO cloud.
//     SENSOR  — a sensor reading crossed a threshold (temperature, humidity,
//               soil, CO, CO2 …), with a comparator and a hysteresis band so
//               a noisy ADC does not machine-gun the relay.
//
//   ACTION (one of)
//     RELAY   — set one relay channel on/off (absolute, like a scene action)
//     SCENE   — apply a stored device-local scene (local_scenes.h)
//
// WHY NOT A FULL CONDITION/SCRIPT LANGUAGE
// ----------------------------------------
// The cloud automations (AND-conditions, cron, cross-node) stay in the cloud —
// a 24-relay ESP32 with ~100 kB free heap is the wrong place for an expression
// interpreter. The device set is deliberately the 80% case: sensor/switch →
// light. Anything richer keeps its cloud path, and the app labels it "needs
// internet" (see the mobile kit).
//
// HYSTERESIS
// ----------
// Comparators without a dead-band re-fire every tick while the value sits near
// the threshold. Each rule carries `hysteresis`: once armed at the threshold it
// will not re-fire until the reading has moved PAST band on the other side.
// This mirrors what the thermostat on a wall has always done.
// =============================================================================

#ifndef SHE_LOCAL_RULES_H
#define SHE_LOCAL_RULES_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "esp_err.h"

#ifdef __cplusplus
extern "C" {
#endif

#define SHE_RULES_MAX             8
#define SHE_RULES_NAME_LEN        16

/* Trigger types */
#define SHE_RULE_TRIG_INPUT       1   /* AC feedback line (wall switch / load) */
#define SHE_RULE_TRIG_SENSOR      2   /* environmental sensor threshold */

/* Comparator for sensor rules */
#define SHE_RULE_CMP_ABOVE        0   /* fire when value > threshold */
#define SHE_RULE_CMP_BELOW        1   /* fire when value < threshold */

/* Action types */
#define SHE_RULE_ACT_RELAY        1
#define SHE_RULE_ACT_SCENE        2

typedef struct {
    uint8_t  type;        /* SHE_RULE_TRIG_* */
    uint8_t  input_ch;    /* INPUT: relay CHANNEL whose lamp-side sense is watched
                           * (uses the same channel→ACIN mapping as scenes) */
    uint8_t  input_level; /* INPUT: fire when the sensed level == this (0/1) */
    uint8_t  sensor_kind; /* SENSOR: 1=temp C, 2=humidity %, 3=soil %, 4=CO ppm,
                           * 5=CO2 ppm — indexes the sensor_sample_t fields */
    uint8_t  comparator;  /* SENSOR: SHE_RULE_CMP_* */
    float    threshold;   /* SENSOR: crossing point */
    float    hysteresis;  /* SENSOR: dead-band around the threshold */
} she_rule_trigger_t;

typedef struct {
    uint8_t  type;        /* SHE_RULE_ACT_* */
    uint8_t  relay;       /* RELAY: channel */
    uint8_t  on;          /* RELAY: target state */
    uint8_t  scene_index; /* SCENE: slot in local_scenes */
} she_rule_action_t;

typedef struct {
    uint8_t            enabled;
    char               name[SHE_RULES_NAME_LEN];
    she_rule_trigger_t trig;
    she_rule_action_t  act;
    /* Runtime-only latch (not meaningful across reboots, but persisted for
     * struct stability): 1 when the rule is inside its hysteresis band /
     * has fired for the current condition and is waiting for the opposite
     * edge. Prevents refire spam. */
    uint8_t            latched;
    uint16_t           reserved;
} she_rule_t;

/* ---- Lifecycle ------------------------------------------------------------ */

esp_err_t local_rules_init(void);
esp_err_t local_rules_save(void);

/* ---- List access ---------------------------------------------------------- */

const she_rule_t *local_rules_list(size_t *out_count);

/* ---- Mutations ------------------------------------------------------------ */

esp_err_t local_rule_add(const she_rule_t *rule, int *out_index);
esp_err_t local_rule_remove(int index);
esp_err_t local_rules_clear_all(void);

/* ---- Evaluation ----------------------------------------------------------- */

/* Evaluate every enabled rule once against the CURRENT AC feedback and the
 * latest sensor sample, firing actions that are due. Called by the rules task
 * every few seconds. Returns the number of actions fired.
 *
 * `relay_count` is passed in by the caller (main.c owns the profile) — the
 * store stays decoupled from device_profiles.h. */
int local_rules_tick(uint8_t relay_count);

/* Starts the background task calling local_rules_tick() every 5 s. */
float local_rules_min_hysteresis(uint8_t sensor_kind);
esp_err_t local_rules_task_start(void);

/* Tell the rules module how many relay channels this board has (main.c, after
 * the profile is built). The background task evaluates against it. */
void local_rules_set_relay_count(uint8_t count);

#ifdef __cplusplus
}
#endif

#endif /* SHE_LOCAL_RULES_H */
