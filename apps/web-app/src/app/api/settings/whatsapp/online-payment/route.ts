// ⭐ HOTFIX 2026-12-07 (retour promoteur) — « Unexpected token '<', "<!DOCTYPE "…
// is not valid JSON » sur le bouton « Paiement en ligne — FedaPay » de l'onglet
// WhatsApp : le frontend appelle POST /api/settings/whatsapp/online-payment, mais
// le proxy BFF Next.js n'avait AUCUN route handler pour ce chemin (chaque sous-
// route /api/settings/* doit avoir son handler explicite — pas de catch-all).
// Next.js répondait donc sa page HTML 404 → le JSON.parse échouait sur « <!DOCTYPE ».
// CORRECTIF : handler POST qui proxyfie vers le backend Nest
// (POST settings/whatsapp/online-payment — crée la session FedaPay et renvoie
// l'URL de checkout ; l'argent est encaissé directement sur le compte
// YEHI OR Tech, l'activation suit le webhook / la vérification de statut —
// JAMAIS le retour navigateur, même passerelle que le sign-up).
import { NextRequest, NextResponse } from 'next/server';
import { fetchSettingsBackend } from '@/lib/api/settings-proxy-fetch';

export async function POST(request: NextRequest) {
  try {
    const body = await request.json().catch(() => ({}));
    const response = await fetchSettingsBackend(request, 'settings/whatsapp/online-payment', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });
    const data = await response.json().catch(() => ({}));
    return NextResponse.json(data, { status: response.status });
  } catch (error) {
    console.error('Error creating WhatsApp online payment session:', error);
    return NextResponse.json(
      { error: 'Failed to initialize online payment' },
      { status: 500 },
    );
  }
}
