'use client';

// =============================================================================
// SHE V3 Admin — impersonation session context (ADM-05)
// =============================================================================
// Before: the active impersonation session lived in local state INSIDE the
// users-page modal. Close the modal (or navigate away) and the console forgot
// an active 15-minute god-token existed — no indicator, no way back to end it,
// and the modal's Close button silently abandoned the session.
//
// Now the (app) layout owns the session through this context: a shell banner
// shows "Impersonating <email> — N min left" with an End button on every
// page, the modal reads/writes the same state, and Close prompts to end the
// session instead of abandoning it.
// =============================================================================

import {
  createContext, useCallback, useContext, useMemo, useState,
  type ReactNode,
} from 'react';
import { impersonationApi, type ImpersonationSession } from '@/lib/api/admin-ops';

interface ImpersonationContextValue {
  session: ImpersonationSession | null;
  /** Marked ended (audit event sent); the token still self-expires at its TTL. */
  ended: boolean;
  startSession: (session: ImpersonationSession) => void;
  endSession: () => Promise<void>;
}

const ImpersonationContext = createContext<ImpersonationContextValue | null>(null);

export function ImpersonationProvider({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<ImpersonationSession | null>(null);
  const [ended, setEnded] = useState(false);

  const startSession = useCallback((s: ImpersonationSession) => {
    setSession(s);
    setEnded(false);
  }, []);

  const endSession = useCallback(async () => {
    try {
      await impersonationApi.end();
    } catch {
      // The audit event is best-effort; the token expires on its own at TTL.
    }
    setEnded(true);
  }, []);

  const value = useMemo(
    () => ({ session, ended, startSession, endSession }),
    [session, ended, startSession, endSession]
  );

  return <ImpersonationContext.Provider value={value}>{children}</ImpersonationContext.Provider>;
}

export function useImpersonation(): ImpersonationContextValue {
  const ctx = useContext(ImpersonationContext);
  if (!ctx) throw new Error('useImpersonation must be used inside <ImpersonationProvider>');
  return ctx;
}
