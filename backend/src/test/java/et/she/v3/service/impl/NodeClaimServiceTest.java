package et.she.v3.service.impl;

import com.fasterxml.jackson.databind.ObjectMapper;
import et.she.v3.audit.AuditService;
import et.she.v3.config.SheProperties;
import et.she.v3.dto.NodeDtos;
import et.she.v3.entitlement.EntitlementGuard;
import et.she.v3.entitlement.QuotaLocks;
import et.she.v3.entity.HomeMember;
import et.she.v3.entity.Node;
import et.she.v3.errors.SheException;
import et.she.v3.mqtt.MqttPublishService;
import et.she.v3.repository.DeviceCertRepository;
import et.she.v3.repository.HomeMemberRepository;
import et.she.v3.repository.HomeRepository;
import et.she.v3.repository.NodeDeviceRepository;
import et.she.v3.repository.NodeParamRepository;
import et.she.v3.repository.NodeRepository;
import et.she.v3.security.AuthenticatedUser;
import et.she.v3.security.JwtService;
import et.she.v3.security.TenantContextInterceptor;
import et.she.v3.websocket.WsEventBus;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.core.JdbcTemplate;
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
 * QUA-02 tranche 2 — behavioural contract of the device-claim path in
 * {@link NodeServiceImpl}: enforcement-point order, tenant binding, MAC
 * normalisation, claim-token typing, and soft-delete revival. The claim is
 * the first write a device ever causes — a regression here surfaces as a
 * device silently joining the wrong customer or bypassing the plan cap.
 */
class NodeClaimServiceTest {

    private static final UUID TENANT = UUID.fromString("11111111-1111-1111-1111-111111111111");
    private static final UUID OTHER_TENANT = UUID.fromString("22222222-2222-2222-2222-222222222222");
    private static final UUID USER = UUID.fromString("33333333-3333-3333-3333-333333333333");
    private static final UUID HOME = UUID.fromString("44444444-4444-4444-4444-444444444444");

    private NodeRepository nodes;
    private NodeDeviceRepository nodeDevices;
    private NodeParamRepository nodeParams;
    private DeviceCertRepository certs;
    private HomeRepository homes;
    private HomeMemberRepository members;
    private JdbcTemplate jdbc;
    private JwtService jwt;
    private SheProperties props;
    private EntitlementGuard guard;
    private QuotaLocks locks;
    private TenantContextInterceptor rls;
    private NodeServiceImpl service;

    @BeforeEach
    void setUp() {
        nodes = mock(NodeRepository.class);
        nodeDevices = mock(NodeDeviceRepository.class);
        nodeParams = mock(NodeParamRepository.class);
        certs = mock(DeviceCertRepository.class);
        homes = mock(HomeRepository.class);
        members = mock(HomeMemberRepository.class);
        jdbc = mock(JdbcTemplate.class);
        jwt = mock(JwtService.class);
        props = mock(SheProperties.class);
        guard = mock(EntitlementGuard.class);
        locks = mock(QuotaLocks.class);
        rls = mock(TenantContextInterceptor.class);
        when(props.mqtt()).thenReturn(mock(SheProperties.Mqtt.class));
        service = new NodeServiceImpl(nodes, nodeDevices, nodeParams, certs, homes, members,
                jdbc, new ObjectMapper(), mock(MqttPublishService.class), rls, jwt, props,
                mock(AuditService.class), mock(WsEventBus.class), guard, locks);
        signIn(TENANT);
    }

    @AfterEach
    void clearContext() {
        SecurityContextHolder.clearContext();
    }

    // ── fixtures ──────────────────────────────────────────────────────────────

    private void signIn(UUID tenantId) {
        AuthenticatedUser user = new AuthenticatedUser(
                USER, "user@she.et", "USER", tenantId, null, Map.of(), "jti-unit");
        SecurityContextHolder.getContext().setAuthentication(
                new UsernamePasswordAuthenticationToken(user, null, List.of()));
    }

    private static HomeMember membership(UUID homeId) {
        HomeMember m = new HomeMember();
        m.setHomeId(homeId);
        m.setUserId(USER);
        m.setRole("OWNER");
        m.setGrantedAt(Instant.now());
        return m;
    }

