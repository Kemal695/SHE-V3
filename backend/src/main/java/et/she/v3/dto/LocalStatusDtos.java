package et.she.v3.dto;

import com.fasterxml.jackson.databind.JsonNode;

import java.util.List;

/**
 * DTOs for the P2-6 "local status page"
 * (GET /api/v3/nodes/{nodeId}/local-status). QUA-13 — these replace the
 * hand-assembled HashMap response the controller used to build; wire format
 * unchanged, including the explicit nulls for absent report/cert (pre-kit
 * firmware / never-issued cert surface as null, never as fake zeros).
 */
public class LocalStatusDtos {

    /** The full response payload. */
    public record LocalStatusReport(
            NodeInfo node,
            ReportEntry report,          // null when the firmware predates the kit
            CertInfo cert,               // null when the node has no cert fingerprint
            List<MirrorEntry> mirror
    ) {}

    /** Node presence block. last_seen_at is null while the node has never been seen. */
    public record NodeInfo(
            boolean online,
            String last_seen_at,
            String firmware_version,
            String sku
    ) {}

    /** The board's own self-assessment (node_local_status row). */
    public record ReportEntry(
            JsonNode payload,
            String reported_at
    ) {}

    /** Certificate age block — latest row for the fingerprint, any status. */
    public record CertInfo(
            String cn,
            String serial,
            String status,
            String issued_at,
            String expires_at,
            Long age_days,
            Long days_left
    ) {}

    /** Per-store "backup age": when each offline store last reached the cloud. */
    public record MirrorEntry(
            String kind,
            String reported_at,
            long age_s
    ) {}
}
