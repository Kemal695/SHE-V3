// =============================================================================
// SHE V3 Admin — Token store (Bearer JWT)
// =============================================================================
// The backend is STATELESS JWT (SecurityConfig: csrf disabled,
// SessionCreationPolicy.STATELESS) and authenticates ONLY via
// `Authorization: Bearer <jwt>` (JwtAuthenticationFilter). It sets NO cookies,
// so the original design — "HTTP-only cookies set by backend on login" plus a
// CSRF token — can never work against it. This module replaces that model.
//
// Access token : IN MEMORY ONLY, never persisted (V3-SECURITY-MODEL §1.1 — the
//                same rule the mobile app follows via its in-memory provider).
// Refresh token: a JS-set, SameSite=Lax cookie. It is deliberately NOT HttpOnly
//                because the backend will not set it for us, and the middleware
//                (which runs on the edge, before any JS) needs to be able to
//                tell whether a session exists in order to gate routes.
//
// Security note: a JS-readable cookie is exposed to XSS, which is why the
// *access* token is kept out of it — only the refresh token lives there, and the
// refresh token is single-use and rotated on every use (verified: reusing a spent
// refresh token returns 401 AUTH_TOKEN_REVOKED).
// =============================================================================

export const REFRESH_COOKIE = 'she_admin_refresh';

// ADM-03 fix — was 30 days, not Secure. An admin console is the highest-value
// session in the platform; 30 days of bearer refresh material on a laptop
// disk is an unforced error. 8h (a workday, matching the longest admin
// refresh TTL) + Secure + SameSite=Lax. serve on https in staging/prod.
const REFRESH_MAX_AGE_SECONDS = 60 * 60 * 8; // 8 hours

// Browsers reject a `Secure` cookie on a plain-http LAN origin (e.g.
// http://192.168.x.x:3000), which silently drops the refresh cookie right
// after login and bounces the operator back to /login. Keep `Secure` on https
// and on localhost (a secure context in browsers); only plain-http non-local
// origins (local LAN dev) skip it.
function shouldMarkCookieSecure(): boolean {
  if (typeof window === 'undefined' || !window.location) return true;
  const { protocol, hostname } = window.location;
  if (protocol === 'https:') return true;
  return (
    hostname === 'localhost' ||
    hostname === '127.0.0.1' ||
    hostname === '[::1]' ||
    hostname === '::1'
  );
}

let accessToken: string | null = null;

export function getAccessToken(): string | null {
  return accessToken;
}

export function setAccessToken(token: string | null): void {
  accessToken = token;
}

export function setRefreshToken(token: string): void {
  if (typeof document === 'undefined') return;
  document.cookie =
    `${REFRESH_COOKIE}=${encodeURIComponent(token)}; path=/; ` +
    `max-age=${REFRESH_MAX_AGE_SECONDS}; SameSite=Lax` +
    (shouldMarkCookieSecure() ? '; Secure' : '');
}

export function getRefreshToken(): string | null {
  if (typeof document === 'undefined') return null;
  const match = document.cookie.match(
    new RegExp(`(?:^|; )${REFRESH_COOKIE}=([^;]*)`)
  );
  return match ? decodeURIComponent(match[1]) : null;
}

export function clearTokens(): void {
  accessToken = null;
  if (typeof document === 'undefined') return;
  document.cookie = `${REFRESH_COOKIE}=; path=/; max-age=0; SameSite=Lax`;
}

/** Store a freshly-issued token pair. */
export function storeTokens(access: string, refresh: string): void {
  setAccessToken(access);
  setRefreshToken(refresh);
}
