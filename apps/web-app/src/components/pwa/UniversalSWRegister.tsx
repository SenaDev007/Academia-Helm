'use client';

/**
 * ============================================================================
 * UNIVERSAL SW REGISTER — Enregistre le SW UNIFIÉ /sw.js sur TOUTES les pages
 * ============================================================================
 *
 * Monté dans le layout root (app/layout.tsx) pour couvrir :
 *   - Site public (academiahelm.com)
 *   - Pages de login (/login, /admin-login)
 *   - Portails (teacher, parent, school)
 *   - App authentifiée (/app/*)
 *
 * ⭐ V3 (sept. 2026) — UN SEUL SERVICE WORKER : /sw.js (scope '/').
 *    Le SW unifié gère TOUT : web push, app-shell offline pour /app/*,
 *    background sync de l'outbox, pré-cache des modules.
 *    AUCUNE page « Mode hors ligne » plein écran n'existe : hors ligne,
 *    le shell /app est servi depuis le cache et un toast ≤ 10 s informe
 *    l'utilisateur (OfflineIndicator) — il continue à travailler.
 *
 * Ce composant fait AUSSI la migration des clients existants :
 *    - register('/sw.js') remplace tout SW au même scope ;
 *    - les ANCIENS SW (sw-offline.js, sw-site.js, sw-chat.js, workbox)
 *      sont explicitement désenregistrés pour stopper le ping-pong
 *      d'enregistrements concurrents.
 * ============================================================================
 */

import { useEffect } from 'react';
import { PWA_ENABLED } from '@/lib/pwa/pwa-config';

/**
 * Interroge un SW précis sur sa version (nonce d'appariement).
 * Le SW push-only v5.0.0 écho le nonce ; les SW v4 (offline shell) répondent
 * sans nonce ou pas du tout → traités comme périmés.
 */
function askSwVersion(sw: ServiceWorker | null, timeoutMs = 2000): Promise<string | null> {
  return new Promise((resolve) => {
    if (!sw) {
      resolve(null);
      return;
    }
    const nonce = Math.random().toString(36).slice(2);
    let settled = false;
    const done = (v: string | null) => {
      if (settled) return;
      settled = true;
      navigator.serviceWorker.removeEventListener('message', onMessage);
      clearTimeout(timer);
      resolve(v);
    };
    const onMessage = (event: MessageEvent) => {
      if (event.data?.type === 'SW_VERSION' && event.data.nonce === nonce) {
        done(String(event.data.version ?? ''));
      }
    };
    const timer = setTimeout(() => done(null), timeoutMs);
    navigator.serviceWorker.addEventListener('message', onMessage);
    try {
      sw.postMessage({ type: 'GET_SW_VERSION', nonce });
    } catch {
      done(null);
    }
  });
}

export function UniversalSWRegister() {
  useEffect(() => {
    if (typeof window === 'undefined') return;
    if (!('serviceWorker' in navigator)) return;
    if (process.env.NODE_ENV !== 'production') return;

    // ⛔ PWA DÉSACTIVÉE (2026-12-14, demande promoteur — voir
    //    src/lib/pwa/pwa-config.ts) : on n'enregistre PLUS le Service
    //    Worker, et on désenregistre ceux déjà installés + purge les caches
    //    offline pour que la PWA soit réellement éteinte chez les visiteurs
    //    existants (desktop ET mobile). Le code d'enregistrement est
    //    conservé intact pour une réactivation en un seul flag.
    if (!PWA_ENABLED) {
      (async () => {
        try {
          const registrations = await navigator.serviceWorker.getRegistrations();
          let removedHeavy = false;
          for (const reg of registrations) {
            const sw = reg.active || reg.waiting || reg.installing;
            const swUrl = sw?.scriptURL || '';
            // Partytown (Google Analytics dans un Web Worker) a besoin de son
            // propre SW sur /~partytown/ — il n'a PAS de rapport avec la PWA,
            // on le laisse donc en place.
            if (swUrl.includes('partytown')) continue;
            // ⭐ v5.0.0 (incident « Connexion indisponible pour /app ») — le SW
            //    push-only (v5.x : AUCUN fetch handler, AUCUN cache offline) est
            //    inoffensif : on le CONSERVE pour que les notifications push
            //    (Helm Connect, alertes finance) continuent malgré la
            //    désactivation PWA. Les SW offline v4 (interception fetch,
            //    page « Connexion indisponible ») et tout SW legacy muet sont
            //    désenregistrés.
            const version = await askSwVersion(sw);
            if (version && version.startsWith('v5')) continue;
            console.log('[SW] PWA désactivée — désenregistrement de:', swUrl || 'SW (périmé/muet)');
            await reg.unregister();
            removedHeavy = true;
          }
          // Purger les caches UNIQUEMENT si un SW offline heavy a été retiré :
          // le SW push-only ne crée AUCUN cache, et ah-auth-token est réécrit
          // par la page — purger à chaque chargement serait du churn inutile.
          if (removedHeavy) {
            const cacheNames = await caches.keys();
            await Promise.all(cacheNames.map((name) => caches.delete(name)));
            if (cacheNames.length > 0) {
              console.log('[SW] PWA désactivée — caches purgés:', cacheNames.join(', '));
            }
          }
        } catch (err) {
          console.warn('[SW] Désactivation PWA — nettoyage impossible:', err);
        }
      })();
      return;
    }

    (async () => {
      try {
        // ─── 1. Enregistrer le SW unifié (idempotent : no-op si déjà actif) ──
        const registration = await navigator.serviceWorker.register('/sw.js', { scope: '/' });

        // Un nouveau SW attend son activation → SKIP_WAITING pour basculer
        // immédiatement (le nouveau SW fait clients.claim() à l'activation)
        registration.addEventListener('waiting', (event) => {
          (event.target as any)?.postMessage?.({ type: 'SKIP_WAITING' });
        });

        // Vérifier les mises à jour au retour d'onglet (au-delà du check
        // navigateur max 24h — accélère la prise en charge des déploiements)
        const onVisible = () => {
          if (document.visibilityState === 'visible') {
            registration.update().catch(() => {});
          }
        };
        document.addEventListener('visibilitychange', onVisible);
      } catch (err) {
        console.warn('[SW] Failed to register unified SW:', err);
      }

      // ─── 2. MIGRATION : désenregistrer les anciens service workers ────────
      //    (ping-pong d'enregistrements concurrents au même scope : le
      //    dernier enregistré remplaçait l'autre — push ↔ offline en
      //    alternance selon la page visitée. Désormais : /sw.js partout.)
      try {
        const registrations = await navigator.serviceWorker.getRegistrations();
        for (const reg of registrations) {
          const swUrl = reg.active?.scriptURL || '';
          const isLegacy =
            swUrl.includes('sw-offline.js') ||
            swUrl.includes('sw-site.js') ||
            swUrl.includes('sw-chat.js') ||
            swUrl.includes('workbox') ||
            // tout SW d'un chemin non-racine autre que /sw.js
            (swUrl && !/\/sw\.js(\?.*)?$/.test(swUrl));
          if (isLegacy) {
            console.log('[SW] Unregistering legacy SW:', swUrl);
            await reg.unregister();
          }
        }
      } catch (err) {
        console.warn('[SW] Legacy SW cleanup failed:', err);
      }

      // ─── 3. Écouter les messages du SW (info seulement) ──────────────────
      // (BACKGROUND_SYNC_TRIGGER et NOTIFICATION_CLICK sont gérés par
      //  auto-sync-trigger.ts et usePushSubscription.ts respectivement)
    })();
  }, []);

  return null;
}
