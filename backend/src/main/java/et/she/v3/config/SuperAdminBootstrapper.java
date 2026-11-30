package et.she.v3.config;

import et.she.v3.audit.AuditService;
import et.she.v3.dto.RegisterRequest;
import et.she.v3.entity.Tenant;
import et.she.v3.entity.User;
import et.she.v3.errors.SheException;
import et.she.v3.repository.TenantRepository;
import et.she.v3.repository.UserRepository;
import et.she.v3.security.TenantContextInterceptor;
import et.she.v3.service.AuthService;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.ApplicationArguments;
import org.springframework.boot.ApplicationRunner;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Transactional;

import java.util.LinkedHashMap;
import java.util.Map;
import java.util.UUID;
import java.util.regex.Pattern;

/**
 * Sanctioned first-SUPER_ADMIN bootstrap (Wave 4b).
 *
 * <p><b>The problem.</b> Promoting a user to SUPER_ADMIN requires a SUPER_ADMIN
 * (Wave 3b closed the self-escalation hole), so the FIRST one must come from
 * outside the request path. The documented answer used to be direct SQL
 * (V3-DEVELOPER-SETUP §2.3) — which is how the 30 Nov 2026 elevation became
 * the only privileged action in this repo with no hash-chain entry. It took a
 * dedicated endpoint (POST /api/admin/audit-log/memo) just to record it
 * after the fact.</p>
 *
 * <p><b>This runner is the replacement.</b> When
 * {@code she.bootstrap.super-admin.email} is set, it guarantees, at startup:</p>
 * <ol>
 *   <li>the account exists — created through the REAL registration path
 *       (validation, tenant/home lifecycle, {@code auth.register} audit row)
 *       if missing, never by a hand-rolled INSERT;</li>
 *   <li>it holds SUPER_ADMIN — one {@code admin.user.platform_role_changed}
 *       row with actor {@code SYSTEM};</li>
 *   <li>the configured password works — hash replaced (and audited as
 *       {@code admin.user.password_bootstrapped}) only when it does not
 *       already match. The password value itself is never logged or audited.</li>
 * </ol>
 *
 * <p>Idempotent: with the account already SUPER_ADMIN and the password
 * matching, startup is a no-op — safe to leave enabled on a dev machine.</p>
 *
 * <p><b>Trust model.</b> Setting the property requires environment control of
 * the backend host — the same trust level as psql access, which is what it
 * replaces. Unlike psql it cannot go unaudited, and unlike psql it cannot
 * demote, disable or typo its way into a half-applied change. It only ever
 * ADDS a super admin; it never removes one. Not intended for routine
 * operation: set it for first bring-up (a dev database, a fresh staging
 * deploy), then remove it if you like — the account keeps its role.</p>
 */
@Component
@ConditionalOnProperty(prefix = "she.bootstrap.super-admin", name = "email")
public class SuperAdminBootstrapper implements ApplicationRunner {

    private static final Logger log = LoggerFactory.getLogger(SuperAdminBootstrapper.class);

    /**
     * Same policy as {@code RegisterRequest} (min length checked separately).
     * The bootstrapper calls {@code register()} programmatically, where bean
     * validation does not run — so it enforces the policy itself, BEFORE the
     * account is created with a weak password.
     */
    private static final Pattern PASSWORD_COMPLEXITY =
            Pattern.compile("^(?=.*[a-z])(?=.*[A-Z])(?=.*\\d)(?=.*[^A-Za-z0-9]).+$");

    private final SheBootstrapProperties props;
    private final UserRepository userRepository;
    private final TenantRepository tenantRepository;
    private final AuthService authService;
    private final PasswordEncoder passwordEncoder;
    private final AuditService auditService;
    private final TenantContextInterceptor tenantContextInterceptor;

    public SuperAdminBootstrapper(SheBootstrapProperties props,
                                  UserRepository userRepository,
                                  TenantRepository tenantRepository,
                                  AuthService authService,
                                  PasswordEncoder passwordEncoder,
                                  AuditService auditService,
                                  TenantContextInterceptor tenantContextInterceptor) {
        this.props = props;
        this.userRepository = userRepository;
        this.tenantRepository = tenantRepository;
        this.authService = authService;
        this.passwordEncoder = passwordEncoder;
        this.auditService = auditService;
        this.tenantContextInterceptor = tenantContextInterceptor;
    }

