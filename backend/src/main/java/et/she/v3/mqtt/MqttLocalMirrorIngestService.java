package et.she.v3.mqtt;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import et.she.v3.repository.NodeRepository;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;

import java.time.Instant;

/**
 * MQTT ingest for the LOCAL-FIRST mirror: `schedules` / `scenes` / `rules`
 * (the device's own offline stores) and `local-status` (the board's periodic
 * self-assessment).
 *
 * <p>QUA-13 — split out of MqttSubscriberService (16 constructor deps) along
 * its natural seams; the handlers moved verbatim. Writes join the RLS
 * transaction opened by {@code MqttSubscriberService.processMessageWithRls},
 * so the platform-admin GUC is already set for this connection.</p>
 */
@Service
public class MqttLocalMirrorIngestService {

    private static final Logger log = LoggerFactory.getLogger(MqttLocalMirrorIngestService.class);

    private final ObjectMapper objectMapper;
    private final NodeRepository nodeRepository;
    /** Local-first kit B3/B7 — cloud mirror of the board's own offline stores. */
    private final et.she.v3.repository.DeviceLocalStoreRepository deviceLocalStoreRepository;
    /** Local-first kit B7 — P2-6 board self-assessment (clock/NVS/store counts). */
    private final et.she.v3.repository.NodeLocalStatusRepository nodeLocalStatusRepository;

    public MqttLocalMirrorIngestService(ObjectMapper objectMapper,
                                        NodeRepository nodeRepository,
                                        et.she.v3.repository.DeviceLocalStoreRepository deviceLocalStoreRepository,
                                        et.she.v3.repository.NodeLocalStatusRepository nodeLocalStatusRepository) {
        this.objectMapper = objectMapper;
        this.nodeRepository = nodeRepository;
        this.deviceLocalStoreRepository = deviceLocalStoreRepository;
        this.nodeLocalStatusRepository = nodeLocalStatusRepository;
    }

    /**
     * schedules / scenes / rules — the device's own report of its OFFLINE
     * stores. Upsert one device_local_store row per (node, kind).
     *
     * The device is authoritative: payload is stored verbatim (it already
     * matches what the app renders), reported_at is ingest time (the device
     * clock may be coarse after an offline reboot, so its timestamps cannot
     * be trusted for ordering — see time_keeper.h in the firmware kit).
     */
    public void handleLocalStore(String mac, String kind, String payload) {
        try {
            var nodeOpt = nodeRepository.findByNormalizedMac(mac);
            if (nodeOpt.isEmpty()) {
                log.warn("{} report from unknown MAC {}", kind, mac);
                return;
            }
            var node = nodeOpt.get();

            JsonNode root = objectMapper.readTree(payload);
            var row = deviceLocalStoreRepository
                    .findByNodeIdAndKind(node.getId(), kind)
                    .orElseGet(() -> {
                        var fresh = new et.she.v3.entity.DeviceLocalStore();
                        fresh.setTenantId(node.getTenantId());
                        fresh.setNodeId(node.getId());
                        fresh.setKind(kind);
                        return fresh;
                    });
            row.setPayload(root);
            row.setReportedAt(Instant.now());
            deviceLocalStoreRepository.save(row);
            log.info("Local store mirrored: node={} kind={} entries={}",
                    node.getNodeId(), kind,
                    Math.max(root.path("count").asInt(0), root.path("scenes").size()
                            + root.path("rules").size() + root.path("entries").size()));
        } catch (Exception e) {
            // Never break the ingestion loop over one bad report.
            log.error("Failed to mirror local store mac={} kind={}: {}",
                    mac, kind, e.getMessage());
        }
    }

    /**
     * local-status — the board's periodic self-assessment (clock source and
     * the one-shot measured restore drift, NVS capacity, store counts,
     * uptime). Upserts the single node_local_status row that
     * GET /api/v3/nodes/{id}/local-status serves next to cert age
     * (device_certs) and mirror/backup age (device_local_store).
     */
    public void handleLocalStatus(String mac, String payload) {
        try {
            var nodeOpt = nodeRepository.findByNormalizedMac(mac);
            if (nodeOpt.isEmpty()) {
                log.warn("local-status report from unknown MAC {}", mac);
                return;
            }
            var node = nodeOpt.get();

            JsonNode root = objectMapper.readTree(payload);
            var row = nodeLocalStatusRepository.findByNodeId(node.getId())
                    .orElseGet(() -> {
                        var fresh = new et.she.v3.entity.NodeLocalStatus();
                        fresh.setTenantId(node.getTenantId());
                        fresh.setNodeId(node.getId());
                        return fresh;
                    });
            row.setPayload(root);
            row.setReportedAt(Instant.now());
            nodeLocalStatusRepository.save(row);
            log.info("Local status mirrored: node={} clock={}", node.getNodeId(),
                    root.path("clock").path("source").asText("?"));
        } catch (Exception e) {
            // Never break the ingestion loop over one bad report.
            log.error("Failed to mirror local status mac={}: {}", mac, e.getMessage());
        }
    }
}
