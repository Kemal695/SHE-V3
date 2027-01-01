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

echo "== 5. FW-01: on-chip keygen policy battery (block extracted VERBATIM) =="
# factory_keygen.c carries a pure-C99 policy block between two marker comments
# (MAC/CN normalization, slot state machine, PEM acceptance policy, command
# parsing). Extract it VERBATIM and run the battery in test_fw01.c — same
# pattern as the FW-04 parser extraction above.
sed -n '/^\/\* === FW-01 POLICY BLOCK BEGIN/,/^\/\* === FW-01 POLICY BLOCK END/p' \
    "$FW/factory_keygen.c" > fw01_policy.inc
grep -q 'fk_normalize_mac' fw01_policy.inc || {
    echo "FATAL: FW-01 policy extraction matched nothing — factory_keygen.c changed shape?"; exit 1; }
cp "$HERE/test_fw01.c" .
gcc -O1 -std=gnu99 -Wall -Wextra -Werror -I. -o test_fw01 test_fw01.c
./test_fw01

echo "== 5b. FW-01: factory_keygen.c vs the REAL mbedtls headers the local IDF 5.1.4 build uses =="
# IMPORTANT: the local IDF install bundles mbedtls 3.5.2 (build_info.h
# MBEDTLS_VERSION 3.5.2), NOT upstream v5.1.4's mbedtls 2.28.8 — the Espressif
# offline installer shipped a newer components/mbedtls revision. The real
# xtensa build is authoritative: it REJECTED the 2.28-era calls at -Werror
# (mbedtls_pk_parse_key and mbedtls_pk_check_pair take RNG args in 3.x). This
# gate therefore fetches v3.5.2 upstream headers so the firmware compiles with
# the SAME signatures the board build compiles with. If the local IDF
# framework is ever re-installed with 2.28, flip this back — the gate will
# fail loudly either way, which is its job.
mkdir -p fw01/mbedtls fw01/psa fw01/freertos fw01/driver
# Fetch mbedtls 3.5.2 as ONE tarball - no per-file API calls (they 403 on
# shared CI runner IPs once the unauthenticated 60/hr quota is gone).
curl -fsSL --max-time 300 -o fw01/mbedtls.tar.gz "https://github.com/Mbed-TLS/mbedtls/archive/refs/tags/v3.5.2.tar.gz" || { echo "FATAL: mbedtls tarball fetch failed"; exit 1; }
# Archive layout: mbedtls-3.5.2/include/{mbedtls,psa}/*.h - strip the first
# two components so fw01/mbedtls/*.h and fw01/psa/*.h land directly.
tar -xzf fw01/mbedtls.tar.gz -C fw01 --strip-components=2 mbedtls-3.5.2/include/mbedtls mbedtls-3.5.2/include/psa || { echo "FATAL: mbedtls header extraction failed"; exit 1; }
rm -f fw01/mbedtls.tar.gz
test -s fw01/mbedtls/pk.h || { echo "FATAL: pk.h missing after extraction"; exit 1; }
# Config: the UPSTREAM 3.5.2 DEFAULT config (3.x renamed config.h ->
# mbedtls_config.h; a hand-written 2.28-shaped one trips check_config). The
# real sdkconfig enables a similar broad set; the default is the closest
# proxy without an sdkconfig.h. (Included in the tarball.)
test -s fw01/mbedtls/mbedtls_config.h || { echo "FATAL: default config missing"; exit 1; }
# ESP-side stubs (signatures from ESP-IDF v5.1.4 — same sources section 2
# fetches; factory_keygen.c needs the console + NVS surface).
cat > fw01/esp_err.h <<'EOF'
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
const char *esp_err_to_name(esp_err_t code);
#endif
EOF
cat > fw01/esp_log.h <<'EOF'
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
cat > fw01/nvs.h <<'EOF'
#ifndef STUB_NVS_H
#define STUB_NVS_H
#include <stdint.h>
#include <stddef.h>
#include "esp_err.h"
typedef uint32_t nvs_handle_t;
typedef enum { NVS_READONLY, NVS_READWRITE } nvs_open_mode_t;
esp_err_t nvs_open_from_partition(const char *part_name, const char *ns, nvs_open_mode_t mode, nvs_handle_t *out);
esp_err_t nvs_get_str(nvs_handle_t h, const char *key, char *out, size_t *length);
esp_err_t nvs_set_str(nvs_handle_t h, const char *key, const char *value);
esp_err_t nvs_commit(nvs_handle_t h);
void nvs_close(nvs_handle_t h);
#endif
EOF
cat > fw01/nvs_flash.h <<'EOF'
#ifndef STUB_NVS_FLASH_H
#define STUB_NVS_FLASH_H
#include "esp_err.h"
esp_err_t nvs_flash_init_partition(const char *label);
#endif
EOF
cat > fw01/esp_mac.h <<'EOF'
#ifndef STUB_ESP_MAC_H
#define STUB_ESP_MAC_H
#include <stdint.h>
#include "esp_err.h"
typedef enum { ESP_MAC_WIFI_STA = 0, ESP_MAC_EFUSE } esp_mac_type_t;
esp_err_t esp_read_mac(uint8_t *mac, esp_mac_type_t type);
#endif
EOF
cat > fw01/freertos/FreeRTOS.h <<'EOF'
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
cat > fw01/freertos/task.h <<'EOF'
#ifndef STUB_FREERTOS_TASK_H
#define STUB_FREERTOS_TASK_H
#include "freertos/FreeRTOS.h"
typedef void *TaskHandle_t;
typedef uint32_t StackType_t;
BaseType_t xTaskCreate(void (*fn)(void*), const char *name, uint32_t stack, void *arg, UBaseType_t prio, TaskHandle_t *out);
void vTaskDelay(TickType_t ticks);
void vTaskDelete(TaskHandle_t t);
#endif
EOF
cat > fw01/freertos/queue.h <<'EOF'
#ifndef STUB_FREERTOS_QUEUE_H
#define STUB_FREERTOS_QUEUE_H
typedef void *QueueHandle_t;
#endif
EOF
cat > fw01/driver/uart.h <<'EOF'
#ifndef STUB_DRIVER_UART_H
#define STUB_DRIVER_UART_H
#include "esp_err.h"
#include "freertos/queue.h"
/* Signature-faithful to the real ESP-IDF v5.1.4 components/driver/uart/
 * include/driver/uart.h (uart_port_t enum + uart_driver_install). */
