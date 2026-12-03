/* Compiles the EXACT gate construction from she_mqtt.c's
 * broker_refresh_if_unreachable() against the real net_discovery.h —
 * catches field-name/signature drift between the two files. */
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include "net_discovery.h"
#include "esp_err.h"

static const char ca_pem_start[] = "-----BEGIN CERTIFICATE-----";
static const char ca_pem_end[]   = "";

/* stub of the call site in she_mqtt.c */
static const char *g_mqtt_broker = "mqtts://192.168.1.7:8883";
extern char *gate_cert_pretend, *gate_key_pretend;
char *gate_cert_pretend, *gate_key_pretend;

int wiring_check(void) {
    char *gate_cert = gate_cert_pretend, *gate_key = gate_key_pretend;
    const net_discovery_gate_cfg_t gate = {
        .client_cert = gate_cert,
        .client_key  = gate_key,
        .ca_pem      = ca_pem_start,
        .ca_pem_len  = (size_t)(ca_pem_end - ca_pem_start),
        .tls_port    = 8883,
    };
    char found[32];
    esp_err_t derr = net_discovery_find_backend(found, sizeof(found),
                                                NET_DISCOVERY_API_PORT, &gate);
    free(gate_cert);
    free(gate_key);
    if (derr != ESP_OK) {
        printf("%s\n", g_mqtt_broker);
        return 1;
    }
    return 0;
}
