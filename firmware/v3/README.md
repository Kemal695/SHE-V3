# SHE V3 Firmware

**ESP-IDF v5.1.x (LTS)** firmware for SHE-R4 (ESP32-C3), SHE-R8 (ESP32-S3), SHE-R16 (ESP32-S3 + mic) and **SHE-R24** (classic ESP32-D0WD, 24 relays — the current bench/production board; built with `partitions_esp32.csv`, see `docs/R24-WORKING.md`).

## Directory structure (V3-FIRMWARE §2.2)

```
firmware/v3/
├── CMakeLists.txt                 # ESP-IDF project file
├── idf_component.yml              # ESP Component Registry manifest
├── partitions.csv                 # 8 MB flash layout (ESP32-S3: R8/R16)
├── partitions_r4.csv              # 4 MB flash layout (R4/ESP32-C3)
├── partitions_esp32.csv           # 8 MB layout for classic ESP32 (SHE-R24; 1.9 MB app slots)
├── partitions_esp32_4mb.csv       # 4 MB layout for classic ESP32
├── sdkconfig.defaults             # Common defaults
├── sdkconfig.dev                  # Dev build (no Secure Boot)
├── sdkconfig.prod                 # Prod build (Secure Boot v2 + Flash Encryption)
├── sdkconfig.r4                   # SHE-R4 (ESP32-C3, 4 relays, no PZEM)
├── sdkconfig.r8                   # SHE-R8 (ESP32-S3, 8 relays + PZEM)
├── sdkconfig.r16                  # SHE-R16 (ESP32-S3, 16 relays + PZEM + mic)
├── certs/
│   └── ca.pem                     # CA bundle (root + intermediate) — copy from infra/ca/stack/ (not tracked;
│                                  #   the only embedded cert — the Ed25519 OTA key is compiled into ota_handler.c)
└── main/
    ├── CMakeLists.txt
    ├── main.c                     # app_main — boot orchestration (V3-FIRMWARE §4)
    ├── app_wifi.c/h               # Wi-Fi connect + reconnect (backoff deferred to she_wifi_retry task)
    ├── she_mqtt.c/h               # mTLS MQTT client (P1-10, P1-13) + broker LAN re-discovery
    ├── net_discovery.c/h          # /24 backend scan + mTLS gate (FW-08) for a broker that moved
    ├── ble_provisioning.c/h       # BLE provisioning via wifi_prov_mgr + protocomm (P0-1, P1-1..P1-3)
    ├── ota_handler.c/h            # Self-hosted OTA (Ed25519 + A/B + auto-rollback)
    ├── local_ctrl.c/h             # mDNS + HTTPS (esp_https_server) + PoP local control — /she/info,/she/ctrl,/she/config
    ├── local_ext.c/h              # PoP-protected LAN kit API — /she/schedule*,/she/scene*,/she/rules*,/she/clock
    ├── local_scenes.c/h           # Device-local scenes (NVS-persisted)
    ├── local_rules.c/h            # Device-local trigger rules (NVS-persisted)
    ├── schedule_store.c/h         # Device-local schedules (NVS-persisted)
    ├── relay_driver.c/h           # PCF8574 I2C relay control
    ├── feedback_monitor.c/h       # CD4051 mux + ADC feedback polling
    ├── input_monitor.c/h          # 2-way wall-switch AC feedback (SHE-R24)
    ├── energy_monitor.c/h         # PZEM-004T v3 Modbus RTU
    ├── sensors.c/h                # DHT22 + MQ-135 + soil sensors
    ├── time_keeper.c/h            # Coarse clock + DS3231 RTC keep-alive
    ├── ds3231.c/h                 # DS3231 I2C RTC driver
    ├── voice_control.c/h          # Picovoice "Hey Sheba" (R16 only)
    ├── device_profiles.c/h        # Node/Device/Service/Param hierarchy (R4/R8/R16/R24 profiles)
    ├── system_service.c/h         # Reboot / factory_reset / sync_time / ping
    ├── button_task.c/h            # BOOT button — short press = cycle, long = factory reset
    └── nvs_keys.h                 # Single source of truth for NVS namespace + keys
```

## Build + flash