    private static Node liveNode(UUID tenantId) {
        Node n = new Node();
        n.setId(UUID.randomUUID());
        n.setNodeId("SHE-R24-ABCDEF");
        n.setMacAddress("AA:BB:CC:DD:EE:FF");
        n.setNormalizedMac("aabbccddeeff");
        n.setSku("SHE-R24");
        n.setTenantId(tenantId);
        n.setProvisionedAt(Instant.now());
        return n;
    }

    private void givenClaimToken(UUID tokenTenant) {
        Map<String, Object> claims = Map.of("type", "claim", "tenant_id", tokenTenant.toString());
        when(jwt.decode("claim-ok")).thenReturn(claims);
    }

    private static NodeDtos.ClaimRequest claimRequest() {
        return new NodeDtos.ClaimRequest("AA:BB:CC:DD:EE:FF", "claim-ok", "SHE-R24", HOME, null);
    }

    // ── enforcement order ────────────────────────────────────────────────────

    @Test
    @DisplayName("claim() charges devices.total to the home owner before any lookup or write")
    void quotaIsCheckedBeforeAnyWrite() {
        givenClaimToken(TENANT);
        when(nodes.findByNormalizedMac("aabbccddeeff")).thenReturn(Optional.of(liveNode(null)));
        when(nodes.save(any(Node.class))).thenAnswer(inv -> inv.getArgument(0));

        service.claim(claimRequest());

        verify(guard).assertWithinQuotaForHome(HOME, "devices", "devices.total");
        verify(guard).assertHomeScopedQuota(HOME, "devices_per_home", "devices.per_home");
        verify(locks).assertHomeOperable(HOME);
    }

    @Test
    @DisplayName("A quota denial aborts the claim before the node lookup")
    void quotaDenialAbortsClaim() {
        givenClaimToken(TENANT);
        org.mockito.Mockito.doThrow(new SheException("ENTITLEMENT_LOCKED", "over quota", 403))
                .when(guard).assertWithinQuotaForHome(HOME, "devices", "devices.total");

        assertThatThrownBy(() -> service.claim(claimRequest()))
                .satisfies(e -> assertThat(((SheException) e).getCode()).isEqualTo("ENTITLEMENT_LOCKED"));
        verify(nodes, never()).findByNormalizedMac(anyString());
        verify(nodes, never()).save(any());
    }

    // ── tenant binding ───────────────────────────────────────────────────────

    @Test
    @DisplayName("A claim token issued for another tenant is refused with RBAC_INSUFFICIENT_ROLE")
    void foreignClaimTokenIsRefused() {
        givenClaimToken(OTHER_TENANT);

        assertThatThrownBy(() -> service.claim(claimRequest()))
                .satisfies(e -> assertThat(((SheException) e).getCode()).isEqualTo("RBAC_INSUFFICIENT_ROLE"));
        verify(nodes, never()).save(any());
    }

    @Test
    @DisplayName("A token whose type is not 'claim' is refused (a normal access token cannot claim)")
    void nonClaimTokenIsRefused() {
        when(jwt.decode("claim-ok")).thenReturn(Map.of("type", "access", "tenant_id", TENANT.toString()));

        assertThatThrownBy(() -> service.claim(claimRequest()))
                .satisfies(e -> assertThat(((SheException) e).getCode()).isEqualTo("AUTH_TOKEN_INVALID"));
        verify(nodes, never()).save(any());
    }

    @Test
    @DisplayName("A device already claimed by another tenant answers CONFLICT_DEVICE_MAC_TAKEN")
    void macTakenByOtherTenantIsConflict() {
        givenClaimToken(TENANT);
        Node foreign = liveNode(OTHER_TENANT);
        when(nodes.findByNormalizedMac("aabbccddeeff")).thenReturn(Optional.of(foreign));

        assertThatThrownBy(() -> service.claim(claimRequest()))
                .satisfies(e -> assertThat(((SheException) e).getCode()).isEqualTo("CONFLICT_DEVICE_MAC_TAKEN"));
        verify(nodes, never()).save(any());
    }

