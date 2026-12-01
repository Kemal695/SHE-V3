// =============================================================================
// SHE V3 firmware — Device-local scenes (implementation)
// =============================================================================
// Design notes in local_scenes.h. The NVS handling deliberately mirrors
// schedule_store.c (same load/save shape, same "stored size differs = ignore"
// guard) so the two stores behave identically under firmware upgrades.
// =============================================================================

#include "local_scenes.h"

#include <string.h>

#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"   /* FW-06 — store mutex */
#include "nvs.h"
#include "nvs_flash.h"

#include "input_monitor.h"   /* AC feedback: absolute light writes */
#include "nvs_keys.h"
#include "relay_driver.h"

static const char *TAG = "she_scenes";

static she_scene_t s_scenes[SHE_SCENE_MAX];
static bool s_loaded = false;

/* FW-06 — the scene store is mutated from the MQTT command task
 * (scene_add/scene_remove via the cmd topic) while the rule engine's tick
 * reads and applies scenes (SCENE actions -> local_scene_apply) at the same
 * time. One recursive mutex per store, held for the whole mutation/apply.
 * Recursive because local_scene_add/remove/clear call local_scenes_save(),
 * which re-takes under the same critical section. */
static SemaphoreHandle_t s_scenes_mutex = NULL;

static void scenes_lock(void) {
    if (s_scenes_mutex) xSemaphoreTakeRecursive(s_scenes_mutex, portMAX_DELAY);
}
static void scenes_unlock(void) {
    if (s_scenes_mutex) xSemaphoreGiveRecursive(s_scenes_mutex);
}

/* Live relay count, latched at init from the profile. A scene stored by an
 * earlier firmware (or a different SKU) may address channels this board does
 * not have; applying it would write bits the expanders never drive. */
static uint8_t s_relay_count = 0;

/* ---- Persistence ---------------------------------------------------------- */

esp_err_t local_scenes_init(void) {
    if (!s_scenes_mutex) s_scenes_mutex = xSemaphoreCreateRecursiveMutex();
    memset(s_scenes, 0, sizeof(s_scenes));

    nvs_handle_t h;
    esp_err_t err = nvs_open(SHE_NVS_NAMESPACE, NVS_READONLY, &h);
    if (err == ESP_ERR_NVS_NOT_FOUND) {
        ESP_LOGI(TAG, "No stored scenes (first boot)");
        s_loaded = true;
        return ESP_OK;
    }
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "nvs_open failed: %s", esp_err_to_name(err));
        return err;
    }

    size_t len = sizeof(s_scenes);
    err = nvs_get_blob(h, SHE_NVS_KEY_SCENES, s_scenes, &len);
    nvs_close(h);

    if (err == ESP_ERR_NVS_NOT_FOUND) {
        ESP_LOGI(TAG, "No stored scenes");
        err = ESP_OK;
    } else if (err != ESP_OK) {
        ESP_LOGW(TAG, "nvs_get_blob failed: %s — starting empty",
                 esp_err_to_name(err));
        memset(s_scenes, 0, sizeof(s_scenes));
    } else if (len != sizeof(s_scenes)) {
        /* Struct changed between firmware versions — the layout is no longer
         * trustworthy, so drop the lot rather than apply half-garbage relays. */
        ESP_LOGW(TAG, "Stored scene size %u != %u (struct changed) — ignoring",
                 (unsigned)len, (unsigned)sizeof(s_scenes));
        memset(s_scenes, 0, sizeof(s_scenes));
    }

    s_loaded = true;
    unsigned live = 0;
    for (int i = 0; i < SHE_SCENE_MAX; i++) {
        if (s_scenes[i].enabled) live++;
    }
    ESP_LOGI(TAG, "Scene store ready (%u scene(s) stored)", live);
    return err;
}

