/**
 * ============================================================================
 * API /api/app-links — liens de téléchargement lus À L'EXÉCUTION
 * ============================================================================
 * ⭐ 2026-12-22 (retour promoteur) — expose le lien Play Store configuré dans
 * les variables d'environnement (Railway) SANS inlining au build : les pages
 * client (ex: /downloads) fetch cette route pour toujours afficher le lien
 * ACTUEL, même après changement de la variable côté Railway sans rebuild.
 *   - PLAY_STORE_URL (recommandé) ;
 *   - NEXT_PUBLIC_PLAY_STORE_URL (même valeur que le site — acceptée aussi).
 * ============================================================================
 */

import { NextResponse } from 'next/server';

export const dynamic = 'force-dynamic';

export async function GET() {
  const playStoreUrl =
    (process.env.PLAY_STORE_URL || '').trim() ||
    (process.env.NEXT_PUBLIC_PLAY_STORE_URL || '').trim() ||
    null;
  return NextResponse.json({ playStoreUrl });
}
