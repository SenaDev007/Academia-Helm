/**
 * API PROXY - INBOUND EMAIL REPLY
 *
 * ⭐ 2026-12-12 (audit global promoteur) — le bouton « Envoyer » de la boîte
 * de réception SIMULAIT l'envoi (TODO + setTimeout) : l'UI confirmait une
 * réponse qui n'existait pas. Ce proxy route la réponse vers le backend
 * NestJS : POST /communication/inbound-emails/:id/reply (EmailLog tracé,
 * thread hérité).
 *
 * POST /api/communication/inbound-emails/[id]/reply   Body: { message: string }
 */

import { NextRequest, NextResponse } from 'next/server';
import { getApiBaseUrlForRoutes, normalizeApiUrl } from '@/lib/utils/api-urls';
import { getProxyAuthHeaders } from '@/lib/api/proxy-auth';
import { fetchWithTimeout } from '@/lib/api/fetch-with-timeout';

const API_BASE_URL = getApiBaseUrlForRoutes();

export async function POST(
  request: NextRequest,
  { params }: { params: Promise<{ id: string }> },
) {
  try {
    const { id } = await params;
    const body = await request.json().catch(() => ({}));

    const url = `${API_BASE_URL}/communication/inbound-emails/${id}/reply`;
    const headers = await getProxyAuthHeaders(request);
    headers['Content-Type'] = 'application/json';

    const response = await fetchWithTimeout(
      normalizeApiUrl(url),
      {
        method: 'POST',
        headers,
        body: JSON.stringify(body),
        cache: 'no-store',
      },
      30000,
    );

    const data = await response.json().catch(() => ({}));
    return NextResponse.json(data, { status: response.status });
  } catch (error) {
    console.error('Error replying to inbound email:', error);
    return NextResponse.json(
      { error: 'Failed to send reply', detail: (error as Error)?.message },
      { status: 500 },
    );
  }
}
