/**
 * API PROXY — Espace Censeur (catch-all)
 *
 * ⭐ 2026-12-12 (audit global promoteur) — l'espace censeur web appelait
 *    /api/censeur/visits|exams|councils mais AUCUNE route BFF n'existait
 *    (404 silencieux avalé par `.catch(() => null)` → onglets « Visites de
 *    classes », « Calendrier des évaluations », « Conseils de classe »
 *    videusement vides). Proxy vers le contrôleur NestJS /censeur/* créé
 *    le même jour (backend : censeur.controller.ts).
 *
 *   GET /api/censeur/visits?academicYearId=&schoolLevelId=   → ClassVisit[]
 *   GET /api/censeur/exams?academicYearId=&schoolLevelId=    → ExamSchedule[]
 *   GET /api/censeur/councils?academicYearId=&schoolLevelId= → ClassCouncil[]
 */
import { NextRequest, NextResponse } from 'next/server';
import { fetchWithTimeout } from '@/lib/api/fetch-with-timeout';
import { getApiBaseUrlForRoutes, normalizeApiUrl } from '@/lib/utils/api-urls';
import { getProxyAuthHeaders } from '@/lib/api/proxy-auth';

const API_URL = getApiBaseUrlForRoutes();

export const dynamic = 'force-dynamic';

async function forward(request: NextRequest, pathSegments: string[], method: string) {
  const path = pathSegments.length ? pathSegments.join('/') : '';
  const url = new URL(`${API_URL}/censeur${path ? `/${path}` : ''}`);
  request.nextUrl.searchParams.forEach((value, key) => {
    url.searchParams.append(key, value);
  });
  const headers = await getProxyAuthHeaders(request);

  try {
    const options: RequestInit = { method, headers, cache: 'no-store' };
    if (method !== 'GET' && method !== 'DELETE') {
      const bodyText = await request.text();
      if (bodyText) options.body = bodyText;
    }
    const res = await fetchWithTimeout(normalizeApiUrl(url.toString()), options, 15000);
    const text = await res.text();
    let data: unknown = {};
    if (text.trim()) {
      try { data = JSON.parse(text); } catch { data = { error: 'Réponse backend invalide' }; }
    }
    return NextResponse.json(data, { status: res.status });
  } catch (e) {
    console.error('Censeur API error:', e);
    return NextResponse.json({ error: 'Service indisponible' }, { status: 502 });
  }
}

export async function GET(
  request: NextRequest,
  { params }: { params: Promise<{ path?: string[] }> }
) {
  const { path } = await params;
  return forward(request, path ?? [], 'GET');
}
