package et.she.v3.mqtt;

import et.she.v3.config.SheProperties;
import et.she.v3.entity.DeviceCert;
import et.she.v3.entity.Node;
import et.she.v3.errors.SheException;
import et.she.v3.repository.DeviceCertRepository;
import et.she.v3.repository.NodeRepository;
import et.she.v3.security.TenantContextInterceptor;
import jakarta.servlet.http.HttpServletRequest;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.http.ResponseEntity;

import java.time.Instant;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.*;

/**
 * Unit tests for {@link MqttAuthController}.
 *
 * V3-SECURITY-MODEL §4.2 (auth) + §4.3 (ACL).
 * P1-10: is_superuser always false. P1-11: cache TTL 300s (idempotent).
 */
class MqttAuthControllerTest {

    private DeviceCertRepository deviceCertRepository;
    private NodeRepository nodeRepository;
    private SheProperties props;
    private TenantContextInterceptor tenantContextInterceptor;
    private MqttAuthController controller;

    @BeforeEach
    @SuppressWarnings("unchecked")
    void setUp() {
        deviceCertRepository = mock(DeviceCertRepository.class);
        nodeRepository = mock(NodeRepository.class);
        tenantContextInterceptor = mock(TenantContextInterceptor.class);
        props = mock(SheProperties.class);

        // Mock the properties chain
        SheProperties.Mqtt mqtt = new SheProperties.Mqtt(
                "ssl://localhost:8883",
                "/etc/she/certs/she-backend.crt",
                "/etc/she/certs/she-backend.key",
                "/etc/she/ca/ca_bundle.pem",
                "she-backend",
                "she-backend",
                "test-internal-token",
                "she-backend"
        );
        when(props.mqtt()).thenReturn(mqtt);

        controller = new MqttAuthController(deviceCertRepository, nodeRepository, props, tenantContextInterceptor);
    }

    /** A claimed node whose tenant/home short forms match the classic test topics. */
    private Node claimedNode(String tenantUuuid, String homeUuid) {
        Node node = new Node();
        node.setNormalizedMac("aabbccddeeff");
        node.setTenantId(UUID.fromString(tenantUuuid));
        node.setHomeId(UUID.fromString(homeUuid));
        return node;
    }

    // =========================================================================
    // /internal/mqtt/auth
    // =========================================================================

    @Test
    @DisplayName("Auth: valid fingerprint + matching clientid/cn → ALLOW, is_superuser=false")
    void authValidCert() {
        String fp = "ab12cd34" + "e".repeat(56);
        DeviceCert cert = new DeviceCert();
        cert.setTenantId(UUID.randomUUID());
        cert.setCn("aabbccddeeff");
        cert.setFingerprint(fp);
        cert.setStatus("ACTIVE");
        cert.setExpiresAt(Instant.now().plusSeconds(86400));

        when(deviceCertRepository.findActiveByFingerprint(fp)).thenReturn(Optional.of(cert));

        MqttAuthDtos.AuthRequest req = new MqttAuthDtos.AuthRequest(
                "aabbccddeeff", "aabbccddeeff", fp
        );
        HttpServletRequest httpReq = mock(HttpServletRequest.class);
        when(httpReq.getHeader("X-Internal-Token")).thenReturn("test-internal-token");

        ResponseEntity<MqttAuthDtos.AuthResponse> resp = controller.authenticate(req, httpReq);

        assertEquals(200, resp.getStatusCode().value());
        assertEquals("allow", resp.getBody().result());
        assertFalse(resp.getBody().is_superuser(), "is_superuser must be false per P1-10");
    }

