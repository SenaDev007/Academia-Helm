// ⭐ 2026-12-07 (retour promoteur) — MA SIGNATURE DE DIRECTION (directeur /
// directrice) : dessinée UNE FOIS dans Paramètres → Identité, apposée
// AUTOMATIQUEMENT sur les bulletins de tous les élèves du périmètre du
// directeur (primaire → maternelle + primaire ; secondaire → secondaire ;
// promoteur → tous les niveaux). Proxy BFF vers le backend Nest
// settings/director-signature (table school_directors, résolu depuis le
// COMPTE CONNECTÉ — jamais depuis un tenant_id client).
import { NextRequest, NextResponse } from 'next/server';
import { fetchSettingsBackend } from '@/lib/api/settings-proxy-fetch';

export async function GET(request: NextRequest) {
  try {
    const response = await fetchSettingsBackend(request, 'settings/director-signature', { method: 'GET' });
    const data = await response.json().catch(() => ({}));
    return NextResponse.json(data, { status: response.status });
  } catch (error) {
    console.error('Error loading director signature:', error);
    return NextResponse.json({ error: 'Failed to load director signature' }, { status: 500 });
  }
}

export async function POST(request: NextRequest) {
  try {
    const body = await request.json().catch(() => ({}));
    const response = await fetchSettingsBackend(request, 'settings/director-signature', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });
    const data = await response.json().catch(() => ({}));
    return NextResponse.json(data, { status: response.status });
  } catch (error) {
    console.error('Error saving director signature:', error);
    return NextResponse.json({ error: 'Failed to save director signature' }, { status: 500 });
  }
}

export async function DELETE(request: NextRequest) {
  try {
    const response = await fetchSettingsBackend(request, 'settings/director-signature', { method: 'DELETE' });
    const data = await response.json().catch(() => ({}));
    return NextResponse.json(data, { status: response.status });
  } catch (error) {
    console.error('Error deleting director signature:', error);
    return NextResponse.json({ error: 'Failed to delete director signature' }, { status: 500 });
  }
}
