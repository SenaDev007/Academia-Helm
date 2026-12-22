/**
 * ============================================================================
 * ROUTE /dl — REDIRECTION du bouton « Télécharger l'application »
 * ============================================================================
 * ⭐ 2026-12-22 (retour promoteur) — le modèle WhatsApp compte_parent_bienvenue_v3
 * porte une URL FIXE (https://academiahelm.com/dl) : Meta valide l'URL une fois
 * pour toutes, la CIBLE réelle est lue À L'EXÉCUTION dans les variables
 * d'environnement (Railway) :
 *   - PLAY_STORE_URL (recommandé) ;
 *   - NEXT_PUBLIC_PLAY_STORE_URL (même valeur que le site — acceptée aussi).
 * Le promoteur change la variable dans Railway → le lien effectif change
 * SANS resoumission de modèle Meta et SANS rebuild.
 * ⭐ 2026-12-23 (retour promoteur) — le FALLBACK est désormais le LIEN PLAY
 * STORE OFFICIEL de l'application Academia Helm (package com.yehiortech.
 * academiahelm), pas la page /downloads : les parents doivent tomber sur le
 * Play Store de l'application. Tant que l'app n'est pas publiée, la variable
 * Railway PLAY_STORE_URL porte le lien du test fermé.
 * ============================================================================
 */

import { NextRequest, NextResponse } from 'next/server';

export const dynamic = 'force-dynamic';

/** Lien Play Store officiel de l'application Academia Helm (package réel). */
const ACADEMIA_HELM_PLAY_STORE_URL =
  'https://play.google.com/store/apps/details?id=com.yehiortech.academiahelm';

export async function GET(request: NextRequest) {
  const target =
    (process.env.PLAY_STORE_URL || '').trim() ||
    (process.env.NEXT_PUBLIC_PLAY_STORE_URL || '').trim() ||
    ACADEMIA_HELM_PLAY_STORE_URL;
  return NextResponse.redirect(target, 302);
}
