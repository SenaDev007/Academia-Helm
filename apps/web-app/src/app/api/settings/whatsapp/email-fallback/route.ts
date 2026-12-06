// ⭐ CDC YEHI OR Tech §4.9 — option Repli par e-mail (désactivée par défaut)
import { NextRequest, NextResponse } from 'next/server';
import { fetchSettingsBackend } from '@/lib/api/settings-proxy-fetch';

export async function POST(request: NextRequest) {
  try {
    const body = await request.json().catch(() => ({}));
    const response = await fetchSettingsBackend(request, 'settings/whatsapp/email-fallback', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });
    const data = await response.json().catch(() => ({}));
    return NextResponse.json(data, { status: response.status });
  } catch (error) {
    console.error('Error toggling email fallback:', error);
    return NextResponse.json({ error: 'Failed to toggle email fallback' }, { status: 500 });
  }
}
