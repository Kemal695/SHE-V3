package et.she.v3.entity;

import com.fasterxml.jackson.databind.JsonNode;
import jakarta.persistence.*;
import org.hibernate.annotations.JdbcTypeCode;
import org.hibernate.type.SqlTypes;

import java.time.Instant;
import java.util.UUID;

/**
 * DeviceLocalStore — the cloud MIRROR of a board's device-local stores
 * (schedules / scenes / rules).
 *
 * WHY THIS EXISTS
 * ---------------
 * The board can now create and mutate schedules, scenes and rules with no
 * internet at all (firmware local_ext.c — the LAN HTTP API — and the MQTT
 * commands). Until now the backend had no idea: `schedules` arrived on MQTT
 * and was logged, then discarded, so the app could not show what the board
 * would do offline, and two people (one on the LAN, one in the cloud) could
 * silently fight over the same slot.
 *
 * OWNERSHIP / CONFLICT POLICY
 * ---------------------------
 * The DEVICE is the single source of truth for its local stores. The backend
 * only mirrors what the device reports (after every mutation, and on every
 * reconnect — see the she_mqtt.c full-state sync patch). The API in
 * DeviceLocalStoreController is read-mostly; the PUT exists so the app can
 * reconcile after performing LAN-side edits it already applied to the board
 * (defensive convergence, not a second writer).
 *
 * The `kind` column is one of: schedules | scenes | rules. The payload shape
 * matches the device report verbatim (see mqtt_publish_schedules/scenes/rules).
 */
@Entity
@Table(name = "device_local_store",
       uniqueConstraints = @UniqueConstraint(name = "uq_device_local_store_node_kind",
                                             columnNames = {"node_id", "kind"}))
public class DeviceLocalStore {

    @Id
    @GeneratedValue(strategy = GenerationType.UUID)
    private UUID id;

    @Column(name = "tenant_id", nullable = false)
    private UUID tenantId;

    /** FK added in the migration; kept as a bare UUID to match the codebase's
     *  style for node references (NodeDevice/NodeParam do the same). */
    @Column(name = "node_id", nullable = false)
    private UUID nodeId;

    /** schedules | scenes | rules */
    @Column(name = "kind", nullable = false, length = 20)
    private String kind;

    /** Verbatim device report: {"count":N,"entries":[...]} / {"scenes":[...]} /
     *  {"rules":[...]}. JSONB, typed JsonNode (never Object) so Hibernate binds
     *  jsonb, not bytea — the same reason Automation.triggerConfig is typed. */
    @JdbcTypeCode(SqlTypes.JSON)
    @Column(name = "payload", nullable = false, columnDefinition = "jsonb")
    private JsonNode payload;

    /** Device uptime-since-report timestamp, used only for display ("reported
     *  2 min ago"); the device clock can be coarse after an offline reboot. */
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
    public String getKind() { return kind; }
    public void setKind(String kind) { this.kind = kind; }
    public JsonNode getPayload() { return payload; }
    public void setPayload(JsonNode payload) { this.payload = payload; }
    public Instant getReportedAt() { return reportedAt; }
    public void setReportedAt(Instant reportedAt) { this.reportedAt = reportedAt; }
    public Instant getCreatedAt() { return createdAt; }
    public Instant getUpdatedAt() { return updatedAt; }
}