typedef enum { UART_NUM_0 = 0, UART_NUM_1, UART_NUM_2, UART_NUM_MAX } uart_port_t;
esp_err_t uart_driver_install(uart_port_t uart_num, int rx_buffer_size, int tx_buffer_size, int queue_size, QueueHandle_t *uart_queue, int intr_alloc_flags);
#endif
EOF
cat > fw01/esp_vfs_dev.h <<'EOF'
#ifndef STUB_ESP_VFS_DEV_H
#define STUB_ESP_VFS_DEV_H
/* Signature-faithful to the real ESP-IDF v5.1.4 components/vfs/include/
 * esp_vfs_dev.h (console UART VFS redirect). */
void esp_vfs_dev_uart_use_driver(int uart_num);
void esp_vfs_dev_uart_use_nonblocking(int uart_num);
#endif
EOF
gcc -fsyntax-only -std=gnu17 -Wall -Wextra -Werror=implicit-function-declaration -Wno-unused-parameter \
    -DCONFIG_SHE_FIRMWARE_VERSION='"3.0.1"' -I fw01 -I "$FW" "$FW/factory_keygen.c"
gcc -fsyntax-only -std=gnu99  -Wall -Wextra -Werror=implicit-function-declaration -Wno-unused-parameter \
    -DCONFIG_SHE_FIRMWARE_VERSION='"3.0.1"' -I fw01 -I "$FW" "$FW/factory_keygen.c"
echo "factory_keygen.c: REAL-mbedtls-3.5.2 (the headers the local IDF 5.1.4 build uses) syntax check clean (gnu17 + gnu99)"

echo "== 6. FW-07 dual-stack peer key (production function extracted VERBATIM) =="
# local_ctrl.c's sockaddr_key() is extracted verbatim and compiled against
# the host's POSIX socket structs. This specifically guards the bug the
# device bench found: lwIP reported IPv4 peers as ::ffff:a.b.c.d, and the
# old AF_INET-only helper returned 0 (the untracked key) for every request.
sed -n '/^\/\* lwIP is built dual-stack here/,/^static uint32_t req_src_ip/{/^static uint32_t req_src_ip/!p}' \
    "$FW/local_ctrl.c" > peer_key_extracted.inc
grep -q 'v4_mapped_prefix' peer_key_extracted.inc || {
    echo "FATAL: sockaddr_key extraction matched nothing — local_ctrl.c changed shape?"; exit 1; }
cp "$HERE/test_peer_key.c" .
gcc -O1 -std=gnu17 -Wall -Wextra -Werror -I. -o test_peer_key test_peer_key.c
./test_peer_key

echo "== 7. FW-03: one status + one config publish on MQTT connect =="
# A duplicate config publish was added in 97202ed. On the R24 profile the
# second ~8 KB cJSON payload dropped free heap from ~21 KB to 412 bytes and
# broke OTA health checks. Extract the real connect block and count calls.
sed -n '/case MQTT_EVENT_CONNECTED:/,/case MQTT_EVENT_DISCONNECTED:/p' \
    "$FW/she_mqtt.c" > mqtt_connect_extracted.inc
