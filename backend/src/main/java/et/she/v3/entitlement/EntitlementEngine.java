package et.she.v3.entitlement;

import java.time.Instant;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * The Access Evaluation Engine (layer 4) — a <b>pure function</b>.
 *
 * <p>No I/O, no clock reads, no globals: {@link EvaluationInput#now()} is the only
 * clock. That is what makes the whole entitlement system testable, and it is
 * defect D-15 in the design review.
 *
 * <p>Priority chain (memorise this):
 * <pre>
 *   customer override  &gt;  tenant override  &gt;  campaign  &gt;  plan baseline  &gt;  Free
 * </pre>
 *
 * <p>Java port of {@code reference/engine.ts} from the entitlements package. The
 * twenty golden tests in {@code EntitlementEngineTest} are the executable spec —
 * port them together with any change, never instead of one.
 */
public final class EntitlementEngine {

    /** Numeric sentinel for "no cap". The only legal negative value. */
    public static final int UNLIMITED = -1;

    private EntitlementEngine() {}

    /** Which baseline applies, and where it came from. */
    public record Baseline(Map<String, EntitlementValue> base, LineageSource source) {}

    /** Result of a quota check. {@code limit} is {@code null} for non-numeric keys. */
    public record LimitCheck(boolean allowed, Integer limit) {}

    // ───────────────────────────────────────────────────────────────────────────
    // Baseline (subscription state matrix, D-04 + D-26)
    // ───────────────────────────────────────────────────────────────────────────

    public static Baseline resolveBaseline(EvaluationInput in) {
        SubscriptionSnapshot sub = in.subscription();
        Instant now = in.now();

        if (sub == null) {
            return free(in);                                    // D-26: no row = Free
        }
        Map<String, EntitlementValue> paid = in.planEntitlements() != null
                ? in.planEntitlements()
                : in.freeEntitlements();

        return switch (sub.status()) {
            case TRIALING, ACTIVE -> new Baseline(paid, LineageSource.PLAN);
            // Missing graceUntil means "still within grace" — fail safe to the paid tier.
            case PAST_DUE -> (sub.graceUntil() == null || now.isBefore(sub.graceUntil()))
                    ? new Baseline(paid, LineageSource.PLAN)
                    : free(in);
            case CANCELED -> (sub.periodEnd() != null && now.isBefore(sub.periodEnd()))
                    ? new Baseline(paid, LineageSource.PLAN)
                    : free(in);
            case EXPIRED, PAUSED -> free(in);
        };
    }

    private static Baseline free(EvaluationInput in) {
        Map<String, EntitlementValue> f = in.freeEntitlements() != null
                ? in.freeEntitlements()
                : Map.of();
        return new Baseline(f, LineageSource.FREE_FALLBACK);
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Overrides (one winner per key, D-01)
    // ───────────────────────────────────────────────────────────────────────────

    /** Lazy time-window check. Expiry is inclusive: {@code now >= expiresAt} is expired. */
    static boolean isEffective(EntitlementOverride o, Instant now) {
        if (o.status() != OverrideStatus.ACTIVE) {
            return false;
        }
        if (now.isBefore(o.startsAt())) {
            return false;
        }
        return o.expiresAt() == null || now.isBefore(o.expiresAt());
    }

    /**
     * Winner selection for one key: customer scope beats tenant scope; within a
     * scope, higher priority, then earlier start, then id — fully deterministic.
     *
     * <p>After the one-active-per-key invariant there is at most one candidate per
     * scope. This method stays defensive for dirty data rather than trusting it.
     */
    static EntitlementOverride pickWinner(
            List<EntitlementOverride> customerOverrides,
            List<EntitlementOverride> tenantOverrides,
            String key,
            Instant now) {

        EntitlementOverride fromCustomer = best(customerOverrides, key, now);
        return fromCustomer != null ? fromCustomer : best(tenantOverrides, key, now);
    }

    private static EntitlementOverride best(List<EntitlementOverride> list, String key, Instant now) {
        return list.stream()
                .filter(o -> o.entitlementKey().equals(key) && isEffective(o, now))
                .min(Comparator
                        .comparingInt(EntitlementOverride::priority).reversed()
                        .thenComparing(EntitlementOverride::startsAt)
                        .thenComparing(o -> o.id() == null ? "" : o.id().toString()))
                .orElse(null);
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Operation semantics (05 §5)
    // ───────────────────────────────────────────────────────────────────────────

    /**
     * Apply one override to the current value.
     *
     * <p>Returns {@code null} when the operation cannot apply (e.g. INCREASE on a
     * boolean key) — the caller keeps the previous value and a warning is recorded.
     * Type mismatches are defensive no-ops here; they are rejected at creation time
     * with 422 TYPE_MISMATCH.
     */
    public static EntitlementValue applyOperation(
            EntitlementValue current,
            EntitlementOverride o,
            List<String> warnings) {

        return switch (o.operation()) {
            case ENABLE -> EntitlementValue.flag(true);
            case DISABLE -> EntitlementValue.flag(false);
            case SET_UNLIMITED -> EntitlementValue.num(UNLIMITED);
            case REPLACE, TEMPORARY_GRANT -> o.value();
            case INCREASE -> {
                if (!(current instanceof EntitlementValue.Num cur)
                        || !(o.value() instanceof EntitlementValue.Num delta)) {
                    warnings.add("INCREASE on non-numeric key '" + o.entitlementKey() + "' — no-op");
                    yield null;
                }
                // unlimited + x = unlimited
                yield cur.isUnlimited() ? cur : EntitlementValue.num(cur.value() + delta.value());
            }
            case DECREASE -> {
                if (!(current instanceof EntitlementValue.Num cur)
                        || !(o.value() instanceof EntitlementValue.Num delta)) {
                    warnings.add("DECREASE on non-numeric key '" + o.entitlementKey() + "' — no-op");
                    yield null;
                }
                if (cur.isUnlimited()) {
                    warnings.add("DECREASE on unlimited key '" + o.entitlementKey()
                            + "' — no-op (D-16)");
                    yield cur;
                }
                yield EntitlementValue.num(Math.max(0, cur.value() - delta.value()));
            }
        };
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Evaluation
    // ───────────────────────────────────────────────────────────────────────────

    /**
     * Merge baseline → one override per key → campaign enrollments.
     *
     * <p>Campaigns are applied in {@code grantedAt} ascending order, so a later
     * grant wins a key collision (D-13). They never touch a key an override set.
     */
    public static EvaluationResult evaluate(EvaluationInput in) {
        List<String> warnings = new ArrayList<>();
        Instant now = in.now();

        // 1. Baseline
        Baseline baseline = resolveBaseline(in);
        Map<String, EntitlementValue> effective = new LinkedHashMap<>(baseline.base());
        Map<String, KeyLineage> lineage = new LinkedHashMap<>();
        for (Map.Entry<String, EntitlementValue> e : baseline.base().entrySet()) {
            lineage.put(e.getKey(), new KeyLineage(e.getKey(), e.getValue(), baseline.source(),
                    null, null, null));
        }

        // 2. Overrides — one winner per key
        Set<String> keys = new LinkedHashSet<>();
        in.customerOverrides().forEach(o -> keys.add(o.entitlementKey()));
        in.tenantOverrides().forEach(o -> keys.add(o.entitlementKey()));

        Set<String> overriddenKeys = new LinkedHashSet<>();
        for (String key : keys) {
            EntitlementOverride winner = pickWinner(
                    in.customerOverrides(), in.tenantOverrides(), key, now);
            if (winner == null) {
                continue;                       // every candidate inactive/expired/future
            }
            EntitlementValue next = applyOperation(effective.get(key), winner, warnings);
            if (next == null) {
                continue;
            }
            effective.put(key, next);
            overriddenKeys.add(key);
            lineage.put(key, new KeyLineage(key, next, LineageSource.OVERRIDE, winner.id(),
                    winner.reason(), winner.createdBy()));
        }

        // 3. Campaign enrollments
        List<CampaignEnrollment> active = in.enrollments().stream()
                .filter(e -> e.status() == CampaignEnrollment.Status.ACTIVE)
                .filter(e -> !now.isBefore(e.grantedAt()) && now.isBefore(e.expiresAt()))
                .sorted(Comparator.comparing(CampaignEnrollment::grantedAt)
                        .thenComparing(e -> e.id() == null ? "" : e.id().toString()))
                .toList();

        for (CampaignEnrollment e : active) {
            for (Map.Entry<String, EntitlementValue> pkg : e.packageSnapshot().entrySet()) {
                if (overriddenKeys.contains(pkg.getKey())) {
                    continue;                   // a campaign never beats a support override
                }
                effective.put(pkg.getKey(), pkg.getValue());
                lineage.put(pkg.getKey(), new KeyLineage(pkg.getKey(), pkg.getValue(),
                        LineageSource.CAMPAIGN, e.campaignId(), null, null));
            }
        }

        return new EvaluationResult(in.customerUserId(), effective, lineage, now, warnings, false);
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Enforcement helpers
    // ───────────────────────────────────────────────────────────────────────────

    /**
     * Is {@code usage} within the numeric limit? Unlimited always passes;
     * a missing or non-numeric key denies (fail closed).
     */
    public static LimitCheck withinLimit(EvaluationResult result, String key, int usage) {
        EntitlementValue v = result.effective().get(key);
        if (!(v instanceof EntitlementValue.Num num)) {
            return new LimitCheck(false, null);
        }
        if (num.isUnlimited()) {
            return new LimitCheck(true, UNLIMITED);
        }
        return new LimitCheck(usage < num.value(), num.value());
    }

    /** Boolean gate. A missing key denies (fail closed). */
    public static boolean isAllowed(EvaluationResult result, String key) {
        return result.effective().get(key) instanceof EntitlementValue.Flag f && f.value();
    }
}
