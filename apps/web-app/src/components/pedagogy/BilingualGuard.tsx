'use client';

/**
 * ============================================================================
 * BILINGUAL GUARD — accès direct aux routes piste EN
 * ============================================================================
 * ⭐ 2026-12-15 (retour promoteur) : les espaces piste anglophone
 *    (« Pedagogical Space », « Director Validation ») sont réservés aux
 *    ÉCOLES BILINGUES — mode activé dans Paramètres → Option bilingue
 *    (feature flag BILINGUAL_TRACK, synchronisé avec SettingsBilingual).
 *    Les onglets sont déjà filtrés dans la navigation (getVisiblePedagogyTabs)
 *    ; ce garde bloque l'accès URL DIRECT (ex. /app/pedagogy/production-en).
 * ============================================================================
 */

import { Loader2, Languages } from 'lucide-react';
import { useModuleContext } from '@/hooks/useModuleContext';

export function BilingualGuard({ children }: { children: React.ReactNode }) {
  const { isBilingualEnabled, isLoading } = useModuleContext();

  if (isLoading) {
    return (
      <div className="flex items-center justify-center py-20 text-slate-500">
        <Loader2 className="h-5 w-5 animate-spin mr-2" />
        Loading…
      </div>
    );
  }

  if (!isBilingualEnabled) {
    return (
      <div className="flex flex-col items-center justify-center py-20 px-6 text-center">
        <div className="h-14 w-14 rounded-2xl bg-slate-100 flex items-center justify-center mb-4">
          <Languages className="h-7 w-7 text-slate-400" />
        </div>
        <h2 className="text-lg font-bold text-slate-900">
          English track not enabled
        </h2>
        <p className="text-sm text-slate-500 mt-2 max-w-md">
          The &laquo;&nbsp;Pedagogical Space&nbsp;&raquo; and
          &laquo;&nbsp;Director Validation&nbsp;&raquo; workspaces are reserved for
          bilingual schools. Enable the bilingual mode in the Settings module
          (Option bilingue) to access them.
        </p>
        <p className="text-xs text-slate-400 mt-3 max-w-md italic">
          Espaces réservés aux écoles ayant activé le mode bilingue —
          activez l&apos;option dans le module Paramètres.
        </p>
      </div>
    );
  }

  return <>{children}</>;
}
