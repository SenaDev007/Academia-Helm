import { NextRequest, NextResponse } from 'next/server';
import { fetchWithTimeout } from '@/lib/api/fetch-with-timeout';
import { getApiBaseUrlForRoutes, normalizeApiUrl } from '@/lib/utils/api-urls';
import { getProxyAuthHeaders } from '@/lib/api/proxy-auth';

export const dynamic = 'force-dynamic';

// ⭐ FIX 2026-12-24 — conduite des bulletins secondaires : cette route proxy
//    MANQUAIT — le fetch `/api/discipline/conduct/students-batch?…` du module
//    Examen > Bulletins (injection de la matière « Conduite » dans le tableau
//    trimestriel) renvoyait 404 → la conduite ne s'affichait JAMAIS dans l'UI
//    (alors que le PDF l'affichait : le backend la résout lui-même depuis
//    conduct_ledger). 404 → r.ok=false → null → injection silencieusement
//    annulée (.catch(() => {}) côté appelant).
// GET /api/discipline/conduct/students-batch → proxy vers GET /discipline/conduct/students-batch
export async function GET(request: NextRequest) {
  const headers = await getProxyAuthHeaders(request);
  const { searchParams } = new URL(request.url);
  const apiBaseUrl = getApiBaseUrlForRoutes();
  const url = new URL(`${apiBaseUrl}/discipline/conduct/students-batch`);
  searchParams.forEach((v, k) => url.searchParams.set(k, v));
  const res = await fetchWithTimeout(normalizeApiUrl(url.toString()), { headers, cache: 'no-store' }, 15000);
  return NextResponse.json(await res.json(), { status: res.status });
}