grep -q 'MQTT_EVENT_CONNECTED' mqtt_connect_extracted.inc || {
    echo "FATAL: MQTT_EVENT_CONNECTED extraction matched nothing"; exit 1; }
status_calls=$(grep -c 'mqtt_publish_status(true)' mqtt_connect_extracted.inc || true)
config_calls=$(grep -c 'mqtt_publish_config(g_node)' mqtt_connect_extracted.inc || true)
if [ "$status_calls" -ne 1 ] || [ "$config_calls" -ne 1 ]; then
    echo "FATAL: expected 1 status + 1 config publish on connect, got " \
         "$status_calls status + $config_calls config"
    exit 1
fi
echo "MQTT connect block: 1 status + 1 config publish"

echo "== 8. ADR-018: board table, resolver, exact-set probe, wall-switch, MAX31855 decode =="
# Pure-C batteries on the REAL shipped profile objects. No ESP-IDF needed:
# the board descriptor, resolver and probe are dependency-free by design, and
# the wall-switch state machine is the same source the image compiles.
gcc -O1 -std=gnu17 -Wall -Wextra -Werror -I"$FW" -I"$FW/board" \
    -DSHE_BOARD_INCLUDE_DEVKIT=1 \
    -o test_board_desc "$HERE/test_board_desc.c" \
    "$FW"/board/board_bench24.c "$FW"/board/board_a24.c \
    "$FW"/board/board_a16s.c "$FW"/board/board_kc868a8.c \
    "$FW"/board/board_devkit.c "$FW"/board/board_registry.c
./test_board_desc

gcc -O1 -std=gnu17 -Wall -Wextra -Werror -I"$FW" -I"$FW/board" \
    -DSHE_BOARD_INCLUDE_DEVKIT=1 \
    -o test_profile_table "$HERE/test_profile_table.c" \
    "$FW"/board/board_bench24.c "$FW"/board/board_a24.c \
    "$FW"/board/board_a16s.c "$FW"/board/board_kc868a8.c \
    "$FW"/board/board_devkit.c "$FW"/board/board_registry.c
./test_profile_table

gcc -O1 -std=gnu17 -Wall -Wextra -Werror -I"$FW" \
    -o test_switch_modes "$HERE/test_switch_modes.c" "$FW"/switch_state.c
./test_switch_modes

gcc -O1 -std=gnu17 -Wall -Wextra -Werror -I"$FW" \
    -o test_max31855_decode "$HERE/test_max31855_decode.c" "$FW"/max31855_decode.c -lm
./test_max31855_decode
echo "== 8b. §5.7: function-config store battery (loader, LKG ladder, import) =="
# The §5.7 config module is pure C with a vtable storage backend — the same
# source the image compiles — so the battery drives the REAL validation /
# last-known-good / atomic-commit paths with a fake NVS. The second pass
# compiles -O2 -funsigned-char: xtensa's char is unsigned, and that ABI
# difference is where a whole warning class lives.
gcc -O1 -std=gnu17 -Wall -Wextra -Werror -I"$FW" -I"$FW/board" -I"$FW/config" \
    -DSHE_BOARD_INCLUDE_DEVKIT=1 \
    -o test_func_config "$HERE/test_func_config.c" \
    "$FW"/config/she_config.c \
    "$FW"/board/board_bench24.c "$FW"/board/board_a24.c \
    "$FW"/board/board_a16s.c "$FW"/board/board_kc868a8.c \
    "$FW"/board/board_devkit.c "$FW"/board/board_registry.c
./test_func_config
gcc -O2 -std=gnu17 -Wall -Wextra -Werror -funsigned-char \
    -I"$FW" -I"$FW/board" -I"$FW/config" -DSHE_BOARD_INCLUDE_DEVKIT=1 \
    -o test_func_config_u8 "$HERE/test_func_config.c" \
    "$FW"/config/she_config.c \
    "$FW"/board/board_bench24.c "$FW"/board/board_a24.c \
    "$FW"/board/board_a16s.c "$FW"/board/board_kc868a8.c \
    "$FW"/board/board_devkit.c "$FW"/board/board_registry.c
./test_func_config_u8
echo "== 8c. §5.7 memory shape: config-module stack-frame ceiling =="
# The class the target review caught (P0): multi-KB stack frames in the config
# module crash the board at boot (main task 3,584 B) and at import (httpd
# worker 4,096 B) — the host battery and a compile-only CI gate cannot see
# it. The module's working sets live on the heap now; this gate fails the
# battery if any single function frame regresses past 1,500 B (host-ABI
# proxy — xtensa adds per-call window overhead, so the target-side
# -fstack-usage run stays the arbiter; the multi-KB class is caught here).
gcc -O2 -std=gnu17 -I"$FW" -I"$FW/board" -I"$FW/config" \
    -DSHE_BOARD_INCLUDE_DEVKIT=1 -fstack-usage \
    -c "$FW"/config/she_config.c -o she_config_frames.o
