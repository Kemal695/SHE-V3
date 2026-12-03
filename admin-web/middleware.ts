// =============================================================================
// SHE V3 Admin — Next.js middleware (auth gate)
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
// NOTE: the original file ended mid-string — the matcher regex was never closed
// (`['/((?!login|_next|favicon\.ico).*` then `};`), which is a syntax error that
// would fail the build. Fixed below.
// =============================================================================
import { NextResponse } from 'next/server';
import type { NextRequest } from 'next/server';
import { isValidSessionCookie } from '@/lib/auth/session-gate';
import { REFRESH_COOKIE } from '@/lib/api/token-store';

export async function middleware(request: NextRequest) {
  const { pathname } = request.nextUrl;

  // Allow the login page + static assets
  if (
    pathname === '/login' ||
    pathname.startsWith('/_next') ||
    pathname.startsWith('/favicon')
  ) {
    return NextResponse.next();
  }

  // ADM-11 — presence AND validity: the refresh cookie must decode to an
  // unexpired, refresh-typed (and, when configured, signature-verified) JWT.
  const sessionCookie = request.cookies.get(REFRESH_COOKIE)?.value;
  if (!(await isValidSessionCookie(sessionCookie))) {
    const loginUrl = new URL('/login', request.url);
    // pathname always starts with a single slash here (Next-internal), but
    // validate anyway — ADM-04: never forward an attacker-chosen value.
    loginUrl.searchParams.set('redirect', pathname.startsWith('/') && !pathname.startsWith('//') ? pathname : '/dashboard');
    return NextResponse.redirect(loginUrl);
  }

  return NextResponse.next();
}

export const config = {
  // Match everything except the login page, Next.js internals, the favicon, AND
  // the API proxy. `proxy-api` must be excluded: it is a rewrite target for
  // backend calls, and gating it on the auth cookie made every API request
  // bounce to /login (surfacing as "Cannot reach server").
  matcher: ['/((?!login|proxy-api|_next|favicon\\.ico).*)'],
};
