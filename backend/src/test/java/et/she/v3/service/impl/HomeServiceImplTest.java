package et.she.v3.service.impl;

import et.she.v3.audit.AuditService;
import et.she.v3.dto.HomeDtos;
import et.she.v3.entitlement.EntitlementGuard;
import et.she.v3.entitlement.QuotaLocks;
import et.she.v3.entity.Home;
import et.she.v3.entity.HomeMember;
import et.she.v3.errors.SheException;
import et.she.v3.repository.HomeMemberRepository;
import et.she.v3.repository.HomeRepository;
import et.she.v3.repository.RoomRepository;
import et.she.v3.repository.UserRepository;
import et.she.v3.security.AuthenticatedUser;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.context.SecurityContextHolder;

import java.time.Instant;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * QUA-02 tranche 2 — behavioural contract of {@link HomeServiceImpl}: the
 * service every home-scoped endpoint (rooms, members, OTA targets, scenes)
 * funnels through. Pins the three properties a regression would break
 * silently: tenant isolation, role floors, and the last-owner invariant.
 *
 * <p>Runs without a database: repositories are mocked, the caller is a real
 * {@link AuthenticatedUser} placed in the SecurityContext.
 */
class HomeServiceImplTest {

    private static final UUID TENANT = UUID.fromString("11111111-1111-1111-1111-111111111111");
    private static final UUID OWNER = UUID.fromString("22222222-2222-2222-2222-222222222222");
    private static final UUID OTHER_TENANT = UUID.fromString("33333333-3333-3333-3333-333333333333");
    private static final UUID HOME = UUID.fromString("44444444-4444-4444-4444-444444444444");
    private static final UUID OTHER_HOME = UUID.fromString("55555555-5555-5555-5555-555555555555");

    private HomeRepository homes;
    private RoomRepository rooms;
    private HomeMemberRepository members;
    private UserRepository users;
    private AuditService audit;
    private EntitlementGuard guard;
    private QuotaLocks locks;
    private HomeServiceImpl service;

    @BeforeEach
    void setUp() {
        homes = mock(HomeRepository.class);
        rooms = mock(RoomRepository.class);
        members = mock(HomeMemberRepository.class);
        users = mock(UserRepository.class);
        audit = mock(AuditService.class);
        guard = mock(EntitlementGuard.class);
        locks = mock(QuotaLocks.class);
        service = new HomeServiceImpl(homes, rooms, members, users, audit, guard, locks);
    }

    @AfterEach
    void clearContext() {
        SecurityContextHolder.clearContext();
    }

    // ── fixtures ──────────────────────────────────────────────────────────────

    private void signIn(String platformRole, String tenantRole, UUID tenantId) {
        AuthenticatedUser user = new AuthenticatedUser(
                OWNER, "owner@she.et", platformRole, tenantId, tenantRole, Map.of(), "jti-unit");
        SecurityContextHolder.getContext().setAuthentication(
                new UsernamePasswordAuthenticationToken(user, null, List.of()));
    }

    private static Home home(UUID tenantId) {
        Home h = new Home();
        h.setId(HOME);
        h.setTenantId(tenantId);
        h.setOwnerUserId(OWNER);
        h.setName("Bole Road");
        h.setAddress("Bole, Addis Ababa");
        h.setCreatedAt(Instant.parse("2026-12-01T09:00:00Z"));
        return h;
    }

    private static HomeMember membership(String role) {
        HomeMember m = new HomeMember();
        m.setTenantId(TENANT);
        m.setHomeId(HOME);
        m.setUserId(OWNER);
        m.setRole(role);
        m.setGrantedAt(Instant.parse("2026-12-01T09:00:00Z"));
        return m;
    }

    // ── create: tenant stamp + owner membership row ──────────────────────────