    /**
     * One transaction: the RLS GUCs below are {@code SET LOCAL}, which is
     * discarded outside a transaction — without this annotation the GUCs
     * silently vanish, RLS hides the account, and the runner "finds nothing".
     */
    @Override
    @Transactional
    public void run(ApplicationArguments args) {
        String email = props.superAdmin().email().trim();
        String password = props.superAdmin().password();
        requireValidPassword(password);

        // Same pre-resolution window as register()/login(): reading the
        // tenants table needs a platform-admin GUC before app.tenant_id exists.
        tenantContextInterceptor.setRlsGucsForTenantLookup();
        Tenant tenant = tenantRepository.findBySubdomain("default")
                .orElseThrow(() -> new SheException("BOOTSTRAP_MISCONFIGURED",
                        "Default tenant not found — is the database migrated?", 500));
        tenantContextInterceptor.setRlsGucsForBootstrap(tenant.getId());

        User user = userRepository.findByTenantIdAndEmail(tenant.getId(), email)
                .map(u -> {
                    if (u.getDeletedAt() != null) {
                        throw new SheException("BOOTSTRAP_MISCONFIGURED",
                                email + " exists but is disabled/anonymized — re-enable it "
                                        + "or bootstrap a different address", 500);
                    }
                    return u;
                })
                .orElseGet(() -> registerFreshAccount(tenant.getId(), email, password));

        boolean promoted = !"SUPER_ADMIN".equals(user.getPlatformRole());
        boolean passwordSet = !passwordEncoder.matches(password, user.getPasswordHash());
        if (!promoted && !passwordSet) {
            log.info("SUPER_ADMIN bootstrap: {} is already SUPER_ADMIN with the configured "
                    + "password — nothing to do", email);
            return;
        }

        String oldRole = user.getPlatformRole();
        if (promoted) {
            user.setPlatformRole("SUPER_ADMIN");
        }
        if (passwordSet) {
            user.setPasswordHash(passwordEncoder.encode(password));
        }
        userRepository.save(user);

        if (promoted) {
            auditService.record(tenant.getId(), "SYSTEM", null,
                    "admin.user.platform_role_changed", "user", user.getId(),
                    roleDetails(email, oldRole), null, null, null);
        }
        if (passwordSet) {
            auditService.record(tenant.getId(), "SYSTEM", null,
                    "admin.user.password_bootstrapped", "user", user.getId(),
                    passwordDetails(email), null, null, null);
        }
        log.info("SUPER_ADMIN bootstrap complete for {}: {}{}", email,
                promoted ? "promoted from " + oldRole : "already SUPER_ADMIN",
                passwordSet ? ", password (re)set from configuration" : "");
    }

    /**
     * Create the account through the real registration path — same validation,
     * same default tenant + home lifecycle, same {@code auth.register} audit
     * row as a user signing up. The bootstrapper deliberately does NOT
     * hand-roll an INSERT: shadow account-creation code is how the register()
     * path and reality drift apart.
     */
    private User registerFreshAccount(UUID tenantId, String email, String password) {
        log.warn("SUPER_ADMIN bootstrap: {} does not exist — creating it through the "
                + "normal registration path", email);
        authService.register(new RegisterRequest(email, password, null,
                "Bootstrapped SUPER_ADMIN", null));
        return userRepository.findByTenantIdAndEmail(tenantId, email)
                .orElseThrow(() -> new IllegalStateException(
                        "register() returned but " + email + " is still not findable"));
    }

    private static void requireValidPassword(String password) {
        if (password == null || password.length() < 12
                || !PASSWORD_COMPLEXITY.matcher(password).matches()) {
            throw new SheException("BOOTSTRAP_MISCONFIGURED",
                    "she.bootstrap.super-admin.password must be set and satisfy the account "
                            + "policy: at least 12 characters, 1 uppercase, 1 lowercase, "
                            + "1 digit, 1 special character", 500);
        }
    }

    /** Same shape as AdminUserController.roleDetails, so chain readers see one format. */
    private static Map<String, Object> roleDetails(String email, String from) {
        Map<String, Object> d = new LinkedHashMap<>();
        d.put("target_email", email);
        d.put("platform_role_from", from == null ? "" : from);
        d.put("platform_role_to", "SUPER_ADMIN");
        d.put("reason", "SUPER_ADMIN bootstrap via she.bootstrap.super-admin "
                + "(SHE_BOOTSTRAP_SUPERADMIN_EMAIL)");
        return d;
    }

    private static Map<String, Object> passwordDetails(String email) {
        Map<String, Object> d = new LinkedHashMap<>();
        d.put("target_email", email);
        d.put("note", "password set to the configured bootstrap value "
                + "(she.bootstrap.super-admin.password) — the value itself is never recorded");
        return d;
    }
}
