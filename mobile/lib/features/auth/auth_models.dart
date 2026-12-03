// =============================================================================
// SHE V3 — Typed models for the Auth domain (V3-API-SPECIFICATION §3)
// =============================================================================
// MOB-15 (batch B): hand-written fromJson factories for the wire shapes the
// AuthService decodes (backend: AuthResponse / MeResponse / MfaEnrollResponse).
// The auth wire format is snake_case; Dart fields are camelCase.
// =============================================================================

/// A successful login / register / OAuth response (AuthResponse).
///
/// The tokens are also persisted by the service (see AuthService._saveTokens);
/// the model is what the caller gets back so it can read e.g. the expiry.
class AuthSession {
  final String? accessToken;
  final String? refreshToken;

  /// Seconds until [accessToken] expiry. Defaults to 900 (15 min) when the
  /// server omits it or sends a non-integral value, exactly as the old inline
  /// parsing did.
  final int expiresIn;

  /// Always "Bearer".
  final String? tokenType;

  /// Tenant branding block — genuinely dynamic, kept as a raw map.
  final Map<String, dynamic>? tenantBranding;

  const AuthSession({
    this.accessToken,
    this.refreshToken,
    required this.expiresIn,
    this.tokenType,
    this.tenantBranding,
  });

  factory AuthSession.fromJson(Map<String, dynamic> json) => AuthSession(
        // Shape-tolerant on purpose (M9): a non-string token must decode to
        // null so AuthService._saveTokens can reject it with the clear
        // "Invalid auth response" message instead of a raw cast error.
        accessToken: json['access_token'] is String
            ? json['access_token'] as String
            : null,
        refreshToken: json['refresh_token'] is String
            ? json['refresh_token'] as String
            : null,
        expiresIn: json['expires_in'] is int
            ? json['expires_in'] as int
            : 900,
        tokenType: json['token_type'] as String?,
        tenantBranding: (json['tenant_branding'] as Map?)
            ?.cast<String, dynamic>(),
      );
}

/// The signed-in user (MeResponse.UserView).
class MeUser {
  final String? id;
  final String? email;

  /// PLATFORM_ADMIN / TENANT_ADMIN / MEMBER — the tenant-scoped role wins for
  /// display, so both are kept.
  final String? platformRole;
  final String? tenantRole;

  final String? phoneNumber;
  final String? preferredLanguage;
  final String? fullName;
  final bool mfaEnabled;
  final String? createdAt;

  const MeUser({
    this.id,
    this.email,
    this.platformRole,
    this.tenantRole,
    this.phoneNumber,
    this.preferredLanguage,
    this.fullName,
    required this.mfaEnabled,
    this.createdAt,
  });

  factory MeUser.fromJson(Map<String, dynamic> json) => MeUser(
        id: json['id']?.toString(),
        email: json['email']?.toString(),
        platformRole: json['platform_role']?.toString(),
        tenantRole: json['tenant_role']?.toString(),
        phoneNumber: json['phone_number']?.toString(),
        preferredLanguage: json['preferred_language']?.toString(),
        fullName: json['full_name']?.toString(),
        mfaEnabled: json['mfa_enabled'] == true,
        createdAt: json['created_at']?.toString(),
      );
}

/// The user's tenant (MeResponse.TenantView).
class MeTenant {
  final String? id;
  final String? name;
  final String? subdomain;
  final String? plan;
  final String? status;

  const MeTenant({
    this.id,
    this.name,
    this.subdomain,
    this.plan,
    this.status,
  });

  factory MeTenant.fromJson(Map<String, dynamic> json) => MeTenant(
        id: json['id']?.toString(),
        name: json['name']?.toString(),
        subdomain: json['subdomain']?.toString(),
        plan: json['plan']?.toString(),
        status: json['status']?.toString(),
      );
}

/// `GET /api/v3/auth/me` (MeResponse): `{user, tenant, branding}`.
///
/// A missing `user` / `tenant` block decodes to an all-null object rather than
/// throwing, matching the old `_map(data['user'])` defensive behaviour.
class MeProfile {
  final MeUser user;
  final MeTenant tenant;

  /// Tenant branding block — genuinely dynamic, kept as a raw map.
  final Map<String, dynamic>? branding;

  const MeProfile({
    required this.user,
    required this.tenant,
    this.branding,
  });

  factory MeProfile.fromJson(Map<String, dynamic> json) => MeProfile(
        user: MeUser.fromJson(
            (json['user'] as Map?)?.cast<String, dynamic>() ?? const {}),
        tenant: MeTenant.fromJson(
            (json['tenant'] as Map?)?.cast<String, dynamic>() ?? const {}),
        branding:
            (json['branding'] as Map?)?.cast<String, dynamic>(),
      );
}

/// `POST /api/v3/auth/mfa/enroll` (MfaEnrollResponse).
class MfaEnrollInfo {
  /// Base32 secret to type in manually if the QR will not scan.
  final String? secret;

  /// `otpauth://` URI rendered as the QR code.
  final String? otpAuthUri;

  /// Name shown in the authenticator app.
  final String? issuer;

  const MfaEnrollInfo({this.secret, this.otpAuthUri, this.issuer});

  factory MfaEnrollInfo.fromJson(Map<String, dynamic> json) => MfaEnrollInfo(
        secret: json['secret'] as String?,
        otpAuthUri: json['otp_auth_uri'] as String?,
        issuer: json['issuer'] as String?,
      );
}
