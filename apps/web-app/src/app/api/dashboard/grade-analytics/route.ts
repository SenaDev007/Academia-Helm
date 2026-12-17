/**
 * ============================================================================
 * API ROUTE: /api/dashboard/grade-analytics
 * ============================================================================
 *
 * Analytics des notes par niveau scolaire (Tableau de pilotage — promoteur,
 * directeur, secrétaire / secrétaire comptable) :
 *   - Plus forte moyenne générale (par niveau)
 *   - Plus faible moyenne générale (par niveau)
 *   - Top 3 élèves par niveau (après chaque évaluation)
 *
 * ⭐ 2026-12-17 (retour promoteur) — la carte affichait « Aucune donnée
 * disponible » alors que des évaluations avaient des notes : cette route
 * dépendait de /students/period-averages qui N'EXISTAIT PAS côté NestJS puis
 * d'un repli /exams/averages exigeant classId+periodId (jamais fournis → vide).
 * Elle délègue désormais à l'endpoint NestJS /dashboard/grade-analytics qui
 * calcule les moyennes en direct depuis les notes des évaluations :
 *   - période résolue via l'évaluation liée (les notes ont periodId NULL) ;
 *   - niveau dérivé de grade.schoolLevel OU de la classe ;
 *   - scoping par rôle côté API : promoteur → tous les niveaux (maternelle →
 *     secondaire) ; directeur maternelle/primaire → maternelle+primaire ;
 *     directeur secondaire → secondaire ; secrétaire / secrétaire comptable →
 *     mêmes règles que le directeur de leur niveau.
 *
 * Retourne (contrat inchangé pour le composant PilotageDashboardV2) :
 * {
 *   byLevel: [
 *     {
 *       levelCode: 'MATERNELLE', levelLabel: 'Maternelle',
 *       scale: 'qualitative',
 *       highestAverage: { studentName: '...', value: 'TS', class: '...' },
 *       lowestAverage:  { studentName: '...', value: 'PS', class: '...' },
 *       topStudents: [
 *         { rank: 1, studentName: '...', average: 16.5, className: '6ème A', scale: '/20' },
 *       ]
 *     },
 *     ...
 *   ],
 *   currentPeriod: 'Évaluation Mensuelle 1' | 'Année complète',
 *   totalStudents: 42
 * }
 * ============================================================================
 */

import { NextRequest, NextResponse } from 'next/server';
import { fetchWithTimeout } from '@/lib/api/fetch-with-timeout';
import { getApiBaseUrlForRoutes, normalizeApiUrl } from '@/lib/utils/api-urls';
import { getProxyAuthHeaders } from '@/lib/api/proxy-auth';

export async function GET(request: NextRequest) {
  try {
    const searchParams = request.nextUrl.searchParams;
    const tenantId = searchParams.get('tenantId');
    const academicYearId = searchParams.get('academicYearId');

    if (!tenantId) {
      return NextResponse.json({ error: 'tenantId is required' }, { status: 400 });
    }

    const headers = await getProxyAuthHeaders(request);
    const baseUrl = getApiBaseUrlForRoutes();

    // ⭐ Le scoping par rôle est résolu côté API NestJS via le JWT (AccessScope
    //    résolu par le guard global) — la route proxy ne transmet que le
    //    périmètre année scolaire.
    const url = new URL(`${baseUrl}/dashboard/grade-analytics`);
    if (academicYearId) url.searchParams.append('academicYearId', academicYearId);

    const res = await fetchWithTimeout(
      normalizeApiUrl(url.toString()),
      { headers, cache: 'no-store' },
      15000,
    );

    if (!res.ok) {
      console.warn(
        '[grade-analytics] API NestJS non-OK:',
        res.status,
        await res.text().catch(() => ''),
      );
      return NextResponse.json(
        { byLevel: [], currentPeriod: '—', totalStudents: 0 },
        {
          status: 200,
          headers: { 'Cache-Control': 'private, no-store' },
        },
      );
    }

    const data = await res.json().catch(() => null);
    const payload = {
      byLevel: Array.isArray(data?.byLevel) ? data.byLevel : [],
      currentPeriod: data?.currentPeriod ?? '—',
      totalStudents: Number(data?.totalStudents ?? 0),
    };
    return NextResponse.json(payload, {
      status: 200,
      headers: { 'Cache-Control': 'private, no-store' },
    });
  } catch (error) {
    console.error('Error in /api/dashboard/grade-analytics:', error);
    return NextResponse.json(
      { byLevel: [], currentPeriod: '—', totalStudents: 0, error: 'Internal server error' },
      { status: 500 },
    );
  }
}
