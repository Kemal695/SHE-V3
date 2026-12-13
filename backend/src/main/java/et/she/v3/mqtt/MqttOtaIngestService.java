package et.she.v3.mqtt;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import et.she.v3.entity.Node;
import et.she.v3.entity.OtaApproval;
import et.she.v3.ota.OtaRollupService;
import et.she.v3.repository.NodeRepository;
import et.she.v3.repository.OtaApprovalRepository;
import et.she.v3.websocket.WsEventBus;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;

import java.util.List;
import java.util.UUID;

/**
 * MQTT ingest for the OTA aggregate: `ota/status` (device lifecycle reports)
 * and `ota/progress` (download/flash percentage).
 *
 * <p>QUA-13 — split out of MqttSubscriberService (16 constructor deps) along
 * its natural seams; the handlers moved verbatim. Reads/writes join the RLS
 * transaction opened by {@code MqttSubscriberService.processMessageWithRls};
 * the local {@code txTemplate} (REQUIRED propagation) joins that same
 * transaction, exactly as the nested template calls did before the split.</p>
 */
@Service
public class MqttOtaIngestService {

    private static final Logger log = LoggerFactory.getLogger(MqttOtaIngestService.class);

    private final ObjectMapper objectMapper;
    private final NodeRepository nodeRepository;
    private final OtaApprovalRepository otaApprovalRepository;
    private final OtaRollupService otaRollupService;
    private final WsEventBus wsEventBus;
    private final TransactionTemplate txTemplate;

    public MqttOtaIngestService(ObjectMapper objectMapper,
                                NodeRepository nodeRepository,
                                OtaApprovalRepository otaApprovalRepository,
                                OtaRollupService otaRollupService,
                                WsEventBus wsEventBus,
                                PlatformTransactionManager txManager) {
        this.objectMapper = objectMapper;
        this.nodeRepository = nodeRepository;
        this.otaApprovalRepository = otaApprovalRepository;
        this.otaRollupService = otaRollupService;
        this.wsEventBus = wsEventBus;
        this.txTemplate = new TransactionTemplate(txManager);
    }

    /**
     * ota/status — device reports OTA lifecycle (downloading/flashing/complete/failed).
     * Update ota_approvals + push WebSocket ota.progress.
     */
    public void handleOtaStatus(String mac, String payload) throws Exception {
        JsonNode root = objectMapper.readTree(payload);
        String status = root.path("status").asText();
        String version = root.path("version").asText();
        String error = root.path("error").asText(null);

        log.info("OTA status: mac={} status={} version={}", mac, status, version);
        var nodeOpt = nodeRepository.findByNormalizedMac(mac);
        UUID tenantId = nodeOpt.map(Node::getTenantId).orElse(null);
        UUID homeId = nodeOpt.map(Node::getHomeId).orElse(null);

        wsEventBus.publishOtaProgress(tenantId, homeId, mac, status, null, version);

        // Persist it. This handler previously only logged and pushed a WebSocket event, so
        // ota_approvals was never written and ota_batches stayed ROLLING forever — a rollout
        // that had genuinely succeeded looked permanently in progress in the admin view.
        nodeOpt.ifPresent(node -> recordOtaStatus(node, status, error));
    }

    /**
     * Device ota/status → ota_approvals, then roll the batch up when nothing is left in flight.
     *
     * The device sends only its MAC, a version and a status — never a batch id — so the
     * approval is resolved via findActiveByNode().
     */
    private void recordOtaStatus(Node node, String status, String error) {
        try {
            txTemplate.execute(tx -> {
                List<OtaApproval> active = otaApprovalRepository.findActiveByNode(node.getId());
                if (active.isEmpty()) {
                    log.debug("OTA status '{}' for node {} but no in-flight approval",
                            status, node.getNodeId());
                    return null;
                }
                OtaApproval approval = active.get(0);   // newest first, see the query

                switch (status) {
                    case "downloading" -> otaApprovalRepository.updateDeployment(
                            approval.getId(), "IN_PROGRESS", "DOWNLOADING", approval.getProgress());
                    case "rebooting" -> otaApprovalRepository.updateDeployment(
                            approval.getId(), "IN_PROGRESS", "REBOOTING", 100);
                    case "success" -> otaApprovalRepository.updateTerminal(
                            approval.getId(), "COMPLETED", null);
                    case "failed" -> otaApprovalRepository.updateTerminal(
                            approval.getId(), "FAILED", error);
                    default -> log.warn("Unknown ota/status '{}' from node {}", status, node.getNodeId());
                }
                otaRollupService.rollUp(approval.getBatchId());
                return null;
            });
        } catch (Exception e) {
            log.error("Failed to record OTA status for node {}: {}", node.getNodeId(), e.getMessage());
        }
    }

    /**
     * ota/progress — device reports OTA download/flash percentage.
     */
    public void handleOtaProgress(String mac, String payload) throws Exception {
        JsonNode root = objectMapper.readTree(payload);
        int percent = root.path("percent").asInt();
        long bytesDone = root.path("bytes_done").asLong();
        long bytesTotal = root.path("bytes_total").asLong();

        log.debug("OTA progress: mac={} {}% ({}/{})", mac, percent, bytesDone, bytesTotal);
        var nodeOpt = nodeRepository.findByNormalizedMac(mac);
        UUID tenantId = nodeOpt.map(Node::getTenantId).orElse(null);
        UUID homeId = nodeOpt.map(Node::getHomeId).orElse(null);

        wsEventBus.publishOtaProgress(tenantId, homeId, mac, "IN_PROGRESS", percent, null);

        // Persist the percentage too — otherwise ota_approvals.progress stays 0 and an
        // operator watching the rollout sees no movement.
        nodeOpt.ifPresent(node -> {
            try {
                txTemplate.execute(tx -> {
                    List<OtaApproval> active = otaApprovalRepository.findActiveByNode(node.getId());
                    if (!active.isEmpty()) {
                        OtaApproval a = active.get(0);
                        otaApprovalRepository.updateProgress(a.getId(), "DOWNLOADING", percent);
                    }
                    return null;
                });
            } catch (Exception e) {
                log.debug("Could not record OTA progress for node {}: {}", node.getNodeId(), e.getMessage());
            }
        });
    }
}