```bash
# Set up ESP-IDF environment
. $HOME/esp/esp-idf/export.sh

# Copy CA bundle from infra.
#
# Use infra/ca/stack/ — the CA the running stack actually uses, mirrored out of
# the she-ca-certs Docker volume. infra/ca/ca_bundle.pem is a DIFFERENT CA (the
# one bootstrap-ca-local.sh produces); embedding that one makes the device
# reject the broker's certificate and mTLS never connects.
cp ../../infra/ca/stack/ca_bundle.pem certs/ca.pem

# Build for SHE-R8 (default — the volume SKU)
idf.py set-target esp32s3
idf.py build

# Flash to device
# (/dev/ttyUSB0 on Linux; on Windows it is a COM port — find it with
#  `mode` or Device Manager, e.g. COM3)
idf.py -p /dev/ttyUSB0 flash monitor

# Build for SHE-R4
idf.py set-target esp32c3
idf.py -DSDKCONFIG_DEFAULTS="sdkconfig.defaults;sdkconfig.r4;sdkconfig.dev" build

# Build for SHE-R16
idf.py set-target esp32s3
idf.py -DSDKCONFIG_DEFAULTS="sdkconfig.defaults;sdkconfig.r16;sdkconfig.dev" build
```

## Production build (Secure Boot v2 + Flash Encryption)

```bash
# 1. Generate Secure Boot key (RSA-PSS 3072-bit, offline air-gapped machine)
openssl genrsa -out secure_boot_v2.pem 3072

# 2. Build with prod sdkconfig
idf.py -DSDKCONFIG_DEFAULTS="sdkconfig.defaults;sdkconfig.r8;sdkconfig.prod" build

# 3. Burn eFuses (IRREVERSIBLE — do this only on factory devices)
#    See infra/ca/bootstrap-ca.sh for the full sequence per P0-3.
```

## FreeRTOS task table (V3-FIRMWARE §3)

Task names/priorities/stacks as created by the code (grep `xTaskCreate` in `main/`):

| Task | Priority | Stack | Core | Purpose |
|---|---|---|---|---|
| `app_main` | 1 | ESP-IDF default | any | Boot orchestration, parks in heartbeat loops after boot |
| `mqtt` (esp-mqtt) | 5 | 6144 | any | MQTT client task (`.task.priority`/`.task.stack_size` in `she_mqtt.c`) |
| `she_status_hb` | 4 | 4096 | any | 60 s presence heartbeat + heap watch + broker re-discovery |
| `she_ota` | 5 | 8192 | any | OTA download + verify + flash (on-demand, from `ota/url`) |
| `ota_health_check` | 3 | 4096 | any | OTA/health watchdog (main.c step 12) |
| `wifi` / `she_wifi_retry` | — / 5 | — / 3072 | any | Wi-Fi driver task + deferred-backoff reconnect worker (app_wifi.c) |
| `sensors` | 4 | 4096 | any | DHT22/MQ-135/soil sampling (R24) |
| `she_sched` | 5 | 3072 | any | Device-local schedule ticker |
| `she_rules` | 5 | 3072 | any | Device-local rule evaluation |
| `she_time` | 3 | 2048 | any | Clock keep-alive (DS3231 + coarse epoch) |
| `input_task` | 3 | 3072 | 0 | AC wall-switch feedback poll, 1 s (R24) |
| `feedback_task` | 3 | 3072 | 0 | Optocoupler feedback every 100 ms |
| `energy_task` | 2 | 3072 | 0 | PZEM-004T every 5 s |
| `voice_task` | 3 | 8192 | 1 | Picovoice wake word + intent (R16 only) |
| `button_task` | 2 | 2048 | 0 | BOOT button short/long press |
| `httpd` (esp_https_server) | default | default | any | LAN control HTTPS server worker(s) |
| `tls_gate` | transient | 6144 | any | One-shot mTLS probe during broker re-discovery (net_discovery.c) |

## Canonical decisions enforced

