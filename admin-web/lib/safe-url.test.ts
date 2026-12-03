// =============================================================================
// ADM-13 — external-URL sanitizer tests.
// =============================================================================
// The billing page renders an <a href> straight from the API's checkout_url
// (a Chapa payment link). These tests pin the whitelist: only absolute
// http(s) URLs may become hrefs; javascript:, data:, and look-alikes with
// embedded control characters (which the URL parser normalizes) are rejected.
// =============================================================================
import { describe, expect, it } from 'vitest';
import { sanitizeExternalUrl } from '@/lib/safe-url';

describe('sanitizeExternalUrl (ADM-13)', () => {
  it('accepts absolute http and https URLs', () => {
    expect(sanitizeExternalUrl('https://checkout.chapa.co/pay/abc123')).toBe(
      'https://checkout.chapa.co/pay/abc123'
    );
    expect(sanitizeExternalUrl('http://example.com/invoice?x=1&y=2')).toBe(
      'http://example.com/invoice?x=1&y=2'
    );
  });

  it('rejects javascript:, data: and vbscript: schemes', () => {
    expect(sanitizeExternalUrl('javascript:alert(1)')).toBeNull();
    expect(sanitizeExternalUrl('data:text/html;base64,PHNjcmlwdD4=')).toBeNull();
    expect(sanitizeExternalUrl('vbscript:msgbox(1)')).toBeNull();
    expect(sanitizeExternalUrl('JAVASCRIPT:alert(1)')).toBeNull();
  });

  it('rejects control-character obfuscation the URL parser normalizes', () => {
    expect(sanitizeExternalUrl('jav\nascript:alert(1)')).toBeNull();
    expect(sanitizeExternalUrl(' java\tscript:alert(1)')).toBeNull();
    expect(sanitizeExternalUrl('javascript\t:alert(1)')).toBeNull();
  });

  it('rejects relative and protocol-relative paths (no origin escape)', () => {
    expect(sanitizeExternalUrl('//evil.example.com/pay')).toBeNull();
    expect(sanitizeExternalUrl('/proxy-api/something')).toBeNull();
    expect(sanitizeExternalUrl('relative/path')).toBeNull();
  });

  it('rejects empty, whitespace and nullish input', () => {
    expect(sanitizeExternalUrl(undefined)).toBeNull();
    expect(sanitizeExternalUrl(null)).toBeNull();
    expect(sanitizeExternalUrl('')).toBeNull();
    expect(sanitizeExternalUrl('   ')).toBeNull();
  });
});
