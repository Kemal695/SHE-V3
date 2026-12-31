/* =============================================================================
 * SHE V3 firmware — button_task.c
 * =============================================================================
 * V3-FIRMWARE §2.2 + §3.
 * ==========================================================================*/

#include "button_task.h"
#include "system_service.h"
#include "relay_driver.h"
#include "esp_log.h"
#include "driver/gpio.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"

static const char *TAG = "she_button";

/* GPIO 0 is the BOOT/flash strap on every ESP32 variant, not a user button.
 *
 * The production SHE boards (R4/R8/R16/R24) wire their user button to a
 * dedicated pin; GPIO0 is left as the strap so the device can always be put
 * into download mode. Enabling the factory-reset long press on GPIO0 makes a
 * board hold-to-flash wipe itself instead — which is exactly why the DevKit
 * build disables this task. The R24 SKU originally fell through to the #else
 * branch below and re-armed that hazard (devices are flashed here via manual
 * download mode: hold BOOT, tap EN), so it is now grouped with the DevKit.
 *
 * Production SKUs with a real button pin: define SHE_USER_BUTTON_GPIO and
 * replace BOOT_BUTTON_GPIO in the task below.
 */
/* ── BENCH TEST SWITCH ────────────────────────────────────────────────────────
 * Set to 1 to arm this task on builds where GPIO0 is the BOOT/flash strap
 * (ESP32-DevKit and SHE-R24). Needed to exercise BLE provisioning on the bench:
 * a 5 s hold fires SHE_CMD_FACTORY_RESET, which erases the `nvs` partition and
 * clears the fctry `provisioned` flag, so the next boot takes the BLE path.
 *
 * ⚠ WHILE THIS IS 1:
 *   - leaning on the BOOT button for 5 s WIPES the device, and
 *   - holding BOOT for more than 5 s while trying to enter download mode does
 *     the same (the app is not running then, but a slip while the app IS running
 *     is enough).
 * Set it back to 0 before shipping. */
/* GPIO0/strap builds: BOOT is NOT a service button in production. With
 * this at 1, a >=5 s BOOT hold on the RUNNING board factory-resets it
 * (NVS erased, provisioning cleared) — acceptable only on a bench that
 * has no other button wired. Real service buttons sit on non-strap GPIOs
 * and are unaffected by this switch.
 *
 * Kit P12 (SHE-V3.1): flipped 1 -> 0. A source flip does NOT disarm boards
 * already flashed — each stays armed until it runs a P12 image, so until
 * then: BOOT taps only, never a >=5 s hold while the firmware is running. */
#define SHE_BUTTON_ALLOW_ON_STRAP_BUILDS 0

/* The universal image (ADR-018) carries the same classic-ESP32 board profiles
 * (bench24 / A24 / …) whose user-button pin is unmeasured and whose GPIO0 is
 * the BOOT/flash strap. A >=5 s BOOT hold while the app runs factory-resets
 * the device — observed on the bench unit 2026-12-31, wiping Wi-Fi credentials
 * and the fctry provisioned flag. Grouped with the DevKit/R24 builds. */
#if defined(CONFIG_SHE_DEVKIT_ESP32) || defined(CONFIG_SHE_R24) || \
    defined(CONFIG_SHE_UNIVERSAL_IMAGE)
#  if !SHE_BUTTON_ALLOW_ON_STRAP_BUILDS
#    define SHE_BUTTON_TASK_DISABLED 1
#  endif
#endif

#define BOOT_BUTTON_GPIO    0    /* GPIO 0 = BOOT button on ESP32 dev kits */
#define LONG_PRESS_MS       5000
#define DEBOUNCE_MS         50    /* F10 fix: ignore sub-50ms glitches */

/* ── Short press: cycle all 24 relays ────────────────────────────────────────
 * OFF by default. This was a bench test, and it is actively harmful:
 *
 *  1. It fires on EVERY press shorter than 5 s — including the "hold BOOT, tap
 *     EN" that entering download mode requires. So every flash made all 24
 *     relays chatter, which reads as "the board is blinking".
 *  2. relay_set_all(0x00FFFFFF) energises 24 coils at once. That is far beyond
 *     what a USB port can supply, so the 5 V rail sags and the board can brown
 *     out mid-flash — which is the most likely cause of the board appearing
 *     dead ("silent serial, esptool will not sync") earlier the same day.
 *  3. On a real installation those relays switch mains loads.
 *
 * The long press (factory reset) stays — provisioning needs it. Set to 1 only
 * on a bench board with no load attached. */
#ifndef SHE_BUTTON_SHORT_PRESS_CYCLES_RELAYS
#define SHE_BUTTON_SHORT_PRESS_CYCLES_RELAYS  0
#endif

