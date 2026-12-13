// =============================================================================
// SHE V3 firmware — Device-local rules (implementation)
// =============================================================================
// Design notes in local_rules.h. Structure of the file mirrors schedule_store.c
// (NVS blob load/save with a size guard, then a ticking task) so both offline
// stores read as one family.
// =============================================================================

#include "local_rules.h"

#include <math.h>
#include <string.h>

#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"   /* FW-06 — store mutex */
#include "freertos/task.h"
#include "nvs.h"
#include "nvs_flash.h"

#include "input_monitor.h"   /* AC feedback for INPUT triggers */
#include "local_scenes.h"    /* SCENE actions */
#include "nvs_keys.h"
#include "relay_driver.h"
#include "sensors.h"         /* latest sample for SENSOR triggers */

static const char *TAG = "she_rules";

static she_rule_t s_rules[SHE_RULES_MAX];
static bool s_loaded = false;

/* FW-06 — the rule store is mutated from the MQTT command task (rule_add /
 * rule_remove via the cmd topic) while the rule engine's own tick task walks
 * the same array, latching, firing actions and saving NVS. One recursive
 * mutex per store, held for the whole mutation or whole tick. Recursive
 * because rule_add/remove/clear call local_rules_save() inside the section,
 * and the tick's fire_action() may call local_scene_apply(), which takes the
 * SCENE store's lock (per-store locks never nest with each other here). */
static SemaphoreHandle_t s_rules_mutex = NULL;

static void rules_lock(void) {
    if (s_rules_mutex) xSemaphoreTakeRecursive(s_rules_mutex, portMAX_DELAY);
}
static void rules_unlock(void) {
    if (s_rules_mutex) xSemaphoreGiveRecursive(s_rules_mutex);
}

/* ---- Sensor mapping ------------------------------------------------------- */

/* One place that turns `sensor_kind` into a value. Returns false when the
 * board has no such sensor (no DHT wired, air sensor not calibrated) — a rule
 * watching a sensor that does not exist must go quiet, not fire on a phantom
 * 0.0 that happens to sit below the threshold. */
static bool rule_sensor_value(uint8_t kind, float *out) {
    sensor_sample_t s;
    if (!sensors_get_latest(&s)) return false;

    switch (kind) {
    case 1:
        if (!s.dht_valid) return false;
        *out = s.temperature_c;
        return true;
    case 2:
        if (!s.dht_valid) return false;
        *out = s.humidity_pct;
        return true;
    case 3:
        if (!s.soil_valid) return false;
        *out = (float)s.soil_pct;
        return true;
    case 4:
        if (!s.air_valid) return false;
        *out = s.co_ppm;
        return true;
    case 5:
        if (!s.air_valid) return false;
        *out = s.co2_ppm;
        return true;
    default:
        return false;
    }
}

/* Human labels for logs — keeps the serial console readable, which is how
 * every one of this project's field bugs has actually been found. */
static const char *sensor_name(uint8_t kind) {
    switch (kind) {
    case 1: return "temperature";
    case 2: return "humidity";
    case 3: return "soil";
    case 4: return "co";
    case 5: return "co2";
    default: return "?";
    }
}

/* ---- Persistence ---------------------------------------------------------- */

esp_err_t local_rules_init(void) {
    if (!s_rules_mutex) s_rules_mutex = xSemaphoreCreateRecursiveMutex();
    memset(s_rules, 0, sizeof(s_rules));

    nvs_handle_t h;
    esp_err_t err = nvs_open(SHE_NVS_NAMESPACE, NVS_READONLY, &h);
    if (err == ESP_ERR_NVS_NOT_FOUND) {
        ESP_LOGI(TAG, "No stored rules (first boot)");
        s_loaded = true;
        return ESP_OK;
    }
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "nvs_open failed: %s", esp_err_to_name(err));
        return err;
    }

    size_t len = sizeof(s_rules);
    err = nvs_get_blob(h, SHE_NVS_KEY_RULES, s_rules, &len);
    nvs_close(h);

    if (err == ESP_ERR_NVS_NOT_FOUND) {
        ESP_LOGI(TAG, "No stored rules");
        err = ESP_OK;
    } else if (err != ESP_OK) {
        ESP_LOGW(TAG, "nvs_get_blob failed: %s — starting empty",
                 esp_err_to_name(err));
        memset(s_rules, 0, sizeof(s_rules));
    } else if (len != sizeof(s_rules)) {
        ESP_LOGW(TAG, "Stored rule size %u != %u (struct changed) — ignoring",
                 (unsigned)len, (unsigned)sizeof(s_rules));
        memset(s_rules, 0, sizeof(s_rules));
    }

    s_loaded = true;
    return err;
}

