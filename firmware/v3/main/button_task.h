/* =============================================================================
 * SHE V3 firmware — button_task.h
 * =============================================================================
 * BOOT button handler. V3-FIRMWARE §2.2 + §3 (button_task: priority 2, 2048 stack).
 * Short press = cycle relays. Long press (5s) = factory reset.
 * ==========================================================================*/

#ifndef SHE_BUTTON_TASK_H
#define SHE_BUTTON_TASK_H

#include "esp_err.h"
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

esp_err_t button_task_start(void);

/** True when this build actually runs the button task (GPIO0 is a real service
 * button). False on strap-pin builds (DevKit, R24, universal image), where a
 * 5 s BOOT hold must NOT be advertised as factory reset. */
bool button_task_available(void);

#ifdef __cplusplus
}
#endif

#endif /* SHE_BUTTON_TASK_H */
