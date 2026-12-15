package et.she.v3.repository;

import et.she.v3.entity.Home;
import et.she.v3.entity.HomeMember;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.orm.jpa.DataJpaTest;
import org.springframework.data.domain.PageRequest;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.jdbc.Sql;

import java.time.Instant;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

import static org.assertj.core.api.Assertions.assertThat;

/**
 * QUA-02 tranche 2 — repository contract of the tenant-scoped queries the
 * home/membership and audit-log surfaces depend on. The service layer trusts
 * these methods to never return another tenant's row; this test pins that
 * trust against the real query methods (H2 in PostgreSQL mode — the same
 * JPQL runs on Postgres in CI). The audit-log repository is covered by
 * {@code AuditLogRepositoryIT}, which needs real Postgres for its jsonb/inet
 * columns.
 */
@DataJpaTest
@ActiveProfiles("test")
@Sql("/schema-tenant-scoped.sql")
class TenantScopedRepositoryTest {

    private static final UUID TENANT_A = UUID.fromString("11111111-1111-1111-1111-111111111111");
    private static final UUID TENANT_B = UUID.fromString("22222222-2222-2222-2222-222222222222");
    private static final UUID OWNER_A = UUID.fromString("33333333-3333-3333-3333-333333333333");

    @Autowired HomeRepository homes;
    @Autowired HomeMemberRepository members;

    @BeforeEach
    void seed() {
        homes.deleteAll();
        members.deleteAll();
    }

    private Home home(UUID tenantId, String name) {
        Home h = new Home();
        h.setTenantId(tenantId);
        h.setOwnerUserId(OWNER_A);
        h.setName(name);
        return homes.saveAndFlush(h);
    }

    private HomeMember member(Home h, UUID userId, String role) {
        HomeMember m = new HomeMember();
        m.setTenantId(h.getTenantId());
        m.setHomeId(h.getId());
        m.setUserId(userId);
        m.setRole(role);
        m.setGrantedByUserId(OWNER_A);
        m.setGrantedAt(Instant.now());
        return members.saveAndFlush(m);
    }

    // ── homes ────────────────────────────────────────────────────────────────

    @Test
    @DisplayName("findAllByTenantId returns only the requested tenant's active homes")
    void homesAreTenantScoped() {
        Home a1 = home(TENANT_A, "A1");
        home(TENANT_A, "A2");
        Home b1 = home(TENANT_B, "B1");

        List<Home> forA = homes.findAllByTenantId(TENANT_A);

        assertThat(forA).extracting(Home::getTenantId).containsOnly(TENANT_A);
        assertThat(forA).extracting(Home::getId).doesNotContain(b1.getId());
        assertThat(forA).extracting(Home::getName).containsExactlyInAnyOrder("A1", "A2");
        assertThat(homes.findAllByTenantId(TENANT_B)).extracting(Home::getId).containsExactly(b1.getId());
        assertThat(homes.findAllByTenantId(TENANT_A)).extracting(Home::getId).contains(a1.getId());
    }

    @Test
    @DisplayName("findActiveById hides soft-deleted homes")
    void softDeletedHomeIsHidden() {
        Home a1 = home(TENANT_A, "A1");
        a1.setDeletedAt(Instant.now());
        homes.saveAndFlush(a1);

        assertThat(homes.findActiveById(a1.getId())).isEmpty();
    }

    // ── memberships ──────────────────────────────────────────────────────────

    @Test
    @DisplayName("findActiveByUserId returns only active memberships of that user")
    void membershipsAreUserScoped() {
        Home a1 = home(TENANT_A, "A1");
        UUID otherUser = UUID.fromString("44444444-4444-4444-4444-444444444444");
        UUID revokedUser = UUID.fromString("55555555-5555-5555-5555-555555555555");
        member(a1, otherUser, "MEMBER");
        HomeMember revoked = member(a1, revokedUser, "MEMBER");
        revoked.setRevokedAt(Instant.now());
        members.saveAndFlush(revoked);

        List<HomeMember> ofOther = members.findActiveByUserId(otherUser);
        List<HomeMember> ofRevoked = members.findActiveByUserId(revokedUser);

        assertThat(ofOther).hasSize(1);
        assertThat(ofOther.get(0).getRole()).isEqualTo("MEMBER");
        assertThat(ofRevoked).isEmpty();
    }

    @Test
    @DisplayName("findActiveByHomeAndUser hides a revoked membership")
    void revokedMembershipIsHidden() {
        Home a1 = home(TENANT_A, "A1");
        UUID u = UUID.fromString("44444444-4444-4444-4444-444444444444");
        HomeMember m = member(a1, u, "GUEST");
        m.setRevokedAt(Instant.now());
        members.saveAndFlush(m);

        assertThat(members.findActiveByHomeAndUser(a1.getId(), u)).isEmpty();
    }

    @Test
    @DisplayName("findActiveByHomeId returns only non-revoked members of that home")
    void homeMembersAreHomeScoped() {
        Home a1 = home(TENANT_A, "A1");
        Home a2 = home(TENANT_A, "A2");
        member(a1, UUID.fromString("44444444-4444-4444-4444-444444444444"), "MEMBER");
        member(a2, UUID.fromString("55555555-5555-5555-5555-555555555555"), "ADMIN");

        List<HomeMember> ofA1 = members.findActiveByHomeId(a1.getId());

        assertThat(ofA1).hasSize(1);
        assertThat(ofA1.get(0).getHomeId()).isEqualTo(a1.getId());
    }

}
