// ⭐ LOT 225 — abonnement/réabonnement MANUEL : paiement en ESPÈCES →
// code OTP envoyé sur le COMPTE ACADEMIA HELM (email YEHI OR Tech).
// Aucun webhook : la validation passe par le code communiqué par l'admin
// (même mécanique que l'onglet Bilingue des Paramètres).
import { NextRequest, NextResponse } from 'next/server';
import { fetchSettingsBackend } from '@/lib/api/settings-proxy-fetch';

export async function POST(request: NextRequest) {
  try {
    const body = await request.json().catch(() => ({}));
    const response = await fetchSettingsBackend(request, 'settings/whatsapp/manual-payment/request-otp', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });
    const data = await response.json().catch(() => ({}));
    return NextResponse.json(data, { status: response.status });
  } catch (error) {
    console.error('Error requesting WhatsApp manual payment OTP:', error);
    return NextResponse.json({ error: 'Failed to request validation code' }, { status: 500 });
  }
}
