'use client';

// =============================================================================
// Plans & Benefits — the three layers on one screen
// =============================================================================
// The plan, the giveaway and the support exception used to live on three
// unrelated pages. An operator changing a plan had no view of the giveaways
// layered on top of it, and a support agent granting a bonus had to know which
// of the three pages to open. This tab bar keeps the three layers one click
// apart and states the rule that connects them:
//
//   PLAN          the baseline — what everyone on the tier gets
//   GIVEAWAY      a temporary, per-key bonus on top of the plan (never a plan)
//   EXCEPTION     a support override for one customer (or tenant); always wins
// =============================================================================

import Link from 'next/link';
import { usePathname } from 'next/navigation';
import { cn } from '@/lib/utils';
import type { LucideIcon } from 'lucide-react';
import { Layers, Gift, UserCog } from 'lucide-react';

export type PlanTab = 'offerings' | 'giveaways' | 'access';

const TABS: Array<{ id: PlanTab; label: string; hint: string; icon: LucideIcon }> = [
  {
    id: 'offerings',
    label: 'Plans',
    hint: 'What each tier includes, and how to change it',
    icon: Layers,
  },
  {
    id: 'giveaways',
    label: 'Giveaways',
    hint: 'Temporary bonuses for a group — never a second plan',
    icon: Gift,
  },
  {
    id: 'access',
    label: 'Customer access',
    hint: 'One customer: plan, bonuses, exceptions',
    icon: UserCog,
  },
];

export function PlanTabs({ active }: { active: PlanTab }) {
  const pathname = usePathname() ?? '/plans';

  return (
    <div className="mb-6">
      <div
        role="tablist"
        aria-label="Plans and benefits"
        className="grid grid-cols-1 gap-2 sm:grid-cols-3 sm:gap-3"
      >
        {TABS.map((t) => {
          const selected = t.id === active;
          const Icon = t.icon;
          return (
            <Link
              key={t.id}
              href={`${pathname}?tab=${t.id}`}
              role="tab"
              aria-selected={selected}
              className={cn(
                'rounded-xl border px-4 py-3 transition-colors',
                selected
                  ? 'border-primary/50 bg-primary/10 text-text-primary'
                  : 'border-white/10 bg-surface text-text-secondary hover:bg-white/5 hover:text-text-primary',
              )}
            >
              <span className="flex items-center gap-2 text-sm font-medium">
                <Icon className={cn('w-4 h-4', selected ? 'text-primary' : 'text-text-secondary')} />
                {t.label}
              </span>
              <span className="mt-0.5 block text-xs text-text-secondary">{t.hint}</span>
            </Link>
          );
        })}
      </div>

      {/* The rule, in one line, so nobody has to infer it from three screens. */}
      <div className="mt-3 flex flex-wrap items-center gap-x-2 gap-y-1 rounded-lg border border-white/5 bg-white/[0.02] px-3 py-2 text-xs text-text-secondary">
        <span className="font-medium text-text-primary">Plan</span>
        <span>= the baseline</span>
        <span aria-hidden="true">→</span>
        <span className="font-medium text-text-primary">Giveaway</span>
        <span>= a temporary per-key bonus on top</span>
        <span aria-hidden="true">→</span>
        <span className="font-medium text-text-primary">Exception</span>
        <span>= a support override for one customer, always wins</span>
      </div>
    </div>
  );
}