    @Test
    @DisplayName("Auth: quarantined node → DENY (node_quarantined) — V3-SECURITY-MODEL §4.2, SEC-16")
    void authQuarantinedNode() {
        String fp = "ab12cd34" + "e".repeat(56);
        DeviceCert cert = new DeviceCert();
        cert.setCn("aabbccddeeff");
        cert.setFingerprint(fp);
        cert.setStatus("ACTIVE");
        cert.setExpiresAt(Instant.now().plusSeconds(86400));
        when(deviceCertRepository.findActiveByFingerprint(fp)).thenReturn(Optional.of(cert));

        Node quarantined = new Node();
        quarantined.setNormalizedMac("aabbccddeeff");
        quarantined.setQuarantined(true);
        when(nodeRepository.findByNormalizedMac("aabbccddeeff")).thenReturn(Optional.of(quarantined));

        MqttAuthDtos.AuthRequest req = new MqttAuthDtos.AuthRequest(
                "aabbccddeeff", "aabbccddeeff", fp
        );

        ResponseEntity<MqttAuthDtos.AuthResponse> resp =
                controller.authenticate(req, internalRequestWithToken());

        assertEquals(200, resp.getStatusCode().value());
        assertEquals("deny", resp.getBody().result());
        assertEquals("node_quarantined", resp.getBody().reason());
    }

    @Test
    @DisplayName("Auth: clientid != cn → DENY (clientid_cn_mismatch)")
    void authClientidCnMismatch() {
        String fp = "ab12cd34" + "e".repeat(56);
        DeviceCert cert = new DeviceCert();
        cert.setCn("aabbccddeeff");
        cert.setFingerprint(fp);
        cert.setStatus("ACTIVE");
        cert.setExpiresAt(Instant.now().plusSeconds(86400));

        when(deviceCertRepository.findActiveByFingerprint(fp)).thenReturn(Optional.of(cert));

        MqttAuthDtos.AuthRequest req = new MqttAuthDtos.AuthRequest(
                "aabbccddeeff",     // clientid
                "112233445566",     // cn (different)
                fp
        );
        HttpServletRequest httpReq = mock(HttpServletRequest.class);
        when(httpReq.getHeader("X-Internal-Token")).thenReturn("test-internal-token");

        ResponseEntity<MqttAuthDtos.AuthResponse> resp = controller.authenticate(req, httpReq);

        assertEquals(200, resp.getStatusCode().value());
        assertEquals("deny", resp.getBody().result());
        assertEquals("clientid_cn_mismatch", resp.getBody().reason());
    }

    @Test
    @DisplayName("Auth: cert not found → 403 CERT_NOT_FOUND")
    void authCertNotFound() {
        when(deviceCertRepository.findActiveByFingerprint(anyString())).thenReturn(Optional.empty());

        MqttAuthDtos.AuthRequest req = new MqttAuthDtos.AuthRequest(
                "aabbccddeeff", "aabbccddeeff", "nonexistent_fingerprint"
        );
        HttpServletRequest httpReq = mock(HttpServletRequest.class);
        when(httpReq.getHeader("X-Internal-Token")).thenReturn("test-internal-token");

        SheException ex = assertThrows(SheException.class, () -> controller.authenticate(req, httpReq));
        assertEquals("CERT_NOT_FOUND", ex.getCode());
        assertEquals(403, ex.getHttpStatus());
    }

    @Test
    @DisplayName("Auth: missing X-Internal-Token → 401 AUTH_TOKEN_INVALID")
    void authMissingInternalToken() {
        MqttAuthDtos.AuthRequest req = new MqttAuthDtos.AuthRequest(
                "aabbccddeeff", "aabbccddeeff", "any_fingerprint"
        );
        HttpServletRequest httpReq = mock(HttpServletRequest.class);
        when(httpReq.getHeader("X-Internal-Token")).thenReturn(null);

        SheException ex = assertThrows(SheException.class, () -> controller.authenticate(req, httpReq));
        assertEquals("AUTH_TOKEN_INVALID", ex.getCode());
        assertEquals(401, ex.getHttpStatus());
    }

    // =========================================================================
    // /internal/mqtt/acl
    // =========================================================================

    @Test
    @DisplayName("ACL: device publish to telemetry topic → ALLOW")
    void aclDevicePublishTelemetry() {
        // SEC-11: node claimed into 6f1c8a2b…/9b2d4e7f… — topic segments match
        when(nodeRepository.findByNormalizedMac("aabbccddeeff"))
                .thenReturn(Optional.of(claimedNode(
                        "6f1c8a2b-1111-1111-1111-111111111111",
                        "9b2d4e7f-2222-2222-2222-222222222222")));
        MqttAuthDtos.AclRequest req = new MqttAuthDtos.AclRequest(
                "aabbccddeeff",
                "she/6f1c8a2b/9b2d4e7f/1c4e8a90/aabbccddeeff/telemetry",
                "publish"
        );
        HttpServletRequest httpReq = mock(HttpServletRequest.class);
        when(httpReq.getHeader("X-Internal-Token")).thenReturn("test-internal-token");

        ResponseEntity<MqttAuthDtos.AclResponse> resp = controller.authorize(req, httpReq);

        assertEquals(200, resp.getStatusCode().value());
        assertEquals("allow", resp.getBody().result());
    }

