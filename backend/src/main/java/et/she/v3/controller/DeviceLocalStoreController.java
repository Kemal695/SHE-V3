package et.she.v3.controller;

import com.fasterxml.jackson.databind.JsonNode;
import et.she.v3.dto.LocalStoreDtos;
import et.she.v3.entity.DeviceLocalStore;
import et.she.v3.service.DeviceLocalStoreService;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

import java.util.List;
import java.util.Map;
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

    private final DeviceLocalStoreService localStoreService;

    public DeviceLocalStoreController(DeviceLocalStoreService localStoreService) {
        this.localStoreService = localStoreService;
    }

    @GetMapping("/nodes/{nodeId}/local-store")
    public ResponseEntity<Map<String, Object>> list(@PathVariable UUID nodeId) {
        List<DeviceLocalStore> stores = localStoreService.listByNode(nodeId);
        List<LocalStoreDtos.StoreEntry> data = stores.stream()
                .map(this::toEntry)
                .toList();
        return ResponseEntity.ok(Map.of("data", data));
    }

    @GetMapping("/nodes/{nodeId}/local-store/{kind}")
    public ResponseEntity<Map<String, Object>> get(@PathVariable UUID nodeId,
                                                   @PathVariable String kind) {
        DeviceLocalStore row = localStoreService.getByKind(nodeId, kind);
        return ResponseEntity.ok(Map.of("data", toEntry(row)));
    }

    /**
     * Reconcile the mirror after an offline LAN edit. Body = the device's own
     * report payload (the app forwards what it just wrote to the board, so the
     * mirror converges even if the board's next report is delayed until its
     * reconnect). Not a command channel: nothing is pushed to the device here.
     */
    @PutMapping("/nodes/{nodeId}/local-store/{kind}")
    public ResponseEntity<Map<String, Object>> put(@PathVariable UUID nodeId,
                                                   @PathVariable String kind,
                                                   @RequestBody JsonNode payload) {
        localStoreService.put(nodeId, kind, payload);
        return ResponseEntity.ok(Map.of("data", new LocalStoreDtos.StoreAck(kind, true)));
    }

    private LocalStoreDtos.StoreEntry toEntry(DeviceLocalStore s) {
        return new LocalStoreDtos.StoreEntry(
                s.getKind(),
                s.getPayload(),
                s.getReportedAt().toString());
    }
}
