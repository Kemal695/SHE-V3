package et.she.v3.ca;

import et.she.v3.config.SheProperties;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;

import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.Base64;

/**
 * CRL publication verification (QUA-15 — moved out of {@code CaController} so
 * the controller owns request handling only and every trigger lives in
 * {@code ScheduledJobs}).
 *
 * This job VERIFIES that the published CRL still matches the CA's current one.
 *
 * It used to *publish* the CRL by stripping the scheme+host off
 * {@code ca.crl-publish-base-url} and treating the remainder as a filesystem
 * directory — conflating a URL with a path. With the default
 * {@code http://localhost:8088/ca} it wrote to {@code \ca\default\crl.pem}
 * and logged {@code INFO CRL refreshed}, a false success: no topology mounts
 * the ca-certs volume into the backend, so the target is unreachable
 * everywhere. ({@code default} came from {@link #readIntermediateId()} falling
 * back to that literal.)
 *
 * Publication is owned by {@code refresh-crl.sh}/cron, the only component that
 * can write the root-owned volume. Verifying instead means a stalled publisher
 * is an alarm rather than a silent revocation-SLA breach.
 *
 * Two callers, deliberately with different locking:
 *   - {@code ScheduledJobs.verifyCrlPublication()} — the 6-hourly cron, guarded
 *     by the QUA-01 {@code JobLocks} "crl-verify" advisory lock (one firing
 *     across app-1/app-2);
 *   - {@code CaController.revoke()} and the admin device-cert revocation —
 *     direct, in-request calls that must always run (this used to be the
 *     IN_DIRECT_CALL ThreadLocal in the controller; the lock now simply lives
 *     at the scheduled trigger instead).
 */
@Service
public class CrlVerificationService {

    private static final Logger log = LoggerFactory.getLogger(CrlVerificationService.class);

    private final StepCaClient stepCaClient;
    private final SheProperties props;

    public CrlVerificationService(StepCaClient stepCaClient, SheProperties props) {
        this.stepCaClient = stepCaClient;
        this.props = props;
    }

    /** Compare the published CRL against step-ca's current one. Never throws. */
    public void verify() {
        try {
            String intermediateId = readIntermediateId();
            byte[] crl = stepCaClient.fetchCrl(intermediateId);

            String base = props.ca().crlPublishBaseUrl();
            if (base == null || base.isBlank()) {
                log.warn("CRL publish base URL is not configured — cannot verify publication");
                return;
            }
            String publishedUrl = base.replaceAll("/+$", "") + "/" + intermediateId + "/crl.pem";
            byte[] published;
            try (java.io.InputStream in = java.net.URI.create(publishedUrl).toURL().openStream()) {
                published = in.readAllBytes();
            }

            if (java.util.Arrays.equals(crl, published)) {
                log.info("CRL verified — published copy matches step-ca ({} bytes, url={})",
                        crl.length, publishedUrl);
            } else {
                log.warn("CRL publication is STALE — step-ca has {} bytes, {} has {} bytes. "
                        + "Run refresh-crl.sh; revocation may be delayed beyond the 6h SLA.",
                        crl.length, publishedUrl, published.length);
            }
        } catch (Exception e) {
            log.error("CRL verification FAILED — revocation may be delayed beyond 6h SLA", e);
        }
    }

    private String readIntermediateId() throws Exception {
        Path idFile = Path.of(props.ca().intermediateCertPath()).getParent().resolve("intermediate_id.txt");
        if (Files.exists(idFile)) {
            String id = Files.readString(idFile).trim();
            if (!id.isBlank()) {
                return id;
            }
        }
        // Derive it from the certificate. step-ca names the intermediate directory
        // after the first 16 hex chars of the SHA-256 fingerprint of the DER-encoded
        // intermediate cert (verified against the live CA: 4746eb60a64abb7e).
        // The previous fallback was the literal "default", which produced bogus
        // paths and made every CRL refresh look successful.
        Path cert = Path.of(props.ca().intermediateCertPath());
        if (!Files.exists(cert)) {
            throw new IllegalStateException("Cannot determine intermediate id — no intermediate_id.txt "
                    + "and no intermediate certificate at " + cert);
        }
        return fingerprintPrefix(Files.readAllBytes(cert));
    }

    /** First 16 hex chars of the SHA-256 of the DER-encoded certificate. */
    private static String fingerprintPrefix(byte[] pem) throws Exception {
        String base64 = new String(pem, java.nio.charset.StandardCharsets.US_ASCII)
                .replaceAll("-----[A-Z ]+-----", "")
                .replaceAll("\\s", "");
        byte[] der = Base64.getDecoder().decode(base64);
        byte[] digest = MessageDigest.getInstance("SHA-256").digest(der);
        StringBuilder sb = new StringBuilder(16);
        for (int i = 0; i < 8; i++) {
            sb.append(String.format("%02x", digest[i]));
        }
        return sb.toString();
    }
}
