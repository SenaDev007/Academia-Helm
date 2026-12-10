/**
 * POST /api/school-auth/google/init
 *
 * Initialise le flow Google OAuth pour le portail ÉCOLE.
 *
 * Body : { tenantId?: string, tenantSlug?: string, schoolName?: string }
 * Réponse : { authUrl: string }
 *
 * Le state CSRF contient le tenant + schoolName pour personnaliser l'email OTP.
 */
import crypto from 'crypto';
import { NextRequest, NextResponse } from 'next/server';
import {
  buildGoogleAuthUrl,
  isGoogleConfigured,
  signMobileState,
} from '@/lib/auth/school-google-auth-server';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

export async function POST(request: NextRequest) {
  if (!isGoogleConfigured()) {
    return NextResponse.json(
      {
        error:
          "L'authentification Google n'est pas configurée pour le portail école.",
      },
      { status: 503 },
    );
  }

  const body = (await request.json().catch(() => ({}))) as {
    tenantId?: string;
    tenantSlug?: string;
    schoolName?: string;
    // ⭐ 2026-12-10 — Flow MOBILE : l'app Android appelle /init via son client
    //    HTTP natif puis ouvre authUrl dans le navigateur système. Le callback
    //    doit alors vérifier le state par SIGNATURE (HMAC) au lieu du cookie
    //    school_oauth_state (que le navigateur ne possède pas), et rediriger
    //    vers le deep link academiahelm:// pour rendre la main à l'app.
    platform?: 'web' | 'mobile';
  };

  if (!body.tenantId && !body.tenantSlug) {
    return NextResponse.json(
      { error: 'tenantId ou tenantSlug requis' },
      { status: 400 },
    );
  }

  const isMobile = body.platform === 'mobile';

  // State CSRF contenant le tenant + schoolName + marqueur de flow 'school'
  const statePayload = {
    f: 'school',
    t: body.tenantId || body.tenantSlug,
    s: body.tenantSlug || '',
    sn: body.schoolName || '', // schoolName pour personnaliser l'email OTP
    n: crypto.randomUUID(),
    ...(isMobile ? { m: 1 } : {}),
  };
  const payloadB64 = Buffer.from(JSON.stringify(statePayload)).toString('base64url');

  // Web : state simple (vérifié via cookie). Mobile : state SIGNÉ
  // `<payload>.<sig>` (vérifié par HMAC — le navigateur du flow mobile ne
  // possède pas le cookie posé à l'app native).
  const state = isMobile
    ? `${payloadB64}.${signMobileState(payloadB64)}`
    : payloadB64;

  const url = buildGoogleAuthUrl(state);

  const res = NextResponse.json({ authUrl: url });
  // Le cookie doit persister across www et non-www car Vercel redirige
  // academiahelm.com → www.academiahelm.com (307). Sans domain=.academiahelm.com,
  // le cookie serait perdu lors de la redirection.
  const cookieDomain = process.env.NODE_ENV === 'production' ? '.academiahelm.com' : undefined;
  res.cookies.set('school_oauth_state', state, {
    path: '/',
    httpOnly: true,
    secure: process.env.NODE_ENV === 'production',
    sameSite: 'lax', // 'lax' au lieu de 'strict' pour permettre la redirection
    maxAge: 10 * 60,
    ...(cookieDomain ? { domain: cookieDomain } : {}),
  });
  return res;
}
