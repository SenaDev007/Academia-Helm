/**
 * ============================================================================
 * STATS PUBLIQUES DE LA PLATEFORME — préchargement côté serveur (RSC)
 * ============================================================================
 *
 * ⚡ PERF (retour promoteur : « les chiffres mettent du temps à s'afficher ») :
 * la page d'accueil pré-chargera les statistiques du hero via
 * getPublicPlatformStats() et les transmettra à <PremiumLandingPage /> en
 * props — les chiffres arrivent dans le HTML initial, plus de squelette ni
 * d'attente réseau côté client.
 *
 * Détails :
 *  - réutilise bffFetchJson() (pattern BFF standardisé) vers
 *    GET {API}/api/public/stats — backend PublicPlatformStatsService
 *    (cache Redis 5 min côté backend) ;
 *  - timeout court (3,5 s) : si le backend est en cold start, on rend la
 *    page SANS attendre — le composant client resynchronise discrètement ;
 *  - micro-cache mémoire 60 s : plusieurs rendus serveur consécutifs (ou
 *    visiteurs simultanés) ne martèlent pas le backend ;
 *  - réponse gracieuse : null en cas d'échec (jamais d'exception remontée
 *    au rendu de la page).
 * ============================================================================
 */

import { bffFetchJson } from '@/lib/api/bff-fetch';

export interface PublicPlatformStats {
  studentsImpacted: number | null;
  schoolsCount: number | null;
  yearsOfExperience: number | null;
  computedAt?: string;
}

interface StatsCacheEntry {
  data: PublicPlatformStats | null;
  at: number;
}

const STATS_CACHE_TTL_MS = 60_000;
let statsCache: StatsCacheEntry | null = null;

export async function getPublicPlatformStats(): Promise<PublicPlatformStats | null> {
  // Cache mémoire chaud (60 s) — un seul appel backend par minute maximum.
  if (statsCache && Date.now() - statsCache.at < STATS_CACHE_TTL_MS) {
    return statsCache.data;
  }

  try {
    const data = await bffFetchJson<PublicPlatformStats>('/public/stats', {
      timeoutMs: 3500,
    });

    const allNull =
      data.studentsImpacted == null &&
      data.schoolsCount == null &&
      data.yearsOfExperience == null;

    // Tous les chiffres à null = backend momentanément indisponible → on
    // transmet null : le composant client affichera sa resynchronisation.
    const result: PublicPlatformStats | null = allNull ? null : { ...data };
    statsCache = { data: result, at: Date.now() };
    return result;
  } catch {
    // Backend froid / DB endormie / réseau — aucun chiffre inventé, la
    // landing reste pleinement présentable.
    statsCache = { data: null, at: Date.now() };
    return null;
  }
}
