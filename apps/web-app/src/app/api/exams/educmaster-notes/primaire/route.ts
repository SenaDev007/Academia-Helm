import { NextRequest, NextResponse } from 'next/server';
import { fetchWithTimeout } from '@/lib/api/fetch-with-timeout';
import { getApiBaseUrlForRoutes, normalizeApiUrl } from '@/lib/utils/api-urls';
import { getProxyAuthHeaders } from '@/lib/api/proxy-auth';

const API_URL = getApiBaseUrlForRoutes();

/**
 * ⭐ 2026-12-10 — GET /api/exams/educmaster-notes/primaire
 *
 * Proxy BFF vers le backend NestJS qui GÉNÈRE le fichier Excel d'importation
 * des notes PRIMAIRE pour Educ Master (onglet « Importation Educmaster » du
 * module Examen). Feuille unique « Notes - <classe> » reproduisant
 * exactement le template officiel `model-importation-note_PRIMAIRE.xlsx` :
 *   Matricule | Nom | Prénoms | puis, par matière (fusionnées 2 colonnes) :
 *   « Note obtenue » (= note CM de l'application, /18) et
 *   « Note perfectionnement » (= note CP de l'application, /2).
 *
 * Query params :
 *   - academicYearId (obligatoire) : UUID de l'année scolaire
 *   - classId (obligatoire) : classe physique sélectionnée
 *   - kind (obligatoire) : formative | sommative1 | sommative2 | sommative3
 *     · formative  = Évaluation mensuelle 1 du 1er trimestre (EM1 · T1)
 *     · sommative1 = Évaluation certificative du 1er trimestre (EC · T1)
 *     · sommative2 = Évaluation certificative du 2e trimestre (EC · T2)
 *     · sommative3 = Évaluation certificative du 3e trimestre (EC · T3)
 *
 * Le mobile Flutter appelle directement le backend NestJS (même endpoint)
 * → fichiers 100 % identiques web / mobile.
 */
export async function GET(request: NextRequest) {
  try {
    const url = new URL(`${API_URL}/exams/educ-master/notes-export/primaire`);
    request.nextUrl.searchParams.forEach((value, key) => url.searchParams.append(key, value));
    const headers = await getProxyAuthHeaders(request);
    // ⭐ Ne pas forcer Accept: application/json pour une réponse binaire (Excel).
    delete (headers as any)['Accept'];

    // La génération (périodes + évaluations + notes CM/CP) peut prendre quelques secondes.
    const response = await fetchWithTimeout(normalizeApiUrl(url.toString()), { headers, cache: 'no-store' }, 60000);

    if (!response.ok) {
      const errorText = await response.text().catch(() => 'Erreur');
      console.error('[BFF educmaster-notes-primaire] Backend error:', response.status, errorText.substring(0, 200));
      let message = errorText || 'Erreur lors de la génération du fichier Educmaster';
      try { message = JSON.parse(errorText)?.error || message; } catch { /* texte brut */ }
      return NextResponse.json({ message }, { status: response.status });
    }

    const contentType = response.headers.get('content-type') || 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    const disposition = response.headers.get('content-disposition') || 'attachment; filename="notes.xlsx"';
    const buffer = Buffer.from(await response.arrayBuffer());

    return new NextResponse(buffer, {
      status: 200,
      headers: {
        'Content-Type': contentType,
        'Content-Disposition': disposition,
        'Content-Length': String(buffer.length),
        'Cache-Control': 'no-store, no-cache, must-revalidate',
      },
    });
  } catch (error: any) {
    console.error('[BFF educmaster-notes-primaire] Error:', error.message);
    return NextResponse.json(
      { message: error.message || 'Erreur lors de la génération du fichier Educmaster' },
      { status: 500 },
    );
  }
}
