/**
 * ============================================================================
 * APP LINKS — liens de téléchargement de l'application mobile Academia Helm
 * ============================================================================
 * ⭐ 2026-12-22 (retour promoteur) — le lien Play Store est RÉCUPÉRÉ À
 * L'EXÉCUTION depuis les variables d'environnement (Railway) :
 *   - PLAY_STORE_URL (recommandé sur le service API Railway) ;
 *   - NEXT_PUBLIC_PLAY_STORE_URL (même valeur que le site web — acceptée aussi) ;
 *   - WHATSAPP_PLAY_STORE_URL (alias historique — accepté aussi).
 * Le promoteur met d'abord le lien du TEST FERMÉ Google Play, puis le lien
 * officiel à la publication — SANS redéploiement du code ni resoumission de
 * modèle WhatsApp (la page web /dl redirige vers cette même valeur).
 * ⭐ 2026-12-23 (retour promoteur) — le FALLBACK est désormais le LIEN PLAY
 * STORE OFFICIEL de l'application Academia Helm (package com.yehiortech.
 * academiahelm) et non la page web /downloads : le message envoyé aux parents
 * doit afficher le lien Play Store de l'application. Tant que l'app n'est pas
 * publiée, le promoteur pose le lien du test fermé dans PLAY_STORE_URL (Railway).
 * ============================================================================
 */

/** Lien Play Store officiel de l'application Academia Helm (package réel). */
export const ACADEMIA_HELM_PLAY_STORE_URL =
  'https://play.google.com/store/apps/details?id=com.yehiortech.academiahelm';

/** Lien Play Store (ou test fermé) de l'application mobile — runtime. */
export function resolvePlayStoreUrl(): string {
  return (
    (process.env.PLAY_STORE_URL || '').trim() ||
    (process.env.NEXT_PUBLIC_PLAY_STORE_URL || '').trim() ||
    (process.env.WHATSAPP_PLAY_STORE_URL || '').trim() ||
    ACADEMIA_HELM_PLAY_STORE_URL
  );
}