esp_err_t local_rules_save(void) {
    nvs_handle_t h;
    esp_err_t err = nvs_open(SHE_NVS_NAMESPACE, NVS_READWRITE, &h);
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "save: nvs_open failed: %s", esp_err_to_name(err));
        return err;
    }
    err = nvs_set_blob(h, SHE_NVS_KEY_RULES, s_rules, sizeof(s_rules));
    if (err == ESP_OK) {
        err = nvs_commit(h);
    } else {
        ESP_LOGW(TAG, "save: nvs_set_blob failed: %s", esp_err_to_name(err));
    }
    nvs_close(h);
    return err;
}

const she_rule_t *local_rules_list(size_t *out_count) {
    if (out_count) *out_count = SHE_RULES_MAX;
    return s_rules;
}

/* ---- Mutations ------------------------------------------------------------ */

esp_err_t local_rule_add(const she_rule_t *rule, int *out_index) {
    if (rule == NULL) return ESP_ERR_INVALID_ARG;

    rules_lock();
    if (!s_loaded) local_rules_init();

    /* Validate the action against things this module can check here. Channel
     * legality is enforced at tick time too (the live relay count), because a
     * rule may be added over MQTT before the profile is built. */
    if (rule->act.type == SHE_RULE_ACT_SCENE && rule->act.scene_index >= SHE_SCENE_MAX) {
        ESP_LOGW(TAG, "rule_add: scene slot %u out of range",
                 (unsigned)rule->act.scene_index);
        rules_unlock();
        return ESP_ERR_INVALID_ARG;
    }
    if (rule->trig.type == SHE_RULE_TRIG_SENSOR &&
        rule->trig.sensor_kind == 0) {
        ESP_LOGW(TAG, "rule_add: sensor rule with no sensor kind");
        rules_unlock();
        return ESP_ERR_INVALID_ARG;
    }

    for (int i = 0; i < SHE_RULES_MAX; i++) {
        if (!s_rules[i].enabled) {
            s_rules[i] = *rule;
            s_rules[i].enabled = 1;
            s_rules[i].reserved = 0;
            s_rules[i].name[SHE_RULES_NAME_LEN - 1] = '\0';
            s_rules[i].latched = 0;          /* a fresh rule starts disarmed */
            if (out_index) *out_index = i;
            esp_err_t err = local_rules_save();
            ESP_LOGI(TAG, "rule_add: '%s' -> slot %d %s", s_rules[i].name, i,
                     esp_err_to_name(err));
            rules_unlock();
            return err;
        }
    }
    ESP_LOGW(TAG, "Rule list full (%d max)", SHE_RULES_MAX);
    rules_unlock();
    return ESP_ERR_NO_MEM;
}

esp_err_t local_rule_remove(int index) {
    if (index < 0 || index >= SHE_RULES_MAX) return ESP_ERR_INVALID_ARG;
    rules_lock();
    if (!s_rules[index].enabled) {
        rules_unlock();
        return ESP_ERR_INVALID_STATE;
    }
    ESP_LOGI(TAG, "rule_remove: slot %d ('%s')", index, s_rules[index].name);
    memset(&s_rules[index], 0, sizeof(s_rules[index]));
    esp_err_t err = local_rules_save();
    rules_unlock();
    return err;
}

esp_err_t local_rules_clear_all(void) {
    rules_lock();
    memset(s_rules, 0, sizeof(s_rules));
    esp_err_t err = local_rules_save();
    rules_unlock();
    return err;
}

