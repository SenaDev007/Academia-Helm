// ⭐ CDC YEHI OR Tech §4.10 — historique des paiements / reçus
import { NextRequest, NextResponse } from 'next/server';
import { fetchSettingsBackend } from '@/lib/api/settings-proxy-fetch';

export async function GET(request: NextRequest) {
  try {
    const response = await fetchSettingsBackend(request, 'settings/whatsapp/payments', { method: 'GET' });
    const data = await response.json().catch(() => ({}));
    return NextResponse.json(data, { status: response.status });
  } catch (error) {
    console.error('Error loading WhatsApp payments:', error);
    return NextResponse.json({ error: 'Failed to load payments' }, { status: 500 });
  }
}
