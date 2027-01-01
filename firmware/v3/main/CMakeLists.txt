# =============================================================================
# SHE V3 firmware — main/ CMakeLists.txt
# =============================================================================
# V3-FIRMWARE §2.2 — directory structure.
# Sources are conditionally compiled based on CONFIG_SHE_R4 / R8 / R16.
# =============================================================================

# Component-level CMake for the main application
idf_component_register(
    SRCS
        "main.c"
        "app_wifi.c"
        "she_mqtt.c"
        "ble_provisioning.c"
        "ota_handler.c"
        "local_ctrl.c"
        "auth_backoff.c"
        # FW-01 (ADR-014): on-chip keypair + CSR over the factory console.
        "factory_keygen.c"
        "relay_driver.c"
        "feedback_monitor.c"
        "input_monitor.c"
        "sensors.c"
        "energy_monitor.c"
        "device_profiles.c"
        "system_service.c"
        "schedule_store.c"
        "button_task.c"
        "net_discovery.c"
        # Local-first kit (SHE-V3.1): LAN store API, on-device automation,
        # coarse clock + optional battery-backed RTC.
        "local_ext.c"
        "local_scenes.c"
        "local_rules.c"
        "time_keeper.c"
        "ds3231.c"
        # Vendored Ed25519 verifier (see third_party/README.md for why and for checksums)
        "third_party/tweetnacl.c"
        "third_party/tweetnacl_port.c"
        # Vendored QR generator (Espressif esp_qrcode + Nayuki qrcodegen) — prints
        # the provisioning QR payload on the console. See third_party/README.md.
        "third_party/qrcode/qrcodegen.c"
        "third_party/qrcode/esp_qrcode_main.c"
        "third_party/qrcode/esp_qrcode_wrapper.c"
    INCLUDE_DIRS
        "."
        "board"
        "third_party"
        # Holds qrcode.h, and the esp_rmaker_utils.h shim that esp_qrcode_main.c
        # includes by name (angle brackets, so it resolves from here).
        "third_party/qrcode"
    REQUIRES
        nvs_flash
        esp_wifi
        esp_event
        esp_http_client
        esp_http_server
        esp_https_server
        esp_https_ota
        esp_local_ctrl
        mqtt
        # FW-08: esp_tls_conn_new_sync() — the mTLS gate in net_discovery.c
        # that a scan-discovered backend address must pass before adoption.
        esp-tls
        protobuf-c
        protocomm
        wifi_provisioning
        json
        driver
        app_update
        # FW-01 (round-2 pr66): factory_keygen drives the UART0 factory
        # console via the vfs/termios layer; the real build catches the
        # missing requirement that the host harness cannot.
        vfs
        bt
        # esp_random.h for tweetnacl_port.c (hardware RNG backing randombytes)
        esp_hw_support
        # esp_efuse.h for the OTA anti-rollback SECURE_VERSION read
        efuse
)

# ---- mDNS (local control discovery) -----------------------------------------
# local_ctrl.c advertises _she_ctrl._tcp so the app can find the device by name.
#
# OPTIONAL on purpose. `idf_component.yml` declares espressif/mdns, but the
# component only lands in managed_components/ after a reconfigure — and a hard
# `REQUIRES mdns` would turn "the registry component has not been fetched yet"
# into a configure error that stops the whole build. This helper adds the
# dependency only when the component is actually part of the build, which is the
# same thing esp_local_ctrl does:
#     idf_component_optional_requires(PRIVATE espressif__mdns mdns)

