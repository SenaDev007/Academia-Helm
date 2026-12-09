// ⭐ CDC YEHI OR Tech §5.2 — synchronisation du statut d'approbation des modèles Meta
import { NextRequest, NextResponse } from 'next/server';
import { fetchSettingsBackend } from '@/lib/api/settings-proxy-fetch';

export async function POST(request: NextRequest) {
  try {
    const response = await fetchSettingsBackend(request, 'settings/whatsapp/sync-templates', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({}),
    });
    const data = await response.json().catch(() => ({}));
    return NextResponse.json(data, { status: response.status });
  } catch (error) {
    console.error('Error syncing WhatsApp templates:', error);
    return NextResponse.json({ error: 'Failed to sync templates' }, { status: 500 });
  }
}
