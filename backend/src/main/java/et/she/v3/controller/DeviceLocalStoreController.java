package et.she.v3.controller;

import com.fasterxml.jackson.databind.JsonNode;
import et.she.v3.entity.DeviceLocalStore;
import et.she.v3.errors.SheException;
import et.she.v3.repository.DeviceLocalStoreRepository;
import et.she.v3.repository.NodeRepository;
import jakarta.transaction.Transactional;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

import java.time.Instant;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;

/**
 * Device-local store endpoints — the cloud's view of what each board runs
 * OFFLINE (its own schedules, scenes and rules).
 *
 * R4/R5 of the local-first platform: the board executes these with no
 * internet; this API makes them visible and reconcilable from the app the
 * moment connectivity returns. Tenant isolation via RLS, like SceneController.
 *
 *   GET  /api/v3/nodes/{nodeId}/local-store            → all kinds
 *   GET  /api/v3/nodes/{nodeId}/local-store/{kind}     → one kind
 *   PUT  /api/v3/nodes/{nodeId}/local-store/{kind}     → reconcile after LAN edits
 *
 * kind ∈ {schedules, scenes, rules}. The device remains authoritative: rows
 * are normally written by the MQTT ingestion path (MqttSubscriberService) and
 * this PUT only converges the mirror after the app confirms the board already
 * applied the same change over the LAN.
 */
@RestController
@RequestMapping("/api/v3")
public class DeviceLocalStoreController {

    /** Keep in sync with the firmware report kinds and the migration CHECK. */
    private static final Set<String> VALID_KINDS = Set.of("schedules", "scenes", "rules");

    private final DeviceLocalStoreRepository storeRepo;
    private final NodeRepository nodeRepo;

    public DeviceLocalStoreController(DeviceLocalStoreRepository storeRepo,
                                      NodeRepository nodeRepo) {
        this.storeRepo = storeRepo;
        this.nodeRepo = nodeRepo;
    }

    @GetMapping("/nodes/{nodeId}/local-store")
    @Transactional
    public ResponseEntity<Map<String, Object>> list(@PathVariable UUID nodeId) {
        requireNode(nodeId);
        List<Map<String, Object>> data = storeRepo.findAllByNodeId(nodeId).stream()
                .map(s -> Map.<String, Object>of(
                        "kind", s.getKind(),
                        "payload", s.getPayload(),
                        "reported_at", s.getReportedAt().toString()))
                .toList();
        return ResponseEntity.ok(Map.of("data", data));
    }

    @GetMapping("/nodes/{nodeId}/local-store/{kind}")
    @Transactional
    public ResponseEntity<Map<String, Object>> get(@PathVariable UUID nodeId,
                                                   @PathVariable String kind) {
        requireNode(nodeId);
        validateKind(kind);
        var row = storeRepo.findByNodeIdAndKind(nodeId, kind)
                .orElseThrow(() -> new SheException("NOT_FOUND",
                        "No " + kind + " reported for this node", 404));
        return ResponseEntity.ok(Map.of("data", Map.of(
                "kind", row.getKind(),
                "payload", row.getPayload(),
                "reported_at", row.getReportedAt().toString())));
    }

    /**
     * Reconcile the mirror after an offline LAN edit. Body = the device's own
     * report payload (the app forwards what it just wrote to the board, so the
     * mirror converges even if the board's next report is delayed until its
     * reconnect). Not a command channel: nothing is pushed to the device here.
     */
    @PutMapping("/nodes/{nodeId}/local-store/{kind}")
    @Transactional
    public ResponseEntity<Map<String, Object>> put(@PathVariable UUID nodeId,
                                                   @PathVariable String kind,
                                                   @RequestBody JsonNode payload) {
        var node = requireNode(nodeId);
        validateKind(kind);
        if (payload == null || payload.isNull() || payload.isEmpty()) {
            throw new SheException("VALIDATION_ERROR", "Empty payload", 422);
        }

        var row = storeRepo.findByNodeIdAndKind(nodeId, kind).orElseGet(() -> {
            DeviceLocalStore fresh = new DeviceLocalStore();
            fresh.setTenantId(node.getTenantId());
            fresh.setNodeId(nodeId);
            fresh.setKind(kind);
            return fresh;
        });
        row.setPayload(payload);
        row.setReportedAt(Instant.now());
        storeRepo.save(row);
        return ResponseEntity.ok(Map.of("data", Map.of("kind", kind, "stored", true)));
    }

    // ---- helpers ------------------------------------------------------------

    private et.she.v3.entity.Node requireNode(UUID nodeId) {
        return nodeRepo.findById(nodeId)
                .orElseThrow(() -> new SheException("NOT_FOUND", "Unknown node", 404));
    }

    private void validateKind(String kind) {
        if (!VALID_KINDS.contains(kind)) {
            throw new SheException("VALIDATION_ERROR",
                    "kind must be one of " + VALID_KINDS, 400);
        }
    }
}
