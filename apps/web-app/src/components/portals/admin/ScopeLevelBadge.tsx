'use client';

/**
 * ============================================================================
 * SCOPE LEVEL BADGE — badge de niveau du périmètre dans l'en-tête staff
 * ============================================================================
 * ⭐ 2026-12-09 (exigence promoteur, parité mobile) :
 *   1. LE SWITCHER FR/EN QUITTE L'EN-TÊTE STAFF — francophone = français
 *      uniquement, anglophone = anglais uniquement (langue du profil) ;
 *   2. l'en-tête affiche le NIVEAU du compte :
 *      « Niveau Maternel & Primaire », « Niveau Secondaire », etc. —
 *      libellés EXACTS du mobile (user_scope.dart levelBadgeLabel) ;
 *   3. masqué pour un compte transverse (allLevels) : rien à restreindre.
 * L'info provient du scope persisté (/context/bootstrap → user_scope) ;
 * l'enforcement réel reste serveur (AccessScopeGuard + scope-where.ts).
 * ============================================================================
 */

import { useEffect, useState } from 'react';
import { getUserScope, type UserScope } from '@/lib/auth/user-scope';

/** Libellés EXACTS du mobile (lib/core/auth/user_scope.dart). */
function levelBadgeLabel(scope: UserScope | null): string | null {
  if (!scope || scope.allLevels) return null;
  const codes = Array.isArray(scope.levelCodes) ? scope.levelCodes : [];
  const has = (c: string) => codes.includes(c);
  const mat = has('MATERNELLE');
  const pri = has('PRIMAIRE');
  const sec = has('SECONDAIRE');
  if (mat && pri && !sec) return 'Niveau Maternel & Primaire';
  if (mat && !pri && !sec) return 'Niveau Maternelle';
  if (!mat && pri && !sec) return 'Niveau Primaire';
  if (!mat && !pri && sec) return 'Niveau Secondaire';
  if (!mat && pri && sec) return 'Niveau Primaire & Secondaire';
  if (mat && sec && !pri) return 'Niveau Maternel & Secondaire';
  if (mat && pri && sec) return null; // périmètre complet → pas de badge
  return null;
}

function trackBadgeLabel(scope: UserScope | null): string | null {
  if (!scope || scope.allTracks) return null;
  const codes = Array.isArray(scope.trackCodes) ? scope.trackCodes : [];
  if (codes.length !== 1) return null;
  return codes[0] === 'EN' ? 'Piste anglophone' : 'Piste francophone';
}

export function ScopeLevelBadge({ onDark = false }: { onDark?: boolean }) {
  const [scope, setScope] = useState<UserScope | null>(null);

  useEffect(() => {
    setScope(getUserScope());
    const onScope = (e: Event) => {
      const detail = (e as CustomEvent).detail;
      if (detail && typeof detail === 'object') setScope(detail as UserScope);
    };
    window.addEventListener('user-scope-loaded', onScope);
    return () => window.removeEventListener('user-scope-loaded', onScope);
  }, []);

  const level = levelBadgeLabel(scope);
  const track = trackBadgeLabel(scope);
  if (!level && !track) return null;

  const base = onDark
    ? 'bg-white/15 text-white border-white/25'
    : 'bg-blue-50 text-blue-900 border-blue-200';

  return (
    <span className="hidden md:inline-flex items-center gap-1.5">
      {level && (
        <span
          className={`inline-flex items-center rounded-md border px-2 py-1 text-[11px] font-bold ${base}`}
          title={level}
        >
          {level}
        </span>
      )}
      {track && (
        <span
          className={`inline-flex items-center rounded-md border px-2 py-1 text-[11px] font-semibold ${onDark ? 'bg-white/10 text-white/90 border-white/20' : 'bg-amber-50 text-amber-900 border-amber-200'}`}
          title={track}
        >
          {track}
        </span>
      )}
    </span>
  );
}

export default ScopeLevelBadge;
