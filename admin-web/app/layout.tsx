import type { Metadata } from 'next';
import './globals.css';
import { QueryProvider } from '@/lib/providers/query-provider';

// The nonce-based CSP is built per request in middleware.ts. Next.js can only
// stamp that nonce on its inline bootstrap scripts while RENDERING the page —
// a statically prerendered page is generated once at build time, when no
// request (and therefore no nonce) exists. With `script-src 'nonce-…'
// 'strict-dynamic'` that leaves every script unnonce'd, so the browser blocks
// the whole bundle and the console renders nothing. Forcing dynamic rendering
// on every route is what makes the per-request nonce reachable. The console is
// a low-traffic admin tool: SSR per request is the right trade for a CSP that
// actually applies.
export const dynamic = 'force-dynamic';

export const metadata: Metadata = {
  title: 'SHE Admin — Smart Home Ethiopia',
  description: 'Platform admin console for SHE V3',
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body className="bg-background text-text-primary antialiased">
        <QueryProvider>
          {children}
        </QueryProvider>
      </body>
    </html>
  );
}
