// ⭐ CDC YEHI OR Tech §4.7 — Renvoi MANUEL d'un message bloqué (jamais automatique)
import { NextRequest, NextResponse } from 'next/server';
import { fetchSettingsBackend } from '@/lib/api/settings-proxy-fetch';

export async function POST(
  request: NextRequest,
  { params }: { params: Promise<{ id: string }> },
) {
  try {
    const { id } = await params;
    const response = await fetchSettingsBackend(
      request,
      `settings/whatsapp/blocked/${encodeURIComponent(id)}/resend`,
      { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({}) },
    );
    const data = await response.json().catch(() => ({}));
    return NextResponse.json(data, { status: response.status });
  } catch (error) {
    console.error('Error resending blocked message:', error);
    return NextResponse.json({ error: 'Failed to resend message' }, { status: 500 });
  }
}