    @Test
    @DisplayName("create() stamps the caller's tenant and writes the OWNER membership row")
    void createStampsTenantAndOwnerMembership() {
        signIn("USER", null, TENANT);
        when(homes.save(any(Home.class))).thenAnswer(inv -> inv.getArgument(0));
        when(members.save(any(HomeMember.class))).thenAnswer(inv -> inv.getArgument(0));

        HomeDtos.HomeResponse res = service.create(
                new HomeDtos.CreateHomeRequest("Bole Road", "Bole, Addis Ababa"));

        assertThat(res.name()).isEqualTo("Bole Road");
        verify(guard).assertWithinQuota(OWNER, "homes", "homes.max_homes");
        org.mockito.ArgumentCaptor<Home> homeCaptor = org.mockito.ArgumentCaptor.forClass(Home.class);
        verify(homes).save(homeCaptor.capture());
        assertThat(homeCaptor.getValue().getTenantId()).isEqualTo(TENANT);
        assertThat(homeCaptor.getValue().getOwnerUserId()).isEqualTo(OWNER);
        org.mockito.ArgumentCaptor<HomeMember> memberCaptor =
                org.mockito.ArgumentCaptor.forClass(HomeMember.class);
        verify(members).save(memberCaptor.capture());
        assertThat(memberCaptor.getValue().getRole()).isEqualTo("OWNER");
        assertThat(memberCaptor.getValue().getUserId()).isEqualTo(OWNER);
    }

    @Test
    @DisplayName("create() refused by the quota guard writes nothing (fail-closed before any save)")
    void createQuotaDenialWritesNothing() {
        signIn("USER", null, TENANT);
        org.mockito.Mockito.doThrow(new SheException("ENTITLEMENT_LOCKED", "over quota", 403))
                .when(guard).assertWithinQuota(OWNER, "homes", "homes.max_homes");

        assertThatThrownBy(() -> service.create(
                new HomeDtos.CreateHomeRequest("Bole Road", null)))
                .isInstanceOf(SheException.class)
                .hasMessageContaining("over quota");
        verify(homes, never()).save(any());
        verify(members, never()).save(any());
    }

    // ── tenant isolation ─────────────────────────────────────────────────────

    @Test
    @DisplayName("A member of another tenant is refused even with a matching membership row")
    void crossTenantHomeIsRefused() {
        signIn("USER", null, TENANT);
        when(homes.findActiveById(OTHER_HOME))
                .thenReturn(Optional.of(home(OTHER_TENANT)));

        assertThatThrownBy(() -> service.getById(OTHER_HOME))
                .isInstanceOf(SheException.class)
                .satisfies(e -> assertThat(((SheException) e).getCode()).isEqualTo("RBAC_INSUFFICIENT_ROLE"));
    }

    @Test
    @DisplayName("A tenant admin reads a home in their own tenant without a membership row")
    void tenantAdminReadsWithoutMembership() {
        signIn("USER", "TENANT_ADMIN", TENANT);
        when(homes.findActiveById(HOME)).thenReturn(Optional.of(home(TENANT)));

        HomeDtos.HomeResponse res = service.getById(HOME);

        assertThat(res.name()).isEqualTo("Bole Road");
        verify(members, never()).findActiveByHomeAndUser(any(), any());
    }

    // ── role floors ──────────────────────────────────────────────────────────

    @Test
    @DisplayName("A GUEST can read a home but cannot rename it (ADMIN floor)")
    void guestCanReadButNotUpdate() {
        signIn("USER", null, TENANT);
        when(homes.findActiveById(HOME)).thenReturn(Optional.of(home(TENANT)));
        when(members.findActiveByHomeAndUser(HOME, OWNER))
                .thenReturn(Optional.of(membership("GUEST")));

        assertThat(service.getById(HOME).name()).isEqualTo("Bole Road");
        assertThatThrownBy(() -> service.update(HOME,
                new HomeDtos.UpdateHomeRequest("New name", null, null, null)))
                .satisfies(e -> assertThat(((SheException) e).getCode())
                        .isEqualTo("RBAC_INSUFFICIENT_ROLE"));
        verify(homes, never()).save(any());
    }

