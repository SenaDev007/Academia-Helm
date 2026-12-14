/* ============================================================================
   ACADEMIA HELM — SERVICE WORKER v5.0.0 — PUSH-ONLY
   ============================================================================
   ⛔ 2026-12-14 — INCIDENT PROMOTEUR (définitif) :
   « Pourquoi est-ce que j'ai ce problème… une page d'erreur, soi-disant il
   n'y a pas la connexion internet, alors que ma connexion internet est très
   bien stable. Résous ce problème une fois de bon. »

   CAUSE RACINE (v4.x) : le SW interceptait TOUTES les navigations (fetch
   handler, timeout réseau 8 s) et servait une page « Connexion indisponible
   pour /app » synthétisée dès que le serveur mettait plus de 8 s à répondre
   (démarrage à froid Railway, micro-coupure) — ALORS QUE la connexion du
   utilisateur était parfaite. Pire : cette page synthétisée ne contient PAS
   l'application → le code de désenregistrement (UniversalSWRegister, PWA
   désactivée) ne pouvait jamais s'exécuter → zombie SW en boucle.

   CORRECTION STRUCTURELLE (v5.0.0) :
     ⛔ AUCUN listener 'fetch'    → zéro interception, zéro page fabriquée.
       Le navigateur gère tout nativement : si le serveur est lent, il
       affiche son chargement normal ; JAMAIS de fausse page « offline ».
     ⛔ AUCUN listener 'sync'     → le background sync faisait partie du
       mode offline PWA (désactivé).
     ⛔ AUCUN cache               → plus de shell offline, plus de pré-cache,
       plus de HTML périmé. Les caches laissés par les v4 (ah-*, academia-helm*,
       workbox-*) sont PURGÉS à l'activation → libère le stockage des clients.
     ✅ WEB PUSH conservé        → notifications Helm Connect / alertes
       finance / absences continuent de fonctionner (push, notificationclick,
       pushsubscriptionchange).
     ✅ Compat messages conservée → SKIP_WAITING, GET_SW_VERSION (sonde
       SWVersionGuard / UniversalSWRegister), CLEAR_CACHE.

   GUÉRISON AUTOMATIQUE DES CLIENTS BLOQUÉS :
     Un navigateur qui a encore le SW v4 zombie re-télécharge /sw.js à la
     navigation suivante (soft update du navigateur, y compris depuis la page
     « Connexion indisponible » et son auto-reload) → v5.0.0 s'installe
     (skipWaiting), purge les caches, prend le contrôle (clients.claim) →
     l'interception disparaît DÉFINITIVEMENT. Les SW v4 déjà actifs sont en
     outre désenregistrés par UniversalSWRegister dès qu'une page de l'app
     arrive à se charger.

   ⛔ PWA DÉSACTIVÉE (2026-12-14, décision promoteur — NE PAS SUPPRIMER) :
     la PWA complète (offline shell, pré-cache modules, background sync)
     reste dans l'historique git (sw.js v4.23.0 et antérieurs). Réactivation :
     restaurer ce fichier + remettre PWA_ENABLED=true dans
     src/lib/pwa/pwa-config.ts (les composants UniversalSWRegister /
     PWARegister / SWVersionGuard / OfflineSWRegister reprennent alors leur
     comportement complet, code conservé).
   ============================================================================
 */

/** Format compatible avec la sonde SWVersionGuard : /SW_VERSION\s*=\s*'([^']+)'/ */
const SW_VERSION = 'v5.0.0-push-only';

/* ─── INSTALL — bascule immédiate (aucun pré-cache) ──────────────────────── */
self.addEventListener('install', () => {
  self.skipWaiting();
});

/* ─── ACTIVATE — purge de TOUS les caches hérités des v4 + prise de contrôle ─
   Les caches ah-pages / ah-api / ah-rsc / ah-static-immutable / academia-helm*
   / workbox-* du SW offline n'ont plus aucune utilité (plus de fetch handler
   pour les lire) : on les supprime pour libérer le stockage et éviter tout
   HTML périmé résiduel. */
self.addEventListener('activate', (event) => {
  event.waitUntil(
    (async () => {
      try {
        const names = await caches.keys();
        await Promise.all(names.map((name) => caches.delete(name)));
      } catch {
        /* purge best-effort */
      }
      // Prend le contrôle des pages déjà ouvertes : leurs requêtes passent
      // désormais en direct (aucun fetch handler) — sans rechargement forcé.
      await self.clients.claim();
    })(),
  );
});

