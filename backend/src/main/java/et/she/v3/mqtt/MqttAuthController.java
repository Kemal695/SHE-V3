package et.she.v3.mqtt;

import et.she.v3.config.SheProperties;
import et.she.v3.entity.DeviceCert;
import et.she.v3.entity.Node;
import et.she.v3.errors.SheException;
import et.she.v3.repository.DeviceCertRepository;
import et.she.v3.repository.NodeRepository;
import et.she.v3.security.TenantContextInterceptor;
import jakarta.servlet.http.HttpServletRequest;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import jakarta.validation.Valid;
import java.util.Optional;
import java.util.UUID;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * EMQX HTTP auth/ACL backend endpoints (V3-SECURITY-MODEL §4.2 + §4.3).
 *
 * These endpoints are called by EMQX (NOT by external clients). They are not
 * exposed via Cloudflare in production — only reachable from the VPC private
 * subnet. They are protected by a shared `X-Internal-Token` header.
 *
 * Auth flow (V3-SECURITY-MODEL §4.2):
 *   1. Device connects to EMQX :8883 with mTLS
 *   2. EMQX extracts cert fingerprint (sha256 of DER)
 *   3. EMQX POST /internal/mqtt/auth { clientid, cn, fingerprint }
 *   4. Spring Boot SELECT FROM device_certs WHERE fingerprint = ? AND status = 'ACTIVE'
 *   5. Returns {result: "allow", is_superuser: false} or {result: "deny", reason: "..."}
 *
 * ACL flow (V3-SECURITY-MODEL §4.3):
 *   1. Device attempts to publish/subscribe to a topic
 *   2. EMQX POST /internal/mqtt/acl { clientid, topic, action }
 *   3. Spring Boot verifies the topic segments match the device's identity:
 *      - she/{tenant_id}/{home_id}/{room_id}/{node_mac}/{direction}
 *      - {node_mac} segment must equal clientid (device MAC)
 *      - {tenant_id}/{home_id} must match the node's assignment (SEC-11)
 *   4. Returns {result: "allow"} or {result: "deny", reason: "mac_mismatch"}
 *
 * P1-11: EMQX caches auth responses for 300s — must be idempotent.
 * P1-10: is_superuser is ALWAYS false — no blanket ACL bypass.
 */
@RestController
@RequestMapping("/internal/mqtt")
public class MqttAuthController {

    private static final Logger log = LoggerFactory.getLogger(MqttAuthController.class);
    // The direction segment may itself contain slashes: "params/remote",
    // "params/local", "ota/url", "ota/status", "ota/progress". Capturing it with
    // [^/]+ truncated multi-segment directions to their first element ("params",
    // "ota"), which then failed isDirectionAllowed() and denied the subscribe for
    // every device — the firmware subscribes to she/.../params/remote at boot
    // (she_mqtt.c). Match the whole tail greedily instead.
    private static final Pattern TOPIC_PATTERN = Pattern.compile(
            "^she/(?<tenant>[^/]+)/(?<home>[^/]+)/(?<room>[^/]+)/(?<mac>[^/]+)/(?<direction>.+)$"
    );

    private final DeviceCertRepository deviceCertRepository;
    private final NodeRepository nodeRepository;
    private final SheProperties props;
    private final TenantContextInterceptor tenantContextInterceptor;

    public MqttAuthController(DeviceCertRepository deviceCertRepository,
                              NodeRepository nodeRepository,
                              SheProperties props,
                              TenantContextInterceptor tenantContextInterceptor) {
        this.deviceCertRepository = deviceCertRepository;
        this.nodeRepository = nodeRepository;
        this.props = props;
        this.tenantContextInterceptor = tenantContextInterceptor;
    }

    // =========================================================================
    // /internal/mqtt/auth — cert fingerprint verification
    // =========================================================================

