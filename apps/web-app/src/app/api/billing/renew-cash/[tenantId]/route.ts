/**
 * BFF route: POST /api/billing/renew-cash/:tenantId
 * Proxy vers le backend — saisie du code OTP communiqué par Academia Helm :
 * vérification (hash, expiration 3 jours, 5 tentatives max) puis renouvellement
 * complet de l'abonnement (statut ACTIVE, nouveau cycle, facture RENEWAL
 * « espèces »). L'application de l'école est rétablie immédiatement.
 */

import { NextRequest, NextResponse } from 'next/server';
import { getApiBaseUrlForRoutes, normalizeApiUrl } from '@/lib/utils/api-urls';

export const dynamic = 'force-dynamic';

export async function POST(
  request: NextRequest,
  { params }: { params: Promise<{ tenantId: string }> },
) {
  try {
    const { tenantId } = await params;
    const body = await request.json().catch(() => ({}));
    const apiBaseUrl = getApiBaseUrlForRoutes();
    const url = normalizeApiUrl(`${apiBaseUrl}/billing/renew-cash/${tenantId}`);
    const response = await fetch(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ otpCode: body?.otpCode ?? '' }),
    });
    const data = await response.json();
    return NextResponse.json(data, { status: response.status });
  } catch (error: any) {
    return NextResponse.json(
      { error: 'Failed to confirm cash renewal', message: error.message },
      { status: 500 },
    );
  }
}
