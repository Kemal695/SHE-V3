// =============================================================================
// SHE V3 Admin — Next.js middleware (auth gate + per-request CSP)
// =============================================================================
// Redirects to /login when the session cookie does not carry a VALID session.
//
// The backend is stateless JWT and sets NO cookies, so the session cookie is
// written by the client on successful login (see lib/api/token-store.ts). The
// cookie holds the backend-issued refresh JWT — so the gate validates it
// (ADM-11): shape (EdDSA/JWT header, JSON payload), claim type "refresh",
// unexpired exp, and — when ADMIN_JWT_PUBLIC_KEYS is configured — the Ed25519
// signature itself. See lib/auth/session-gate.ts for the fail-safe policy.
// This is still only the edge gate: every API call authenticates with the
// Bearer access token server-side, and a 401 there clears the tokens and
// bounces the user back to /login.
//
// V3.4 M13 CSP — nonce-based, built here per request. A STATIC
// `script-src 'self'` (what next.config.ts used to send) blocks the inline
// bootstrap scripts Next.js App Router emits on every page
// (`self.__next_f.push(...)`, `self.__next_r=...`). The HTML still renders, but
// React never hydrates, so the login form falls back to a native GET submit
// (`/login?email=…&password=…`) and nobody can sign in. Next.js reads the
// nonce from the request's Content-Security-Policy header and stamps it on its
// own script tags, so exactly those scripts run and injected inline script
// still cannot. The other security headers stay static in next.config.ts.
// =============================================================================
import { NextResponse } from 'next/server';
import type { NextRequest } from 'next/server';
import { isValidSessionCookie } from '@/lib/auth/session-gate';
import { REFRESH_COOKIE } from '@/lib/api/token-store';

function buildCsp(nonce: string): string {
  const isDev = process.env.NODE_ENV === 'development';
  // Dev-only relaxations: Turbopack HMR uses eval + a WebSocket. Production
  // keeps the strict policy (no unsafe-eval, same-origin connections only).
  const scriptSrc = `'self' 'nonce-${nonce}' 'strict-dynamic'${isDev ? " 'unsafe-eval'" : ''}`;
  const connectSrc = isDev ? "'self' ws: wss:" : "'self'";
  return [
    "default-src 'self'",
    `script-src ${scriptSrc}`,
    "style-src 'self' 'unsafe-inline'",
    "img-src 'self' data:",
    `connect-src ${connectSrc}`,
    "frame-ancestors 'none'",
    "base-uri 'self'",
  ].join('; ');
}

export async function middleware(request: NextRequest) {
  const { pathname } = request.nextUrl;

  const nonce = Buffer.from(crypto.randomUUID()).toString('base64');
  const csp = buildCsp(nonce);

  const requestHeaders = new Headers(request.headers);
  requestHeaders.set('x-nonce', nonce);
  requestHeaders.set('Content-Security-Policy', csp);

  const withCsp = (response: NextResponse): NextResponse => {
    response.headers.set('Content-Security-Policy', csp);
    return response;
  };

  // Allow the login page + static assets (still served with the nonce'd CSP so
  // the login page can hydrate).
  if (
    pathname === '/login' ||
    pathname.startsWith('/_next') ||
    pathname.startsWith('/favicon')
  ) {
    return withCsp(NextResponse.next({ request: { headers: requestHeaders } }));
  }

  // ADM-11 — presence AND validity: the refresh cookie must decode to an
  // unexpired, refresh-typed (and, when configured, signature-verified) JWT.
  const sessionCookie = request.cookies.get(REFRESH_COOKIE)?.value;
  if (!(await isValidSessionCookie(sessionCookie))) {
    const loginUrl = new URL('/login', request.url);
    // pathname always starts with a single slash here (Next-internal), but
    // validate anyway — ADM-04: never forward an attacker-chosen value.
    loginUrl.searchParams.set('redirect', pathname.startsWith('/') && !pathname.startsWith('//') ? pathname : '/dashboard');
    return withCsp(NextResponse.redirect(loginUrl));
  }

  return withCsp(NextResponse.next({ request: { headers: requestHeaders } }));
}

export const config = {
  // Match everything except the API proxy and Next.js internals. `proxy-api`
  // must be excluded: it is a rewrite target for backend calls, and gating it
  // on the auth cookie made every API request bounce to /login (surfacing as
  // "Cannot reach server"). /login IS matched now — it needs the CSP nonce.
  matcher: ['/((?!proxy-api|_next|favicon\\.ico).*)'],
};
