package et.she.v3.controller;

import et.she.v3.entitlement.EntitlementGuard;
import io.micrometer.core.instrument.simple.SimpleMeterRegistry;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

/**
 * Unit test for the shadow-diff report (Wave 2, P0-4).
 *
 * <p>The report is the graduation gate for enforcement: a point may move to
 * enforce only on evidence (evaluations > 0, zero shadow denials over a real
 * window). These tests pin the arithmetic and the gate logic against a
 * SimpleMeterRegistry filled the way EntitlementGuard fills the real one.
 */
class AdminEntitlementReportTest {

    private SimpleMeterRegistry registry;
    private EntitlementGuard guard;
    private AdminEntitlementReportController controller;

    @BeforeEach
    void setUp() {
        registry = new SimpleMeterRegistry();
        guard = mock(EntitlementGuard.class);
        controller = new AdminEntitlementReportController(guard, registry);
        when(guard.modeFor("devices")).thenReturn(EntitlementGuard.Mode.SHADOW);
        when(guard.modeFor("automations")).thenReturn(EntitlementGuard.Mode.OFF);
        for (String p : List.of("devices_per_home", "scenes", "members", "homes", "energy")) {
            when(guard.modeFor(p)).thenReturn(EntitlementGuard.Mode.SHADOW);
        }
    }

    @Test
    @DisplayName("Report aggregates evaluations + shadow denials per point and computes the diff rate")
    void aggregatesPerPoint() {
        // 10 evaluations, 2 shadow denials on devices (two different rules)
        registry.counter("ent.check.evaluations", "point", "devices", "mode", "SHADOW").increment(10);
        registry.counter("ent.shadow.denials", "point", "devices", "key", "devices.total").increment(1);
        registry.counter("ent.shadow.denials", "point", "devices", "key", "devices.per_home").increment(1);

        Map<String, Object> report = controller.shadowReport();

        assertEquals(10L, report.get("totalEvaluations"));
        assertEquals(2L, report.get("totalShadowDenials"));

        Map<String, Object> devices = point(report, "devices");
        assertEquals("shadow", devices.get("mode"));
        assertEquals(10L, devices.get("evaluations"));
        assertEquals(2L, devices.get("shadowDenials"));
        assertEquals(0.2, devices.get("shadowDiffRate"));
        Map<String, Long> byRule = (Map<String, Long>) devices.get("shadowDenialsByRule");
        assertEquals(1L, byRule.get("devices.total"));
        assertEquals(1L, byRule.get("devices.per_home"));
        assertFalse((Boolean) devices.get("candidateForEnforce"), "2 denials -> NOT a candidate");
    }

    @Test
    @DisplayName("A point with traffic and zero denials is a candidate for enforce")
    void cleanPointIsCandidate() {
        registry.counter("ent.check.evaluations", "point", "scenes", "mode", "SHADOW").increment(42);

        Map<String, Object> scenes = point(controller.shadowReport(), "scenes");
        assertEquals(42L, scenes.get("evaluations"));
        assertEquals(0L, scenes.get("shadowDenials"));
        assertTrue((Boolean) scenes.get("candidateForEnforce"));
    }

    @Test
    @DisplayName("A point with NO traffic yet is not a candidate (no evidence either way)")
    void silentPointIsNotCandidate() {
        Map<String, Object> energy = point(controller.shadowReport(), "energy");
        assertEquals(0L, energy.get("evaluations"));
        assertNull(energy.get("shadowDiffRate"), "diff rate is undefined with zero evaluations");
        assertFalse((Boolean) energy.get("candidateForEnforce"));
    }

    @Test
    @DisplayName("Counters with the same point but different mode tags are summed (mode transitions)")
    void sumsAcrossModeTags() {
        registry.counter("ent.check.evaluations", "point", "devices", "mode", "SHADOW").increment(3);
        registry.counter("ent.check.evaluations", "point", "devices", "mode", "ENFORCE").increment(4);
        registry.counter("ent.enforce.denials", "point", "devices", "key", "devices.total").increment(2);

        Map<String, Object> devices = point(controller.shadowReport(), "devices");
        assertEquals(7L, devices.get("evaluations"), "3 shadow + 4 enforce evaluations");
        assertEquals(2L, devices.get("enforceDenials"), "real denials once graduated show up too");
    }

    @Test
    @DisplayName("All seven enforcement points are always present, in config order")
    void coversAllSevenPoints() {
        List<Map<String, String>> rows = (List<Map<String, String>>) controller.shadowReport().get("points");
        assertEquals(7, rows.size());
        assertEquals("devices", rows.get(0).get("point"));
        assertEquals("energy", rows.get(6).get("point"));
    }

    private static Map<String, Object> point(Map<String, Object> report, String name) {
        return ((List<Map<String, Object>>) report.get("points")).stream()
                .filter(p -> name.equals(p.get("point")))
                .findFirst().orElseThrow();
    }
}
