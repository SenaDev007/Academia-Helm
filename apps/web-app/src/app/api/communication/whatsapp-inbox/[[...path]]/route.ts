/**
 * ============================================================================
 * BFF ROUTE — Boîte de réception WhatsApp (réponses parents, Helm Connect)
 * ============================================================================
 *
 * ⭐ 2026-12-21 — Proxy catch-all vers le backend NestJS :
 *
 *   GET  /api/communication/whatsapp-inbox/conversations            → liste
 *   GET  /api/communication/whatsapp-inbox/conversations/:id/messages → fil
 *   GET  /api/communication/whatsapp-inbox/stats                    → bandeau
 *   POST /api/communication/whatsapp-inbox/conversations/:id/read   → marquer lu
 *   POST /api/communication/whatsapp-inbox/conversations/:id/reply  → réponse
 *
 * Le backend (GET /api/whatsapp/inbox/*, POST /api/whatsapp/inbox/*) exige
 * tenantId en query — le client passe toujours tenantId, sinon le proxy
 * l'injecte depuis le cookie x-tenant-id (pattern getProxyAuthHeaders).
 * ============================================================================
 */

import { NextRequest, NextResponse } from 'next/server';
import { nestControllerUrl } from '@/lib/utils/api-urls';
import { getProxyAuthHeaders } from '@/lib/api/proxy-auth';

export const dynamic = 'force-dynamic';

/** tenantId du cookie x-tenant-id (repli si le client ne le passe pas). */
function tenantFromCookie(request: NextRequest): string | null {
  const cookie = request.headers.get('cookie') || '';
  const match = cookie.match(/(?:^|;\s*)x-tenant-id=([^;]+)/);
  return match ? decodeURIComponent(match[1]) : null;
}

function resolvePath(path?: string[]): string {
  return path && path.length > 0 ? path.join('/') : '';
}

export async function GET(
  request: NextRequest,
  { params }: { params: Promise<{ path?: string[] }> },
) {
  const { path } = await params;
  const url = new URL(request.url);
  const search = new URLSearchParams(url.search);

  // Injecter tenantId depuis le cookie si absent (endpoints @Public du backend)
  if (!search.has('tenantId')) {
    const tid = tenantFromCookie(request);
    if (tid) search.set('tenantId', tid);
  }

  const pathStr = resolvePath(path);
  const target = nestControllerUrl(`whatsapp/inbox${pathStr ? '/' + pathStr : ''}?${search.toString()}`);
  const headers = await getProxyAuthHeaders(request);
  const response = await fetch(target, { headers, cache: 'no-store' });

  const text = await response.text().catch(() => '');
  let json: any = null;
  try { json = JSON.parse(text); } catch { json = { error: 'Backend non JSON', body: text.slice(0, 400) }; }
  if (!response.ok) {
    return NextResponse.json(
      { error: 'Erreur boîte de réception WhatsApp', backendError: json, backendStatus: response.status },
      { status: response.status },
    );
  }
  return NextResponse.json(json);
}

export async function POST(
  request: NextRequest,
  { params }: { params: Promise<{ path?: string[] }> },
) {
  const { path } = await params;
  const url = new URL(request.url);
  const search = new URLSearchParams(url.search);

  if (!search.has('tenantId')) {
    const tid = tenantFromCookie(request);
    if (tid) search.set('tenantId', tid);
  }

  const pathStr = resolvePath(path);
  let body: any = {};
  try {
    const raw = await request.text();
    if (raw && raw.trim()) body = JSON.parse(raw);
  } catch {
    body = {};
  }

  const headers = await getProxyAuthHeaders(request);
  const target = nestControllerUrl(`whatsapp/inbox${pathStr ? '/' + pathStr : ''}?${search.toString()}`);
  const response = await fetch(target, {
    method: 'POST',
    headers,
    body: JSON.stringify(body),
  });

  const text = await response.text().catch(() => '');
  let json: any = null;
  try { json = JSON.parse(text); } catch { json = { error: 'Backend non JSON', body: text.slice(0, 400) }; }
  if (!response.ok) {
    // Propager le code métier (EXPIRED_WINDOW / META_ERROR) pour un message clair côté UI
    const detail = json?.backendError ?? json;
    const inner = typeof detail === 'string' && detail.startsWith('{') ? safeParse(detail) : detail;
    const msg = inner?.message || json?.message || 'Erreur de la réponse WhatsApp';
    return NextResponse.json(
      { error: msg, backendError: json, backendStatus: response.status },
      { status: response.status },
    );
  }
  return NextResponse.json(json, { status: 200 });
}

function safeParse(s: string): any {
  try { return JSON.parse(s); } catch { return null; }
}
