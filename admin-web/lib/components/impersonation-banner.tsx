'use client';

// =============================================================================
// ADM-05 — shell indicator for an active impersonation session.
// =============================================================================
// Rendered once in the (app) layout, above every page. While a session is
// live it shows who is being impersonated, the minutes left on the token and
// an End button — so navigating away from the users page can no longer make
// an active 15-minute god-token disappear from the operator's view.
// =============================================================================

import { useEffect, useState } from 'react';
import { VenetianMask } from 'lucide-react';
import { useImpersonation } from '@/lib/impersonation-context';

export function ImpersonationBanner() {
  const { session, ended, endSession } = useImpersonation();
  const [ending, setEnding] = useState(false);

  // Countdown clock — Date.now() lives in state (set in an effect), keeping
  // render pure for the react-hooks/purity rule; ticks every 30 s.
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    if (!session || ended) return;
    const t = setInterval(() => setNow(Date.now()), 30_000);
    return () => clearInterval(t);
  }, [session, ended]);
  const minutesLeft = session
    ? Math.max(0, Math.floor((Date.parse(session.expires_at) - now) / 60_000))
    : null;

  if (!session || ended) return null;

  return (
    <div
      role="status"
      aria-live="polite"
      className="mb-4 flex items-center justify-between gap-3 rounded-lg border border-warning/40 bg-warning/10 px-4 py-2.5"
    >
      <div className="flex items-center gap-2 text-sm">
        <VenetianMask className="w-4 h-4 text-warning flex-shrink-0" />
        <span>
          Impersonating <span className="font-medium">{session.impersonated_email}</span>
          <span className="text-text-secondary">
            {' '}· token expires in {minutesLeft !== null ? `${minutesLeft} min` : '—'}
          </span>
        </span>
      </div>
      <button
        type="button"
        disabled={ending}
        onClick={async () => {
          setEnding(true);
          await endSession();
          setEnding(false);
        }}
        className="rounded-lg border border-warning/40 px-3 py-1 text-xs font-medium text-warning hover:bg-warning/20 transition-colors disabled:opacity-50"
      >
        {ending ? 'Ending…' : 'End impersonation'}
      </button>
    </div>
  );
}