    @PostMapping("/auth")
    @org.springframework.transaction.annotation.Transactional
    public ResponseEntity<MqttAuthDtos.AuthResponse> authenticate(
            @Valid @RequestBody MqttAuthDtos.AuthRequest req,
            HttpServletRequest httpReq) {

        verifyInternalToken(httpReq);

        // ---- Service identities (the backend itself) ----
        // Checked before the device path on purpose: a service has no row in
        // device_certs and cannot satisfy clientid == CN == MAC, because MQTT
        // requires a unique client id per instance and the backend connects as
        // "she-backend-pub-<uuid>". Applying the device rules to services is what
        // made authentication impossible to enable — the broker's own client was
        // denied, so the whole authenticator had to be switched off.
        //
        // The CN comes from the certificate EMQX already verified against our CA
        // (verify_peer + fail_if_no_peer_cert), so it is not attacker-controlled.
        // The clientid prefix check stops an unrelated client claiming the name.
        if (isServiceIdentity(req.cn())) {
            // Exactly the CN, or the CN followed by a separator. A bare
            // startsWith() would also accept "she-backend-evil" for a client
            // whose certificate CN is "she-backend".
            if (!req.clientid().equals(req.cn()) && !req.clientid().startsWith(req.cn() + "-")) {
                log.warn("MQTT auth DENY: service clientid does not match CN — clientid={}, cn={}",
                        req.clientid(), req.cn());
                return ResponseEntity.ok(MqttAuthDtos.AuthResponse.deny("clientid_service_mismatch"));
            }
            log.info("MQTT auth ALLOW (service): cn={}, clientid={}", req.cn(), req.clientid());
            return ResponseEntity.ok(MqttAuthDtos.AuthResponse.allow());
        }

        // Strip "sha256:" prefix if EMQX sends it
        String fingerprint = req.fingerprint();
        if (fingerprint != null && fingerprint.startsWith("sha256:")) {
            fingerprint = fingerprint.substring("sha256:".length());
        }

        // Look up the device cert.
        // EMQX 5.x has NO cert-fingerprint placeholder for HTTP authn bodies — only
        // ${clientid} / ${cert_common_name} / ${cert_subject}. So when EMQX can't supply a
        // fingerprint it sends an empty one and we fall back to the CN (normalized MAC)
        // lookup. The mTLS chain is still verified by EMQX itself (verify_peer), so the CN
        // comes from the verified client cert. When a fingerprint IS provided it stays the
        // primary key (defense-in-depth).
        //
        // RLS chicken-and-egg: we don't yet know the tenant_id (we're trying to find it
        // via the cert). The RLS policy allows reads when `app.is_platform_admin='on'`,
        // which is safe here because:
        //   1. The query is a tenant-agnostic lookup (returns 0 or 1 row)
        //   2. The result is only used to decide ALLOW/DENY — no tenant data is leaked
        //   3. The endpoint is internal (not exposed via Cloudflare) and protected by
        //      X-Internal-Token verification
        // We use a sentinel UUID for tenant_id (the policy checks `id = tenant_id OR is_platform_admin`,
        // so the sentinel won't match any real tenant — only the platform_admin branch allows the read).
        tenantContextInterceptor.setRlsGucs(UUID.fromString("00000000-0000-0000-0000-000000000000"), true);

        Optional<DeviceCert> certOpt = (fingerprint != null && !fingerprint.isBlank())
                ? deviceCertRepository.findActiveByFingerprint(fingerprint)
                : deviceCertRepository.findActiveByCn(req.cn());
        DeviceCert cert = certOpt.orElseThrow(() -> {
            log.debug("MQTT auth DENY: cert not found or inactive — cn={}", req.cn());
            return new SheException("CERT_NOT_FOUND",
                    "Device cert not found", 403);
        });

        // Verify clientid == CN == normalized MAC (defense-in-depth)
        if (!req.clientid().equals(req.cn())) {
            log.warn("MQTT auth DENY: clientid != cn — clientid={}, cn={}", req.clientid(), req.cn());
            return ResponseEntity.ok(MqttAuthDtos.AuthResponse.deny("clientid_cn_mismatch"));
        }
        if (!req.cn().equalsIgnoreCase(cert.getCn())) {
            log.warn("MQTT auth DENY: cn mismatch — expected={}, got={}", cert.getCn(), req.cn());
            return ResponseEntity.ok(MqttAuthDtos.AuthResponse.deny("cn_mismatch"));
        }

        // V3-SECURITY-MODEL §4.2 + V34 — a quarantined node must not connect.
        // SEC-16: three sources (the locked spec, the V34 migration comment and
        // AdminDeviceController.quarantine) documented this check, but
        // authenticate() only ever looked at the CERT row — the admin lever set
        // nodes.is_quarantined and nothing read it, so a "quarantined" device
        // kept connecting until someone also revoked its cert. The CN (verified
        // MAC) resolves the node; a node row that is absent or soft-deleted
        // keeps the legacy allow (the cert alone governs unregistered devices),
        // which is exactly the /acl treatment below.
        Optional<Node> quarantinedCheck = nodeRepository.findByNormalizedMac(req.cn().toLowerCase());
        if (quarantinedCheck.isPresent() && quarantinedCheck.get().isQuarantined()) {
            log.warn("MQTT auth DENY: node is quarantined — cn={}", req.cn());
            return ResponseEntity.ok(MqttAuthDtos.AuthResponse.deny("node_quarantined"));
        }

        log.debug("MQTT auth ALLOW: cn={}, tenant_id={}", cert.getCn(), cert.getTenantId());
        return ResponseEntity.ok(MqttAuthDtos.AuthResponse.allow());
    }

