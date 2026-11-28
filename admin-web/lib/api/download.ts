// =============================================================================
// SHE V3 Admin — Authenticated file downloads (local-first kit)
// =============================================================================
// The repo's audit-log page "exported" CSV via window.open() — but the console
// authenticates with `Authorization: Bearer <jwt>` and a navigation request
// cannot carry that header, so the export always landed on a 401 JSON error
// page instead of a file. The invoice-PDF endpoint has the same shape, so this
// helper serves both (the repo's PDF route answers 501 today — the console
// deliberately shows no PDF button until that changes).
//
// Reuses the client's refresh mutex (refreshAccessToken): a 401 mid-download
// triggers exactly one token refresh and one retry, never a parallel refresh
// storm (the refresh token is single-use and rotates).
// =============================================================================

import { getAccessToken } from './token-store';
import { refreshAccessToken } from './client';

const API_BASE = process.env.NEXT_PUBLIC_API_BASE_URL || 'http://localhost:8080';

/**
 * Fetch `path` with the bearer token and save the response body as `filename`.
 * Throws on any non-2xx after the single refresh retry.
 */
export async function downloadWithAuth(path: string, filename: string): Promise<void> {
  const doFetch = (): Promise<Response> => {
    const token = getAccessToken();
    return fetch(`${API_BASE}${path}`, {
      headers: token ? { Authorization: `Bearer ${token}` } : {},
      cache: 'no-store',
    });
  };

  let res = await doFetch();
  if (res.status === 401 && (await refreshAccessToken())) {
    res = await doFetch();
  }
  if (!res.ok) {
    throw new Error(`Download failed (HTTP ${res.status})`);
  }

  const blob = await res.blob();
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = filename;
  document.body.appendChild(a);
  a.click();
  a.remove();
  URL.revokeObjectURL(url);
}
