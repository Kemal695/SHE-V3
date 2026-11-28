package et.she.v3.controller;

import et.she.v3.entity.DeviceLocalStore;
import et.she.v3.errors.SheException;
import et.she.v3.repository.DeviceCertRepository;
import et.she.v3.repository.DeviceLocalStoreRepository;
import et.she.v3.repository.NodeLocalStatusRepository;
import et.she.v3.repository.NodeRepository;
import jakarta.transaction.Transactional;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * P2-6 "local status page" — one endpoint that answers, for ONE board:
 * is its clock trustworthy, how old is its certificate, when did its offline
 * config last reach the cloud ("backup age"), and how healthy is its storage.
 *
 *   GET  /api/v3/nodes/{nodeId}/local-status
 *
 * The response is a JOIN of three real sources — never an inference:
 *
 *   report  the board's own self-assessment (node_local_status, written from
 *           the `local-status` MQTT direction, firmware kit P9): clock
 *           source + measured restore drift, NVS capacity, store counts,
 *           uptime, free heap. Null when the firmware predates the kit —
 *           surfaced as an explicit state, not zeros.
 *   cert    device certificate age from device_certs (the SAME row the
 *           Security tab shows — age_days / days_left computed here).
 *           Null when the node has no cert fingerprint.
 *   mirror  per-store "backup age": when each device-local store
 *           (schedules/scenes/rules) last converged into device_local_store.
 *
 * Tenant isolation via RLS, exactly like DeviceLocalStoreController: the
 * caller can only ask about nodes their tenant already owns.
 */
@RestController
@RequestMapping("/api/v3")
public class NodeLocalStatusController {

    private final NodeLocalStatusRepository statusRepo;
    private final DeviceLocalStoreRepository storeRepo;
    private final DeviceCertRepository certRepo;
    private final NodeRepository nodeRepo;

    public NodeLocalStatusController(NodeLocalStatusRepository statusRepo,
                                     DeviceLocalStoreRepository storeRepo,
                                     DeviceCertRepository certRepo,
                                     NodeRepository nodeRepo) {
        this.statusRepo = statusRepo;
        this.storeRepo = storeRepo;
        this.certRepo = certRepo;
        this.nodeRepo = nodeRepo;
    }

    @GetMapping("/nodes/{nodeId}/local-status")
    @Transactional
    public ResponseEntity<Map<String, Object>> get(@PathVariable UUID nodeId) {
        var node = nodeRepo.findById(nodeId)
                .orElseThrow(() -> new SheException("NOT_FOUND", "Unknown node", 404));

        Map<String, Object> data = new HashMap<>();

        // ---- node presence ------------------------------------------------
        // HashMap, not Map.of — last_seen_at / firmware_version are nullable.
        Map<String, Object> nodeInfo = new HashMap<>();
        nodeInfo.put("online", node.isOnline());
        nodeInfo.put("last_seen_at", node.getLastSeenAt() != null
                ? node.getLastSeenAt().toString() : null);
        nodeInfo.put("firmware_version", node.getFirmwareVersion());
        nodeInfo.put("sku", node.getSku());
        data.put("node", nodeInfo);

        // ---- device report (board self-assessment) ------------------------
        // Absent row = pre-kit firmware (or never connected since): explicit
        // null, so the console shows "no report yet" instead of fake zeros.
        data.put("report", statusRepo.findByNodeId(nodeId).map(row -> {
            Map<String, Object> rep = new HashMap<>();
            rep.put("payload", row.getPayload());
            rep.put("reported_at", row.getReportedAt().toString());
            return (Object) rep;
        }).orElse(null));

        // ---- certificate age ----------------------------------------------
        // Latest row for this node's fingerprint, regardless of status — an
        // EXPIRED or REVOKED cert is exactly what this page must surface, so
        // the "active only" lookup the auth path uses would be wrong here.
        // Null fingerprint (never issued / pre-provisioning) → cert: null.
        Object certInfo = null;
        if (node.getCertFingerprint() != null) {
            var certOpt = certRepo.findFirstByFingerprintOrderByIssuedAtDesc(node.getCertFingerprint());
            if (certOpt.isPresent()) {
                var c = certOpt.get();
                Instant now = Instant.now();
                Map<String, Object> cm = new HashMap<>();
                cm.put("cn", c.getCn());
                cm.put("serial", c.getCertSerial());
                cm.put("status", c.getStatus());
                cm.put("issued_at", c.getIssuedAt() != null ? c.getIssuedAt().toString() : null);
                cm.put("expires_at", c.getExpiresAt() != null ? c.getExpiresAt().toString() : null);
                cm.put("age_days", c.getIssuedAt() != null
                        ? Duration.between(c.getIssuedAt(), now).toDays() : null);
                cm.put("days_left", c.getExpiresAt() != null
                        ? Duration.between(now, c.getExpiresAt()).toDays() : null);
                certInfo = cm;
            }
        }
        data.put("cert", certInfo);

        // ---- mirror ("backup") ages ---------------------------------------
        // When did each device-local store last reach the cloud? That is the
        // honest "backup age" for a board whose real store lives in NVS.
        List<Map<String, Object>> mirror = new ArrayList<>();
        storeRepo.findAllByNodeId(nodeId).stream()
                .sorted(Comparator.comparing(DeviceLocalStore::getKind))
                .forEach(row -> {
                    Map<String, Object> m = new HashMap<>();
                    m.put("kind", row.getKind());
                    m.put("reported_at", row.getReportedAt().toString());
                    m.put("age_s", Math.max(0,
                            Duration.between(row.getReportedAt(), Instant.now()).toSeconds()));
                    mirror.add(m);
                });
        data.put("mirror", mirror);

        return ResponseEntity.ok(Map.of("data", data));
    }
}