/* ══════════════════════════════════════════════════════════════════════════
   ⛔ AUCUN LISTENER 'fetch' — c'est LA correction de l'incident :
   sans interception, le SW ne peut structurellement PLUS fabriquer ni servir
   une page « Connexion indisponible ». Le navigateur + Next.js gèrent les
   navigations nativement (chargement honnête, retry navigateur, AUCUN
   timeout arbitraire de 8 s).
   ══════════════════════════════════════════════════════════════════════════ */

/* ─── MESSAGES des pages (compatibilité conservée) ───────────────────────── */
self.addEventListener('message', (event) => {
  // SKIP_WAITING — bascule immédiate d'une mise à jour (PWARegister / SWVersionGuard)
  if (event.data === 'SKIP_WAITING' || event.data?.type === 'SKIP_WAITING') {
    self.skipWaiting();
  }

  // GET_SW_VERSION — sonde de version (SWVersionGuard, UniversalSWRegister).
  // On renvoie aussi le nonce éventuel pour que le client identifie sans
  // ambiguïté QUE ce SW a répondu (les v4 muettes/ne-echo-ant pas → traitées
  // comme périmées et désenregistrées).
  if (event.data?.type === 'GET_SW_VERSION') {
    try {
      if (event.source && typeof event.source.postMessage === 'function') {
        event.source.postMessage({
          type: 'SW_VERSION',
          version: SW_VERSION,
          nonce: event.data.nonce ?? null,
        });
      }
    } catch {
      /* client parti — non-bloquant */
    }
  }

  // CLEAR_CACHE — le SW push-only ne crée AUCUN cache : purge générale.
  if (event.data === 'CLEAR_CACHE') {
    caches
      .keys()
      .then((names) => Promise.all(names.map((name) => caches.delete(name))))
      .catch(() => {});
  }

  // Messages du mode offline (TRIGGER_SYNC, PRECACHE_*, SET_API_ORIGIN,
  // GET_BUILD_EPOCH, AH_HAS_ROUTE_CACHE…) : volontairement IGNORÉS — la PWA
  // offline est désactivée. Les émetteurs côté page tolèrent l'absence de
  // réponse (timeouts internes) et restent inoffensifs.
});

/* ══════════════════════════════════════════════════════════════════════════
   WEB PUSH — notifications (chat, alertes finance, absences, etc.)
   Conservé intégralement (reprise exacte du SW v4.23.0).
   ══════════════════════════════════════════════════════════════════════════ */

self.addEventListener('push', (event) => {
  let data = {};
  try {
    data = event.data ? event.data.json() : {};
  } catch {
    data = { title: 'Academia Helm', body: event.data ? event.data.text() : '' };
  }

  const title = data.title || 'Academia Helm';
  const options = {
    body: data.body || data.preview || '',
    icon: data.icon || '/web-app-manifest-192x192.png',
    badge: data.badge || '/web-app-manifest-192x192.png',
    data: {
      url: data.data?.url || data.url || '/',
      notificationId: data.data?.notificationId || null,
    },
    tag: data.tag || 'academia-helm-notification',
    requireInteraction: data.requireInteraction || false,
    silent: false,
  };

  event.waitUntil(self.registration.showNotification(title, options));
});

// ─── Notification click : focus ou ouvrir l'URL ───────────────────────────
self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const targetUrl = event.notification.data?.url || '/';

  event.waitUntil(
    self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((clientList) => {
      // Chercher un onglet existant sur la même origine
      for (const client of clientList) {
        if ('focus' in client) {
          client.focus();
          // PostMessage pour que le frontend navigue vers l'URL
          client.postMessage({ type: 'NOTIFICATION_CLICK', url: targetUrl });
          return;
        }
      }
      // Aucun onglet ouvert → en ouvrir un nouveau
      if (self.clients.openWindow) {
        return self.clients.openWindow(targetUrl);
      }
    }),
  );
});

// ─── Push subscription change : re-souscription ───────────────────────────
self.addEventListener('pushsubscriptionchange', (event) => {
  event.waitUntil(
    self.clients.matchAll({ type: 'window' }).then((clientList) => {
      clientList.forEach((client) => {
        client.postMessage({ type: 'PUSH_SUBSCRIPTION_CHANGE' });
      });
    }),
  );
});
