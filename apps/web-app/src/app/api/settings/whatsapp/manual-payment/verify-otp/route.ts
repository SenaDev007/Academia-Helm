// ⭐ LOT 225 — vérification du code OTP (paiement en espèces) → activation
// ou renouvellement immédiat de l'abonnement WhatsApp Cloud (quota crédité).
import { NextRequest, NextResponse } from 'next/server';
import { fetchSettingsBackend } from '@/lib/api/settings-proxy-fetch';

export async function POST(request: NextRequest) {
  try {
    const body = await request.json().catch(() => ({}));
    const response = await fetchSettingsBackend(request, 'settings/whatsapp/manual-payment/verify-otp', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });
    const data = await response.json().catch(() => ({}));
    return NextResponse.json(data, { status: response.status });
  } catch (error) {
    console.error('Error verifying WhatsApp manual payment OTP:', error);
    return NextResponse.json({ error: 'Failed to verify validation code' }, { status: 500 });
  }
}
