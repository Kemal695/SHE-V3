package et.she.v3.controller;

import et.she.v3.service.NodeLocalStatusService;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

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
 * caller can only ask about nodes their tenant already owns. The join itself
 * lives in NodeLocalStatusService (QUA-12).
 */
@RestController
@RequestMapping("/api/v3")
public class NodeLocalStatusController {

    private final NodeLocalStatusService localStatusService;

    public NodeLocalStatusController(NodeLocalStatusService localStatusService) {
        this.localStatusService = localStatusService;
    }

    @GetMapping("/nodes/{nodeId}/local-status")
    public ResponseEntity<Map<String, Object>> get(@PathVariable UUID nodeId) {
        return ResponseEntity.ok(Map.of("data", localStatusService.buildReport(nodeId)));
    }
}
