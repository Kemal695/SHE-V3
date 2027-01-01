# SHE V3 — LAN HTTPS handshake stall / heap-fragmentation fix (M6 close-out)

Status: target build green, bench-flashed, live acceptance green, 2027-01-01.
Baseline: master `45240d1` (after PR #156, Step 5g / M5 complete).

## 1. Symptom and live reproduction

On the bench board (classic ESP32, no PSRAM, ~38 KB free heap after boot,
MQTT mTLS client + local HTTPS server co-resident), the LAN HTTPS server
intermittently stopped completing TLS handshakes while the board remained
online over MQTT. Live captures (`Temp/heap_live_cap.log`) showed:

```text
E (845097) Dynamic Impl: mbedtls_ssl_fetch_input error=29312   # -0x7280 CONN_EOF
E (845098) esp-tls-mbedtls: mbedtls_ssl_handshake returned -0x7280
E (845100) esp_https_server: esp_tls_create_server_session failed
E (845110) httpd: httpd_accept_conn: session creation failed
W (845113) httpd: httpd_server: error accepting new connection
I (850668) she_mqtt: heap free=32760 min=720 largest=15360 state=online fails=0
```

Earlier captures also showed `Dynamic Impl: alloc(4437 bytes) failed` /
`alloc(4770 bytes) failed` and `-0x7F00` (`MBEDTLS_ERR_SSL_ALLOC_FAILED`).
A 30-request fresh-handshake load test against the pre-fix image gave
**23 pass / 7 fail**, and a 40-request run gave **36 pass / 4 fail**, each
failure a ~8–9 s client read timeout. The heap was stable (~32–33 KB free)
across the window, so this was not a linear leak.

## 2. Root cause (two independent mechanisms)

Earlier notes labelled this "the MQTT reconnect loop", but the live evidence
does **not** show an MQTT disconnect/reconnect loop during these failures:
`she_mqtt` reported `state=online fails=0` throughout. MQTT mTLS is a
co-resident TLS client contributing to heap pressure, not the failing path.
The failures are on the **local HTTPS server accept/TLS handshake path**:

1. **Single-threaded handshake stall.** `httpd_ssl_open()` in
   `esp_https_server/src/https_server.c` calls `esp_tls_server_session_create()`
   (which runs `mbedtls_ssl_handshake()`) **inline in the single httpd thread**.
   `HTTPD_SSL_CONFIG_DEFAULT()` sets `recv_wait_timeout = 5` and
   `send_wait_timeout = 5`, which `httpd_accept_conn()` applies as
   `SO_RCVTIMEO` / `SO_SNDTIMEO`. A peer that opens TCP and stalls or aborts
   mid-handshake — the phone's `/24` local-discovery sweep, visible as
   `mbedtls_ssl_fetch_input error=29312` every ~20 s — holds the entire server
   for up to 5 s per stall. A few queued stalls produce the observed 8–9 s
   client timeouts. `max_open_sockets = 4` allowed several stalled sessions to
   queue.

2. **Contiguous-block / TLS-buffer pressure.** With
   `CONFIG_MBEDTLS_DYNAMIC_BUFFER=y` and `CONFIG_MBEDTLS_SSL_IN_CONTENT_LEN=4096`
   / `OUT_CONTENT_LEN=4096`, each TLS session dynamically allocates
   `~IN_CONTENT_LEN+332` RX and `~OUT_CONTENT_LEN+332` TX buffers (the observed
   `alloc(4437)` / `alloc(4770)`), plus per-session cert/key parse
   (`mbedtls_x509_crt_parse`, `mbedtls_pk_parse_key`) on a ~37 KB heap shared
   with MQTT mTLS and Wi-Fi/lwIP pbufs. When fragmentation leaves no contiguous
   block, `esp_tls_create_server_session` fails with `-0x7F00`.

History retained in `local_ctrl.c`: enabling `keep_alive_enable` (2026-11-29)
made the cliff **sharper**, not better, because a keep-alive session pins its
TLS buffers for the connection's lifetime. Keep-alive stays OFF.

## 3. Fix

| File | Change |
|---|---|
| `firmware/v3/main/local_ctrl.c` | `recv_wait_timeout = 2`, `send_wait_timeout = 2` (bound a stalled handshake in the single httpd thread; a healthy LAN handshake is ~0.1–0.3 s, so 2 s is ~8× margin); `max_open_sockets = 2` (one phone + one spare); `backlog_conn = 2` (bound queued TCP connections holding pbufs). `keep_alive_enable = false`, `lru_purge_enable = true` unchanged. Full history comment updated. |
| `firmware/v3/sdkconfig.defaults` | `CONFIG_MBEDTLS_SSL_IN_CONTENT_LEN=2048`, `CONFIG_MBEDTLS_SSL_OUT_CONTENT_LEN=2048` (down from 4096). Halves per-session dynamic TLS RX/TX allocations to ~2.4 KB each. The largest real record is the MQTT broker's 3-cert chain (2284 B PEM ≈ 1.7 KB DER), which fits in 2048; mbedtls still splits outbound records (e.g. the 7.6 KB config publish) across multiple TLS records. |
| `firmware/v3/main/parity/she_parity.c` | `/she/system/info` adds `heap_min` (`esp_get_minimum_free_heap_size`) and `heap_largest` (`heap_caps_get_largest_free_block(MALLOC_CAP_8BIT)`) alongside `heap_free`, so fragmentation is observable over HTTPS without a serial listener. |

No change to `she_mqtt.c`, the write path (`io/she_out.c`), or the M4/M5 HTTP
contract. Keep-alive remains disabled.

## 4. Verification

**ESP-IDF v5.1.4 `uni32` target build** (local, CI-equivalent with
`SHE_COMPONENT_MANAGER=1` so `espressif__mdns` is included): 1229/1229 steps,
clean link, `she-firmware.bin = 0x1c56b0 = 1,857,200 B` (+112 B over M5's
1,857,088 B; 88,400 B under the 1,945,600 B warning line, 108,880 B under the
1,966,080 B app slot). Generated `sdkconfig.h` confirmed
`CONFIG_MBEDTLS_SSL_IN_CONTENT_LEN 2048`, `OUT_CONTENT_LEN 2048`,
`CONFIG_MBEDTLS_DYNAMIC_BUFFER 1`.

**Bench flash:** manual download mode (`--wait 120 --no-reset`, 115200 baud),
hash verified, USB power cycle (~5 s, no BOOT) to boot. Boot log:
`HEAP boot/step11 free=38220 min_free=38184 largest=36864`, MQTT started,
HTTPS server on :443, M4 parity routes registered (16), Step 11/12 clean.

**Live fresh-handshake load test** (new HTTPS connection per request, 0.02 s
gap, `X-SHE-PoP` `/she/info` + `/she/system/info` heap sampling):

- 12 slow (1.5 s gap): 12/12 pass; heap settled at ~33,500 B free,
  `largest=26624`, `min=2196` (transient early dip only).
- 40 rapid: 40/40 pass.
- 120 rapid with heap sampling every 15 requests over ~90 s: **120/120 pass**,
  heap flat at ~33,000 B free, `largest=14848`, `min=2196` unchanged, zero
  TLS/alloc errors on the serial console. MQTT heartbeat `state=online fails=0`.

Before the fix the same class of test gave 23/30, 36/40 (4–7 timeouts at ~9 s)
and `min=720` / `alloc(4437)` failures.

**68 s idle soak with real LAN traffic** (no local requests from this PC):
`she_mqtt: heap free=38540 min=2196 largest=14848 state=online fails=0` at
uptime 250 s, zero `alloc(...) failed` / `-0x7F00` lines. External peers
(phone local-discovery sweep / app) still produce periodic
`mbedtls_ssl_fetch_input error=29312` (`CONN_EOF`) when they close a socket
mid-handshake; with the 2 s timeout that now clears in milliseconds instead of
holding the single httpd thread for up to 5 s.

**M5 live HTTPS acceptance (`Temp/m5_accept2.py`):** **22 pass, 0 fail** —
login/cookie/session, `/she/io` shape + PoP exemption, `/she/relay/{ch}`
on/off/toggle + 404/422/401/403, settings PUT with interlock + auto-off delay,
`FW-AU-07` 429 poll budget.

## 5. Notes for the next hand

- The 2048 content length is safe for this fleet because the device subscribes
  to three small topics and its largest inbound TLS record is the broker's
  ~1.7 KB DER cert chain. Re-evaluate before adding a peer that sends >2 KB
  plaintext TLS records (e.g. a large client certificate chain).
- If a future load test still sees rare stalls, the remaining lever is
  `esp_https_server` TLS session caching / resumption, or reducing the httpd
  task stack (`HTTPD_SSL_CONFIG_DEFAULT().httpd.stack_size = 10240`), not
  re-enabling keep-alive.
