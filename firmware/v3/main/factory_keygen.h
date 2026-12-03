/* =============================================================================
 * SHE V3 firmware — factory_keygen.h
 * =============================================================================
 * FW-01 (High, P2): on-chip device keypair generation + CSR (D4, ADR-014).
 *
 * The legacy flow generated the device's ECDSA P-256 key on the factory
 * workstation (scripts/issue-device-cert.py) and flashed it into the fctry NVS
 * partition as plaintext PEM — so every factory operator and every workstation
 * disk held every device's private key. Per D4 (docs/DECISIONS-2026-12-03.md)
 * and ADR-014, the canonical flow is:
 *
 *   1. the device generates its own ECDSA P-256 keypair on-chip (mbedTLS),
 *   2. the private key is written to the fctry NVS partition and NEVER leaves
 *      the device (at rest it is protected by Flash Encryption / NVS
 *      encryption — the production eFuse sequence, ADR-013),
 *   3. the device emits a PKCS#10 CSR (CN = normalized MAC) over the factory
 *      USB-serial console,
 *   4. the factory workstation (scripts/factory-csr-flow.py) forwards the CSR
 *      to step-ca via the backend's /internal/ca/sign-and-register,
 *   5. the signed cert is returned over the same console and stored in fctry
 *      NVS, exactly where she_mqtt.c/local_ctrl.c already read it.
 *
 * This module owns the device half of that flow: a small line protocol
 * ("SHE-KEYGEN <CMD>") on the boot console (UART0, the same USB-serial link
 * the factory already uses for boot verification — V3-FACTORY-OPS §6.1 step 3).
 *
 * There is deliberately NO API that exports the private key: the only
 * operations available are "generate + persist", "emit CSR" (public data) and
 * "receive + persist cert" (public data, matched against the stored key).
 * ==========================================================================*/
#ifndef SHE_FACTORY_KEYGEN_H
#define SHE_FACTORY_KEYGEN_H

#include "esp_err.h"

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Start the factory keygen console task.
 *
 * Call exactly once, from app_main's not-yet-provisioned branch (main.c
 * Step 6) — the same state the factory flow runs in. The task installs the
 * UART0 driver for interrupt-driven reads (esp_vfs_dev_uart_use_driver),
 * prints a readiness banner, then serves the SHE-KEYGEN line protocol until
 * reboot. It must NOT be started on a provisioned production unit: the
 * console is the factory's interface, and the PoP-protected BLE/LAN paths are
 * the user's.
 *
 * Idempotent and non-fatal: returns ESP_ERR_INVALID_STATE if already running,
 * ESP_ERR_NO_MEM if the task cannot be created. In both cases the device
 * continues to boot normally — a board without the console still advertises
 * BLE and can be provisioned the legacy way.
 */
esp_err_t factory_keygen_start(void);

#ifdef __cplusplus
}
#endif

#endif /* SHE_FACTORY_KEYGEN_H */