esp_err_t local_scenes_save(void) {
    nvs_handle_t h;
    esp_err_t err = nvs_open(SHE_NVS_NAMESPACE, NVS_READWRITE, &h);
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "save: nvs_open failed: %s", esp_err_to_name(err));
        return err;
    }
    err = nvs_set_blob(h, SHE_NVS_KEY_SCENES, s_scenes, sizeof(s_scenes));
    if (err == ESP_OK) {
        err = nvs_commit(h);
    } else {
        ESP_LOGW(TAG, "save: nvs_set_blob failed: %s", esp_err_to_name(err));
    }
    nvs_close(h);
    return err;
}

/* ---- List access ---------------------------------------------------------- */

const she_scene_t *local_scenes_list(size_t *out_count) {
    if (out_count) *out_count = SHE_SCENE_MAX;
    return s_scenes;
}

/* ---- Validation ----------------------------------------------------------- */

/* Channel legality against the live relay count. main.c sets it after the
 * profile is built (Step 5); until then every add is refused — better a clear
 * "not ready" than a scene that later writes a nonexistent channel. */
static bool channel_ok(uint8_t ch) {
    return s_relay_count > 0 && ch < s_relay_count;
}

void local_scenes_set_relay_count(uint8_t count) {
    s_relay_count = count;
}

/* ---- Mutations ------------------------------------------------------------ */

esp_err_t local_scene_add(const she_scene_t *scene, int *out_index) {
    if (scene == NULL) return ESP_ERR_INVALID_ARG;

    scenes_lock();
    if (!s_loaded) local_scenes_init();

    if (scene->action_count == 0 || scene->action_count > SHE_SCENE_MAX_ACTIONS) {
        ESP_LOGW(TAG, "scene_add: bad action_count %u", (unsigned)scene->action_count);
        scenes_unlock();
        return ESP_ERR_INVALID_ARG;
    }
    for (int i = 0; i < scene->action_count; i++) {
        if (!channel_ok(scene->actions[i].relay)) {
            ESP_LOGW(TAG, "scene_add: action %d relay %u out of range (board has %u)",
                     i, (unsigned)scene->actions[i].relay, (unsigned)s_relay_count);
            scenes_unlock();
            return ESP_ERR_INVALID_ARG;
        }
        /* Duplicate channels are a client bug, and on a 2-way-switch board they
         * are worse: the absolute-set logic derives ONE flip per mismatched
         * lamp from the PRE-relay-write sense, so two actions on the same light
         * channel double-flip it and the lamp ends on the OPPOSITE of the last
         * action's intent. Reject instead — one channel, one intent. */
        for (int j = 0; j < i; j++) {
            if (scene->actions[j].relay == scene->actions[i].relay) {
                ESP_LOGW(TAG, "scene_add: relay %u appears twice — rejected",
                         (unsigned)scene->actions[i].relay);
                scenes_unlock();
                return ESP_ERR_INVALID_ARG;
            }
        }
    }

    for (int i = 0; i < SHE_SCENE_MAX; i++) {
        if (!s_scenes[i].enabled) {
            s_scenes[i] = *scene;
            s_scenes[i].enabled = 1;
            s_scenes[i].reserved = 0;
            /* Name is copied as-is; force termination so no caller can make
             * printf/log walk off the end of the field. */
            s_scenes[i].name[SHE_SCENE_NAME_LEN - 1] = '\0';
            if (out_index) *out_index = i;
            esp_err_t err = local_scenes_save();
            ESP_LOGI(TAG, "scene_add: '%s' -> slot %d (%u actions) %s",
                     s_scenes[i].name, i, (unsigned)s_scenes[i].action_count,
                     esp_err_to_name(err));
            scenes_unlock();
            return err;
        }
    }
    ESP_LOGW(TAG, "Scene list full (%d max)", SHE_SCENE_MAX);
    scenes_unlock();
    return ESP_ERR_NO_MEM;
}