#ifndef SHE_BUTTON_TASK_DISABLED
static void button_task(void *arg) {
    bool last_level = true;   /* pulled high = not pressed */

    while (true) {
        bool level = gpio_get_level(BOOT_BUTTON_GPIO);

        if (last_level && !level) {
            /* F10 fix: debounce — re-sample after 50ms, ignore the edge if high */
            vTaskDelay(pdMS_TO_TICKS(DEBOUNCE_MS));
            if (gpio_get_level(BOOT_BUTTON_GPIO)) {
                last_level = true;
                continue;
            }
            /* Button pressed (debounced falling edge) */
            int press_duration = 0;
            while (!gpio_get_level(BOOT_BUTTON_GPIO)) {
                vTaskDelay(pdMS_TO_TICKS(100));
                press_duration += 100;
                if (press_duration >= LONG_PRESS_MS) {
                    /* Long press — factory reset */
                    ESP_LOGW(TAG, "Long press detected — FACTORY RESET");
                    system_service_execute(SHE_CMD_FACTORY_RESET, "button_long_press");
                    break;
                }
            }

            if (press_duration < LONG_PRESS_MS) {
#if SHE_BUTTON_SHORT_PRESS_CYCLES_RELAYS
                /* Short press — cycle relays (bench only, see the macro above) */
                ESP_LOGI(TAG, "Short press — cycling relays");
                /* Toggle all relays on then off.
                 * 0x00FFFFFF covers 24 channels (ADR-015); the old 0xFFFF would
                 * have left the third expander untouched on a 24-relay board. */
                relay_set_all(0x00FFFFFFu);
                vTaskDelay(pdMS_TO_TICKS(500));
                relay_set_all(0x00000000u);
#else
                /* Deliberately inert. A short press happens on every attempt to
                 * enter download mode, so it must not switch anything. */
                ESP_LOGI(TAG, "Short press ignored (relay cycling disabled)");
#endif
            }
        }
        last_level = level;
        vTaskDelay(pdMS_TO_TICKS(50));
    }
}
#endif /* !SHE_BUTTON_TASK_DISABLED */

bool button_task_available(void) {
#ifdef SHE_BUTTON_TASK_DISABLED
    return false;
#else
    return true;
#endif
}

esp_err_t button_task_start(void) {
#ifdef SHE_BUTTON_TASK_DISABLED
    /* On the ESP32-DevKit the only button wired up is GPIO0 — the BOOT/flash strap.
     * Using it as a user button is actively harmful:
     *   - holding it to enter download mode for flashing wipes the device
     *   - so does simply leaning on it for LONG_PRESS_MS (5 s)
     * because a long press fires SHE_CMD_FACTORY_RESET, which calls nvs_flash_erase().
     * That made the board impossible to reflash safely and kept resetting it in the field.
     *
     * Production hardware wires a dedicated button to a different GPIO; this task
     * remains enabled for those builds.
     */
    ESP_LOGW(TAG, "Button task DISABLED on this build — GPIO0 is the BOOT/flash strap, "
                  "not a user button (see button_task.c)");
    return ESP_OK;
#else
    /* Configure BOOT button as input */
    gpio_config_t io_conf = {
        .pin_bit_mask = (1ULL << BOOT_BUTTON_GPIO),
        .mode = GPIO_MODE_INPUT,
        .pull_up_en = GPIO_PULLUP_ENABLE,
        .pull_down_en = GPIO_PULLDOWN_DISABLE,
        .intr_type = GPIO_INTR_DISABLE,
    };
    gpio_config(&io_conf);

    BaseType_t ret = xTaskCreatePinnedToCore(
        button_task, "button_task", 2048, NULL, 2, NULL, 0);
    if (ret != pdPASS) {
        ESP_LOGE(TAG, "Failed to create button_task");
        return ESP_FAIL;
    }
    ESP_LOGI(TAG, "Button task started (priority 2, 2048 stack, core 0)");
#if (defined(CONFIG_SHE_DEVKIT_ESP32) || defined(CONFIG_SHE_R24) || \
     defined(CONFIG_SHE_UNIVERSAL_IMAGE)) && SHE_BUTTON_ALLOW_ON_STRAP_BUILDS
    ESP_LOGW(TAG, "  ⚠ BENCH OVERRIDE: GPIO0 is the BOOT/flash strap on this SKU — a 5 s "
                  "hold FACTORY-RESETS the device. Set SHE_BUTTON_ALLOW_ON_STRAP_BUILDS "
                  "back to 0 before shipping (button_task.c).");
#endif
    return ESP_OK;
#endif
}
