// =============================================================================
// SHE V3 Admin — External-URL sanitizer (ADM-13)
// =============================================================================
// An anchor's href must never be built straight from API data: a compromised
// or buggy backend could return `javascript:…` (XSS on click) or a data:/blob:
// URI. This is the anchor-side twin of the ADM-04 open-redirect fix on /login:
// same allow-list idea, applied to outbound links.
//
// Only absolute http(s) URLs pass; everything else (including protocol-relative
// `//host` paths, which have no base to resolve against here) is rejected.
// The WHATWG URL parser this relies on strips the tab/newline/space tricks
// (`jav\nascript:`) before we ever look at the protocol, so the whitelist is
// checked against the *parsed* scheme, not the raw string.
// =============================================================================

/**
 * Return the URL if it is a safe absolute http(s) link, else null.
 * `null` means: render the value as inert text, never as an href.
 */
export function sanitizeExternalUrl(raw: string | null | undefined): string | null {
  if (!raw) return null;
  try {
    const url = new URL(raw);
    if (url.protocol !== 'https:' && url.protocol !== 'http:') return null;
    return url.toString();
  } catch {
    // Unparseable (relative path, protocol-relative //host, garbage) — reject.
    return null;
  }
}
