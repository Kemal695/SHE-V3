// =============================================================================
// SHE V3 Admin — session hook (ADM-02)
// =============================================================================
// Fetches /api/v3/auth/me ONCE per mount cycle (React Query dedupes by key, so
// the sidebar, the shell and any future consumer share a single request) and
// exposes the signed-in identity: email, platform_role, tenant_role.
//
// Drives the role-aware navigation and the identity block in the sidebar.
// =============================================================================
'use client';

import { useQuery } from '@tanstack/react-query';
import { authApi } from '@/lib/api/auth';
import type { User } from '@/lib/types';

export interface Session {
  user: User | null;
  isLoading: boolean;
  isError: boolean;
}

export function useSession(): Session {
  const { data, isLoading, isError } = useQuery({
    queryKey: ['me'],
    queryFn: () => authApi.me(),
    staleTime: 5 * 60 * 1000, // identity rarely changes; refresh on refocus
    retry: false,
  });

  return {
    user: data?.data?.user ?? null,
    isLoading,
    isError,
  };
}
