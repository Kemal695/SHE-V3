package et.she.v3.dto;

import java.util.List;
import java.util.UUID;

/**
 * DTOs for the admin billing console endpoints (V3-ADMIN-PLATFORM §4.6).
 * QUA-13 — these replace the hand-assembled Map.of(...)/HashMap response
 * shapes; wire format unchanged (paid_at/chapa_ref render as "" when null,
 * active_subscription is an explicit null when there is no active plan).
 */
public class AdminBillingDtos {

    /** Invoice row in GET /api/admin/billing/invoices. */
    public record InvoiceOut(
            UUID id,
            String amount_etb,
            String plan,
            String status,
            String created_at,
            String paid_at,
            String chapa_ref
    ) {}

    /** Invoice detail in GET /api/admin/billing/invoices/{id}. */
    public record InvoiceDetailOut(
            UUID id,
            String amount_etb,
            String plan,
            String status,
            String created_at,
            String paid_at,
            String chapa_ref,
            String checkout_url
    ) {}

    /** POST /api/admin/billing/invoices/{id}/mark-paid acknowledgement. */
    public record MarkPaidOut(
            UUID id,
            String status,
            String paid_at,
            String marked_by,
            boolean granted
    ) {}

    /** The active plan embedded in the billing overviews (null when none). */
    public record ActiveSubscription(
            String plan,
            String expires_at
    ) {}

    /** GET /api/admin/billing/overview — the KPI cards. */
    public record OverviewOut(
            String mrr_etb,
            String outstanding_etb,
            String next_invoice_date,
            int total_payments,
            ActiveSubscription active_subscription
    ) {}

    /** GET /api/admin/tenants/{id}/billing — summary + payment list in one trip. */
    public record TenantBillingOut(
            String mrr_etb,
            String outstanding_etb,
            int total_payments,
            ActiveSubscription active_subscription,
            List<InvoiceOut> payments
    ) {}
}
