'use client';

// App layout — wraps pages with sidebar (route group excludes /login)
// ADM-05: the layout owns the impersonation session so an active 15-minute
// token is visible (and endable) from every admin page, not just the modal
// that started it.
import { Sidebar } from '@/lib/components/sidebar';
import { ImpersonationBanner } from '@/lib/components/impersonation-banner';
import { ImpersonationProvider } from '@/lib/impersonation-context';

export default function AppLayout({ children }: { children: React.ReactNode }) {
  return (
    <ImpersonationProvider>
      <div className="flex h-screen overflow-hidden">
        <Sidebar />
        <main className="flex-1 overflow-y-auto p-6">
          <ImpersonationBanner />
          {children}
        </main>
      </div>
    </ImpersonationProvider>
  );
}
