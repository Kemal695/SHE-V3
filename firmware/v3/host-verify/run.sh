#!/usr/bin/env bash
# Wave-13 host verification: re-runs both checks against the CURRENT files
# in a SHE-V3 checkout. Usage: ./run.sh /path/to/SHE-V3
set -euo pipefail

REPO="${1:?usage: run.sh /path/to/SHE-V3}"
FW="$REPO/firmware/v3/main"
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"

echo "== 1. FW-04: parser battery against real cJSON =="
# Pinned to the v1.7.18 release tag (not master) so CI runs are reproducible;
# bump deliberately and re-run the 44-case battery before merging the bump.
curl -fsSL --max-time 60 -o cJSON.h https://raw.githubusercontent.com/DaveGamble/cJSON/v1.7.18/cJSON.h
curl -fsSL --max-time 60 -o cJSON.c https://raw.githubusercontent.com/DaveGamble/cJSON/v1.7.18/cJSON.c

# Extract the parser block VERBATIM from the current ota_handler.c
sed -n '/^\/\* ---- Parse OTA URL JSON payload/,/^\/\* ---- Anti-rollback check/p' \
    "$FW/ota_handler.c" | head -n -1 > parser_extracted.inc
grep -q 'json_string_field' parser_extracted.inc || {
    echo "FATAL: parser extraction matched nothing — ota_handler.c changed shape?"; exit 1; }

cp "$HERE/test_fw04.c" .
cat > esp_err.h <<'EOF'
#ifndef STUB_ESP_ERR_H
#define STUB_ESP_ERR_H
#include <stdint.h>
typedef int esp_err_t;
#define ESP_OK 0
#define ESP_FAIL -1
#define ESP_ERR_NO_MEM 0x101
#define ESP_ERR_INVALID_ARG 0x102
#define ESP_ERR_INVALID_STATE 0x103
#define ESP_ERR_NOT_FOUND 0x105
#endif
EOF
gcc -O1 -std=gnu17 -Wall -Wextra -Wno-unused-parameter -I. -o test_fw04 test_fw04.c cJSON.c
./test_fw04

echo "== 2. FW-08: syntax check against the REAL IDF v5.1.4 headers =="
curl -fsSL --max-time 60 -o esp_tls.h      https://raw.githubusercontent.com/espressif/esp-idf/v5.1.4/components/esp-tls/esp_tls.h
curl -fsSL --max-time 60 -o esp_tls_errors.h https://raw.githubusercontent.com/espressif/esp-idf/v5.1.4/components/esp-tls/esp_tls_errors.h
test -s esp_tls.h || { echo "FATAL: esp_tls.h fetch failed"; exit 1; }

mkdir -p mbedtls freertos lwip
cat > sdkconfig.h <<'EOF'
#pragma once
EOF
for f in mbedtls/ssl.h mbedtls/ssl_ticket.h mbedtls/entropy.h mbedtls/ctr_drbg.h; do echo '#pragma once' > "$f"; done
cat > freertos/FreeRTOS.h <<'EOF'
#ifndef STUB_FREERTOS_H
#define STUB_FREERTOS_H
#include <stdint.h>
typedef uint32_t TickType_t;
typedef int32_t BaseType_t;
typedef uint32_t UBaseType_t;
#define pdTRUE  1
#define pdPASS  1
#define pdMS_TO_TICKS(ms) ((TickType_t)(ms))
#endif
EOF
cat > freertos/task.h <<'EOF'
#ifndef STUB_FREERTOS_TASK_H
#define STUB_FREERTOS_TASK_H
#include "freertos/FreeRTOS.h"
typedef void *TaskHandle_t;
typedef uint32_t StackType_t;
typedef enum { eNoAction = 0, eSetBits, eIncrement, eSetValueWithOverwrite, eSetValueWithoutOverwrite } eNotifyAction;
BaseType_t xTaskCreate(void (*fn)(void*), const char *name, uint32_t stack, void *arg, UBaseType_t prio, TaskHandle_t *out);
TaskHandle_t xTaskGetCurrentTaskHandle(void);
BaseType_t xTaskNotify(TaskHandle_t t, uint32_t value, eNotifyAction action);
BaseType_t xTaskNotifyWait(uint32_t a, uint32_t b, uint32_t *out, TickType_t to);
void vTaskDelete(TaskHandle_t t);
#endif
EOF
cat > lwip/sockets.h <<'EOF'
#ifndef STUB_LWIP_SOCKETS_H
#define STUB_LWIP_SOCKETS_H
#include <sys/socket.h>
#include <sys/select.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <unistd.h>
#include <fcntl.h>
#endif
EOF
echo '#pragma once
#include "lwip/sockets.h"' > lwip/inet.h
# format-string-checked so the host check catches %u/size_t drift like IDF would
cat > esp_log.h <<'EOF'
#ifndef STUB_ESP_LOG_H
#define STUB_ESP_LOG_H
#include <stdio.h>
static inline void __esp_logf(const char *tag, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
static inline void __esp_logf(const char *tag, const char *fmt, ...) { (void)tag; (void)fmt; }
#define ESP_LOGE(tag, fmt, ...) __esp_logf(tag, fmt, ##__VA_ARGS__)
#define ESP_LOGW(tag, fmt, ...) __esp_logf(tag, fmt, ##__VA_ARGS__)
#define ESP_LOGI(tag, fmt, ...) __esp_logf(tag, fmt, ##__VA_ARGS__)
#endif
EOF
cat > esp_heap_caps.h <<'EOF'
#ifndef STUB_ESP_HEAP_CAPS_H
#define STUB_ESP_HEAP_CAPS_H
#include <stdint.h>
#include <stddef.h>
#define MALLOC_CAP_8BIT 1
static inline size_t heap_caps_get_free_size(int caps) { (void)caps; return 0; }
static inline size_t heap_caps_get_largest_free_block(int caps) { (void)caps; return 0; }
#endif
EOF
cp "$HERE/stub_esp_netif.h" esp_netif.h

gcc -fsyntax-only -std=gnu17 -Wall -Wextra -Werror=implicit-function-declaration -Wno-unused-parameter -I. "$FW/net_discovery.c"
gcc -fsyntax-only -std=gnu99  -Wall -Wextra -Werror=implicit-function-declaration -Wno-unused-parameter -I. "$FW/net_discovery.c"
echo "net_discovery.c: REAL-IDF-header syntax check clean (gnu17 + gnu99)"

echo "== 3. wiring: she_mqtt.c gate construction vs real net_discovery.h =="
cp "$FW/net_discovery.h" .
cp "$HERE/test_wiring.c" .
gcc -fsyntax-only -std=gnu17 -Wall -Wextra -I. test_wiring.c
echo "wiring: compiles clean against real net_discovery.h"

echo "== 4. FW-07: per-source auth-backoff battery (module compiled VERBATIM) =="
# The module must stay pure C99 (no ESP includes) — that is what makes this
# host harness possible; see the header of firmware/v3/main/auth_backoff.c.
cp "$FW/auth_backoff.c" "$FW/auth_backoff.h" .
gcc -O1 -std=gnu99 -Wall -Wextra -Werror -I. -o test_backoff "$HERE/test_backoff.c" auth_backoff.c
./test_backoff
