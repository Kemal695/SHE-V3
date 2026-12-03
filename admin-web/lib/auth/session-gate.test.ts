// =============================================================================
// ADM-11 — session-gate unit tests.
// =============================================================================
// Covers the middleware's gate in isolation: shape (3 base64url segments,
// EdDSA/JWT header), claim type "refresh", exp expiry (with leeway), the
// optional Ed25519 signature verification (real WebCrypto keypair, tamper
// detection), and the fail-safe skip paths (unknown kid, unconfigured keys).
//
// The default vitest environment is node, which ships WebCrypto Ed25519 —
// so signature checks are exercised for real, not mocked.
// =============================================================================
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import {
  decodeJwt,
  isWellFormedRefreshJwt,
  isValidSessionCookie,
  parseVerificationKeys,
} from '@/lib/auth/session-gate';

const NOW = Math.floor(Date.now() / 1000);

function b64url(value: string): string {
  return Buffer.from(value, 'utf8').toString('base64url');
}

/** Minimal backend-shaped refresh JWT (signature is filler unless given). */
function makeToken(header: object, claims: object, sig = 'not-a-real-signature'): string {
  return `${b64url(JSON.stringify(header))}.${b64url(JSON.stringify(claims))}.${b64url(sig)}`;
}

const REFRESH_HEADER = { alg: 'EdDSA', typ: 'JWT', kid: 'k1' };
const REFRESH_CLAIMS = { sub: '1', type: 'refresh', exp: NOW + 3600, iss: 'she', aud: 'she' };

describe('decodeJwt (shape)', () => {
  it('decodes a well-formed JWT', () => {
    const decoded = decodeJwt(makeToken(REFRESH_HEADER, REFRESH_CLAIMS));
    expect(decoded?.header.alg).toBe('EdDSA');
    expect(decoded?.claims.type).toBe('refresh');
    expect(decoded?.claims.exp).toBe(NOW + 3600);
  });

  it.each([
    ['not-a-jwt'],
    ['a.b'],
    ['a.b.c.d'],
    ['!!!.b.c'],
    [`${b64url('{not json')}.b.c`],
    [''],
  ])('rejects malformed input %j', (input) => {
    expect(decodeJwt(input)).toBeNull();
  });

  it('rejects absurdly long tokens', () => {
    expect(decodeJwt('a'.repeat(9000))).toBeNull();
  });
});

describe('isWellFormedRefreshJwt (shape + type + exp)', () => {
  it('accepts a fresh refresh JWT', () => {
    expect(isWellFormedRefreshJwt(makeToken(REFRESH_HEADER, REFRESH_CLAIMS), NOW)).toBe(true);
  });

  it('rejects a non-JWT or wrong-alg header', () => {
    expect(
      isWellFormedRefreshJwt(makeToken({ alg: 'HS256', typ: 'JWT' }, REFRESH_CLAIMS), NOW)
    ).toBe(false);
    expect(
      isWellFormedRefreshJwt(makeToken({ alg: 'EdDSA', typ: 'JWS' }, REFRESH_CLAIMS), NOW)
    ).toBe(false);
  });

  it('rejects access tokens (ADM-11: only refresh tokens gate the console)', () => {
    const access = { ...REFRESH_CLAIMS, type: 'access' };
    expect(isWellFormedRefreshJwt(makeToken(REFRESH_HEADER, access), NOW)).toBe(false);
  });

  it('rejects missing, non-numeric and expired exp claims', () => {
    const { exp: omitted, ...noExp } = REFRESH_CLAIMS;
    void omitted;
    expect(isWellFormedRefreshJwt(makeToken(REFRESH_HEADER, noExp), NOW)).toBe(false);
    expect(
      isWellFormedRefreshJwt(makeToken(REFRESH_HEADER, { ...REFRESH_CLAIMS, exp: 'tomorrow' }), NOW)
    ).toBe(false);
    // An exp beyond the leeway window (default 30s) is expired.
    expect(
      isWellFormedRefreshJwt(makeToken(REFRESH_HEADER, { ...REFRESH_CLAIMS, exp: NOW - 3600 }), NOW)
    ).toBe(false);
  });

  it('tolerates clock skew within the leeway window', () => {
    const justPast = { ...REFRESH_CLAIMS, exp: NOW - 10 };
    expect(isWellFormedRefreshJwt(makeToken(REFRESH_HEADER, justPast), NOW, 30)).toBe(true);
    expect(isWellFormedRefreshJwt(makeToken(REFRESH_HEADER, justPast), NOW, 5)).toBe(false);
  });
});

