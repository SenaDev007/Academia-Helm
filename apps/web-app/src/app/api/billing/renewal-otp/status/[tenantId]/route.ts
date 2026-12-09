/**
 * BFF route: GET /api/billing/renewal-otp/status/:tenantId
 * Proxy vers le backend — statut de la demande OTP de renouvellement en
 * espèces (pending, expiration, tentatives). Consommé par la page Facturation
 * et /reactivate pour afficher le compte à rebours (validité 3 jours).
 */

import { NextRequest, NextResponse } from 'next/server';
import { getApiBaseUrlForRoutes, normalizeApiUrl } from '@/lib/utils/api-urls';

export const dynamic = 'force-dynamic';

export async function GET(
  request: NextRequest,
  { params }: { params: Promise<{ tenantId: string }> },
) {
  try {
    const { tenantId } = await params;
    const apiBaseUrl = getApiBaseUrlForRoutes();
    const url = normalizeApiUrl(`${apiBaseUrl}/billing/renewal-otp/status/${tenantId}`);
    const response = await fetch(url, { cache: 'no-store' });
    const data = await response.json();
    return NextResponse.json(data, { status: response.status, headers: { 'Cache-Control': 'no-store' } });
  } catch (error: any) {
    return NextResponse.json(
      { error: 'Failed to fetch renewal OTP status', message: error.message },
      { status: 500 },
    );
  }
}
