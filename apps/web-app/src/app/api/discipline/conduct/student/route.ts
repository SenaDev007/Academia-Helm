import { NextRequest, NextResponse } from 'next/server';
import { fetchWithTimeout } from '@/lib/api/fetch-with-timeout';
import { getApiBaseUrlForRoutes, normalizeApiUrl } from '@/lib/utils/api-urls';
import { getProxyAuthHeaders } from '@/lib/api/proxy-auth';

export const dynamic = 'force-dynamic';

// ⭐ FIX 2026-12-24 — conduite des bulletins secondaires : cette route proxy
//    MANQUAIT — les fetchs `/api/discipline/conduct/student?…` (page 2 du
//    bulletin secondaire web, bloc « Conduite : ») renvoyaient 404 → la
//    conduite restait vide sur la page 2. Même racine que students-batch.
// GET /api/discipline/conduct/student → proxy vers GET /discipline/conduct/student
export async function GET(request: NextRequest) {
  const headers = await getProxyAuthHeaders(request);
  const { searchParams } = new URL(request.url);
  const apiBaseUrl = getApiBaseUrlForRoutes();
  const url = new URL(`${apiBaseUrl}/discipline/conduct/student`);
  searchParams.forEach((v, k) => url.searchParams.set(k, v));
  const res = await fetchWithTimeout(normalizeApiUrl(url.toString()), { headers, cache: 'no-store' }, 15000);
  return NextResponse.json(await res.json(), { status: res.status });
}
