// =============================================================================
// SHE V3 Admin — Session gate (ADM-11)
// =============================================================================
// The middleware used to gate every page on the mere PRESENCE of the
// `she_admin_refresh` cookie — any non-empty string satisfied it. The cookie
// holds a real backend-issued refresh JWT (EdDSA / Ed25519, kid header, claims
// type:"refresh"/exp — see backend AuthServiceImpl + JwtService), so the gate
// can and now does validate the token itself:
//
//   1. SHAPE    — 3 base64url segments, JSON header {alg:"EdDSA", typ:"JWT"},
//                 JSON payload (rejects garbage, truncated and non-JWT cookies)
//   2. TYPE     — claims.type === "refresh" (an access or impersonation token
//                 must not open the console shell — backend SEC-02)
//   3. EXPIRY   — claims.exp in the future (a spent/expired session bounces
//                 to /login at the edge instead of rendering a shell that
//                 immediately 401s on every API call)
//   4. SIGNATURE — optional, strongest: when ADMIN_JWT_PUBLIC_KEYS is set to
//                 the SAME JSON the backend reads as JWT_SIGNING_PUBLIC_KEYS
//                 ([{kid, public_key_pem}, ...]), the Ed25519 signature is
//                 verified with WebCrypto. A forged-but-well-formed JWT is
//                 then rejected at the edge.
//
// Fail-safe policy (deliberate, per the fix brief "without breaking auth"):
// a check only *rejects* when it has positive evidence of invalidity
// (malformed shape, wrong type, expired, signature computed and mismatched).
// If signature verification cannot run at all (env var unset, unparsable key
// material, kid outside the configured set, or an edge runtime without
// Ed25519 WebCrypto), the structural gate alone decides and a one-time warning
// is logged — a stale console key list must never lock every operator out.
// The middleware remains a UX gate, not the security boundary: every API call
// still authenticates with the Bearer access token server-side.
//
// Edge-safe: no Node built-ins — only base64/JSON parsing, TextDecoder and
// globalThis.crypto.subtle.
// =============================================================================

const B64_STD = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
const B64_URL = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
const B64URL_SEGMENT_RE = /^[A-Za-z0-9_-]+$/;
/** Sanity bound — backend refresh JWTs are a few hundred bytes. */
const MAX_TOKEN_LENGTH = 8192;
/** Tolerated clock skew between the Next.js server and the backend. */
const DEFAULT_LEEWAY_SECONDS = 30;

export interface DecodedJwt {
  header: { alg?: unknown; typ?: unknown; kid?: unknown };
  claims: Record<string, unknown>;
  /** `headerB64.payloadB64` — the exact bytes the signature covers. */
  signingInput: string;
  signature: Uint8Array;
}

function base64ToBytes(input: string, alphabet: string): Uint8Array | null {
  const out: number[] = [];
  let bits = 0;
  let value = 0;
  for (const ch of input) {
    if (ch === '=') break; // padding — stop at the first '='
    const idx = alphabet.indexOf(ch);
    if (idx === -1) return null;
    value = ((value << 6) | idx) & 0xffffff;
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      out.push((value >>> bits) & 0xff);
    }
  }
  return new Uint8Array(out);
}

/** Decode an untrusted JWT into header/claims WITHOUT verifying anything. */
export function decodeJwt(token: string): DecodedJwt | null {
  if (typeof token !== 'string' || token.length === 0 || token.length > MAX_TOKEN_LENGTH) {
    return null;
  }
  const parts = token.split('.');
  if (parts.length !== 3) return null;
  const [headerB64, payloadB64, sigB64] = parts;
  if (!B64URL_SEGMENT_RE.test(headerB64) || !B64URL_SEGMENT_RE.test(payloadB64) || !B64URL_SEGMENT_RE.test(sigB64)) {
    return null;
  }
  const headerBytes = base64ToBytes(headerB64, B64_URL);
  const payloadBytes = base64ToBytes(payloadB64, B64_URL);
  const signature = base64ToBytes(sigB64, B64_URL);
  if (!headerBytes || !payloadBytes || !signature) return null;

  let header: unknown;
  let claims: unknown;
  try {
    header = JSON.parse(new TextDecoder().decode(headerBytes));
    claims = JSON.parse(new TextDecoder().decode(payloadBytes));
  } catch {
    return null;
  }
  if (typeof header !== 'object' || header === null) return null;
  if (typeof claims !== 'object' || claims === null) return null;
  return {
    header: header as DecodedJwt['header'],
    claims: claims as Record<string, unknown>,
    signingInput: `${headerB64}.${payloadB64}`,
    signature,
  };
}

/**
 * Structural + type + expiry validation of a refresh JWT (checks 1-3).
 * Pure and synchronous — this is the always-on part of the gate.
 */
