// ⭐ CDC YEHI OR Tech §4.3 / §16 — catalogue des plans (sans coûts/marges)
import { NextRequest, NextResponse } from 'next/server';
import { fetchSettingsBackend } from '@/lib/api/settings-proxy-fetch';

export async function GET(request: NextRequest) {
  try {
    const response = await fetchSettingsBackend(request, 'settings/whatsapp/plans', { method: 'GET' });
    const data = await response.json().catch(() => ({}));
    return NextResponse.json(data, { status: response.status });
  } catch (error) {
    console.error('Error loading WhatsApp plans:', error);
    return NextResponse.json({ error: 'Failed to load WhatsApp plans' }, { status: 500 });
  }
}
