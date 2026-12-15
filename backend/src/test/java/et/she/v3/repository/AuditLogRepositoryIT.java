package et.she.v3.repository;

import et.she.v3.entity.AuditLog;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.orm.jpa.DataJpaTest;
import org.springframework.boot.test.autoconfigure.orm.jpa.TestEntityManager;
import org.springframework.boot.testcontainers.service.connection.ServiceConnection;
import org.springframework.data.domain.PageRequest;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.jdbc.Sql;
import org.testcontainers.containers.PostgreSQLContainer;
import org.testcontainers.junit.jupiter.Container;
import org.testcontainers.junit.jupiter.Testcontainers;

import java.sql.Timestamp;
import java.time.Instant;
import java.util.List;
import java.util.UUID;

import static org.assertj.core.api.Assertions.assertThat;

/**
 * QUA-02 tranche 2 — audit-log repository contract against real Postgres.
 * {@code audit_log} carries jsonb + inet columns, so H2 cannot execute the
 * inserts this behaviour needs; the tenant-scoping claims are therefore
 * pinned here and run in CI (Docker), where merges are decided. The class is
 * skipped — not failed — on a machine without Docker.
 */
@Testcontainers(disabledWithoutDocker = true)
@DataJpaTest
@ActiveProfiles("test")
@Sql("/schema-audit-log.sql")
class AuditLogRepositoryIT {

    private static final UUID TENANT_A = UUID.fromString("11111111-1111-1111-1111-111111111111");
    private static final UUID TENANT_B = UUID.fromString("22222222-2222-2222-2222-222222222222");

    @Container
    @ServiceConnection
    static final PostgreSQLContainer<?> POSTGRES = new PostgreSQLContainer<>("postgres:16-alpine");

    @Autowired AuditLogRepository auditLogs;
    @Autowired TestEntityManager em;

    @BeforeEach
    void clean() {
        auditLogs.deleteAll();
    }

    private AuditLog audit(UUID tenantId, String action, Instant createdAt) {
        AuditLog a = new AuditLog();
        a.setTenantId(tenantId);
        a.setAction(action);
        a.setActorType("TENANT_ADMIN");
        a.setCreatedAt(createdAt);
        AuditLog saved = auditLogs.saveAndFlush(a);
        // @CreationTimestamp overwrites created_at on insert with the wall clock,
        // so pin the value the time-window query is meant to filter on.
        em.getEntityManager()
                .createNativeQuery("UPDATE audit_log SET created_at = :ts WHERE id = :id")
                .setParameter("ts", Timestamp.from(createdAt))
                .setParameter("id", saved.getId())
                .executeUpdate();
        em.clear();
        return saved;
    }

    @Test
    @DisplayName("findFiltered with a tenantId never returns another tenant's rows")
    void auditFilterIsTenantScoped() {
        Instant t = Instant.parse("2026-12-01T10:00:00Z");
        audit(TENANT_A, "home.member.added", t);
        audit(TENANT_A, "home.member.removed", t.plusSeconds(10));
        audit(TENANT_B, "home.member.added", t);

        var page = auditLogs.findFiltered(TENANT_A, null, null, PageRequest.of(0, 20));

        assertThat(page.getTotalElements()).isEqualTo(2);
        assertThat(page.getContent()).extracting(AuditLog::getTenantId).containsOnly(TENANT_A);
    }

    @Test
    @DisplayName("findFiltered with action + tenant filters narrows both dimensions")
    void auditFilterCombinesActionAndTenant() {
        Instant t = Instant.parse("2026-12-01T10:00:00Z");
        audit(TENANT_A, "home.member.added", t);
        audit(TENANT_A, "home.member.removed", t.plusSeconds(10));
        audit(TENANT_B, "home.member.added", t);

        var page = auditLogs.findFiltered(TENANT_A, "home.member.added", null, PageRequest.of(0, 20));

        assertThat(page.getTotalElements()).isEqualTo(1);
        assertThat(page.getContent().get(0).getAction()).isEqualTo("home.member.added");
    }

    @Test
    @DisplayName("findForExport respects the tenant and the time window")
    void auditExportIsBounded() {
        Instant t = Instant.parse("2026-12-01T10:00:00Z");
        audit(TENANT_A, "home.member.added", t);
        audit(TENANT_A, "home.member.removed", t.plusSeconds(3600));
        audit(TENANT_A, "home.member.role_changed", t.plusSeconds(7200));
        audit(TENANT_B, "home.member.added", t);

        List<AuditLog> exported = auditLogs.findForExport(TENANT_A, t, t.plusSeconds(3600));

        assertThat(exported).hasSize(2);
        assertThat(exported).extracting(AuditLog::getTenantId).containsOnly(TENANT_A);
        assertThat(exported).extracting(AuditLog::getAction)
                .containsExactly("home.member.added", "home.member.removed");
    }

    @Test
    @DisplayName("clearActorUserId severs the actor link but keeps the audit row (PDPP Art. 17)")
    void auditAnonymisationKeepsRows() {
        UUID actor = UUID.fromString("66666666-6666-6666-6666-666666666666");
        AuditLog row = audit(TENANT_A, "home.member.added", Instant.now());
        row.setActorUserId(actor);
        auditLogs.saveAndFlush(row);

        int cleared = auditLogs.clearActorUserId(actor);

        assertThat(cleared).isEqualTo(1);
        // The bulk UPDATE bypasses the persistence context; drop the cached row
        // so findById actually reads what the database now holds.
        em.clear();
        var reloaded = auditLogs.findById(row.getId());
        assertThat(reloaded).isPresent();
        assertThat(reloaded.get().getActorUserId()).isNull();
        assertThat(reloaded.get().getAction()).isEqualTo("home.member.added");
    }
}