    @Test
    @DisplayName("A non-member is refused even inside the tenant")
    void nonMemberIsRefused() {
        signIn("USER", null, TENANT);
        when(homes.findActiveById(HOME)).thenReturn(Optional.of(home(TENANT)));
        when(members.findActiveByHomeAndUser(HOME, OWNER)).thenReturn(Optional.empty());

        assertThatThrownBy(() -> service.getById(HOME))
                .satisfies(e -> assertThat(((SheException) e).getCode())
                        .isEqualTo("RBAC_INSUFFICIENT_ROLE"));
    }

    // ── members: last-owner invariant + privilege escalation ────────────────

    @Test
    @DisplayName("The last OWNER cannot be removed (RBAC_LAST_OWNER_CANNOT_LEAVE)")
    void lastOwnerCannotBeRemoved() {
        signIn("USER", null, TENANT);
        when(homes.findActiveById(HOME)).thenReturn(Optional.of(home(TENANT)));
        when(members.findActiveByHomeAndUser(HOME, OWNER))
                .thenReturn(Optional.of(membership("ADMIN")));
        when(members.findActiveByHomeAndUser(HOME, OTHER_HOME))
                .thenReturn(Optional.of(membership("OWNER")));
        when(members.findActiveByHomeId(HOME)).thenReturn(List.of(membership("OWNER")));

        assertThatThrownBy(() -> service.removeMember(HOME, OTHER_HOME))
                .satisfies(e -> assertThat(((SheException) e).getCode())
                        .isEqualTo("RBAC_LAST_OWNER_CANNOT_LEAVE"));
        verify(members, never()).save(any());
    }

    @Test
    @DisplayName("An ADMIN cannot grant the OWNER role — only an OWNER can")
    void adminCannotGrantOwnerRole() {
        signIn("USER", null, TENANT);
        when(homes.findActiveById(HOME)).thenReturn(Optional.of(home(TENANT)));
        when(members.findActiveByHomeAndUser(HOME, OWNER))
                .thenReturn(Optional.of(membership("ADMIN")));

        assertThatThrownBy(() -> service.addMember(HOME,
                new HomeDtos.AddMemberRequest("new@she.et", "OWNER")))
                .satisfies(e -> assertThat(((SheException) e).getCode())
                        .isEqualTo("RBAC_INSUFFICIENT_ROLE"));
        verify(members, never()).save(any());
    }

    @Test
    @DisplayName("A role outside OWNER|ADMIN|MEMBER|GUEST is rejected before any lookup")
    void invalidMemberRoleIsRejected() {
        signIn("USER", null, TENANT);
        when(homes.findActiveById(HOME)).thenReturn(Optional.of(home(TENANT)));
        when(members.findActiveByHomeAndUser(HOME, OWNER))
                .thenReturn(Optional.of(membership("OWNER")));

        assertThatThrownBy(() -> service.addMember(HOME,
                new HomeDtos.AddMemberRequest("new@she.et", "SUPERUSER")))
                .satisfies(e -> assertThat(((SheException) e).getCode())
                        .isEqualTo("VALIDATION_FAILED"));
        verify(users, never()).findActiveByEmail(any(), anyString());
    }

    // ── rooms: paused home is read-only ──────────────────────────────────────

    @Test
    @DisplayName("createRoom() refuses a paused home before writing the room")
    void pausedHomeRefusesNewRooms() {
        signIn("USER", null, TENANT);
        when(homes.findActiveById(HOME)).thenReturn(Optional.of(home(TENANT)));
        when(members.findActiveByHomeAndUser(HOME, OWNER))
                .thenReturn(Optional.of(membership("OWNER")));
        org.mockito.Mockito.doThrow(new SheException("HOME_PAUSED", "over quota", 403))
                .when(locks).assertHomeOperable(HOME);

        assertThatThrownBy(() -> service.createRoom(HOME,
                new HomeDtos.CreateRoomRequest("Living room", "sofa", 0)))
                .satisfies(e -> assertThat(((SheException) e).getCode()).isEqualTo("HOME_PAUSED"));
        verify(rooms, never()).save(any());
    }
}
