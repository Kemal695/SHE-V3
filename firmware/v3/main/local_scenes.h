// =============================================================================
// SHE V3 firmware — Device-local scenes (offline one-tap groups)
// =============================================================================
// WHY THIS EXISTS
// ---------------
// Scenes ("Movie Night" = these 4 lights off, socket on) currently live ONLY in
// the cloud: `SceneService.activate()` publishes MQTT from the backend, so when
// the internet is down a scene button does nothing at all — exactly the moment
// an Ethiopian household needs it, and exactly what R4 (offline scenes) demands.
//
// This module puts a BOUNDED set of scenes on the board itself:
//   * stored in NVS (survives power cuts, which are as common as outages here)
//   * applied LOCALLY: no MQTT, no cloud, no phone even — scenes are also
//     reachable over MQTT (`scene_apply`) and over the LAN HTTP API so the app
//     can run one when offline.
//   * applied ATOMICALLY: one relay_set_all() write, so a scene never leaves
//     half a room switched (the same rule group_set follows).
//
// RELATION TO CLOUD SCENES
// ------------------------
// Cloud scenes (node_devices UUID + param) stay authoritative for anything the
// user names in the app. Device-local scenes are the OFFLINE SUBSET the board
// can execute alone. The mobile app pushes a cloud scene down as a device-local
// scene (over LAN when offline, over MQTT when online) so the same button works
// both ways; the board reports its stored scenes on `she/.../scenes` and the
// backend mirrors them in `device_local_store` (visibility + R5 sync).
//
// WHY NOT device_name → channel LOOKUP AT APPLY TIME
// --------------------------------------------------
// The store holds RELAY CHANNELS, not names. Names are a cloud concept (the
// board's own names are fixed per SKU anyway); resolving at apply time would
// mean a scene silently breaking whenever the profile changes. A channel is
// what the hardware understands — store the address, validate it at apply time
// against the live relay count, and refuse the scene otherwise.
// =============================================================================

#ifndef SHE_LOCAL_SCENES_H
#define SHE_LOCAL_SCENES_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "esp_err.h"

#ifdef __cplusplus
extern "C" {
#endif

/* ---- Limits ---------------------------------------------------------------
 *
 * 8 scenes x 24 actions x 2 B + 17 B header ≈ 400 B blob — trivial for NVS.
 * A scene with more actions than the board has relays is pointless, and an
 * unbounded list would let a client fill NVS one scene at a time. */
#define SHE_SCENE_MAX            8
#define SHE_SCENE_MAX_ACTIONS    24
#define SHE_SCENE_NAME_LEN       16   /* NUL-terminated in-struct */

typedef struct {
    uint8_t relay;   /* relay channel index — validated against relay_count */
    uint8_t on;      /* 1 = energize, 0 = de-energize */
} she_scene_action_t;

typedef struct {
    uint8_t  enabled;                              /* 0 = free slot */
    char     name[SHE_SCENE_NAME_LEN];             /* short label, e.g. "Movie" */
    uint8_t  action_count;
    uint8_t  reserved;                             /* 4-byte align for the NVS blob */
    she_scene_action_t actions[SHE_SCENE_MAX_ACTIONS];
} she_scene_t;

/* ---- Lifecycle ------------------------------------------------------------ */

/* Load scenes from NVS. Missing/corrupt blob = empty list (first boot is not an
 * error). Safe before Wi-Fi. */
esp_err_t local_scenes_init(void);

/* Persist the in-memory list to NVS. */
esp_err_t local_scenes_save(void);

/* ---- List access ---------------------------------------------------------- */

/* The internal array (length SHE_SCENE_MAX). Free slots have enabled == 0. */
const she_scene_t *local_scenes_list(size_t *out_count);

/* Tell the store how many relay channels THIS board actually has (main.c,
 * after the profile is built). Adds and applies validate channels against it. */
void local_scenes_set_relay_count(uint8_t count);

/* ---- Mutations (each one persists) ---------------------------------------- */

/* Insert into the first free slot. `out_index` may be NULL.
 * ESP_ERR_NO_MEM when full; ESP_ERR_INVALID_ARG on a bad action channel or an
 * empty action list — a scene that switches nothing is a stuck button. */
esp_err_t local_scene_add(const she_scene_t *scene, int *out_index);

/* Clear one slot. */
esp_err_t local_scene_remove(int index);

/* Clear all slots (factory reset path). */
esp_err_t local_scenes_clear_all(void);

/* ---- Execution ------------------------------------------------------------ */

/* Apply scene at `index` NOW, locally.
 *
 * Semantics per action:
 *   - Socket channels (no AC sense): set the relay to `on`.
 *   - Light channels on boards WITH AC feedback: ABSOLUTE set — the 2-way wall
 *     switch can invert a relay write, so the target mask is derived from the
 *     lamp-side sense exactly like input_monitor_set_group_absolute() does
 *     (a lamp that already reads `on` is left alone; otherwise ONE flip lands
 *     it on `on` regardless of the wall switch position).
 *   - Boards without feedback: plain set (same fallback as the group code).
 *
 * The whole scene lands in ONE relay_set_all() — atomic, like group_set.
 * Returns the number of channels actually driven, or -1 on a bad/empty slot. */
int local_scene_apply(int index);

#ifdef __cplusplus
}
#endif

#endif /* SHE_LOCAL_SCENES_H */