    // =========================================================================
    // /internal/mqtt/acl — per-device topic authorization
    // =========================================================================

    @PostMapping("/acl")
    @org.springframework.transaction.annotation.Transactional
    public ResponseEntity<MqttAuthDtos.AclResponse> authorize(
            @Valid @RequestBody MqttAuthDtos.AclRequest req,
            HttpServletRequest httpReq) {

        verifyInternalToken(httpReq);

        // Service clients (the backend) legitimately span every tenant: they
        // consume all device telemetry through a shared subscription and publish
        // commands to any home. The topic namespace check below is written for
        // devices and would reject them, so they are handled first.
        //
        // Inferring "is a service" from the clientid is safe here: at CONNECT
        // time the clientid was required to start with the service CN, and that
        // CN came from a certificate EMQX verified against our CA. A device
        // cannot present a service clientid, because /auth would have denied it.
        if (isServiceClientId(req.clientid())) {
            log.debug("MQTT acl ALLOW (service): clientid={}, topic={}, action={}",
                    req.clientid(), req.topic(), req.action());
            return ResponseEntity.ok(MqttAuthDtos.AclResponse.allow());
        }

        Matcher m = TOPIC_PATTERN.matcher(req.topic());
        if (!m.matches()) {
            log.warn("MQTT acl DENY: topic doesn't match namespace — topic={}", req.topic());
            return ResponseEntity.ok(MqttAuthDtos.AclResponse.deny("invalid_topic_format"));
        }

        String topicMac = m.group("mac");
        String direction = m.group("direction");

        // Verify the {node_mac} segment in the topic matches the clientid (device MAC)
        // V3-SECURITY-MODEL §4.3 — all 4 checks must pass:
        //   1. {node_mac} == clientid
        //   2. {tenant_id} matches device's actual tenant_id
        //   3. {home_id} matches device's actual home_id
        //   4. {direction} is in the device's allowed list
        if (!topicMac.equalsIgnoreCase(req.clientid())) {
            log.warn("MQTT acl DENY: mac_mismatch — topic_mac={}, clientid={}", topicMac, req.clientid());
            return ResponseEntity.ok(MqttAuthDtos.AclResponse.deny("mac_mismatch"));
        }

        // SEC-11 fix — verify the {tenant_id}/{home_id} segments against the
        // node's ACTUAL assignment. The old comment said this was impossible
        // until V26 created the nodes table; migrations are far past that now
        // (V52), so the check is implemented. The firmware publishes the
        // FIRST 8 HEX CHARS of each UUID (she_mqtt.c short form), so the
        // comparison uses the same short form — comparing full UUIDs would
        // deny every legitimate device.
        //
        // An UNCLAIMED node (tenant/home still NULL in nodes) keeps the old
        // MAC+direction-only behaviour: the claim flow legitimately runs
        // before a home is assigned, and the cert was still verified ACTIVE
        // at CONNECT with clientid == CN == MAC.
        //
        // RLS: same sentinel pattern as /auth — tenant-agnostic lookup by the
        // unique normalized MAC; the result only feeds an ALLOW/DENY decision.
        tenantContextInterceptor.setRlsGucs(UUID.fromString("00000000-0000-0000-0000-000000000000"), true);
        Optional<Node> nodeOpt = nodeRepository.findByNormalizedMac(req.clientid().toLowerCase());
        if (nodeOpt.isPresent()) {
            Node node = nodeOpt.get();
            if (node.getTenantId() != null && node.getHomeId() != null) {
                String tenantShort = uuidShortForm(node.getTenantId());
                String homeShort = uuidShortForm(node.getHomeId());
                if (!tenantShort.equalsIgnoreCase(m.group("tenant"))
                        || !homeShort.equalsIgnoreCase(m.group("home"))) {
                    log.warn("MQTT acl DENY: tenant/home mismatch — topic={}/{} but node assigned {}/{} (clientid={})",
                            m.group("tenant"), m.group("home"), tenantShort, homeShort, req.clientid());
                    return ResponseEntity.ok(MqttAuthDtos.AclResponse.deny("tenant_home_mismatch"));
                }
            }
        }

        // Verify the direction is in the allowed list for the requested action
        boolean isPublish = "publish".equals(req.action());
        if (!isDirectionAllowed(direction, isPublish)) {
            log.warn("MQTT acl DENY: direction not allowed — direction={}, action={}", direction, req.action());
            return ResponseEntity.ok(MqttAuthDtos.AclResponse.deny("direction_not_allowed"));
        }

        // SEC-11: the tenant/home check above replaced this note. It depended
        // on the nodes table, which arrived in V26 — long since merged.

        log.debug("MQTT acl ALLOW: clientid={}, topic={}, action={}", req.clientid(), req.topic(), req.action());
        return ResponseEntity.ok(MqttAuthDtos.AclResponse.allow());
    }