    @Test
    @DisplayName("SEC-11: claimed device publishing into ANOTHER tenant's topic → DENY (tenant_home_mismatch)")
    void aclDevicePublishToForeignTenantTopic() {
        when(nodeRepository.findByNormalizedMac("aabbccddeeff"))
                .thenReturn(Optional.of(claimedNode(
                        "6f1c8a2b-1111-1111-1111-111111111111",
                        "9b2d4e7f-2222-2222-2222-222222222222")));
        MqttAuthDtos.AclRequest req = new MqttAuthDtos.AclRequest(
                "aabbccddeeff",
                "she/deadbeef/9b2d4e7f/1c4e8a90/aabbccddeeff/telemetry",  // wrong tenant
                "publish"
        );
        HttpServletRequest httpReq = mock(HttpServletRequest.class);
        when(httpReq.getHeader("X-Internal-Token")).thenReturn("test-internal-token");

        ResponseEntity<MqttAuthDtos.AclResponse> resp = controller.authorize(req, httpReq);

        assertEquals("deny", resp.getBody().result());
        assertEquals("tenant_home_mismatch", resp.getBody().reason());
    }

    @Test
    @DisplayName("SEC-11: claimed device publishing into its tenant but ANOTHER home → DENY")
    void aclDevicePublishToForeignHomeTopic() {
        when(nodeRepository.findByNormalizedMac("aabbccddeeff"))
                .thenReturn(Optional.of(claimedNode(
                        "6f1c8a2b-1111-1111-1111-111111111111",
                        "9b2d4e7f-2222-2222-2222-222222222222")));
        MqttAuthDtos.AclRequest req = new MqttAuthDtos.AclRequest(
                "aabbccddeeff",
                "she/6f1c8a2b/cafe1234/1c4e8a90/aabbccddeeff/telemetry",  // wrong home
                "publish"
        );
        HttpServletRequest httpReq = mock(HttpServletRequest.class);
        when(httpReq.getHeader("X-Internal-Token")).thenReturn("test-internal-token");

        ResponseEntity<MqttAuthDtos.AclResponse> resp = controller.authorize(req, httpReq);

        assertEquals("deny", resp.getBody().result());
        assertEquals("tenant_home_mismatch", resp.getBody().reason());
    }

    @Test
    @DisplayName("SEC-11: UNCLAIMED device (null tenant/home in nodes) keeps legacy ALLOW")
    void aclUnclaimedNodeStillAllowed() {
        Node unclaimed = new Node();
        unclaimed.setNormalizedMac("aabbccddeeff");   // tenantId/homeId stay null
        when(nodeRepository.findByNormalizedMac("aabbccddeeff")).thenReturn(Optional.of(unclaimed));
        MqttAuthDtos.AclRequest req = new MqttAuthDtos.AclRequest(
                "aabbccddeeff",
                "she/6f1c8a2b/00000000/1c4e8a90/aabbccddeeff/telemetry",
                "publish"
        );
        HttpServletRequest httpReq = mock(HttpServletRequest.class);
        when(httpReq.getHeader("X-Internal-Token")).thenReturn("test-internal-token");

        ResponseEntity<MqttAuthDtos.AclResponse> resp = controller.authorize(req, httpReq);

        assertEquals("allow", resp.getBody().result());
    }

    @Test
    @DisplayName("ACL: device subscribe to its own command topic → ALLOW")
    void aclDeviceSubscribeCommand() {
        MqttAuthDtos.AclRequest req = new MqttAuthDtos.AclRequest(
                "aabbccddeeff",
                "she/6f1c8a2b/9b2d4e7f/1c4e8a90/aabbccddeeff/command",
                "subscribe"
        );
        HttpServletRequest httpReq = mock(HttpServletRequest.class);
        when(httpReq.getHeader("X-Internal-Token")).thenReturn("test-internal-token");

        ResponseEntity<MqttAuthDtos.AclResponse> resp = controller.authorize(req, httpReq);

        assertEquals("allow", resp.getBody().result());
    }

