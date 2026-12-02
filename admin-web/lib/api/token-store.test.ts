// =============================================================================
// ADM-10 — the admin console's first test.
// =============================================================================
// The review found "zero tests" for the console (ADM-10). This file covers
// the highest-value pure module: the token store, which holds the session
// material for the whole console (access token in memory, refresh token in
// a JS-set cookie with the ADM-03 attributes).
//
// It runs in the default node environment: `document` is undefined there, so
// the SSR guards are exercised for free; the cookie branches are tested by
// stubbing a minimal `document` (a plain object with a cookie string is all
// the module touches) — no jsdom needed.
// =============================================================================
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import {
  REFRESH_COOKIE,
  clearTokens,
  getAccessToken,
  getRefreshToken,
  setAccessToken,
  setRefreshToken,
  storeTokens,
} from '@/lib/api/token-store';

const cookieJar = () => (globalThis.document as { cookie: string }).cookie;

describe('token store (ADM-10 first console tests)', () => {
  beforeEach(() => {
    clearTokens();
    vi.unstubAllGlobals();
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  describe('access token (in memory only)', () => {
    it('stores and returns the token', () => {
      setAccessToken('jwt-access-1');
      expect(getAccessToken()).toBe('jwt-access-1');
    });

    it('clears on null', () => {
      setAccessToken('jwt-access-1');
      setAccessToken(null);
      expect(getAccessToken()).toBeNull();
    });

    it('never touches document.cookie', () => {
      vi.stubGlobal('document', { cookie: '' });
      setAccessToken('jwt-access-1');
      expect(cookieJar()).toBe('');
    });
  });

  describe('refresh token (cookie)', () => {
    it('writes the ADM-03 attributes: path, 8h max-age, SameSite=Lax, Secure', () => {
      vi.stubGlobal('document', { cookie: '' });
      setRefreshToken('refresh-1');
      expect(cookieJar()).toContain(`${REFRESH_COOKIE}=refresh-1`);
      expect(cookieJar()).toContain('path=/');
      expect(cookieJar()).toContain('max-age=28800'); // 8 hours, not 30 days
      expect(cookieJar()).toContain('SameSite=Lax');
      expect(cookieJar()).toContain('Secure');
    });

    it('round-trips a token that needs URI encoding', () => {
      vi.stubGlobal('document', { cookie: '' });
      const raw = 'abc/123+def==';
      document.cookie = `${REFRESH_COOKIE}=${encodeURIComponent(raw)}; path=/`;
      expect(getRefreshToken()).toBe(raw);
    });

    it('returns null when no cookie is set', () => {
      vi.stubGlobal('document', { cookie: '' });
      expect(getRefreshToken()).toBeNull();
    });
  });

  describe('SSR guards (no document)', () => {
    it('getRefreshToken is null on the server', () => {
      expect(typeof document).toBe('undefined');
      expect(getRefreshToken()).toBeNull();
    });
  });

  describe('clearTokens', () => {
    it('nulls the access token and expires the cookie', () => {
      vi.stubGlobal('document', { cookie: '' });
      storeTokens('access-1', 'refresh-1');
      expect(getAccessToken()).toBe('access-1');
      clearTokens();
      expect(getAccessToken()).toBeNull();
      expect(cookieJar()).toContain('max-age=0');
    });
  });
});
