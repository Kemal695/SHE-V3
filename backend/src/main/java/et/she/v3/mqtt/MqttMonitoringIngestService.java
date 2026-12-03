package et.she.v3.mqtt;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import et.she.v3.entity.Node;
import et.she.v3.entity.NodeDevice;
import et.she.v3.energy.EnergyService;
import et.she.v3.notification.NotificationService;
import et.she.v3.repository.NodeDeviceRepository;
import et.she.v3.repository.NodeRepository;
import et.she.v3.websocket.WsEventBus;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;

import java.time.Instant;
import java.util.UUID;

/**
 * MQTT ingest for the MONITORING aggregate: `telemetry` (device diagnostics),
 * `status` (presence) and `energy` (PZEM-004T readings).
 *
 * <p>QUA-13 — split out of MqttSubscriberService (16 constructor deps) along
 * its natural seams; the handlers moved verbatim. Writes join the RLS
 * transaction opened by {@code MqttSubscriberService.processMessageWithRls},
 * so the platform-admin GUC is already set for this connection.</p>
 */
@Service
public class MqttMonitoringIngestService {

    private static final Logger log = LoggerFactory.getLogger(MqttMonitoringIngestService.class);

    private final ObjectMapper objectMapper;
    private final NodeRepository nodeRepository;
    private final NodeDeviceRepository nodeDeviceRepository;
    private final EnergyService energyService;
    private final NotificationService notificationService;
    private final WsEventBus wsEventBus;

    public MqttMonitoringIngestService(ObjectMapper objectMapper,
                                       NodeRepository nodeRepository,
                                       NodeDeviceRepository nodeDeviceRepository,
                                       EnergyService energyService,
                                       NotificationService notificationService,
                                       WsEventBus wsEventBus) {
        this.objectMapper = objectMapper;
        this.nodeRepository = nodeRepository;
        this.nodeDeviceRepository = nodeDeviceRepository;
        this.energyService = energyService;
        this.notificationService = notificationService;
        this.wsEventBus = wsEventBus;
    }

    /**
     * telemetry — device diagnostics (RSSI, heap, uptime). Every 30s.
     * INSERT into device_telemetry hypertable.
     */
    public void handleTelemetry(String mac, String payload) throws Exception {
        JsonNode root = objectMapper.readTree(payload);
        var nodeOpt = nodeRepository.findByNormalizedMac(mac);
        if (nodeOpt.isEmpty()) {
            log.warn("telemetry from unknown MAC {}", mac);
            return;
        }
        Node node = nodeOpt.get();

        // Find the Diagnostics service device
        var devices = nodeDeviceRepository.findAllByNodeId(node.getId());
        var diagOpt = devices.stream()
                .filter(d -> "esp.service.diag".equals(d.getDeviceType()))
                .findFirst();
        if (diagOpt.isEmpty()) return;
        NodeDevice diag = diagOpt.get();

        // Insert each telemetry field as a row in device_telemetry
        Instant now = Instant.now();
        insertTelemetryRow(now, node, diag.getId(), "Uptime", root.path("uptime_s").asDouble(), "s");
        insertTelemetryRow(now, node, diag.getId(), "RSSI", root.path("rssi_dbm").asDouble(), "dBm");
        insertTelemetryRow(now, node, diag.getId(), "Free_Heap", root.path("free_heap_bytes").asDouble(), "bytes");
        insertTelemetryRow(now, node, diag.getId(), "Min_Free_Heap", root.path("min_free_heap_bytes").asDouble(), "bytes");
        insertTelemetryRow(now, node, diag.getId(), "WiFi_Disconnects", root.path("wifi_disconnects").asDouble(), "count");
        insertTelemetryRow(now, node, diag.getId(), "MQTT_Reconnects", root.path("mqtt_reconnects").asDouble(), "count");

        // Environmental sensor rows (DHT22 -> the "Sensors" esp.device.sensor).
        //
        // The firmware only appends temp_c / humidity_pct to the telemetry payload
        // when a checksum-valid sample exists, so a board with no probe sends
        // neither key — do not insert a fabricated 0.0. The live value also reaches
        // the app through params/local (node_params) and the WebSocket below; these
        // rows are what feed the device_telemetry trend chart.
        if (root.has("temp_c") || root.has("humidity_pct")
                || root.has("soil_pct") || root.has("co2_ppm")) {
            var sensorOpt = devices.stream()
                    .filter(d -> "esp.device.sensor".equals(d.getDeviceType()))
                    .findFirst();
            if (sensorOpt.isPresent()) {
                UUID sensorId = sensorOpt.get().getId();
                if (root.has("temp_c")) {
                    insertTelemetryRow(now, node, sensorId, "Temperature",
                            root.path("temp_c").asDouble(), "C");
                }
                if (root.has("humidity_pct")) {
                    insertTelemetryRow(now, node, sensorId, "Humidity",
                            root.path("humidity_pct").asDouble(), "%");
                }
                if (root.has("soil_pct")) {
                    insertTelemetryRow(now, node, sensorId, "Soil_Moisture",
                            root.path("soil_pct").asDouble(), "%");
                }
                if (root.has("co_ppm")) {
                    insertTelemetryRow(now, node, sensorId, "CO",
                            root.path("co_ppm").asDouble(), "ppm");
                }
                if (root.has("alcohol_ppm")) {
                    insertTelemetryRow(now, node, sensorId, "Alcohol",
                            root.path("alcohol_ppm").asDouble(), "ppm");
                }
                if (root.has("co2_ppm")) {
                    insertTelemetryRow(now, node, sensorId, "CO2",
                            root.path("co2_ppm").asDouble(), "ppm");
                }
            } else {
                log.debug("telemetry carried sensor values but node {} has no esp.device.sensor",
                        node.getNodeId());
            }
        }

        // Push WebSocket node.telemetry
        wsEventBus.publishNodeTelemetry(node.getTenantId(), node.getHomeId(), node.getId(), root);
    }

