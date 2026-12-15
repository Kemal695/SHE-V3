// =============================================================================
// Admin console — CSP nonce smoke test
// =============================================================================
// Regression guard for the blank-console bug: the middleware builds a
// per-request nonce CSP, but Next.js can only stamp that nonce on its inline
// bootstrap scripts while rendering the request. A statically prerendered
// route (or any route that loses the middleware's request headers) ships
// scripts with nonce=undefined; with `script-src 'nonce-…' 'strict-dynamic'`
// the browser then blocks the whole bundle and the console renders nothing.
//
// Run against a PRODUCTION build (`next build && next start`):
//   node scripts/csp-nonce-smoke.mjs [baseUrl]
// Exits non-zero when the nonce in the CSP header is not the nonce on the
// page's script tags.
// =============================================================================
const base = process.argv[2] ?? process.env.SMOKE_BASE_URL ?? 'http://127.0.0.1:3111';

const res = await fetch(`${base}/login`, { redirect: 'manual' });
if (res.status !== 200) {
  console.error(`FAIL: GET /login returned ${res.status}, expected 200`);
  process.exit(1);
}

const csp = res.headers.get('content-security-policy') ?? '';
const headerNonce = csp.match(/'nonce-([^']+)'/)?.[1];
if (!headerNonce) {
  console.error(`FAIL: CSP header carries no nonce: ${csp}`);
  process.exit(1);
}

const html = await res.text();
const scriptNonces = [...html.matchAll(/<script[^>]*\snonce="([^"]+)"[^>]*>/g)].map((m) => m[1]);
if (scriptNonces.length === 0) {
  console.error('FAIL: no <script> tag carries a nonce — the page was rendered without the request nonce (static prerender?), so the browser will block every script.');
  process.exit(1);
}
const mismatched = scriptNonces.filter((n) => n !== headerNonce);
if (mismatched.length > 0) {
  console.error(`FAIL: ${mismatched.length} script tag(s) carry a nonce different from the CSP header (${headerNonce}).`);
  process.exit(1);
}

console.log(`CSP nonce smoke OK: header nonce stamped on ${scriptNonces.length} script tag(s).`);
