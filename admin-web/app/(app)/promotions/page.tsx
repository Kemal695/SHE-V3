import { redirect } from 'next/navigation';

// Giveaways moved into Plans & Benefits (2026-12-10). The three plan layers —
// the offering, the giveaways and per-customer access — are tabs on one screen
// now, so this route forwards to the right tab instead of leaving a second,
// unrelated page behind.
export default function PromotionsPage() {
  redirect('/plans?tab=giveaways');
}
