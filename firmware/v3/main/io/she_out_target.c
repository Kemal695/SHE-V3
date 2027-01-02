/* =============================================================================
 * SHE V3 firmware — io/she_out_target.c
 * =============================================================================
 * Target glue for Step 5g / M5. Binds she_out.c's I/O vtable to the profile
 * relay layer and the generic input expander poll, reads the saved relay
 * mask from NVS, and runs the 10 ms she_input_scan task (priority 2, 2048 B
 * stack, §6/§7 task table). All multi-KB state lives in static storage.
 * ==========================================================================*/

#include "io/she_out_target.h"

#include <string.h>

#include "config/she_config.h"
#include "settings/she_settings.h"
#include "relay_driver.h"
#include "relay_profile.h"
#include "nvs_keys.h"

#include "esp_log.h"
#include "esp_timer.h"
#include "nvs.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"

static const char *TAG = "she_out";

#ifndef SHE_INPUT_SCAN_MS
#define SHE_INPUT_SCAN_MS 10u
#endif

static she_out_t S_OUT;
static bool      S_BOOTED;
static bool      S_RUNNING;
static volatile bool S_CFG_PENDING;   /* live switch-config re-apply requested */
static bool      S_LINES[SHE_OUT_IN_MAX];
static const she_board_desc_t *S_BOARD;

/* Writer-convergence hook (M6): every she_out_apply/adopt_cmd fires this so
 * the device param store (local_ctrl's g_node) mirrors the change — web page,
 * mobile app, wall switches, delays and interlock all stay in step. */
static void (*S_CHANGE_CB)(uint8_t ch, bool on, she_out_source_t src);

void she_out_target_set_change_cb(void (*cb)(uint8_t ch, bool on,
                                             she_out_source_t src))
{
    S_CHANGE_CB = cb;
}

static int64_t target_now_ms(void *ctx)
{
    (void)ctx;
    return (int64_t)(esp_timer_get_time() / 1000ULL);
}

static int target_write_relay(void *ctx, uint8_t ch, bool on)
{
    (void)ctx;
    return (int)relay_set(ch, on);
}

static bool target_read_relay(void *ctx, uint8_t ch)
{
    (void)ctx;
    return relay_get(ch);
}

static bool target_read_input(void *ctx, uint8_t line)
{
    (void)ctx;
    return (line < SHE_OUT_IN_MAX) ? S_LINES[line] : false;
}

static void target_sync_obs(void *ctx, uint8_t ch, bool on)
{
    (void)ctx;
    relay_profile_sync(ch, on);
}

static void target_save_state(void *ctx, uint32_t mask)
{
    (void)ctx;
    (void)mask;
    /* relay_save_state() persists relay_get_all() (the profile shadow), which
     * relay_set() / relay_profile_sync() already keep aligned with she_out's
     * cmd. Called once per apply, after interlock fan-out and observations. */
    relay_save_state();
}

static void target_on_change(void *ctx, uint8_t ch, she_out_source_t src)
{
    (void)ctx;
    /* The profile shadow is already aligned with cmd at this point (write_one
     * ran io.write_relay first; adopt_cmd callers pass the post-write shadow),
     * so relay_get() is the state to mirror into the param store. */
    if (S_CHANGE_CB) S_CHANGE_CB(ch, relay_get(ch), src);
}

static uint32_t read_saved_mask(void)
{
    nvs_handle_t h;
    if (nvs_open(SHE_NVS_NAMESPACE, NVS_READONLY, &h) != ESP_OK) return 0;
    uint32_t state = 0;
    esp_err_t err = nvs_get_u32(h, SHE_NVS_KEY_RELAY_STATE, &state);
    nvs_close(h);
    return (err == ESP_OK) ? state : 0;
}

static void input_scan_task(void *arg)
{
    (void)arg;
    const TickType_t period = pdMS_TO_TICKS(SHE_INPUT_SCAN_MS);
    while (true) {
        vTaskDelay(period);
        /* Live switch-config re-apply (config import): runs here, in the scan
         * task's own context, so she_out_apply_config() never races
         * she_out_scan() over the per-line state machines. */
        if (S_CFG_PENDING) {
            S_CFG_PENDING = false;
            const she_cfg_t *cfg = she_config_get();
            if (cfg) she_out_apply_config(&S_OUT, S_BOARD, cfg);
        }
        relay_profile_poll_inputs(S_BOARD, S_LINES, SHE_OUT_IN_MAX);
        she_out_scan(&S_OUT);
        she_out_tick(&S_OUT, SHE_INPUT_SCAN_MS);
    }
}

void she_out_target_boot(const she_board_desc_t *board)
{
    if (!board) return;
    S_BOARD = board;
    memset(&S_OUT, 0, sizeof(S_OUT));
    memset(S_LINES, 0, sizeof(S_LINES));

    she_out_io_t io = {
        .write_relay = target_write_relay,
        .read_relay  = target_read_relay,
        .read_input  = target_read_input,
        .now_ms      = target_now_ms,
        .sync_obs    = target_sync_obs,
        .on_change   = target_on_change,
        .save_state  = target_save_state,
        .ctx         = NULL,
    };
    she_out_init(&S_OUT, board, she_config_get(), she_settings_get(), &io);
    relay_profile_poll_inputs(board, S_LINES, SHE_OUT_IN_MAX);

    /* §4.10: the restore replay runs after the function-config load and the
     * settings load, with the cold-boot all-off write still first (Step 3a). */
    uint32_t saved = read_saved_mask();
    ESP_LOGI(TAG, "Step 5j: replaying saved relay mask 0x%06lX (%u relays, %u lines)",
             (unsigned long)saved, (unsigned)S_OUT.relay_count,
             (unsigned)S_OUT.line_n);
    she_out_boot(&S_OUT, saved);
    relay_save_state();
    S_BOOTED = true;

    if (S_OUT.line_n > 0) {
        BaseType_t ok = xTaskCreate(input_scan_task, "she_input_scan", 2048,
                                    NULL, 2, NULL);
        if (ok == pdPASS) {
            S_RUNNING = true;
            ESP_LOGI(TAG, "Step 5j: she_input_scan started (%u ms, %u lines)",
                     (unsigned)SHE_INPUT_SCAN_MS, (unsigned)S_OUT.line_n);
        } else {
            ESP_LOGE(TAG, "Step 5j: she_input_scan task creation FAILED");
        }
    } else {
        ESP_LOGW(TAG, "Step 5j: no input lines — she_input_scan not started");
    }
}

she_out_t *she_out_target_get(void)
{
    return S_BOOTED ? &S_OUT : NULL;
}

bool she_out_target_running(void)
{
    return S_RUNNING;
}

void she_out_target_refresh(void)
{
    if (S_BOOTED) she_out_reload(&S_OUT, she_settings_get());
}

void she_out_target_config_changed(void)
{
    if (S_BOOTED) S_CFG_PENDING = true;
}
