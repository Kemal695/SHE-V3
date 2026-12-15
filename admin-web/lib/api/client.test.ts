// =============================================================================
// API client — 401 handling on auth endpoints vs ordinary endpoints
// =============================================================================
// Regression: request() used to convert EVERY 401 into
// AUTH_TOKEN_INVALID ("Session expired"), including the 401 from
// /api/v3/auth/login carrying AUTH_INVALID_CREDENTIALS / AUTH_MFA_REQUIRED /
// RATE_LIMIT_LOGIN. The login page could then never show "Invalid email or
// password" — it always said "Session expired". Auth endpoints must pass the
// backend's error through; ordinary endpoints keep the refresh-then-expire
// behaviour.
// =============================================================================
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { api } from '@/lib/api/client';

function jsonResponse(body: unknown, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

describe('api client 401 handling', () => {
  beforeEach(() => {
    vi.stubGlobal('fetch', vi.fn());
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it('passes AUTH_INVALID_CREDENTIALS from /auth/login through unchanged', async () => {
    vi.mocked(fetch).mockResolvedValue(
      jsonResponse(
        { error: { code: 'AUTH_INVALID_CREDENTIALS', message: 'Invalid email or password', http_status: 401 } },
        401
      )
    );
    await expect(
      api.post('/api/v3/auth/login', { email: 'a@b.c', password: 'wrong' })
    ).rejects.toMatchObject({ code: 'AUTH_INVALID_CREDENTIALS', statusCode: 401 });
  });

  it('passes AUTH_MFA_REQUIRED from /auth/login through unchanged', async () => {
    vi.mocked(fetch).mockResolvedValue(
      jsonResponse({ error: { code: 'AUTH_MFA_REQUIRED', message: 'MFA required', http_status: 401 } }, 401)
    );
    await expect(
      api.post('/api/v3/auth/login', { email: 'a@b.c', password: 'x' })
    ).rejects.toMatchObject({ code: 'AUTH_MFA_REQUIRED', statusCode: 401 });
  });

  it('still maps 401 on an ordinary endpoint to AUTH_TOKEN_INVALID', async () => {
    vi.mocked(fetch).mockResolvedValue(
      jsonResponse({ error: { code: 'AUTH_TOKEN_EXPIRED', message: 'expired', http_status: 401 } }, 401)
    );
    await expect(api.get('/api/v3/me')).rejects.toMatchObject({
      code: 'AUTH_TOKEN_INVALID',
      statusCode: 401,
    });
  });
});