awk '$2+0 > 1500 { print "FAIL: " $1 " frame " $2 " B exceeds the 1500 B ceiling";
                   bad=1 }
     $2+0 > max { max = $2+0 }
     END { printf "  max frame %d B (ceiling 1500)\n", max; exit bad }' \
    she_config_frames.su || exit 1
echo "== 9. KinCony-parity M4: auth/session + settings stores battery =="
# The M4 modules are pure C behind NVS/crypto vtables — the same source the
# image compiles — so the battery drives the REAL login / must_change /
# throttle / session-cap / poll-budget paths and the full settings contract
# (defaults per profile, PUT validation, masked view, all-or-nothing
# import, keep-on-masked secrets) against a reference crypto. The PBKDF2
# vector is generated by python hashlib and cross-checks the module's own
# derivation loop, and the SHA-256 self-vectors are the FIPS ones.
PBKDF2_HEX="$(python3 -c 'import hashlib;print(hashlib.pbkdf2_hmac("sha256",b"password",b"salt",1).hex())')"
gcc -O1 -std=gnu17 -Wall -Wextra -Werror -I"$FW" -I"$HERE" \
    -o test_auth_settings "$HERE/test_auth_settings.c" \
    "$FW"/auth/she_auth.c "$FW"/settings/she_settings.c
./test_auth_settings "$PBKDF2_HEX"
gcc -O2 -std=gnu17 -Wall -Wextra -Werror -funsigned-char -I"$FW" -I"$HERE" \
    -o test_auth_settings_u8 "$HERE/test_auth_settings.c" \
    "$FW"/auth/she_auth.c "$FW"/settings/she_settings.c
./test_auth_settings_u8 "$PBKDF2_HEX"
# §8c discipline extended to the M4 modules: the candidate working sets
# are heap blocks (a first cut of she_settings.c kept a ~6 KB candidate
# struct on the stack of she_settings_import; this gate caught it at
# 5,072 B — the same P0 class that crashed the board in M3 v1).
for m in auth/she_auth.c settings/she_settings.c; do
    # Flat output stem: gcc writes <obj>.su beside <obj>, and $WORK has no
    # auth/ or settings/ subdirectories (only the source tree does).
    stem="$(basename "${m%.c}")_frames"
    gcc -O2 -std=gnu17 -I"$FW" -fstack-usage -c "$FW/$m" -o "${stem}.o"
    awk -v s="$m" \
        '$2+0 > 1500 { print "FAIL: " s " " $1 " frame " $2 " B exceeds the 1500 B ceiling"; bad=1 }
         $2+0 > max { max = $2+0 }
         END { printf "  %s: max frame %d B (ceiling 1500)\n", s, max; exit bad }' \
        "${stem}.su" || exit 1
done

echo "== 10. Step 5g / M5: single relay write path + 10 ms input scan battery =="
# io/she_out.c is pure C behind an I/O vtable — the same source compiled into
# the ESP-IDF image — so the battery drives the REAL she_out_apply(), the
# interlock/delay/restore replay, the bypass_feedback truth and the 10 ms
# switch-mode resolution. §10f asserts one test per writer (all 11 sources)
# with identical outcomes. Two ABI passes, then the §8c stack-frame ceiling.
gcc -O1 -std=gnu17 -Wall -Wextra -Werror -I"$FW" -I"$HERE" \
    -o test_switch_runtime "$HERE/test_switch_runtime.c" \
    "$FW"/io/she_out.c "$FW"/switch_state.c
./test_switch_runtime
gcc -O2 -std=gnu17 -Wall -Wextra -Werror -funsigned-char -I"$FW" -I"$HERE" \
    -o test_switch_runtime_u8 "$HERE/test_switch_runtime.c" \
    "$FW"/io/she_out.c "$FW"/switch_state.c
./test_switch_runtime_u8
gcc -O2 -std=gnu17 -I"$FW" -fstack-usage \
    -c "$FW"/io/she_out.c -o she_out_frames.o
awk '$2+0 > 1500 { print "FAIL: " $1 " frame " $2 " B exceeds the 1500 B ceiling"; bad=1 }
     $2+0 > max { max = $2+0 }
     END { printf "  io/she_out.c: max frame %d B (ceiling 1500)\n", max; exit bad }' \
    she_out_frames.su || exit 1
