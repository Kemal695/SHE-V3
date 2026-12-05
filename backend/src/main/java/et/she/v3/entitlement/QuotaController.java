package et.she.v3.entitlement;

import et.she.v3.security.AuthenticatedUser;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RestController;

import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Customer-facing quota conformance API (V53).
 *
 * <pre>
 *   GET  /api/v3/me/quota            live per-key conformance status
 *   PUT  /api/v3/me/quota/keepers    choose which resources survive a lock
 * </pre>
 *
 * <p>The quota endpoint is what the mobile banner and the keeper picker are
 * built on: per countable key it reports the plan limit, the active/locked
 * counts, the grace clock and the customer's resources with their lock/keeper
 * flags. It is a pure read — the sweep itself runs nightly (or on admin
 * trigger), so reading your own quota can never lock anything.
 */
@RestController
public class QuotaController {

    private final QuotaSweepService sweep;

    public QuotaController(QuotaSweepService sweep) {
        this.sweep = sweep;
    }

    @GetMapping("/api/v3/me/quota")
    public ResponseEntity<Map<String, Object>> quota() {
        return ResponseEntity.ok(toSnapshot(sweep.status(currentUser().userId())));
    }

    public record KeepersRequest(String key, List<UUID> keepIds) {}

    @PutMapping("/api/v3/me/quota/keepers")
    public ResponseEntity<Map<String, Object>> keepers(@RequestBody KeepersRequest req) {
        if (req == null || req.key() == null || req.key().isBlank()) {
            throw new IllegalArgumentException("key is required");
        }
        QuotaSweepService.KeyStatus ks =
                sweep.setKeepers(currentUser().userId(), req.key().trim(), req.keepIds());
        return ResponseEntity.ok(Map.of("data", toKey(ks)));
    }

    // ── payload builders (shared shape with the admin twin) ───────────────────

    static Map<String, Object> toSnapshot(QuotaSweepService.QuotaSnapshot s) {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("mode", s.mode());
        body.put("graceDays", s.graceDays());
        body.put("overLimit", s.overLimit());
        body.put("keys", s.keys().stream().map(QuotaController::toKey).toList());
        return body;
    }

    static Map<String, Object> toKey(QuotaSweepService.KeyStatus k) {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("key", k.key());
        m.put("resourceType", k.resourceType());
        m.put("limit", k.limit());
        m.put("total", k.total());
        m.put("active", k.active());
        m.put("locked", k.locked());
        m.put("state", k.state());
        m.put("overSince", k.overSince());
        m.put("graceUntil", k.graceUntil());
        m.put("overBy", k.overBy());
        m.put("resources", k.resources().stream().map(r -> {
            Map<String, Object> row = new LinkedHashMap<>();
            row.put("id", r.id());
            row.put("name", r.name());
            row.put("locked", r.locked());
            row.put("keeper", r.keeper());
            return row;
        }).toList());
        return m;
    }

    private AuthenticatedUser currentUser() {
        return (AuthenticatedUser) SecurityContextHolder.getContext()
                .getAuthentication().getPrincipal();
    }
}
