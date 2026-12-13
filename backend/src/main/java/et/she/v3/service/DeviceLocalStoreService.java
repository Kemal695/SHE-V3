package et.she.v3.service;

import com.fasterxml.jackson.databind.JsonNode;
import et.she.v3.entity.DeviceLocalStore;
import et.she.v3.entity.Node;
import et.she.v3.errors.SheException;
import et.she.v3.repository.DeviceLocalStoreRepository;
import et.she.v3.repository.NodeRepository;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Instant;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;

/**
 * Cloud mirror of each board's OFFLINE stores (local-first kit R4/R5).
 *
 * <p>QUA-13/QUA-12 — the repository access behind
 * {@code GET/PUT /api/v3/nodes/{nodeId}/local-store} used to live in
 * {@code DeviceLocalStoreController}; it moved here so the controller only
 * touches DTOs + services.</p>
 *
 * <p>V3.4 review H1 — every path authorizes the CALLER against the node's home
 * ({@code requireNodeAccess}); tenant RLS alone gives no customer isolation in
 * the shared B2C tenant.</p>
 */
@Service
public class DeviceLocalStoreService {

    /** Keep in sync with the firmware report kinds and the migration CHECK. */
    private static final Set<String> VALID_KINDS = Set.of("schedules", "scenes", "rules");

    private final DeviceLocalStoreRepository storeRepo;
    private final NodeRepository nodeRepo;
    private final NodeService nodeService;

    public DeviceLocalStoreService(DeviceLocalStoreRepository storeRepo,
                                   NodeRepository nodeRepo,
                                   NodeService nodeService) {
        this.storeRepo = storeRepo;
        this.nodeRepo = nodeRepo;
        this.nodeService = nodeService;
    }

    @Transactional
    public List<DeviceLocalStore> listByNode(UUID nodeId) {
        nodeService.requireNodeAccess(nodeId, "GUEST");   // V3.4 review H1
        requireNode(nodeId);
        return storeRepo.findAllByNodeId(nodeId);
    }

    @Transactional
    public DeviceLocalStore getByKind(UUID nodeId, String kind) {
        nodeService.requireNodeAccess(nodeId, "GUEST");   // V3.4 review H1
        requireNode(nodeId);
        validateKind(kind);
        return storeRepo.findByNodeIdAndKind(nodeId, kind)
                .orElseThrow(() -> new SheException("NOT_FOUND",
                        "No " + kind + " reported for this node", 404));
    }

    /**
     * Reconcile the mirror after an offline LAN edit: store the device's own
     * report payload verbatim (the board stays authoritative — nothing is
     * pushed to the device here).
     */
    @Transactional
    public DeviceLocalStore put(UUID nodeId, String kind, JsonNode payload) {
        nodeService.requireNodeAccess(nodeId, "MEMBER");   // V3.4 review H1
        Node node = requireNode(nodeId);
        validateKind(kind);
        if (payload == null || payload.isNull() || payload.isEmpty()) {
            throw new SheException("VALIDATION_ERROR", "Empty payload", 422);
        }

        DeviceLocalStore row = storeRepo.findByNodeIdAndKind(nodeId, kind).orElseGet(() -> {
            DeviceLocalStore fresh = new DeviceLocalStore();
            fresh.setTenantId(node.getTenantId());
            fresh.setNodeId(nodeId);
            fresh.setKind(kind);
            return fresh;
        });
        row.setPayload(payload);
        row.setReportedAt(Instant.now());
        return storeRepo.save(row);
    }

    // ---- helpers ------------------------------------------------------------

    private Node requireNode(UUID nodeId) {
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