    private void insertTelemetryRow(Instant time, Node node, UUID deviceId,
                                    String paramName, double value, String unit) {
        if (value == 0 && "count".equals(unit)) return;   // skip zero counts
        try {
            energyService.insertTelemetry(time, node.getTenantId(), node.getId(), deviceId, paramName, value, unit);
        } catch (Exception e) {
            log.debug("Telemetry insert failed for {}: {}", paramName, e.getMessage());
        }
    }

    /**
     * status — device presence (online/offline). P1-13: JSON payload.
     * Update nodes.is_online + push WebSocket node.presence.
     */
    public void handleStatus(String mac, String payload) throws Exception {
        JsonNode root = objectMapper.readTree(payload);
        String status = root.path("status").asText();
        var nodeOpt = nodeRepository.findByNormalizedMac(mac);
        if (nodeOpt.isEmpty()) {
            log.warn("status from unknown MAC {}", mac);
            return;
        }
        Node node = nodeOpt.get();

        boolean online = "online".equals(status);
        nodeRepository.updatePresence(node.getId(), online, Instant.now());
        log.info("Node {} status={}", node.getNodeId(), status);

        wsEventBus.publishNodePresence(node.getTenantId(), node.getHomeId(), node.getId(), online, Instant.now());

        // Design sheet #15: surface the presence change in the notification inbox,
        // fanned out to every active home member. Wrapped so a notification problem
        // can never break MQTT ingest.
        try {
            notificationService.recordForHome(
                    node.getTenantId(), node.getHomeId(), "presence", "SYSTEM",
                    online ? "Device back online" : "Device offline",
                    online ? "Reconnected and reporting normally."
                           : "Check power and network for this device.",
                    node.getId());
        } catch (Exception e) {
            log.debug("presence notification failed: {}", e.getMessage());
        }
    }

    /**
     * energy — PZEM-004T reading (every 5s). Short-form keys per V3-MQTT-STANDARDS §8.7.
     * INSERT into device_energy_readings + calculate cost_etb + push WebSocket energy.update.
     */
    public void handleEnergy(String mac, String payload) throws Exception {
        JsonNode root = objectMapper.readTree(payload);
        var nodeOpt = nodeRepository.findByNormalizedMac(mac);
        if (nodeOpt.isEmpty()) {
            log.warn("energy from unknown MAC {}", mac);
            return;
        }
        Node node = nodeOpt.get();

        double voltage = root.path("v").asDouble();
        double current = root.path("i").asDouble();
        double powerW = root.path("p").asDouble();
        double energyWh = root.path("wh").asDouble();
        double pf = root.path("pf").asDouble();
        double freq = root.path("freq").asDouble();

        // Ingest + calculate cost
        energyService.ingestEnergyReading(
                Instant.now(), node.getTenantId(), node.getId(),
                voltage, current, powerW, energyWh, pf, freq
        );

        // Push WebSocket energy.update + node.telemetry
        wsEventBus.publishEnergyUpdate(node.getTenantId(), node.getHomeId(), node.getId(), powerW, energyWh);
    }
}