describe('parseVerificationKeys', () => {
  it('parses the backend JWT_SIGNING_PUBLIC_KEYS shape', async () => {
    const kp = await crypto.subtle.generateKey({ name: 'Ed25519' }, true, ['sign']);
    const spki = Buffer.from(await crypto.subtle.exportKey('spki', kp.publicKey)).toString('base64');
    const pem = `-----BEGIN PUBLIC KEY-----\n${spki}\n-----END PUBLIC KEY-----`;
    const keys = parseVerificationKeys(JSON.stringify([{ kid: 'k1', public_key_pem: pem }]));
    expect(keys.size).toBe(1);
    expect(keys.get('k1')).toBeInstanceOf(Uint8Array);
  });

  it('returns an empty map for garbage env values (gate stays structural)', () => {
    expect(parseVerificationKeys('not json').size).toBe(0);
    expect(parseVerificationKeys('{"kid":"x"}').size).toBe(0);
    expect(parseVerificationKeys('[{"kid":"x","public_key_pem":"nope"}]').size).toBe(0);
  });
});

describe('isValidSessionCookie (end-to-end gate)', () => {
  beforeEach(() => {
    vi.stubEnv('ADMIN_JWT_PUBLIC_KEYS', '');
    vi.spyOn(console, 'warn').mockImplementation(() => {});
  });

  afterEach(() => {
    vi.unstubAllEnvs();
    vi.restoreAllMocks();
  });

  it('rejects absent, empty and garbage cookies', async () => {
    expect(await isValidSessionCookie(undefined)).toBe(false);
    expect(await isValidSessionCookie('')).toBe(false);
    expect(await isValidSessionCookie('garbage')).toBe(false);
    expect(await isValidSessionCookie('anything.at.all')).toBe(false);
  });

  it('accepts a well-formed refresh JWT when no keys are configured (structural gate)', async () => {
    expect(await isValidSessionCookie(makeToken(REFRESH_HEADER, REFRESH_CLAIMS))).toBe(true);
  });

  it('handles the URI-encoded form the token-store writes', async () => {
    const token = makeToken(REFRESH_HEADER, REFRESH_CLAIMS);
    expect(await isValidSessionCookie(encodeURIComponent(token))).toBe(true);
  });

  describe('with ADMIN_JWT_PUBLIC_KEYS configured', () => {
    it('accepts a genuinely signed refresh JWT and rejects tampering', async () => {
      const { privateKey, publicKey } = await crypto.subtle.generateKey(
        { name: 'Ed25519' },
        true,
        ['sign', 'verify']
      );
      const spki = Buffer.from(await crypto.subtle.exportKey('spki', publicKey)).toString('base64');
      const pem = `-----BEGIN PUBLIC KEY-----\n${spki}\n-----END PUBLIC KEY-----`;
      vi.stubEnv(
        'ADMIN_JWT_PUBLIC_KEYS',
        JSON.stringify([{ kid: 'k1', public_key_pem: pem }])
      );

      const signingInput = `${b64url(JSON.stringify(REFRESH_HEADER))}.${b64url(JSON.stringify(REFRESH_CLAIMS))}`;
      const sig = Buffer.from(
        await crypto.subtle.sign({ name: 'Ed25519' }, privateKey, new TextEncoder().encode(signingInput))
      ).toString('base64url');
      const genuine = `${signingInput}.${sig}`;
      expect(await isValidSessionCookie(genuine)).toBe(true);
      expect(await isValidSessionCookie(encodeURIComponent(genuine))).toBe(true);

      // Tampered payload (exp bumped), original signature -> must bounce.
      const forgedInput = `${b64url(JSON.stringify(REFRESH_HEADER))}.${b64url(JSON.stringify({ ...REFRESH_CLAIMS, exp: NOW + 9999 }))}`;
      expect(await isValidSessionCookie(`${forgedInput}.${sig}`)).toBe(false);

      // Well-formed but unsigned token -> must bounce.
      expect(await isValidSessionCookie(makeToken(REFRESH_HEADER, REFRESH_CLAIMS))).toBe(false);
    });

    it('skips (does not fail) a kid outside the configured set — rotation tolerance', async () => {
      const kp = await crypto.subtle.generateKey({ name: 'Ed25519' }, true, ['sign']);
      const spki = Buffer.from(await crypto.subtle.exportKey('spki', kp.publicKey)).toString('base64');
      vi.stubEnv(
        'ADMIN_JWT_PUBLIC_KEYS',
        JSON.stringify([{
          kid: 'other-kid',
          public_key_pem: `-----BEGIN PUBLIC KEY-----\n${spki}\n-----END PUBLIC KEY-----`,
        }])
      );
      // Unsigned filler signature, kid 'k1' not configured: cannot verify ->
      // fail-safe pass (documented policy), with a one-time warning.
      expect(await isValidSessionCookie(makeToken(REFRESH_HEADER, REFRESH_CLAIMS))).toBe(true);
      expect(console.warn).toHaveBeenCalled();
    });
  });
});