    /**
     * SEC-11 — the topic-segment short form of a UUID: first 8 hex chars,
     * lowercase, dashes stripped. Mirrors the firmware's g_tenant_short /
     * g_home_short construction in she_mqtt.c.
     */
    private String uuidShortForm(UUID id) {
        String hex = id.toString().replace("-", "");
        return hex.substring(0, Math.min(8, hex.length())).toLowerCase();
    }

    /**
     * V3-SECURITY-MODEL §4.3 — direction × action matrix for devices.
     *
     * (The backend service cert CN="she-backend" has its own ACL rules in EMQX's
     * file-based source — those are NOT checked here, only device ACLs.)
     */
    /**
     * True when [cn] is one of the configured service identities.
     *
     * The value comes from a certificate EMQX has already verified against the
     * CA bundle, so it is a trusted assertion, not user input.
     */
    private boolean isServiceIdentity(String cn) {
        if (cn == null) return false;
        String configured = props.mqtt().serviceIdentities();
        if (configured == null || configured.isBlank()) return false;
        for (String raw : configured.split(",")) {
            if (raw.trim().equalsIgnoreCase(cn)) return true;
        }
        return false;
    }

    /**
     * True when [clientId] belongs to a configured service: either exactly the
     * identity, or the identity followed by a separator (the backend uses
     * `she-backend-<uuid>` and `she-backend-pub-<uuid>`).
     */
    private boolean isServiceClientId(String clientId) {
        if (clientId == null) return false;
        String configured = props.mqtt().serviceIdentities();
        if (configured == null || configured.isBlank()) return false;
        for (String raw : configured.split(",")) {
            String id = raw.trim();
            if (id.isEmpty()) continue;
            if (clientId.equals(id) || clientId.startsWith(id + "-")) return true;
        }
        return false;
    }

    private boolean isDirectionAllowed(String direction, boolean isPublish) {
        return switch (direction) {
            // Device PUBLISH directions
            case "config", "params/local", "telemetry", "status", "energy",
                 "ota/status", "ota/progress",
                 // Device-local store reports (local-first kit): the device
                 // publishes these after every mutation and on reconnect.
                 // All three were missing — this endpoint denies unknown
                 // directions by default, so wiring the HTTP ACL path
                 // (V3-SECURITY-MODEL §4.3) without these cases would
                 // silently drop every store report.
                 "schedules", "scenes", "rules",
                 // P2-6 local status (kit P9/B7): the board's periodic
                 // self-assessment (clock source/drift, NVS, store counts).
                 "local-status" -> isPublish;
            // Device SUBSCRIBE directions
            case "command", "params/remote", "ota/url" -> !isPublish;
            // Unknown direction — deny
            default -> false;
        };
    }

    /**
     * Verify the X-Internal-Token header — proves the call comes from EMQX
     * (which knows the shared secret), not from an external client that
     * somehow reached the /internal/* endpoint.
     *
     * In production, /internal/* is also protected by network ACL (not exposed
     * to Cloudflare). This header check is defense-in-depth.
     */
    private void verifyInternalToken(HttpServletRequest req) {
        String token = req.getHeader("X-Internal-Token");
        String expected = props.mqtt().internalToken();
        if (expected == null || expected.isBlank()) {
            // Misconfiguration — fail-closed
            log.error("INTERNAL_MQTT_TOKEN env var not set — refusing /internal/mqtt/* call");
            throw new SheException("INTERNAL_ERROR", "Internal token not configured", 500);
        }
        // SEC-10 fix — constant-time compare; String.equals short-circuits on
        // length, leaking how many leading bytes were correct per attempt.
        if (token == null || !java.security.MessageDigest.isEqual(
                token.getBytes(java.nio.charset.StandardCharsets.UTF_8),
                expected.getBytes(java.nio.charset.StandardCharsets.UTF_8))) {
            log.warn("/internal/mqtt/* call with invalid or missing X-Internal-Token");
            throw new SheException("AUTH_TOKEN_INVALID", "Invalid internal token", 401);
        }
    }
}
