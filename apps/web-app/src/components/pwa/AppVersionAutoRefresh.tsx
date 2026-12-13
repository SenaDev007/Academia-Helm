'use client';

/**
 * ============================================================================
 * APP VERSION AUTO REFRESH — Détection de déploiement + mise à jour silencieuse
 * ============================================================================
 *
 * Retour promoteur (2026-12) : « il faut Ctrl+Shift+R pour voir les nouvelles
 * fonctionnalités quand une mise à jour sort pendant que l'application est
 * utilisée » — peut-on actualiser automatiquement, à fréquence régulière,
 * sans déconnecter l'utilisateur, sans quitter son onglet, sans bouleverser
 * son travail ?
 *
 * Fonctionnement :
 *   1. Toutes les 60 s (et à chaque retour sur l'onglet), l'onglet interroge
 *      GET /api/build-info — un endpoint de quelques octets qui renvoie
 *      l'identifiant du déploiement actuellement servi.
 *   2. Si l'identifiant diffère de celui inliné dans le build courant →
 *      une NOUVELLE version est en ligne.
 *   3. On demande alors un rechargement au MOMENT SÛR (voir
 *      lib/utils/safe-reload.ts) : onglet caché, ou utilisateur inactif
 *      sans brouillon focusé ni modale ouverte. Sinon un toast discret
 *      propose « Mettre à jour maintenant ».
 *
 * Résultat : l'onglet resté ouvert des heures finit à jour AUTOMATIQUEMENT,
 * l'utilisateur ne perd jamais de saisie, ne se déconnecte pas (le reload
 * conserve la session cookie) et ne quitte jamais son onglet.
 *
 * Désactivé en dev sauf debug : ?autorefresh_debug=1 ou localStorage
 * 'ah_autorefresh_debug' = '1'.
 * ============================================================================
 */

import { useEffect } from 'react';
import { APP_BUILD_ID } from '@/lib/app-build';
import { cancelSafeReload, requestSafeReload } from '@/lib/utils/safe-reload';

/** Fréquence de vérification — 60 s : quelques octets, coût négligeable. */
const POLL_INTERVAL_MS = 60_000;
/** Première vérification peu après le chargement (3 s). */
const FIRST_POLL_DELAY_MS = 3_000;

function debugEnabled(): boolean {
  try {
    const params = new URLSearchParams(window.location.search);
    if (params.get('autorefresh_debug') === '1') return true;
    return localStorage.getItem('ah_autorefresh_debug') === '1';
  } catch {
    return false;
  }
}

export function AppVersionAutoRefresh() {
  useEffect(() => {
    if (typeof window === 'undefined') return;
    if (!('fetch' in window)) return;
    if (process.env.NODE_ENV !== 'production' && !debugEnabled()) return;

    let cancelled = false;
    let firstPollTimer: ReturnType<typeof setTimeout> | null = null;
    let pollInterval: ReturnType<typeof setInterval> | null = null;
    /** Dernier identifiant servi ≠ build courant (pour annulation rollback). */
    let lastDetectedServedBuildId: string | null = null;

    async function pollBuildInfo(): Promise<void> {
      try {
        // Hors ligne → inutile d'interroger (la page offline doit rester stable).
        if (!navigator.onLine || cancelled) return;
        const res = await fetch('/api/build-info', { cache: 'no-store' });
        if (!res.ok || cancelled) return;
        const data: { buildId?: string } = await res.json();
        const servedBuildId = data?.buildId;
        if (!servedBuildId || cancelled) return;

        if (servedBuildId !== APP_BUILD_ID) {
          console.info(
            `[AppVersionAutoRefresh] nouveau déploiement détecté ` +
              `(onglet ${APP_BUILD_ID} → servi ${servedBuildId})`,
          );
          lastDetectedServedBuildId = servedBuildId;
          // Cible = identifiant SERVI : l'anti-boucle de safe-reload compte
          // les tentatives par déploiement cible.
          requestSafeReload('new-build', servedBuildId);
        } else if (lastDetectedServedBuildId !== null) {
          // Le serveur est re-devenu cohérent (rollback / réponse aberrante
          // corrigée) → annuler le rechargement en attente + son toast.
          cancelSafeReload(lastDetectedServedBuildId);
          lastDetectedServedBuildId = null;
        }
      } catch {
        /* réseau indisponible — nouvelle tentative au prochain tick */
      }
    }

    const onVisible = () => {
      if (document.visibilityState === 'visible') void pollBuildInfo();
    };

    firstPollTimer = setTimeout(() => void pollBuildInfo(), FIRST_POLL_DELAY_MS);
    pollInterval = setInterval(() => void pollBuildInfo(), POLL_INTERVAL_MS);
    document.addEventListener('visibilitychange', onVisible);

    return () => {
      cancelled = true;
      if (firstPollTimer) clearTimeout(firstPollTimer);
      if (pollInterval) clearInterval(pollInterval);
      document.removeEventListener('visibilitychange', onVisible);
    };
  }, []);

  return null;
}
