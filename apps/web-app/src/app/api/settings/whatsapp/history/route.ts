// ⭐ CDC YEHI OR Tech §4.6 — historique de consommation
import { NextRequest, NextResponse } from 'next/server';
import { fetchSettingsBackend } from '@/lib/api/settings-proxy-fetch';

export async function GET(request: NextRequest) {
  try {
    const response = await fetchSettingsBackend(request, 'settings/whatsapp/history', { method: 'GET' });
    const data = await response.json().catch(() => ({}));
    return NextResponse.json(data, { status: response.status });
  } catch (error) {
    console.error('Error loading WhatsApp history:', error);
    return NextResponse.json({ error: 'Failed to load history' }, { status: 500 });
  }
}
