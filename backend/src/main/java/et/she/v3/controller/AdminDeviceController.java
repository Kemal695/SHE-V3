package et.she.v3.controller;

import et.she.v3.admin.AdminDeviceService;
import et.she.v3.entity.DeviceCert;
import et.she.v3.entity.Node;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Admin device management endpoints.
 * V3-ADMIN-PLATFORM §4.3.
 *
 *   GET    /api/admin/devices              — list (RLS-scoped to tenant)
 *   GET    /api/admin/devices/{id}        — detail
 *   POST   /api/admin/devices/{id}/quarantine     — quarantine compromised device
 *   POST   /api/admin/devices/{id}/unquarantine  — unquarantine
 *   DELETE /api/admin/devices/{id}                — soft delete
 *   GET    /api/admin/devices/{id}/cert           — view cert info
 *   POST   /api/admin/devices/{id}/revoke-cert    — revoke device cert (calls step-ca)
 */
@RestController
@RequestMapping("/api/admin/devices")
public class AdminDeviceController {

    private final AdminDeviceService adminDeviceService;

    public AdminDeviceController(AdminDeviceService adminDeviceService) {
        this.adminDeviceService = adminDeviceService;
    }

    @GetMapping
    public ResponseEntity<Map<String, Object>> list() {
        // RLS is set by TenantContextAspect — the service's query is
        // auto-filtered (TENANT_ADMIN sees own tenant devices).
        List<Node> nodes = adminDeviceService.listActiveNodes();
        var data = nodes.stream()
                .map(this::toResponse)
                .toList();
        return ResponseEntity.ok(Map.of("data", data));
    }

    @GetMapping("/{id}")
    public ResponseEntity<Map<String, Object>> getById(@PathVariable UUID id) {
        Node node = adminDeviceService.getActiveNode(id);
        return ResponseEntity.ok(Map.of("data", toResponse(node)));
    }

    @PostMapping("/{id}/quarantine")
    public ResponseEntity<Map<String, Object>> quarantine(@PathVariable UUID id,
                                                            @RequestBody(required = false) Map<String, String> body) {
        adminDeviceService.setQuarantined(id, true);
        return ResponseEntity.ok(Map.of("data", Map.of(
                "id", id,
                "status", "quarantined",
                "reason", body != null ? body.getOrDefault("reason", "") : ""
        )));
    }

    @PostMapping("/{id}/unquarantine")
    public ResponseEntity<Map<String, Object>> unquarantine(@PathVariable UUID id) {
        adminDeviceService.setQuarantined(id, false);
        return ResponseEntity.ok(Map.of("data", Map.of(
                "id", id,
                "status", "active"
        )));
    }

    @DeleteMapping("/{id}")
    public ResponseEntity<Void> delete(@PathVariable UUID id) {
        adminDeviceService.softDelete(id);
        return ResponseEntity.noContent().build();
    }

    @GetMapping("/{id}/cert")
    public ResponseEntity<Map<String, Object>> getCert(@PathVariable UUID id) {
        DeviceCert cert = adminDeviceService.viewCert(id);
        // HashMap, not Map.of — revoked_at is null for active certs and Map.of rejects null values
        Map<String, Object> data = new java.util.HashMap<>();
        data.put("cn", cert.getCn());
        data.put("serial", cert.getCertSerial());
        data.put("fingerprint", cert.getFingerprint());
        data.put("status", cert.getStatus());
        data.put("issued_at", cert.getIssuedAt() != null ? cert.getIssuedAt().toString() : null);
        data.put("expires_at", cert.getExpiresAt() != null ? cert.getExpiresAt().toString() : null);
        data.put("revoked_at", cert.getRevokedAt() != null ? cert.getRevokedAt().toString() : null);
        return ResponseEntity.ok(Map.of("data", data));
    }

    @PostMapping("/{id}/revoke-cert")
    public ResponseEntity<Map<String, Object>> revokeCert(@PathVariable UUID id,
                                                            @RequestBody(required = false) Map<String, String> body) {
        String reason = body != null ? body.getOrDefault("reason", "key_compromise") : "key_compromise";
        // QUA-14's post-revocation CRL publication check lives in
        // AdminDeviceService.revokeCert (carried over from the pr62 controller
        // when QUA-12 moved the data access into the service).
        AdminDeviceService.RevokedCert revoked = adminDeviceService.revokeCert(id, reason);

        return ResponseEntity.ok(Map.of("data", Map.of(
                "id", revoked.nodeId(),
                "cert_serial", revoked.certSerial(),
                "status", "revoked",
                "reason", revoked.reason()
        )));
    }

    private Map<String, Object> toResponse(Node n) {
        return Map.of(
                "id", n.getId(),
                "node_id", n.getNodeId(),
                "mac_address", n.getMacAddress(),
                "sku", n.getSku(),
                "name", n.getName(),
                "is_online", n.isOnline(),
                "firmware_version", n.getFirmwareVersion() != null ? n.getFirmwareVersion() : "",
                "last_seen_at", n.getLastSeenAt() != null ? n.getLastSeenAt().toString() : "",
                "provisioned_at", n.getProvisionedAt() != null ? n.getProvisionedAt().toString() : ""
        );
    }
}
