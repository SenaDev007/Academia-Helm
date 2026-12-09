// ⭐ CDC YEHI OR Tech §4.4 — statut d'un paiement (poll FeexPay, repli webhook)
import { NextRequest, NextResponse } from 'next/server';
import { fetchSettingsBackend } from '@/lib/api/settings-proxy-fetch';

export async function GET(
  request: NextRequest,
  { params }: { params: Promise<{ reference: string }> },
) {
  try {
    const { reference } = await params;
    const response = await fetchSettingsBackend(
      request,
      `settings/whatsapp/payments/${encodeURIComponent(reference)}/status`,
      { method: 'GET' },
    );
    const data = await response.json().catch(() => ({}));
    return NextResponse.json(data, { status: response.status });
  } catch (error) {
    console.error('Error polling WhatsApp payment:', error);
    return NextResponse.json({ error: 'Failed to poll payment' }, { status: 500 });
  }
}
