/**
 * ============================================================================
 * BUILD INFO API — Identifiant du déploiement actuellement servi
 * ============================================================================
 *
 * Endpoint minuscule interrogé par AppVersionAutoRefresh (toutes les 60 s et
 * à chaque retour sur l'onglet) : un onglet ouvert depuis un ANCIEN déploiement
 * compare l'identifiant inliné de son propre build (APP_BUILD_ID côté client)
 * à celui retourné ICI (APP_BUILD_ID du NOUVEAU déploiement) → dès qu'ils
 * diffèrent, une nouvelle version est disponible.
 *
 * La valeur vient de src/lib/app-build.ts (inlinée à l'identique dans les
 * bundles client et serveur au moment du build) → jamais de désaccord entre
 * ce que l'onglet embarque et ce que le serveur répond pour un MÊME build.
 * ============================================================================
 */

import { NextResponse } from 'next/server';
import { APP_BUILD_ID } from '@/lib/app-build';

/** Toujours frais — jamais de cache CDN/HTTP (sinon un onglet lirait un
 *  identifiant périmé et déclencherait des rechargements fantômes). */
export const dynamic = 'force-dynamic';

export async function GET() {
  return NextResponse.json(
    {
      buildId: APP_BUILD_ID,
      serverTime: new Date().toISOString(),
    },
    { headers: { 'Cache-Control': 'no-store' } },
  );
}
