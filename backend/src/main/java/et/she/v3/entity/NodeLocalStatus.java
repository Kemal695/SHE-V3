package et.she.v3.entity;

import com.fasterxml.jackson.databind.JsonNode;
import jakarta.persistence.*;
import org.hibernate.annotations.JdbcTypeCode;
import org.hibernate.type.SqlTypes;

import java.time.Instant;
import java.util.UUID;

/**
 * NodeLocalStatus — the latest device SELF-ASSESSMENT for P2-6's "local
 * status page" (cert age, backup age, disk).
 *
 * The board knows things nobody else can measure: which clock source is in
 * charge (SNTP / the coarse NVS restore / none), how stale that restore
 * turned out to be when SNTP corrected it (the measured power-off duration),
 * how much NVS headroom is left, and how many offline entries each store
 * holds. Firmware kit P9 publishes this on the `local-status` direction;
 * B7's handler upserts this ONE row per node.
 *
 * The status API joins this row with the pieces only the cloud knows
 * (device cert age from device_certs, mirror/backup ages from
 * device_local_store), so the console's Local Status tab shows only real
 * measurements — never inferences.
 *
 * reported_at is INGEST time, not the device's `ts`: a coarse clock after an
 * offline reboot cannot be trusted for ordering.
 */
@Entity
@Table(name = "node_local_status",
       uniqueConstraints = @UniqueConstraint(name = "uq_node_local_status_node",
                                             columnNames = {"node_id"}))
public class NodeLocalStatus {

    @Id
    @GeneratedValue(strategy = GenerationType.UUID)
    private UUID id;

    @Column(name = "tenant_id", nullable = false)
    private UUID tenantId;

    /** FK added in the migration; bare UUID to match the codebase's style for
     *  node references (DeviceLocalStore does the same). */
    @Column(name = "node_id", nullable = false)
    private UUID nodeId;

    /** Verbatim device report (see FIRMWARE-PATCHES P9 for the shape).
     *  JSONB typed as JsonNode so Hibernate binds jsonb, not bytea. */
    @JdbcTypeCode(SqlTypes.JSON)
    @Column(name = "payload", nullable = false, columnDefinition = "jsonb")
    private JsonNode payload;

    @Column(name = "reported_at", nullable = false)
    private Instant reportedAt;

    @Column(name = "created_at", nullable = false, updatable = false)
    private Instant createdAt;

    @Column(name = "updated_at", nullable = false)
    private Instant updatedAt;

    @PrePersist
    void onCreate() {
        Instant now = Instant.now();
        if (createdAt == null) createdAt = now;
        if (updatedAt == null) updatedAt = now;
        if (reportedAt == null) reportedAt = now;
    }

    @PreUpdate
    void onUpdate() {
        updatedAt = Instant.now();
    }

    public UUID getId() { return id; }
    public UUID getTenantId() { return tenantId; }
    public void setTenantId(UUID tenantId) { this.tenantId = tenantId; }
    public UUID getNodeId() { return nodeId; }
    public void setNodeId(UUID nodeId) { this.nodeId = nodeId; }
    public JsonNode getPayload() { return payload; }
    public void setPayload(JsonNode payload) { this.payload = payload; }
    public Instant getReportedAt() { return reportedAt; }
    public void setReportedAt(Instant reportedAt) { this.reportedAt = reportedAt; }
    public Instant getCreatedAt() { return createdAt; }
    public Instant getUpdatedAt() { return updatedAt; }
}
