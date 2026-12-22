/**
 * ============================================================================
 * APP LINKS — liens de téléchargement de l'application mobile Academia Helm
 * ============================================================================
 * ⭐ 2026-12-22 (retour promoteur) — le lien Play Store est RÉCUPÉRÉ À
 * L'EXÉCUTION depuis les variables d'environnement (Railway) :
 *   - PLAY_STORE_URL (recommandé sur le service API Railway) ;
 *   - NEXT_PUBLIC_PLAY_STORE_URL (même valeur que le site web — acceptée aussi).
 * Le promoteur met d'abord le lien du TEST FERMÉ Google Play, puis le lien
 * officiel à la publication — SANS redéploiement du code ni resoumission de
 * modèle WhatsApp (la page web /dl redirige vers cette même valeur).
 * Fallback : la page /downloads du site (APK + Play Store, pilotée par la
 * même variable côté web).
 * ============================================================================
 */

/** Lien Play Store (ou test fermé) de l'application mobile — runtime. */
export function resolvePlayStoreUrl(): string {
  return (
    (process.env.PLAY_STORE_URL || '').trim() ||
    (process.env.NEXT_PUBLIC_PLAY_STORE_URL || '').trim() ||
    'https://academiahelm.com/downloads'
  );
}
