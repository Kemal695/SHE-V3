package et.she.v3.controller;

import et.she.v3.entitlement.EntitlementGuard;
import io.micrometer.core.instrument.Counter;
import io.micrometer.core.instrument.MeterRegistry;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * The shadow-diff report (Wave 2, P0-4 — V3.4 review).
 *
 * <p>All seven enforcement points now default to SHADOW: the entitlement
 * engine runs on every checked action, disagreements are logged and counted,
 * and nothing is blocked. That only earns enforce if someone can SEE the
 * disagreement rate — "it's in the metrics somewhere" is how a rollout gets
 * flipped to enforce on vibes and 403s paying customers.
 *
 * <p>This endpoint aggregates what {@link EntitlementGuard} already emits:
 *
 * <ul>
 *   <li>{@code ent.check.evaluations} (tags: point, mode) — denominator</li>
 *   <li>{@code ent.shadow.denials}   (tags: point, key)   — numerator, per rule</li>
 *   <li>{@code ent.enforce.denials}  (tags: point, key)   — real denials once a point graduates</li>
 * </ul>
 *
 * <p>Counts are cumulative since process start (Micrometer counters) — the
 * report says so, and a restart resets the evidence. The graduation rule is
 * stated in the response so nobody has to remember it: a point is a candidate
 * for enforce when it shows a healthy evaluation count and ZERO shadow
 * denials across a meaningful window of real traffic.
 *
 * <p>Authorization: platform roles only — the /api/admin/** matcher in
 * SecurityConfig (P0-6) covers this endpoint; no separate check needed.
 */
@RestController
@RequestMapping("/api/admin/entitlements")
public class AdminEntitlementReportController {

    private static final Logger log = LoggerFactory.getLogger(AdminEntitlementReportController.class);

    /** The seven enforcement points from application.yml (ent.check.<point>.mode). */
    public static final List<String> POINTS = List.of(
            "devices", "devices_per_home", "automations", "scenes", "members", "homes", "energy");

    private final EntitlementGuard guard;
    private final MeterRegistry metrics;

    public AdminEntitlementReportController(EntitlementGuard guard, MeterRegistry metrics) {
        this.guard = guard;
        this.metrics = metrics;
    }

    @GetMapping("/shadow-report")
    public Map<String, Object> shadowReport() {
        List<Map<String, Object>> points = new ArrayList<>();
        long totalShadow = 0;
        long totalEvals = 0;

        for (String point : POINTS) {
            long evals = sum("ent.check.evaluations", point);
            long shadow = sum("ent.shadow.denials", point);
            long enforce = sum("ent.enforce.denials", point);
            totalEvals += evals;
            totalShadow += shadow;

            Map<String, Object> row = new LinkedHashMap<>();
            row.put("point", point);
            row.put("mode", guard.modeFor(point).name().toLowerCase());
            row.put("evaluations", evals);
            row.put("shadowDenials", shadow);
            row.put("enforceDenials", enforce);
            row.put("shadowDiffRate", evals == 0 ? null : round((double) shadow / evals));
            row.put("shadowDenialsByRule", denialsByRule("ent.shadow.denials", point));
            row.put("candidateForEnforce", evals > 0 && shadow == 0);
            points.add(row);
        }

        Map<String, Object> report = new LinkedHashMap<>();
        report.put("window", "cumulative since process start (counters reset on restart)");
        report.put("graduationRule",
                "a point may move to ENT_CHECK_<POINT>_MODE=enforce only after a meaningful "
                        + "window of real traffic (a week of staging) shows evaluations > 0 and "
                        + "zero shadow denials; roll back with the same variable, no deploy");
        report.put("totalEvaluations", totalEvals);
        report.put("totalShadowDenials", totalShadow);
        report.put("points", points);
        log.info("Shadow report served: {} evaluations, {} shadow denials across {} points",
                totalEvals, totalShadow, POINTS.size());
        return report;
    }

    /** Sum all counters of a meter for a point, across the meter's other tag values. */
    private long sum(String meter, String point) {
        double total = 0;
        for (Counter c : metrics.find(meter).tag("point", point).counters()) {
            total += c.count();
        }
        return Math.round(total);
    }

    /** Per-rule (catalog key) breakdown of denials for a point. */
    private Map<String, Long> denialsByRule(String meter, String point) {
        Map<String, Long> byRule = new LinkedHashMap<>();
        for (Counter c : metrics.find(meter).tag("point", point).counters()) {
            String key = c.getId().getTag("key");
            if (key != null) {
                byRule.merge(key, Math.round(c.count()), Long::sum);
            }
        }
        return byRule;
    }

    private static double round(double v) {
        return Math.round(v * 10_000.0) / 10_000.0;
    }
}
