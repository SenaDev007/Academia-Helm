/**
 * ============================================================================
 * APP BUILD ID — Identifiant de déploiement partagé client ↔ serveur
 * ============================================================================
 *
 * Fixé AU MOMENT DU BUILD via next.config.js (bloc `env` → inliné par
 * DefinePlugin dans le bundle client ET le bundle serveur) :
 *
 *   NEXT_PUBLIC_BUILD_ID =
 *     VERCEL_GIT_COMMIT_SHA  (déploiements Vercel)
 *   | GIT_COMMIT_SHA         (CI générique)
 *   | `manual-<timestamp>`   (build local / OVH / VPS — constant pour ce build)
 *
 * Consommé par :
 *   - GET /api/build-info  (le serveur du NOUVEAU déploiement répond avec SON
 *     identifiant inliné) ;
 *   - AppVersionAutoRefresh (l'onglet déjà ouvert compare l'identifiant
 *     inliné de SON build à celui servi → nouvelle version détectée).
 *
 * ⚠️ Ne JAMAIS lire process.env.NEXT_PUBLIC_BUILD_ID ailleurs qu'ici :
 *    ce module est l'unique source de vérité, garantissant que la valeur
 *    retournée par /api/build-info est EXACTEMENT celle inlinée côté client.
 * ============================================================================
 */

export const APP_BUILD_ID: string =
  process.env.NEXT_PUBLIC_BUILD_ID || 'dev-local';
