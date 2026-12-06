// ⭐ CDC YEHI OR Tech §4.7 — messages bloqués (jamais perdus)
import { NextRequest, NextResponse } from 'next/server';
import { fetchSettingsBackend } from '@/lib/api/settings-proxy-fetch';

export async function GET(request: NextRequest) {
  try {
    const response = await fetchSettingsBackend(request, 'settings/whatsapp/blocked', { method: 'GET' });
    const data = await response.json().catch(() => ({}));
    return NextResponse.json(data, { status: response.status });
  } catch (error) {
    console.error('Error loading blocked messages:', error);
    return NextResponse.json({ error: 'Failed to load blocked messages' }, { status: 500 });
  }
}
