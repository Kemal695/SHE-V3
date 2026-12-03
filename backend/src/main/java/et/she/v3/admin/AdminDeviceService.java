package et.she.v3.admin;

import et.she.v3.ca.StepCaClient;
import et.she.v3.entity.DeviceCert;
import et.she.v3.entity.Node;
import et.she.v3.errors.SheException;
import et.she.v3.repository.DeviceCertRepository;
import et.she.v3.repository.NodeRepository;
import et.she.v3.security.TenantContextInterceptor;
import org.springframework.stereotype.Service;

import java.time.Instant;
import java.util.List;
import java.util.UUID;

/**
 * Admin device management service (V3-ADMIN-PLATFORM §4.3).
 *
 * <p>QUA-12 — quarantine/unquarantine, soft delete, cert view and cert
 * revocation used to run on {@code NodeRepository} and
 * {@code DeviceCertRepository} injected straight into
 * {@code AdminDeviceController}. The data access and the cross-tenant cert
 * lookups live here now; the controller only shapes responses.</p>
 */
@Service
public class AdminDeviceService {

    private final NodeRepository nodeRepository;
    private final DeviceCertRepository deviceCertRepository;
    private final TenantContextInterceptor tenantContextInterceptor;
    private final StepCaClient stepCaClient;
    /** QUA-14 (pr62) — post-revocation CRL publication check, carried over
     * from the pre-QUA-12 controller into this service when the data access
     * moved here (round-2 pr65 conflict resolution: both intents kept). */
    private final et.she.v3.ca.CrlVerificationService crlVerificationService;

    public AdminDeviceService(NodeRepository nodeRepository,
                              DeviceCertRepository deviceCertRepository,
                              TenantContextInterceptor tenantContextInterceptor,
                              StepCaClient stepCaClient,
                              et.she.v3.ca.CrlVerificationService crlVerificationService) {
        this.nodeRepository = nodeRepository;
        this.deviceCertRepository = deviceCertRepository;
        this.tenantContextInterceptor = tenantContextInterceptor;
        this.stepCaClient = stepCaClient;
        this.crlVerificationService = crlVerificationService;
    }

    /** Active (non-deleted) nodes — RLS scopes the list to the caller's tenant. */
    public List<Node> listActiveNodes() {
        return nodeRepository.findAll().stream()
                .filter(n -> n.getDeletedAt() == null)
                .toList();
    }

    public Node getActiveNode(UUID id) {
        return nodeRepository.findActiveById(id)
                .orElseThrow(() -> new SheException("NODE_NOT_FOUND", "Device not found", 404));
    }

    /** V3-SECURITY-MODEL §4.2 — is_quarantined=true → EMQX auth denies future MQTT connections. */
    public Node setQuarantined(UUID id, boolean quarantined) {
        Node node = getActiveNode(id);
        node.setQuarantined(quarantined);
        return nodeRepository.save(node);
    }

    public Node softDelete(UUID id) {
        Node node = getActiveNode(id);
        node.setDeletedAt(Instant.now());
        return nodeRepository.save(node);
    }

    /** Active cert row for the node's fingerprint (cross-tenant platform-admin window). */
    public DeviceCert viewCert(UUID nodeId) {
        Node node = getActiveNode(nodeId);
        if (node.getCertFingerprint() == null) {
            throw new SheException("CERT_NOT_FOUND", "Device has no cert fingerprint", 404);
        }
        tenantContextInterceptor.setRlsGucs(UUID.fromString("00000000-0000-0000-0000-000000000000"), true);
        return deviceCertRepository.findActiveByFingerprint(node.getCertFingerprint())
                .orElseThrow(() -> new SheException("CERT_NOT_FOUND", "Cert not found", 404));
    }

    /** Result of a revocation: what the response needs from node + cert. */
    public record RevokedCert(UUID nodeId, String certSerial, String reason) {}

    /**
     * Revoke the node's certificate via step-ca and record it in device_certs.
     */
    public RevokedCert revokeCert(UUID nodeId, String reason) {
        Node node = getActiveNode(nodeId);
        if (node.getCertSerial() == null) {
            throw new SheException("CERT_NOT_FOUND", "Device has no cert serial", 404);
        }

        stepCaClient.revokeCert(node.getCertSerial(), reason);

        tenantContextInterceptor.setRlsGucs(UUID.fromString("00000000-0000-0000-0000-000000000000"), true);
        DeviceCert cert = deviceCertRepository.findActiveByCertSerial(node.getCertSerial())
                .orElseThrow(() -> new SheException("CERT_NOT_FOUND", "Cert not found", 404));
        cert.setStatus("REVOKED");
        cert.setRevokedAt(Instant.now());
        cert.setRevokeReason(reason);
        deviceCertRepository.save(cert);

        // QUA-14 (was TODO "trigger CRL refresh + EMQX disconnect"):
        // — CRL: verify the published copy right now. step-ca has already
        //   regenerated its CRL; publication is refresh-crl.sh/cron's job, and
        //   a stalled publisher shows up as a STALE warning immediately instead
        //   of at the next 6-hourly cron — same call CaController.revoke() makes.
        //   The backend never writes the CRL volume itself (root-owned).
        // — EMQX disconnect: FIXME(QUA-14) — kicking the device's LIVE session
        //   needs an EMQX management-API client + credentials (none exists, no
        //   new dependencies in this wave). Until then the device is denied at
        //   its next CONNECT: auth looks up only ACTIVE certs and EMQX caches
        //   auth for ≤300 s (P1-11).
        crlVerificationService.verify();

        return new RevokedCert(nodeId, node.getCertSerial(), reason);
    }
}