esp_err_t local_scene_remove(int index) {
    if (index < 0 || index >= SHE_SCENE_MAX) return ESP_ERR_INVALID_ARG;
    scenes_lock();
    if (!s_scenes[index].enabled) {
        scenes_unlock();
        return ESP_ERR_INVALID_STATE;
    }
    ESP_LOGI(TAG, "scene_remove: slot %d ('%s')", index, s_scenes[index].name);
    memset(&s_scenes[index], 0, sizeof(s_scenes[index]));
    esp_err_t err = local_scenes_save();
    scenes_unlock();
    return err;
}

esp_err_t local_scenes_clear_all(void) {
    scenes_lock();
    memset(s_scenes, 0, sizeof(s_scenes));
    esp_err_t err = local_scenes_save();
    scenes_unlock();
    return err;
}

/* ---- Execution ------------------------------------------------------------ */

/* Lamp-side sense for a channel, read fresh.
 *
 * input_monitor.c already owns the channel→sense mapping (lights are NOT
 * contiguous: relay ch 0-7 → ACIN1 pin 0-7, ch 16-23 → ACIN2 pin 0-7,
 * sockets 8-15 have no sense line) and updates g_ac_state[] inside
 * input_monitor_poll() — so after the fresh poll below,
 * input_monitor_ac_channel() is the authoritative read. Do NOT re-derive the
 * mapping here: an earlier draft did (`ACIN2[channel-8]`, which for ch 16-23
 * addresses pins 8-15 that a PCF8574 does not have → constant false) and it
 * silently broke absolute-set for Light 9-16 on the R24. */
#define sensed_ac_for_channel(ch) input_monitor_ac_channel(ch)

static bool have_ac_feedback(void) {
    return input_monitor_present(INPUT_CHIP_ACIN1) &&
           input_monitor_present(INPUT_CHIP_ACIN2);
}

int local_scene_apply(int index) {
    if (index < 0 || index >= SHE_SCENE_MAX) return -1;
    scenes_lock();
    she_scene_t *s = &s_scenes[index];
    if (!s->enabled || s->action_count == 0) {
        scenes_unlock();
        return -1;
    }

    /* Fresh feedback before deciding anything — a stale read would invert the
     * intent of an absolute write (same reasoning as
     * input_monitor_set_light_absolute). input_monitor_poll() also refreshes
     * g_ac_state[], which input_monitor_ac_channel() reads. */
    input_monitor_poll();

    const bool feedback = have_ac_feedback();
    uint32_t target = relay_get_all();   /* keep every channel NOT in the scene */
    uint8_t driven = 0;

    for (int i = 0; i < s->action_count; i++) {
        const uint8_t ch = s->actions[i].relay;
        const bool on = s->actions[i].on != 0;

        if (!channel_ok(ch)) {
            /* Stored on another SKU / older profile — skip THIS action, still
             * apply the rest. A scene must not die because one channel went
             * away; but it must also not silently write a phantom channel. */
            ESP_LOGW(TAG, "scene '%s': action %d channel %u not on this board — skipped",
                     s->name, i, (unsigned)ch);
            continue;
        }

        bool want = on;
        if (feedback && input_monitor_is_light_channel(ch)) {
            if (sensed_ac_for_channel(ch) == on) {
                continue;               /* lamp already in the target state */
            }
            /* sensed != on ⇒ ONE flip lands on `on`, whatever the wall switch */
            want = ((target >> ch) & 1u) == 0;
        }
        if (want) target |= (1u << ch); else target &= ~(1u << ch);
        driven++;
    }

    if (driven == 0) {
        ESP_LOGI(TAG, "scene '%s': nothing to drive (already applied?)", s->name);
        scenes_unlock();
        return 0;
    }

    /* ONE atomic write — a scene is a single user intent, not 24 of them. */
    relay_set_all(target);
    relay_save_state();                 /* survive a power cut mid-scene */
    ESP_LOGI(TAG, "scene '%s' applied: %u channel(s), mask=0x%06X%s",
             s->name, (unsigned)driven, (unsigned)target,
             feedback ? " (absolute via AC sense)" : "");
    scenes_unlock();
    return (int)driven;
}