/* ---- Evaluation ----------------------------------------------------------- */

/* Lamp-side sense for a channel — input_monitor.c owns the mapping (lights
 * are NOT contiguous: ch 0-7 → ACIN1, ch 16-23 → ACIN2, sockets 8-15 have
 * none) and refreshes g_ac_state[] in input_monitor_poll(), which
 * local_rules_tick() calls right before evaluating. Re-deriving the mapping
 * here is how the earlier draft broke Light 9-16 (ACIN2 pins 8-15 do not
 * exist on a PCF8574 → constant false → INPUT rules on those channels dead). */
#define sensed_ac_for_channel(ch) input_monitor_ac_channel(ch)

static bool have_ac_feedback(void) {
    return input_monitor_present(INPUT_CHIP_ACIN1) &&
           input_monitor_present(INPUT_CHIP_ACIN2);
}

/* Does this rule's INPUT condition hold RIGHT NOW? */
static bool input_condition(she_rule_t *r) {
    if (!have_ac_feedback()) return false;   /* no sense lines → rule is inert */
    return sensed_ac_for_channel(r->trig.input_ch) == (r->trig.input_level != 0);
}

/* SENSOR condition with the hysteresis latch.
 *
 * Unlatched: fire when the reading crosses the threshold in the comparator's
 * direction, then latch. Latched: stay quiet until the reading has moved
 * beyond `hysteresis` back across the threshold, then unlatch (re-arm).
 * The band is what keeps a value hovering at 29.9/30.1 from firing forever. */
static bool sensor_condition(she_rule_t *r) {
    float v;
    if (!rule_sensor_value(r->trig.sensor_kind, &v)) return false;

    const bool above = r->trig.comparator == SHE_RULE_CMP_ABOVE;
    const float th = r->trig.threshold;

    if (!r->latched) {
        const bool hit = above ? (v > th) : (v < th);
        if (hit) {
            r->latched = 1;
            return true;
        }
        return false;
    }
    /* Re-arm when clearly back inside the band. */
    const bool back = above ? (v < th - r->trig.hysteresis)
                            : (v > th + r->trig.hysteresis);
    if (back) {
        r->latched = 0;
        ESP_LOGI(TAG, "  '%s' re-armed (%s=%.1f)", r->name,
                 sensor_name(r->trig.sensor_kind), (double)v);
    }
    return false;
}

static void fire_action(const she_rule_t *r, uint8_t relay_count) {
    if (r->act.type == SHE_RULE_ACT_RELAY) {
        if (r->act.relay >= relay_count) {
            ESP_LOGW(TAG, "  '%s': relay %u not on this board — skipped",
                     r->name, (unsigned)r->act.relay);
            return;
        }
        /* ABSOLUTE semantics, like a scene action. On a 2-way-switch board the
         * lamp is `wall XOR relay`, so a plain relay_set(on) is a RELATIVE
         * flip — "yard light ON" could switch it OFF depending on the wall
         * switch position. Light channels with AC feedback therefore go
         * through input_monitor_set_light_absolute() (the same primitive the
         * app's control path uses): it re-reads the sense line and pulses the
         * relay once only when the lamp actually disagrees. Sockets and
         * boards without feedback keep the plain write — there the relay IS
         * the state. */
        const bool on = r->act.on != 0;
        if (have_ac_feedback() && input_monitor_is_light_channel(r->act.relay)) {
            input_monitor_set_light_absolute(r->act.relay, on);
        } else {
            relay_set(r->act.relay, on);
        }
        relay_save_state();
        ESP_LOGI(TAG, "  '%s' -> relay %u %s", r->name, (unsigned)r->act.relay,
                 r->act.on ? "ON" : "OFF");
    } else if (r->act.type == SHE_RULE_ACT_SCENE) {
        const int n = local_scene_apply(r->act.scene_index);
        ESP_LOGI(TAG, "  '%s' -> scene slot %u (%d channel(s))", r->name,
                 (unsigned)r->act.scene_index, n);
    }
}