export function isWellFormedRefreshJwt(
  token: string,
  nowSeconds: number = Math.floor(Date.now() / 1000),
  leewaySeconds: number = DEFAULT_LEEWAY_SECONDS
): boolean {
  const decoded = decodeJwt(token);
  if (!decoded) return false;
  if (decoded.header.alg !== 'EdDSA') return false; // backend signs only EdDSA
  if (decoded.header.typ !== 'JWT') return false;
  if (decoded.claims.type !== 'refresh') return false; // not a refresh token
  const exp = decoded.claims.exp;
  if (typeof exp !== 'number' || !Number.isFinite(exp)) return false;
  return exp + leewaySeconds > nowSeconds;
}

// ---- Optional signature verification (check 4) --------------------------------

/** Parse `[{"kid": "...", "public_key_pem": "..."}]` (backend JWT_SIGNING_PUBLIC_KEYS format). */
export function parseVerificationKeys(envJson: string): Map<string, Uint8Array> {
  const keys = new Map<string, Uint8Array>();
  let parsed: unknown;
  try {
    parsed = JSON.parse(envJson);
  } catch {
    return keys;
  }
  if (!Array.isArray(parsed)) return keys;
  for (const entry of parsed) {
    if (typeof entry !== 'object' || entry === null) continue;
    const { kid, public_key_pem: pem } = entry as Record<string, unknown>;
    if (typeof kid !== 'string' || typeof pem !== 'string') continue;
    const spki = pemToSpki(pem);
    if (spki) keys.set(kid, spki);
  }
  return keys;
}

function pemToSpki(pem: string): Uint8Array | null {
  const m = /-----BEGIN PUBLIC KEY-----([\s\S]*?)-----END PUBLIC KEY-----/.exec(pem);
  if (!m) return null;
  return base64ToBytes(m[1].replace(/\s+/g, ''), B64_STD);
}

/** Verify an Ed25519 (EdDSA) JWT signature. `null` = could not verify (no
 *  Ed25519 WebCrypto / unusable key), `false` = signature does not match. */
async function verifyEd25519(
  spki: Uint8Array,
  signature: Uint8Array,
  message: string
): Promise<boolean | null> {
  const subtle = globalThis.crypto?.subtle;
  if (!subtle) return null;
  try {
    const key = await subtle.importKey('spki', spki as unknown as BufferSource, { name: 'Ed25519' }, false, ['verify']);
    return await subtle.verify(
      { name: 'Ed25519' },
      key,
      signature as unknown as BufferSource,
      new TextEncoder().encode(message)
    );
  } catch {
    return null;
  }
}

// Cache parsed keys keyed by the raw env string, so tests / runtime env
// changes invalidate the cache without re-parsing PEMs on every request.
let keyCache: { source: string; keys: Map<string, Uint8Array> } | null = null;

function getVerificationKeys(): Map<string, Uint8Array> | null {
  const env = process.env.ADMIN_JWT_PUBLIC_KEYS;
  if (!env) return null;
  if (keyCache?.source === env) return keyCache.keys;
  const keys = parseVerificationKeys(env);
  keyCache = { source: env, keys };
  return keys;
}

let warnedSkipSignature = false;
function warnSkipped(reason: string): void {
  if (warnedSkipSignature) return;
  warnedSkipSignature = true;
  console.warn(`[session-gate] skipping signature check (${reason}) — structural gate only`);
}

/** The token-store writes encodeURIComponent(token); Next normally decodes it
 *  already. Decode defensively exactly once — a base64url JWT never contains
 *  '%', so this is always the identity for a well-formed value. */
function decodeCookieValue(value: string | undefined): string | null {
  if (!value) return null;
  if (!value.includes('%')) return value;
  try {
    return decodeURIComponent(value);
  } catch {
    return value;
  }
}

/**
 * ADM-11 gate: does the session cookie hold a structurally valid, unexpired
 * refresh JWT (and, when keys are configured, an authentic Ed25519 one)?
 */
export async function isValidSessionCookie(cookieValue: string | undefined): Promise<boolean> {
  const raw = decodeCookieValue(cookieValue);
  if (!raw || !isWellFormedRefreshJwt(raw)) return false;

  const keys = getVerificationKeys();
  if (!keys || keys.size === 0) {
    // No keys configured — the structural gate (shape/type/exp) decides.
    return true;
  }

  const decoded = decodeJwt(raw); // non-null: isWellFormedRefreshJwt passed
  if (!decoded) return false;
  const kid = decoded.header.kid;
  const spki = typeof kid === 'string' ? keys.get(kid) : undefined;
  if (!spki) {
    // kid outside the configured set: the backend may simply have rotated
    // ahead of the console config — never lock operators out over it.
    warnSkipped('token kid not present in ADMIN_JWT_PUBLIC_KEYS');
    return true;
  }

  const verdict = await verifyEd25519(spki, decoded.signature, decoded.signingInput);
  if (verdict === null) {
    warnSkipped('Ed25519 WebCrypto unavailable or key material unusable');
    return true;
  }
  return verdict;
}
