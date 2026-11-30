package et.she.v3.config;

import org.springframework.boot.context.properties.ConfigurationProperties;

/**
 * SUPER_ADMIN bootstrap configuration (Wave 4b).
 *
 * <p>Every RBAC system has a chicken-and-egg problem: the first SUPER_ADMIN
 * cannot be promoted through the app, because promoting requires a
 * SUPER_ADMIN. Until now this repo's answer was
 * {@code UPDATE users SET platform_role = 'SUPER_ADMIN'} via psql
 * (V3-DEVELOPER-SETUP §2.3) — an out-of-band action that leaves no audit_log
 * row. That is exactly how the 30 Nov 2026 elevation happened: the one
 * privileged action in this repository with no hash-chain entry.</p>
 *
 * <p>The bootstrapper ({@link SuperAdminBootstrapper}) is the sanctioned
 * replacement: setting these properties makes the application itself perform
 * the first elevation, audited with actor {@code SYSTEM}. The properties are
 * absent by default, so the feature is OFF unless explicitly enabled.</p>
 *
 * <p>Environment variable mapping (Spring relaxed binding):
 * {@code SHE_BOOTSTRAP_SUPERADMIN_EMAIL} / {@code SHE_BOOTSTRAP_SUPERADMIN_PASSWORD}.</p>
 *
 * @param superAdmin  the account to guarantee; {@code null} when unconfigured
 */
@ConfigurationProperties(prefix = "she.bootstrap")
public record SheBootstrapProperties(SuperAdmin superAdmin) {

    /**
     * @param email    account to bootstrap as SUPER_ADMIN. If it does not
     *                 exist, it is created through the normal registration
     *                 path first (so tenant/home lifecycle stays real).
     * @param password the bootstrap password. Applied only when the stored
     *                 hash does not already match it, so restarts are no-ops.
     *                 Never written to the audit log.
     */
    public record SuperAdmin(String email, String password) {}
}
