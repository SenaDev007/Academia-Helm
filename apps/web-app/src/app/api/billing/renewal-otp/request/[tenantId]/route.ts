/**
 * BFF route: POST /api/billing/renewal-otp/request/:tenantId
 * Proxy vers le backend — l'école déclare avoir payé son renouvellement EN
 * ESPÈCES : un code OTP à 6 chiffres est généré (hash SHA-256, validité
 * 3 jours) et envoyé par email à Academia Helm (Resend). Academia Helm
 * vérifie l'encaissement puis communique le code à l'école, qui le saisit
 * sur /api/billing/renew-cash pour valider son réabonnement.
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
    const apiBaseUrl = getApiBaseUrlForRoutes();
    const url = normalizeApiUrl(`${apiBaseUrl}/billing/renewal-otp/request/${tenantId}`);
    const response = await fetch(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({}),
    });
    const data = await response.json();
    return NextResponse.json(data, { status: response.status });
  } catch (error: any) {
    return NextResponse.json(
      { error: 'Failed to request renewal OTP', message: error.message },
      { status: 500 },
    );
  }
}
