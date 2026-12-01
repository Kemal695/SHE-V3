package et.she.v3.security;

import et.she.v3.config.SheProperties;
import et.she.v3.errors.SheException;
import jakarta.annotation.PostConstruct;
import org.springframework.stereotype.Service;

import javax.crypto.Cipher;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.util.Base64;

/**
 * SEC-05 fix — AES-256-GCM at-rest crypto for TOTP secrets, using the KEK
 * that application.yml has bound (and never used) since the beginning.
 *
 * Before: the column is named totp_secret_encrypted and the KEK env var is
 * documented as "encrypts TOTP secrets", but the secret was stored as raw
 * UTF-8 bytes of the Base32 string — plaintext. A database dump (or a copy
 * of a backup, or a SQL console) handed out every user's TOTP seed.
 *
 * Format (self-describing, versioned):
 *   v1: 1 byte version (0x01) + 12 bytes random IV + AES-GCM ciphertext+tag
 * AAD = the owning user id, so a ciphertext cannot be replayed onto another
 * user's row (the DB's tamper vector).
 *
 * Secrets written before this change (raw Base32) are still readable:
 * decode() detects them (no 0x01 version byte) and returns them as-is, and
 * the next enrollMfa() re-write upgrades them. Mixed deployment is safe.
 */
@Service
public class TotpCryptoService {

    private static final byte VERSION = 0x01;
    private static final int IV_LEN = 12;
    private static final int TAG_BITS = 128;

    private final SheProperties props;
    private final SecureRandom random = new SecureRandom();
    private SecretKeySpec kek;

    public TotpCryptoService(SheProperties props) {
        this.props = props;
    }

    @PostConstruct
    public void init() {
        String b64 = props.security() == null ? null : props.security().kek();
        if (b64 == null || b64.isBlank()) {
            // No KEK configured: fail loudly at startup rather than silently
            // storing plaintext (the exact drift SEC-05 closes).
            throw new IllegalStateException(
                    "KEK is not configured — TOTP secrets cannot be encrypted. "
                            + "Set KEK (openssl rand -base64 32) in the environment.");
        }
        byte[] key = Base64.getDecoder().decode(b64);
        if (key.length != 32) {
            throw new IllegalStateException("KEK must be 32 bytes (base64 of openssl rand -base64 32), got " + key.length);
        }
        this.kek = new SecretKeySpec(key, "AES");
    }

    /** Encrypt a Base32 TOTP secret for the given user. */
    public byte[] encrypt(String base32Secret, String userId) {
        try {
            byte[] iv = new byte[IV_LEN];
            random.nextBytes(iv);
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.ENCRYPT_MODE, kek, new GCMParameterSpec(TAG_BITS, iv));
            cipher.updateAAD(userId.getBytes(StandardCharsets.UTF_8));
            byte[] ct = cipher.doFinal(base32Secret.getBytes(StandardCharsets.UTF_8));
            byte[] out = new byte[1 + IV_LEN + ct.length];
            out[0] = VERSION;
            System.arraycopy(iv, 0, out, 1, IV_LEN);
            System.arraycopy(ct, 0, out, 1 + IV_LEN, ct.length);
            return out;
        } catch (Exception e) {
            throw new SheException("INTERNAL_ERROR", "TOTP secret encryption failed", 500, e);
        }
    }

    /** Decrypt, passing through pre-v1 plaintext rows (see class docs). */
    public String decrypt(byte[] stored, String userId) {
        if (stored == null || stored.length == 0) {
            return null;
        }
        if (stored[0] != VERSION) {
            // Legacy row (pre-fix plaintext Base32). Readable as-is.
            return new String(stored, StandardCharsets.UTF_8);
        }
        try {
            byte[] iv = new byte[IV_LEN];
            System.arraycopy(stored, 1, iv, 0, IV_LEN);
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.DECRYPT_MODE, kek, new GCMParameterSpec(TAG_BITS, iv));
            cipher.updateAAD(userId.getBytes(StandardCharsets.UTF_8));
            byte[] pt = cipher.doFinal(stored, 1 + IV_LEN, stored.length - 1 - IV_LEN);
            return new String(pt, StandardCharsets.UTF_8);
        } catch (Exception e) {
            // AAD mismatch (row moved to another user) or tampered ciphertext.
            // QUA-04: this is a server-side crypto failure, not a bad client
            // code — it was labelled AUTH_MFA_INVALID (spec: 401) at 500, a
            // status the spec never assigns to that code. INTERNAL_ERROR is the
            // spec's §10 code for "TOTP secret encryption failed" style faults.
            throw new SheException("INTERNAL_ERROR", "Stored TOTP secret cannot be decrypted", 500, e);
        }
    }
}
