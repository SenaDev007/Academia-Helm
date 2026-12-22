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
 * ⭐ 2026-12-23 (retour promoteur) — le FALLBACK est le LIEN PLAY STORE
 * OFFICIEL de l'application Academia Helm (package com.yehiortech.
 * academiahelm), pas null : la page /downloads (et tout consommateur) affiche
 * toujours un lien Play Store valide.
 * ============================================================================
 */

import { NextResponse } from 'next/server';

export const dynamic = 'force-dynamic';

/** Lien Play Store officiel de l'application Academia Helm (package réel). */
const ACADEMIA_HELM_PLAY_STORE_URL =
  'https://play.google.com/store/apps/details?id=com.yehiortech.academiahelm';

export async function GET() {
  const playStoreUrl =
    (process.env.PLAY_STORE_URL || '').trim() ||
    (process.env.NEXT_PUBLIC_PLAY_STORE_URL || '').trim() ||
    ACADEMIA_HELM_PLAY_STORE_URL;
  return NextResponse.json({ playStoreUrl });
}
