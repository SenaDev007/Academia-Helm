/**
 * ============================================================================
 * PUBLIC PLATFORM STATS API PROXY — STATISTIQUES PUBLIQUES DE LA PLATEFORME
 * ============================================================================
 *
 * Alimente la bande de statistiques du hero de la landing (section zéro) :
 * élèves impactés, écoles partenaires, années d'expérience — comptés
 * directement dans la base de données par le backend (dynamique et
 * automatique, aucune valeur codée en dur côté frontend).
 *
 * ⚠️ Pattern standardisé : utilise bffFetchJson()
 * Voir docs/CACHE_PERFORMANCE_PATTERN.md
 * ============================================================================
 */

import { NextRequest, NextResponse } from 'next/server';
import { bffFetchJson } from '@/lib/api/bff-fetch';

/** Force dynamic — ne pas pré-render au build (backend peut être lent). */
export const dynamic = 'force-dynamic';

/**
 * Forme renvoyée au frontend. `null` = chiffre momentanément indisponible
 * (backend en cold start / DB endormie) → la landing affiche un tiret et
 * se resynchronise à la prochaine visite.
 */
interface PublicPlatformStatsResponse {
  studentsImpacted: number | null;
  schoolsCount: number | null;
  yearsOfExperience: number | null;
  computedAt?: string;
}

const EMPTY_STATS: PublicPlatformStatsResponse = {
  studentsImpacted: null,
  schoolsCount: null,
  yearsOfExperience: null,
};

export async function GET(_request: NextRequest) {
  try {
    const data = await bffFetchJson<PublicPlatformStatsResponse>('/public/stats');
    // Chiffres servis par le CDN 5 minutes — ils évoluent lentement et le
    // backend amortit déjà via son cache Redis 5 min.
    return NextResponse.json(data, {
      headers: { 'Cache-Control': 'public, s-maxage=300, stale-while-revalidate=600' },
    });
  } catch (error: any) {
    console.error('[Public Platform Stats API] Error:', error.message);
    // Réponse gracieuse (tirets au lieu d'une 504) — la landing reste
    // présentable même si le backend est momentanément indisponible.
    return NextResponse.json(EMPTY_STATS, {
      headers: { 'Cache-Control': 'no-store' },
    });
  }
}