    @Test
    @DisplayName("ACL: device publish to another device's topic → DENY (mac_mismatch)")
    void aclDevicePublishToOtherDeviceTopic() {
        MqttAuthDtos.AclRequest req = new MqttAuthDtos.AclRequest(
                "aabbccddeeff",       // clientid (this device)
                "she/6f1c8a2b/9b2d4e7f/1c4e8a90/112233445566/telemetry",   // topic for OTHER device
                "publish"
        );
        HttpServletRequest httpReq = mock(HttpServletRequest.class);
        when(httpReq.getHeader("X-Internal-Token")).thenReturn("test-internal-token");

        ResponseEntity<MqttAuthDtos.AclResponse> resp = controller.authorize(req, httpReq);

        assertEquals("deny", resp.getBody().result());
        assertEquals("mac_mismatch", resp.getBody().reason());
    }

    @Test
    @DisplayName("ACL: device subscribe to telemetry (publish-only direction) → DENY")
    void aclDeviceSubscribeToPublishOnlyDirection() {
        MqttAuthDtos.AclRequest req = new MqttAuthDtos.AclRequest(
                "aabbccddeeff",
                "she/6f1c8a2b/9b2d4e7f/1c4e8a90/aabbccddeeff/telemetry",
                "subscribe"     // telemetry is publish-only for devices
        );
        HttpServletRequest httpReq = mock(HttpServletRequest.class);
        when(httpReq.getHeader("X-Internal-Token")).thenReturn("test-internal-token");

        ResponseEntity<MqttAuthDtos.AclResponse> resp = controller.authorize(req, httpReq);

        assertEquals("deny", resp.getBody().result());
        assertEquals("direction_not_allowed", resp.getBody().reason());
    }

    @Test
    @DisplayName("ACL: device publish to command (subscribe-only direction) → DENY")
    void aclDevicePublishToSubscribeOnlyDirection() {
        MqttAuthDtos.AclRequest req = new MqttAuthDtos.AclRequest(
                "aabbccddeeff",
                "she/6f1c8a2b/9b2d4e7f/1c4e8a90/aabbccddeeff/command",
                "publish"        // command is subscribe-only for devices
        );
        HttpServletRequest httpReq = mock(HttpServletRequest.class);
        when(httpReq.getHeader("X-Internal-Token")).thenReturn("test-internal-token");

        ResponseEntity<MqttAuthDtos.AclResponse> resp = controller.authorize(req, httpReq);

        assertEquals("deny", resp.getBody().result());
        assertEquals("direction_not_allowed", resp.getBody().reason());
    }

    @Test
    @DisplayName("ACL: topic doesn't match namespace pattern → DENY")
    void aclInvalidTopicFormat() {
        MqttAuthDtos.AclRequest req = new MqttAuthDtos.AclRequest(
                "aabbccddeeff",
                "other/namespace/topic",
                "publish"
        );
        HttpServletRequest httpReq = mock(HttpServletRequest.class);
        when(httpReq.getHeader("X-Internal-Token")).thenReturn("test-internal-token");

        ResponseEntity<MqttAuthDtos.AclResponse> resp = controller.authorize(req, httpReq);

        assertEquals("deny", resp.getBody().result());
        assertEquals("invalid_topic_format", resp.getBody().reason());
    }

    // =========================================================================
    // Service identities (F-01) — the backend must be able to reach its own
    // broker. MQTT requires a unique client id per instance, so the backend
    // connects as she-backend-<uuid> / she-backend-pub-<uuid>, never as the
    // bare CN. Applying the device rules to it denied the broker's own client,
    // which is why authentication had to be disabled entirely.
    // =========================================================================

    private HttpServletRequest internalRequestWithToken() {
        HttpServletRequest httpReq = mock(HttpServletRequest.class);
        when(httpReq.getHeader("X-Internal-Token")).thenReturn("test-internal-token");
        return httpReq;
    }

