# Firmware M6 — config catalog integrity, cloud writer convergence, TLS inbound record size

Bench date: 2027-01-02. Follow-up to PR #158 (`docs/FIRMWARE-M6-WRITER-CONVERGENCE.md`)
and PR #157 (`docs/FIRMWARE-M6-HTTPS-HEAP-FIX.md`). Three symptoms reported on the
bench board (`SHE-24-AE5328`, `192.168.1.18`):

1. Temperature / humidity reading removed from the phone.
2. App ↔ web desync still not working properly.
3. Cannot change and save the config on the web page.

## Root causes (all reproduced live)

### 1. Partial `config` publish deleted the Sensors device from the cloud catalog
The board's MQTT `config` topic is the authoritative device catalog: the backend's
`MqttCatalogIngestService.handleConfigMessage()` upserts `node_devices` + `node_params`
from it and has a **converge pass that deletes any registered device absent from the
payload**. On a boot where the broker TLS retry spiral left ~24 B min free,
`profile_to_config_json()` called `cJSON_CreateObject()` / `cJSON_CreateArray()` for
the last two devices (Sensors, Local Control) and got NULL; `cJSON_AddItemToArray()`
silently ignores a NULL child, so the published config was syntactically valid but had
only 24 devices + 2 services (`devices[0..25]`), no Sensors. The backend converge pass
deleted the `Sensors` device and its 6 `node_params`, so the phone lost temperature and
humidity. Live evidence: retained config `6211 B`, 24 devices, `SENSORS PARAMS: MISSING`;
`node_devices` had 26 rows with no `Sensors`; `node_params` had 0 sensor rows.
The board itself was reading `T=19.4C H=74.0%` and `/she/info` had `Temperature: 19.8,
Humidity: 74` — the values existed, the cloud catalog had dropped the device.

### 2. Cloud `params/remote` (the phone's normal write path) bypassed `she_out`
PR #158 converged `/she/ctrl` (offline LAN path) and `/she/relay/*` (web path) into
`she_out`, but the phone app normally writes through the cloud: MQTT `params/remote` →
`handle_params_remote()` in `she_mqtt.c`, which still called `relay_set()` directly for
sockets (and `input_monitor_set_light_absolute()` for lights) without touching `she_out`.
`group_set` / `relay_apply_group()` had the same gap. Live evidence: publishing
`{"Socket 2":{"Power":true}}` to `params/remote` left `/she/io relays[9]=False cmd[9]=False`.
So the web page never saw app toggles (and the app's cached state could drift from the
web page on master/group writes).

### 3. `CONFIG_MBEDTLS_SSL_IN_CONTENT_LEN=2048` (PR #157) rejected large POST bodies
PR #157 lowered the TLS input content length from 4096 to 2048 to shrink dynamic
per-session RX buffers. `mbedtls_ssl_read_record()` rejects any TLS record whose
plaintext exceeds `MBEDTLS_SSL_IN_CONTENT_LEN` with `MBEDTLS_ERR_SSL_INVALID_RECORD`,
closing the connection before httpd reads the body. A browser / urllib sends an HTTP POST
body in a single TLS record, so `/she/config/import` died with `RemoteDisconnected` on
any body over ~2048 B. Live threshold: `2042 B → 422`, `2092 B → RemoteDisconnected`,
real config export `2524 B` (import bound `SHE_CFG_FILE_JSON_MAX = 4800 B`) always failed.
Serial during the POST: `esp_https_server: performing session handshake` →
`esp-tls-mbedtls: read error :-0x7100`.

## Fix

| File | Change |
| --- | --- |
| `main/device_profiles.c` | `profile_to_config_json()` verifies every device and every param made it into the tree (device count across `devices`+`services`, per-device `params` count, `attributes` presence). On any allocation failure it discards the whole tree and returns NULL; `mqtt_publish_config()` then skips the publish instead of shipping a partial catalog. |
| `main/she_mqtt.c` | `g_config_published_ok` tracks a successful config publish; `status_heartbeat_task` republishes config on the first healthy beat (free >= 24 KB, largest block >= 16 KB) if the CONNECT-time publish failed — self-healing the catalog after a tight-heap boot. |
| `main/she_mqtt.c` | `handle_params_remote()` routes socket writes through `she_out_apply(..., SHE_OUT_SRC_MQTT)`; AC-feedback lights keep `input_monitor_set_light_absolute()` then `she_out_adopt_cmd()`; `group_set` adopts the resulting relay shadow into `she_out` for every channel in the mask. `on_change` mirrors into the param store for every writer. |
| `sdkconfig.defaults` | `CONFIG_MBEDTLS_SSL_IN_CONTENT_LEN=5120` (covers `SHE_CFG_FILE_JSON_MAX` 4800 B + headroom; per-session dynamic RX ~5.5 KB < 22 KB largest free block). OUT stays 2048; the actual handshake-stall fix remains the 2 s httpd recv/send timeouts and `max_open_sockets=2`/`backlog_conn=2` in `local_ctrl.c`. |

## Why 5120 IN and not 4096/4096
The PR #157 heap cliff was caused by **stalled handshakes accumulating in the single
httpd thread** (7 sockets × 5 s SO_RCVTIMEO) plus ~4.4 KB RX + ~4.7 KB TX dynamic
buffers per session — fixed by the 2 s timeouts and `max_open_sockets=2`, not by
shrinking IN to 2048. 5120 covers the full config import bound in one TLS record while
keeping peak dynamic RX well under the largest free block. `esp-mbedtls` still splits
outbound records (e.g. the 7.6 KB config publish) at OUT_CONTENT_LEN=2048.

## Verification (2027-01-02, bench 192.168.1.18, image 1,859,216 B)
CI-equivalent uni32 build 1229/1229 steps, `she-firmware.bin = 0x1c5e90 = 1,859,216 B`
(5% free in the app partition). Host battery §10: 276/276 checks.

1. **Config save / import** — `/she/config/export` (2218 B) → `POST /she/config/import`
   unchanged returned `200 {"ok":true}` (previously `RemoteDisconnected` on every
   body >~2048 B). A real change (`switches[0].debounce` 3→7) returned `200`,
   re-export showed `7`, then restored to `3`. A 4000 B padded body reached the
   validator cleanly (`422 FW-CF-01` instead of a connection drop).
2. **App ↔ web desync** — publishing `{"Socket 2":{"Power":true}}` to MQTT
   `params/remote` moved `/she/io relays[9]=True cmd[9]=True`; `false` moved both
   to `False`. Web → app: `/she/relay/9 on:true` → `/she/info` Socket 2
   `Power: true`; restored off.
3. **Sensors catalog** — backend `node_devices` converged to 28 rows including
   `Sensors` (`esp.device.sensor`), with 6 `node_params` including Temperature
   and Humidity; `/api/v3/nodes/{id}/devices/{sensorId}/params` returns the
   readings. The catalog no longer drops Sensors on a tight-heap boot, and the
   heartbeat self-heals any CONNECT-time publish failure.

### Follow-up (separate, pre-existing bench hardware)
The DHT22 probe on this boot selected GPIO27 where the module's reads fail
(118/118 timeouts), so live T/H read 0 until the probe re-detects GPIO32; the
catalog fix itself is verified by the presence of the Sensors device + params
in the cloud. MQTT's failed-broker-TLS retry spiral at boot still transiently
drives `heap_min` to 24 B before recovering to ~34–44 KB free — the catalog
guard and heartbeat republish make config publish resilient to it.
