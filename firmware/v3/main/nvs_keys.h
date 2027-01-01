// =============================================================================
// SHE V3 firmware — NVS namespace + key definitions (single source of truth)
// =============================================================================
// V3-FIRMWARE §2.2 — nvs_keys.h.
// All NVS namespaces + keys are defined here to avoid magic strings.
// =============================================================================

#ifndef SHE_NVS_KEYS_H
#define SHE_NVS_KEYS_H

#ifdef __cplusplus
extern "C" {
#endif

/* ---- Default NVS partition (user Wi-Fi creds, runtime state) ---- */
#define SHE_NVS_NAMESPACE           "she_nvs"

/* ---- Factory NVS partition (fctry) — written at factory, read-only in prod ---- */
#define SHE_FCTRY_NAMESPACE         "she_fctry"

/* Factory NVS keys (V3-FACTORY-OPS §3.2) */
#define SHE_FCTRY_KEY_CERT          "device_cert"     /* X.509 cert PEM */
#define SHE_FCTRY_KEY_KEY           "device_key"      /* ECDSA P-256 private key PEM */
#define SHE_FCTRY_KEY_POP           "device_pop"      /* 9-digit numeric PoP (P1-26) */
#define SHE_FCTRY_KEY_MAC           "device_mac"      /* AA:BB:CC:DD:EE:FF */
#define SHE_FCTRY_KEY_NODE_ID       "node_id"         /* SHE-R8-AABBCC */
#define SHE_FCTRY_KEY_SKU           "device_sku"      /* SHE-R4 | SHE-R8 | SHE-R16 | SHE-R24 */
#define SHE_FCTRY_KEY_HW_REV        "hw_rev"          /* rev-a | rev-b | rev-c */
#define SHE_FCTRY_KEY_PROFILE      "she_profile"     /* board profile key (ADR-018 v1.4) */
#define SHE_FCTRY_KEY_PROVISIONED   "provisioned"     /* bool — set after BLE provisioning */

/* ⚠️ SKU strings are read into an 8-byte buffer in main.c ("SHE-R24" is exactly
 * 7 chars + NUL). Any future SKU longer than 7 characters silently truncates
 * there and would fall through to the default relay count. Grow that buffer in
 * the same change if you add one. */

/* Factory-reset-proof copies of the connectivity config.
 *
 * SHE_CMD_FACTORY_RESET calls nvs_flash_erase(), which wipes the ENTIRE default
 * partition — including she_nvs. It only clears the `provisioned` flag in fctry,
 * deliberately keeping cert/key/PoP. So anything the device needs in order to come
 * back online after a reset must also live in the fctry partition.
 *
 * she_mqtt reads she_nvs first and falls back to these keys (same names, different
 * namespace), so a factory reset degrades to "re-provision Wi-Fi" instead of
 * "device can never start MQTT again".
 */
#define SHE_FCTRY_KEY_TENANT_ID     "tenant_id"       /* UUID */
#define SHE_FCTRY_KEY_HOME_ID       "home_id"         /* UUID (nullable) */
#define SHE_FCTRY_KEY_MQTT_BROKER   "mqtt_broker"     /* e.g. mqtts://host:8883 */
#define SHE_FCTRY_KEY_API_BASE_URL  "api_base_url"    /* e.g. https://api... */

/* Runtime NVS keys (she_nvs namespace) */
#define SHE_NVS_KEY_TENANT_ID       "tenant_id"       /* UUID */
#define SHE_NVS_KEY_HOME_ID         "home_id"         /* UUID (nullable) */
#define SHE_NVS_KEY_ROOM_ID         "room_id"         /* UUID (nullable) */
#define SHE_NVS_KEY_MQTT_BROKER     "mqtt_broker"     /* "ssl://mqtt.she.et:8883" */
#define SHE_NVS_KEY_API_BASE_URL    "api_base_url"    /* "https://api.she.et" */
#define SHE_NVS_KEY_FIRMWARE_VER    "fw_version"      /* "3.0.0" */
#define SHE_NVS_KEY_SECURE_VERSION  "secure_version"  /* anti-rollback counter */
#define SHE_NVS_KEY_RELAY_STATE     "relay_state"     /* uint16_t bitmask (persist property) */
#define SHE_NVS_KEY_PARAM_SEQ       "param_seq"       /* uint32_t monotonic seq for params/remote */
#define SHE_NVS_KEY_SCHEDULES       "schedules"       /* blob: she_sched_t[SHE_SCHED_MAX] — device-local
                                                        * schedules (see schedule_store.h). Persisted so a
                                                        * power cut does not lose them. V3-FIRMWARE §2.2. */

/* Device-local scenes + rules (see local_scenes.h / local_rules.h) and the
 * coarse-clock snapshot (time_keeper.h). Same persistence rules as schedules:
 * blobs/i64 in the default partition, wiped by factory reset, rebuilt from
 * the cloud + app on re-provisioning. */
#define SHE_NVS_KEY_SCENES         "scenes"          /* blob: she_scene_t[SHE_SCENE_MAX] */
#define SHE_NVS_KEY_RULES          "rules"           /* blob: she_rule_t[SHE_RULES_MAX] */
#define SHE_NVS_KEY_TIME_EPOCH     "time_epoch"      /* int64: last known wall time */
#define SHE_NVS_KEY_PROFILE        "she_profile"     /* diagnostics-set profile override (ADR-018) */

/* Function & board configuration surface (V3-MULTIBOARD-FIRMWARE §5.7):
 * versioned JSON strings validated against the resolved profile, edited over
 * the LAN config surface (see she_config.h). she_func = roles/groups/sensors/
 * restore/net; she_sw = per-input wall-switch table (§5.5.3). The _lkg twins
 * hold the last-known-good snapshot (FW-CF-01/FW-SW-02 fallback, X3 policy).
 * Wiped by factory reset like every other she_nvs key. */
#define SHE_NVS_KEY_FUNC           "she_func"
#define SHE_NVS_KEY_SW             "she_sw"
#define SHE_NVS_KEY_FUNC_LKG       "she_func_lkg"
#define SHE_NVS_KEY_SW_LKG         "she_sw_lkg"

/* KinCony-parity M4 stores (SHE-V3-KINCONY-PARITY-DESIGN §4.3): eight
 * versioned JSON blobs in the she_nvs namespace beside she_func/she_sw,
 * validated against the resolved profile before anything is applied.
 * Credentials live in their OWN namespace, she_auth (§4.2), and are never
 * part of any settings bundle or export. Wiped by factory reset like
 * every other she_nvs key. */
#define SHE_NVS_NS_AUTH            "she_auth"
#define SHE_NVS_KEY_SYS            "she_sys"
#define SHE_NVS_KEY_NET            "she_net"
#define SHE_NVS_KEY_PROTO          "she_proto"
#define SHE_NVS_KEY_OUT            "she_outputs"
#define SHE_NVS_KEY_SENS           "she_sensors"
#define SHE_NVS_KEY_RF             "she_rf"
#define SHE_NVS_KEY_IR             "she_ir"
/* Distinct name: SHE_NVS_KEY_RULES above is the legacy binary she_rule_t[]
 * blob ("rules") used by local_rules.c; the parity rules store is a JSON
 * string under "she_rules" and must never alias that macro. */
#define SHE_NVS_KEY_ST_RULES       "she_rules"

/* ---- NVS encryption keys partition (nvs.keys) ---- */
#define SHE_NVS_KEYS_PARTITION      "nvs.keys"

#ifdef __cplusplus
}
#endif

#endif /* SHE_NVS_KEYS_H */