    @Test
    @DisplayName("Auth: service CN with prefixed clientid → ALLOW without touching device_certs")
    void authServiceIdentityPrefixedClientId() {
        MqttAuthDtos.AuthRequest req = new MqttAuthDtos.AuthRequest(
                "she-backend-local-0fe42cc8", "she-backend", ""
        );

        ResponseEntity<MqttAuthDtos.AuthResponse> resp =
                controller.authenticate(req, internalRequestWithToken());

        assertEquals("allow", resp.getBody().result());
        assertFalse(resp.getBody().is_superuser(), "is_superuser must be false per P1-10");
        verifyNoInteractions(deviceCertRepository);
    }

    @Test
    @DisplayName("Auth: service CN with bare CN as clientid → ALLOW")
    void authServiceIdentityExactClientId() {
        MqttAuthDtos.AuthRequest req = new MqttAuthDtos.AuthRequest(
                "she-backend", "she-backend", ""
        );

        ResponseEntity<MqttAuthDtos.AuthResponse> resp =
                controller.authenticate(req, internalRequestWithToken());

        assertEquals("allow", resp.getBody().result());
    }

    @Test
    @DisplayName("Auth: service CN with unrelated clientid → DENY (clientid_service_mismatch)")
    void authServiceIdentityWrongClientId() {
        // A certificate with CN=she-backend must not be able to drive a topic
        // namespace that belongs to a device MAC.
        MqttAuthDtos.AuthRequest req = new MqttAuthDtos.AuthRequest(
                "10061cae5328", "she-backend", ""
        );

        ResponseEntity<MqttAuthDtos.AuthResponse> resp =
                controller.authenticate(req, internalRequestWithToken());

        assertEquals("deny", resp.getBody().result());
        assertEquals("clientid_service_mismatch", resp.getBody().reason());
    }

    @Test
    @DisplayName("Auth: clientid merely containing the service name → DENY")
    void authServiceIdentitySpoofedClientId() {
        // "she-backendX" starts with "she-backend" but is not the service.
        MqttAuthDtos.AuthRequest req = new MqttAuthDtos.AuthRequest(
                "she-backendX", "she-backend", ""
        );

        ResponseEntity<MqttAuthDtos.AuthResponse> resp =
                controller.authenticate(req, internalRequestWithToken());

        assertEquals("deny", resp.getBody().result());
        assertEquals("clientid_service_mismatch", resp.getBody().reason());
    }

    @Test
    @DisplayName("Auth: a non-service CN still goes through device_certs and is denied when unknown")
    void authUnknownCnStillUsesDevicePath() {
        when(deviceCertRepository.findActiveByCn("deadbeefdead")).thenReturn(Optional.empty());

        MqttAuthDtos.AuthRequest req = new MqttAuthDtos.AuthRequest(
                "deadbeefdead", "deadbeefdead", ""
        );

        assertThrows(SheException.class,
                () -> controller.authenticate(req, internalRequestWithToken()),
                "an unknown CN must be rejected, not treated as a service");
        verify(deviceCertRepository).findActiveByCn("deadbeefdead");
    }

    @Test
    @DisplayName("ACL: service clientid may span tenants")
    void aclServiceClientSpansTenants() {
        MqttAuthDtos.AclRequest req = new MqttAuthDtos.AclRequest(
                "she-backend-pub-a75ab442",
                "she/00000000/69b4294f/unassigned/10061cae5328/command",
                "publish"
        );

        ResponseEntity<MqttAuthDtos.AclResponse> resp =
                controller.authorize(req, internalRequestWithToken());

        assertEquals("allow", resp.getBody().result());
    }

    @Test
    @DisplayName("ACL: a device clientid still cannot publish another device's topic")
    void aclDeviceStillScopedToOwnMac() {
        MqttAuthDtos.AclRequest req = new MqttAuthDtos.AclRequest(
                "10061cae5328",
                "she/00000000/69b4294f/unassigned/aaaabbbbcccc/command",
                "publish"
        );

        ResponseEntity<MqttAuthDtos.AclResponse> resp =
                controller.authorize(req, internalRequestWithToken());

        assertEquals("deny", resp.getBody().result());
        assertEquals("mac_mismatch", resp.getBody().reason());
    }
}