int local_rules_tick(uint8_t relay_count) {
    if (!s_loaded) return 0;

    /* FW-06: the whole tick is one critical section — latch mutations, rule
     * firing and the latch save must not interleave with a rule_add/remove
     * from the MQTT command task. */
    rules_lock();

    static int s_ticks = 0;
    const bool heartbeat = ((s_ticks++ % 24) == 0);   /* ~2 min */
    if (heartbeat) {
        unsigned en = 0;
        for (int i = 0; i < SHE_RULES_MAX; i++) if (s_rules[i].enabled) en++;
        if (en) ESP_LOGI(TAG, "tick: %u rule(s) armed", en);
    }

    /* One fresh feedback read per tick — input_monitor's own 1 s task also
     * polls, but a rule decision made on a stale byte is a rule that fires on
     * the state the wall switch had a second ago. */
    input_monitor_poll();

    int fired = 0;
    bool dirty = false;
    for (int i = 0; i < SHE_RULES_MAX; i++) {
        she_rule_t *r = &s_rules[i];
        if (!r->enabled) continue;

        bool due = false;
        if (r->trig.type == SHE_RULE_TRIG_INPUT) {
            /* Edge semantics: fire on the TRANSITION into the wanted level.
             * Latch on entry, re-arm when the line leaves it. */
            const bool cond = input_condition(r);
            if (!r->latched && cond) {
                r->latched = 1;
                /* V3.4 review M15 — persist the latch. Without this the fire
                 * path never set dirty, so only the re-arm (latched=0) reached
                 * NVS; after a power cut the rule re-fired while the line was
                 * still in the wanted state — an edge trigger behaving like a
                 * level trigger across reboots. */
                dirty = true;
                due = true;
            } else if (r->latched && !cond) {
                r->latched = 0;
                dirty = true;
            }
        } else if (r->trig.type == SHE_RULE_TRIG_SENSOR) {
            if (sensor_condition(r)) {
                due = true;
                dirty = true;              /* latch state changed */
            }
        }
        if (!due) continue;

        ESP_LOGI(TAG, "rule '%s' fired (slot %d)", r->name, i);
        fire_action(r, relay_count);
        fired++;
    }

    if (dirty) local_rules_save();         /* persist latch states */
    rules_unlock();
    return fired;
}

/* ---- Task ----------------------------------------------------------------- */

#define RULES_TICK_MS 5000

static bool s_task_started = false;
static uint8_t s_relay_count_cached = 0;

static void rules_task_fn(void *arg) {
    (void)arg;
    while (1) {
        local_rules_tick(s_relay_count_cached);
        vTaskDelay(pdMS_TO_TICKS(RULES_TICK_MS));
    }
}

float local_rules_min_hysteresis(uint8_t sensor_kind) {
    /* V3.4 review M15 — the minimum dead-band for a sensor rule. A zero
     * hysteresis on a noisy DHT/MQ reading makes the rule fire and re-arm on
     * consecutive 5 s ticks, chattering the relay and rewriting the whole NVS
     * blob on every threshold crossing. Values are in each sensor's own unit. */
    switch (sensor_kind) {
        case 1:  return 0.5f;    /* temperature, C */
        case 2:  return 2.0f;    /* humidity, % */
        case 3:  return 2.0f;    /* soil, % */
        case 4:  return 10.0f;   /* CO, ppm */
        default: return 1.0f;
    }
}

esp_err_t local_rules_task_start(void) {
    if (s_task_started) return ESP_OK;
    BaseType_t ok = xTaskCreate(rules_task_fn, "she_rules", 3072, NULL, 5, NULL);
    if (ok != pdPASS) {
        ESP_LOGE(TAG, "Failed to create rules task");
        return ESP_FAIL;
    }
    s_task_started = true;
    ESP_LOGI(TAG, "Rules watcher started (tick every %d ms)", RULES_TICK_MS);
    return ESP_OK;
}

/* Called by main.c once the profile exists, so the task evaluates against the
 * real channel count without the rules module importing device_profiles.h. */
void local_rules_set_relay_count(uint8_t count);
void local_rules_set_relay_count(uint8_t count) {
    s_relay_count_cached = count;
}
