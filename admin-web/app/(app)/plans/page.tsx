'use client';

// =============================================================================
// Plans & Benefits — one place for everything a plan decides
// =============================================================================
// Three layers, three tabs, one screen:
//
//   Plans        the offering itself — versions, prices, publish/apply/deprecate
//   Giveaways    campaigns that add temporary bonuses on top of a plan
//   Customer     what ONE customer can actually do: plan baseline, bonuses and
//                support exceptions, with a search that finds them by name,
//                email or phone
//
// The tabs are URL-driven (`/plans?tab=access&customer=<id>`) so a support
// agent can deep-link from the Users page straight to the customer they are
// looking at. The old /entitlements and /promotions routes redirect here.
// =============================================================================

import { Suspense, useCallback } from 'react';
import { useRouter, useSearchParams } from 'next/navigation';
import { PageHeader } from '@/lib/components/ui';
import { PlanTabs, type PlanTab } from '@/components/plans/plan-tabs';
import { OfferingsTab } from '@/components/plans/offerings-tab';
import { GiveawaysTab } from '@/components/plans/giveaways-tab';
import { AccessTab } from '@/components/plans/access-tab';

const TABS: PlanTab[] = ['offerings', 'giveaways', 'access'];

function PlansAndBenefitsPage() {
  const search = useSearchParams();
  const router = useRouter();
  const tabParam = search.get('tab') ?? '';
  const tab: PlanTab = (TABS as string[]).includes(tabParam) ? (tabParam as PlanTab) : 'offerings';
  const customerId = search.get('customer') ?? '';

  // Keep the URL in sync with the selected customer so the screen can be
  // reloaded, bookmarked and linked from the Users page.
  const selectCustomer = useCallback((id: string) => {
    const params = new URLSearchParams(search.toString());
    if (id) params.set('customer', id);
    else params.delete('customer');
    params.set('tab', 'access');
    router.replace(`/plans?${params.toString()}`);
  }, [search, router]);

  return (
    <>
      <PageHeader
        title="Plans & Benefits"
        description="The offering, the giveaways and what each customer can actually do — one place, one rule: the plan is the baseline, everything else is a bonus on top of it."
      />
      <PlanTabs active={tab} />
      {tab === 'offerings' && <OfferingsTab />}
      {tab === 'giveaways' && <GiveawaysTab />}
      {tab === 'access' && (
        <AccessTab
          key={customerId}
          initialCustomerId={customerId}
          onCustomerChange={selectCustomer}
        />
      )}
    </>
  );
}

export default function PlansPage() {
  return (
    <Suspense fallback={null}>
      <PlansAndBenefitsPage />
    </Suspense>
  );
}
