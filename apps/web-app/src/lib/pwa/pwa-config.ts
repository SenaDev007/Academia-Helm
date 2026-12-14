/**
 * ============================================================================
 * PWA CONFIG — Interrupteur général de la PWA (site web desktop + web mobile)
 * ============================================================================
 *
 * ⛔ 2026-12-14 (décision promoteur) — PWA DÉSACTIVÉE pour le moment.
 *
 * Contexte : la version mobile (Flutter, Google Play) et la version desktop
 * (Windows/Tauri) étant en cours d'implémentation, l'installation PWA du site
 * web créait une confusion (« trois façons d'installer »). La PWA est donc
 * DÉSACTIVÉE — PAS SUPPRIMÉE — sur ordinateur comme sur web mobile :
 *   - plus de manifest lié (le site n'est plus installable) ;
 *   - plus de Service Worker (les SW déjà installés sont désenregistrés et
 *     les caches offline purgés par UniversalSWRegister) ;
 *   - plus de bannière d'installation (PWAInstallPrompt → null) ;
 *   - plus de capture précoce de beforeinstallprompt (PWARegister → null).
 *
 * ▶ POUR RÉACTIVER : remettre `true` ci-dessous + rétablir les lignes
 *   `manifest:` / `appleWebApp` commentées « ⛔ PWA DÉSACTIVÉE » dans :
 *     - src/app/layout.tsx (manifest + appleWebApp racine)
 *     - src/app/(auth)/layout.tsx
 *     - src/app/(public)/layout.tsx (aucun manifest propre — rien à faire)
 *     - src/app/app/layout.tsx
 *     - src/app/portal/layout.tsx
 *     - src/app/mobile/layout.tsx
 *   ET renommer `src/app/manifest.json.disabled` → `src/app/manifest.json`
 *   (le fichier suivant la convention Next.js app/manifest.json injecte
 *   AUTOMATIQUEMENT <link rel="manifest"> dans toutes les pages — c'est lui
 *   qui liait /manifest.json sur le site, même après commentaire du champ
 *   `manifest` du layout racine, cf. mergeStaticMetadata de Next.js).
 *   Les composants PWAInstallPrompt / PWARegister / SWVersionGuard /
 *   UniversalSWRegister reprennent alors automatiquement leur comportement
 *   normal (aucun code supprimé).
 * ============================================================================
 */

/** false = PWA désactivée (2026-12-14, demande promoteur) · true = réactivée */
export const PWA_ENABLED = false;
