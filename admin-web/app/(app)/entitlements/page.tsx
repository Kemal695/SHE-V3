import { redirect } from 'next/navigation';

// Entitlements moved into Plans & Benefits (2026-12-10). The customer view is
// the "Customer access" tab: search a customer, read their plan and every
// benefit, add a bonus, audit the exceptions — all on one screen.
export default function EntitlementsPage() {
  redirect('/plans?tab=access');
}
