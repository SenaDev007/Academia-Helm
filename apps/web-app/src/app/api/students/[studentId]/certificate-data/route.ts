import { NextRequest, NextResponse } from 'next/server';
import { fetchWithTimeout } from '@/lib/api/fetch-with-timeout';
import { getApiBaseUrlForRoutes, normalizeApiUrl } from '@/lib/utils/api-urls';
import { getProxyAuthHeaders } from '@/lib/api/proxy-auth';

const API_URL = getApiBaseUrlForRoutes();

// ⭐ 2026-12-12 — Certificat de scolarité : données DYNAMIQUES de la fiche
//    (date d'inscription, « élève du cours X depuis le … », numéro EduMaster,
//    directeur/directrice du niveau + cachets officiels) — proxifié vers le
//    backend GET /students/:id/certificate-data. Le panneau d'édition web
//    préremplit ces champs (modifiables) avant génération du PDF A5.
const NO_CACHE_HEADERS = { 'Cache-Control': 'no-store, no-cache, must-revalidate' };

export async function GET(
  request: NextRequest,
  { params }: { params: Promise<{ studentId: string }> }
) {
  const { studentId } = await params;
  try {
    const headers = await getProxyAuthHeaders(request);
    const academicYearId = request.nextUrl.searchParams.get('academicYearId') || '';
    const qs = academicYearId ? `?academicYearId=${encodeURIComponent(academicYearId)}` : '';
    const response = await fetchWithTimeout(
      normalizeApiUrl(`${API_URL}/students/${studentId}/certificate-data${qs}`),
      { headers, cache: 'no-store' },
      15000,
    );
    const data = await response.json().catch(() => ({}));
    return NextResponse.json(data, { status: response.status, headers: NO_CACHE_HEADERS });
  } catch (e) {
    return NextResponse.json({ error: 'Internal server error' }, { status: 500 });
  }
}