# ---- Universal image (ADR-018 v1.4) -----------------------------------------
# The board profile table, resolver, profile-driven relay layer and the
# wall-switch state contract compile only into the universal image. Legacy
# R4/R8/R16 builds keep their per-SKU path and do not link the table.
if(CONFIG_SHE_UNIVERSAL_IMAGE)
    target_sources(${COMPONENT_LIB} PRIVATE
        "board/board_bench24.c"
        "board/board_a24.c"
        "board/board_a16s.c"
        "board/board_kc868a8.c"
        "board/board_devkit.c"
        "board/board_registry.c"
        "relay_profile.c"
        "switch_state.c"
        "max31855_decode.c"
        # §5.7 function & board configuration surface: the versioned stores,
        # the validation/last-known-good loader, import/export. The module is
        # pure C; SHE_CFG_TARGET_NVS switches in the NVS string backend (the
        # host battery compiles it with its own fake store instead).
        "config/she_config.c"
        # KinCony-parity M4 (design §4.2/§4.3): login/session core and the
        # eight settings stores. Pure C behind NVS/crypto vtables — run.sh
        # section 9 compiles the same sources with a fake store + reference
        # crypto; the target backends switch in via the defines below.
        "auth/she_auth.c"
        "settings/she_settings.c"
        "parity/she_parity.c"
        # Step 5g / M5 (design §4.4/§4.10): the single relay write path and the
        # 10 ms she_input_scan task. she_out.c is pure C behind an I/O vtable
        # (run.sh §10 compiles the same source); she_out_target.c binds it to
        # the profile relay/input layer and starts the scan task at Step 5j.
        "io/she_out.c"
        "io/she_out_target.c")
    target_compile_definitions(${COMPONENT_LIB} PRIVATE
        SHE_CFG_TARGET_NVS SHE_AUTH_TARGET_NVS SHE_SETTINGS_TARGET_NVS)
    # The embedded configuration page (§5.7: "one embedded configuration page,
    # const flash HTML, no framework"). The authored source stays readable in
    # the tree; it is gzipped (best compression, no timestamp) at build time
    # and the ~9.1 KB artifact (measured) is what lands in flash — the raw ~27 KB page
    # would eat a third of the remaining §7 headroom for zero benefit. Served
    # by GET /she/config/ui with Content-Encoding: gzip; every browser this
    # fleet's phones run has handled that over HTTPS for a decade.
    add_custom_command(
        OUTPUT ${CMAKE_CURRENT_BINARY_DIR}/she_config_page.html.gz
        COMMAND gzip -9 -n -c
                ${CMAKE_CURRENT_SOURCE_DIR}/config/web/she_config_page.html
                > ${CMAKE_CURRENT_BINARY_DIR}/she_config_page.html.gz)
    add_custom_target(she_config_page_gz
        DEPENDS ${CMAKE_CURRENT_BINARY_DIR}/she_config_page.html.gz)
    add_dependencies(${COMPONENT_LIB} she_config_page_gz)
    target_add_binary_data(${COMPONENT_LIB}
        "${CMAKE_CURRENT_BINARY_DIR}/she_config_page.html.gz" BINARY)
    # KinCony-parity M4 page (approved SHE-ui-v3-kincony-full-preview.html with
    # the simulator harness stripped and cookie auth): same gzip pipeline,
    # ~20 KB of flash. Served by GET / and /she/ui (public login screen).
    add_custom_command(
        OUTPUT ${CMAKE_CURRENT_BINARY_DIR}/parity_page.html.gz
        COMMAND gzip -9 -n -c
                ${CMAKE_CURRENT_SOURCE_DIR}/parity/web/parity_page.html
                > ${CMAKE_CURRENT_BINARY_DIR}/parity_page.html.gz)
    add_custom_target(parity_page_gz
        DEPENDS ${CMAKE_CURRENT_BINARY_DIR}/parity_page.html.gz)
    add_dependencies(${COMPONENT_LIB} parity_page_gz)
    target_add_binary_data(${COMPONENT_LIB}
        "${CMAKE_CURRENT_BINARY_DIR}/parity_page.html.gz" BINARY)
endif()
#
# When it is absent, local_ctrl.c falls back to its `__has_include("mdns.h")`
# stub: no advertisement, but the HTTPS endpoint still works by IP.
#
# ⚠ The old guard in local_ctrl.c was `#ifdef CONFIG_MDNS`, which is a phantom
# symbol — the component defines only MDNS_* options and has no bare enable flag.
# Both spellings are listed below because the component answers to `espressif__mdns`
# (registry name) and `mdns` (the historical IDF name).
idf_component_optional_requires(PRIVATE espressif__mdns mdns)

# R16-only: voice_control.c is a Phase-1 stub with no third-party SDK includes
# (full Picovoice integration lands in Phase 4C). Link no external SDK here —
# the old idf_component_get_property(picovoice ...) block broke R16 builds
# because no `picovoice` component is declared (F9 fix).
if(CONFIG_SHE_R16)
    target_sources(${COMPONENT_LIB} PRIVATE "voice_control.c")
endif()

# Embed CA certificate (root + intermediate bundle) at build time
# certs/ is at firmware/v3/certs/ (one level up from main/)
target_add_binary_data(${COMPONENT_LIB} "../certs/ca.pem" TEXT)
