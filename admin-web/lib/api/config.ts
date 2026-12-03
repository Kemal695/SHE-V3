// =============================================================================
// SHE V3 Admin — API base config (ADM-14)
// =============================================================================
// Single source of truth for where API calls go (the mobile app's equivalent
// of this is api_constants.dart, MOB-08). The client, the download helper and
// the dashboard each used to carry their own
// `process.env.NEXT_PUBLIC_API_BASE_URL || 'http://localhost:8080'` fallback —
// a hardcoded dev topology that silently leaked into any deployment that
// forgot the env var, pointing the console at localhost.
//
// One module, one default: the same-origin /proxy-api rewrite configured in
// next.config.ts (the backend has no CORS policy, so same-origin proxying is
// the supported deployment shape — see .env.example for the direct-connection
// option and its CORS prerequisite).
// =============================================================================

export const API_BASE = process.env.NEXT_PUBLIC_API_BASE_URL || '/proxy-api';