    @Test
    @DisplayName("Claiming an unclaimed node stamps the caller's tenant and home")
    void claimStampsTenantAndHome() {
        givenClaimToken(TENANT);
        Node unclaimed = liveNode(null);
        when(nodes.findByNormalizedMac("aabbccddeeff")).thenReturn(Optional.of(unclaimed));
        when(nodes.save(any(Node.class))).thenAnswer(inv -> inv.getArgument(0));

        NodeDtos.ClaimResponse res = service.claim(claimRequest());

        assertThat(res.node_id()).isEqualTo("SHE-R24-ABCDEF");
        assertThat(unclaimed.getTenantId()).isEqualTo(TENANT);
        assertThat(unclaimed.getHomeId()).isEqualTo(HOME);
        assertThat(unclaimed.getDeletedAt()).isNull();
        verify(rls).setRlsGucs(any(UUID.class), eq(true));
    }

    @Test
    @DisplayName("A soft-deleted node is revived, not rejected as a duplicate MAC")
    void removedNodeIsRevived() {
        givenClaimToken(TENANT);
        Node removed = liveNode(TENANT);
        removed.setDeletedAt(Instant.now());
        when(nodes.findByNormalizedMac("aabbccddeeff")).thenReturn(Optional.empty());
        when(nodes.findByNormalizedMacIncludingDeleted("aabbccddeeff")).thenReturn(Optional.of(removed));
        when(nodes.save(any(Node.class))).thenAnswer(inv -> inv.getArgument(0));

        NodeDtos.ClaimResponse res = service.claim(claimRequest());

        assertThat(res.node_id()).isEqualTo("SHE-R24-ABCDEF");
        assertThat(removed.getDeletedAt()).isNull();
        verify(nodes).save(removed);
    }

    // ── input validation ─────────────────────────────────────────────────────

    @Test
    @DisplayName("A malformed MAC is rejected with VALIDATION_FAILED")
    void invalidMacIsRejected() {
        givenClaimToken(TENANT);

        assertThatThrownBy(() -> service.claim(
                new NodeDtos.ClaimRequest("not-a-mac", "claim-ok", "SHE-R24", HOME, null)))
                .satisfies(e -> assertThat(((SheException) e).getCode()).isEqualTo("VALIDATION_FAILED"));
        verify(nodes, never()).save(any());
    }

    @Test
    @DisplayName("A blank claim_token is rejected before the JWT is touched")
    void blankTokenIsRejected() {
        assertThatThrownBy(() -> service.claim(
                new NodeDtos.ClaimRequest("AA:BB:CC:DD:EE:FF", "  ", "SHE-R24", HOME, null)))
                .satisfies(e -> assertThat(((SheException) e).getCode()).isEqualTo("VALIDATION_FAILED"));
        verify(jwt, never()).decode(anyString());
    }

    @Test
    @DisplayName("Without a home_id the most recent membership supplies the home")
    void missingHomeIdFallsBackToMembership() {
        givenClaimToken(TENANT);
        when(members.findActiveByUserId(USER)).thenReturn(List.of(membership(HOME)));
        when(nodes.findByNormalizedMac("aabbccddeeff")).thenReturn(Optional.of(liveNode(null)));
        when(nodes.save(any(Node.class))).thenAnswer(inv -> inv.getArgument(0));

        service.claim(new NodeDtos.ClaimRequest("AA:BB:CC:DD:EE:FF", "claim-ok", "SHE-R24", null, null));

        verify(guard).assertWithinQuotaForHome(HOME, "devices", "devices.total");
    }

    @Test
    @DisplayName("No membership and no home_id answers VALIDATION_FAILED, not a 500")
    void noHomeAtAllIsValidationFailed() {
        givenClaimToken(TENANT);
        when(members.findActiveByUserId(USER)).thenReturn(List.of());

        assertThatThrownBy(() -> service.claim(
                new NodeDtos.ClaimRequest("AA:BB:CC:DD:EE:FF", "claim-ok", "SHE-R24", null, null)))
                .satisfies(e -> assertThat(((SheException) e).getCode()).isEqualTo("VALIDATION_FAILED"));
        verify(guard, never()).assertWithinQuotaForHome(any(), anyString(), anyString());
    }
}