| Decision | Where |
|---|---|
| P0-1: ESP32 generates ECDSA P-256 keypair on-chip; private key never leaves device | `fctry` NVS partition — cert + key loaded at boot in `she_mqtt.c` |
| P0-2: Device cert ECDSA P-256, 5yr | `fctry` NVS — issued at factory via step-ca |
| P0-4: Anti-rollback eFuse popcount semantics (max 32 versions) | `ota_handler.c` `check_anti_rollback()` |
| P1-1: PoP = 9-digit numeric CSPRNG | `ble_provisioning.c` `read_pop_from_fctry()` |
| P1-2: BLE Service UUID = `0000ffff-0000-1000-8000-00805f9b34fb` | `ble_provisioning.h` `SHE_BLE_SERVICE_UUID` |
| P1-3: claim endpoint = `POST /api/v3/nodes/claim` | `ble_provisioning.c` `post_claim()` |
| P1-10: backend MQTT = client cert + ACL, NO superuser | `she_mqtt.c` — no username/password |
| P1-13: LWT payload = JSON `{"status":"offline"}` | `she_mqtt.c` `.session.last_will.msg` |
| P1-26: PoP = 9-digit numeric | `ble_provisioning.c` |
| P1-27: Ed25519 OTA pubkey in eFuse BLOCK_KEY2 (S3) / compiled-in (C3) | `ota_handler.c` `verify_ed25519_signature()` |
| P1-28: Initial SECURE_VERSION = 0x01 burned at factory | `sdkconfig.defaults` `CONFIG_SHE_SECURE_VERSION=1` |

## MQTT topics (V3-MQTT-STANDARDS §2)

Device subscribes to:
- `she/{tenant}/{home}/{room}/{mac}/params/remote` (commands, QoS 1)
- `she/{tenant}/{home}/{room}/{mac}/ota/url` (OTA trigger, QoS 1)
- `she/{tenant}/{home}/{room}/{mac}/command` (system commands, QoS 1)

Device publishes to:
- `she/{tenant}/{home}/{room}/{mac}/config` (self-description, QoS 1, retained)
- `she/{tenant}/{home}/{room}/{mac}/params/local` (telemetry, QoS 0, every 5s)
- `she/{tenant}/{home}/{room}/{mac}/status` (online/offline, QoS 1, retained, LWT)
- `she/{tenant}/{home}/{room}/{mac}/energy` (PZEM reading, QoS 0, every 5s)
- `she/{tenant}/{home}/{room}/{mac}/ota/status` (downloading/flashing/complete/failed, QoS 1)
- `she/{tenant}/{home}/{room}/{mac}/ota/progress` (0-100%, QoS 0)
- `she/{tenant}/{home}/{room}/{mac}/schedules` / `scenes` / `rules` / `local-status` (device-local store mirrors, on change + reconnect)

## LAN control API (local_ctrl.c + local_ext.c)

HTTPS on **port 443** (`SHE_MDNS_PORT`), advertised via mDNS as `_she_ctrl._tcp.local.`.
The server uses the **factory-issued device certificate** from `fctry` NVS (the same
identity as MQTT mTLS) — not a self-signed cert. Plain HTTP exists only as a
DevKit bring-up fallback (`CONFIG_SHE_DEVKIT_ESP32`).

**Every handler requires the `X-SHE-PoP` header** (constant-time compared against
`fctry:device_pop`; anything else gets `401 {"error":"invalid_pop"}`):

| Method | Path | Purpose |
|---|---|---|
| GET | `/she/info` | node_id, SKU, devices[], params[] |
| POST | `/she/ctrl` | `{"device_name":"Relay 1","params":{"Power":true}}` |
| POST | `/she/config` | update `mqtt_broker` / `api_base_url` (runtime + fctry NVS) |
| GET/POST | `/she/schedule` | list / add device-local schedules |
| POST | `/she/schedule/remove` | remove a schedule by index |
| GET/POST | `/she/scene` | list / add device-local scenes |
| POST | `/she/scene/apply` / `/she/scene/remove` | apply / remove a scene |
| GET/POST | `/she/rules` | list / add device-local trigger rules |
| POST | `/she/rules/remove` | remove a rule by index |
| GET | `/she/clock` | clock status (DS3231 / coarse epoch) |

> Note: there is no `lan_auth.c` on this branch (master) — PoP header checks live
> in `local_ctrl.c` and are mirrored in `local_ext.c`.
