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
 * Fallback : la page /downloads (APK + Play Store).
 * ============================================================================
 */

import { NextRequest, NextResponse } from 'next/server';

export const dynamic = 'force-dynamic';

export async function GET(request: NextRequest) {
  const target =
    (process.env.PLAY_STORE_URL || '').trim() ||
    (process.env.NEXT_PUBLIC_PLAY_STORE_URL || '').trim();
  if (target) {
    return NextResponse.redirect(target, 302);
  }
  return NextResponse.redirect(new URL('/downloads', request.url), 302);
}
