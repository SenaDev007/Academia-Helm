/**
 * ============================================================================
 * GET/POST /api/school-auth/google/callback
 * ============================================================================
 *
 * Flow SCHOOL — Portail École
 *
 * ─── GET (chemin principal, server-side callback) ───────────────────────────
 *
 * Google redirige ici après consentement :
 *     https://academiahelm.com/api/school-auth/google/callback?code=...&state=...
 *
 * La route GET fait TOUT côté serveur :
 *   1. Vérifie le state CSRF (vs cookie school_oauth_state)
 *   2. Décode le state pour récupérer tenantId / tenantSlug / schoolName
 *   3. Échange le code Google contre un id_token (exchangeGoogleCode)
 *   4. Vérifie l'utilisateur côté backend NestJS (checkSchoolUserExists)
 *   5. Crée la session pending + génère l'OTP (createSchoolPendingSession)
 *   6. Envoie l'OTP par email (sendSchoolOtpEmail)
 *   7. Pose le cookie `academia_school_google_pending` (Domain=.academiahelm.com)
 *   8. Redirige (302) vers `/login?otp_pending=1&email=...&token=...&tenant=...`
 *
 * Le navigateur suit naturellement la redirection 302 — aucun fetch côté
 * client, pas de risque de collision JSON/HTML, et les cookies posés avec
 * Domain=.academiahelm.com survivent à la 307 Vercel (academiahelm.com →
 * www.academiahelm.com).
 *
 * En cas d'erreur, on redirige vers `/login?google_error=<msg>&tenant=...`
 * pour que la LoginPage puisse afficher le message d'erreur.
 *
 * ─── POST (compatibilité legacy) ────────────────────────────────────────────
 *
 * Conservé pour ne pas casser d'éventuels clients anciens. Même logique que
 * le GET mais avec { code, state } dans le body et réponse JSON.
 *
 * ============================================================================
 */

import { NextRequest, NextResponse } from 'next/server';
import {
  checkSchoolUserExists,
  createSchoolPendingSession,
  exchangeGoogleCode,
  serializeSchoolPendingCookie,
  sendSchoolOtpEmail,
  verifyMobileStateSig,
} from '@/lib/auth/school-google-auth-server';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

// ─── Helpers partagés ─────────────────────────────────────────────────────

interface DecodedState {
  tenantId: string;
  tenantSlug: string;
  schoolName: string;
  // ⭐ 2026-12-10 — Flow MOBILE (app Android) : state signé, redirection vers
  //    le deep link academiahelm://google-callback au lieu de /login web.
  mobile: boolean;
}

/**
 * Décode le state CSRF (base64url JSON) pour récupérer le contexte tenant.
 * Le state a été posé par /api/school-auth/google/init sous la forme :
 *   { f: 'school', t: tenantId, s: tenantSlug, sn: schoolName, n: nonce }
 *
 * ⭐ Flow MOBILE : le state est `<payload>.<signatureHex>` (HMAC-SHA256, cf.
 *    signMobileState). La signature est vérifiée ICI — elle remplace la
 *    vérification par cookie school_oauth_state (que le navigateur du flow
 *    mobile ne possède pas, /init ayant été appelé par le client HTTP natif).
 */
function decodeState(state: string): DecodedState | null {
  try {
    let payload = state;
    let mobile = false;
    if (state.includes('.')) {
      const dot = state.lastIndexOf('.');
      const payloadB64 = state.slice(0, dot);
      const sig = state.slice(dot + 1);
      if (!payloadB64 || !sig || !verifyMobileStateSig(payloadB64, sig)) {
        return null;
      }
      payload = payloadB64;
      mobile = true;
    }
    const decoded = JSON.parse(
      Buffer.from(payload, 'base64url').toString('utf-8'),
    ) as { t?: string; s?: string; sn?: string; f?: string; m?: number };
    if (!decoded.t) return null;
    return {
      tenantId: decoded.t,
      tenantSlug: decoded.s || decoded.t,
      schoolName: decoded.sn || '',
      mobile: mobile || decoded.m === 1,
    };
  } catch {
    return null;
  }
}

/**
 * Construit l'URL de redirection vers /login avec les query params.
 * En cas d'erreur, on passe `google_error` à la place de `otp_pending`.
 *
 * On fait une URL relative (juste `/login?...`) : le navigateur résoudra
 * contre l'origine courant (academiahelm.com). Vercel peut 307-redirect vers
 * www.academiahelm.com — les cookies Domain=.academiahelm.com suivront.
 *
 * On ajoute `portal=school` pour que la LoginPage affiche directement le
 * modal OTP (la condition de rendu est `portalType === 'school'`).
 */
function buildLoginRedirectUrl(params: {
  otpPending?: boolean;
  email?: string;
  token?: string;
  tenant?: string;
  error?: string;
}): string {
  const url = new URL('/login', 'http://placeholder');
  // Toujours ajouter portal=school pour que le bouton Google reste visible
  url.searchParams.set('portal', 'school');
  if (params.otpPending) {
    url.searchParams.set('otp_pending', '1');
  }
  if (params.email) url.searchParams.set('email', params.email);
  if (params.token) url.searchParams.set('token', params.token);
  if (params.tenant) url.searchParams.set('tenant', params.tenant);
  if (params.error) url.searchParams.set('google_error', params.error);
  // On ne renvoie que path + query (URL relative)
  return `${url.pathname}${url.search}`;
}

/**
 * ⭐ 2026-12-10 — DEEP LINK MOBILE : rend la main à l'app Android après le
 * consentement Google + envoi de l'OTP par email. L'app intercepte
 * academiahelm://google-callback (intent-filter), ouvre son écran de saisie
 * du code OTP puis appelle /api/school-auth/verify-otp avec pendingToken
 * ET cookieValue (cv) — la pending session ne transitant PAS par un cookie
 * navigateur côté app, elle voyage dans le deep link (même contenu signé
 * JSON que le cookie web).
 */
function buildMobileDeepLinkUrl(params: {
  otpPending?: boolean;
  email?: string;
  token?: string;
  tenant?: string;
  cv?: string;
  error?: string;
}): string {
  const url = new URL('academiahelm://google-callback');
  url.searchParams.set('portal', 'school');
  if (params.otpPending) url.searchParams.set('otp_pending', '1');
  if (params.email) url.searchParams.set('email', params.email);
  if (params.token) url.searchParams.set('token', params.token);
  if (params.tenant) url.searchParams.set('tenant', params.tenant);
  if (params.cv) url.searchParams.set('cv', params.cv);
  if (params.error) url.searchParams.set('google_error', params.error);
  return url.toString();
}

// ─── GET handler (chemin principal) ───────────────────────────────────────

export async function GET(request: NextRequest) {
  const code = request.nextUrl.searchParams.get('code');
  const state = request.nextUrl.searchParams.get('state');

  // ── Paramètres manquants ──
  if (!code || !state) {
    const target = buildLoginRedirectUrl({
      error: "Paramètres Google OAuth manquants. Veuillez réessayer.",
    });
    return NextResponse.redirect(new URL(target, request.url), 302);
  }

  // ── Décoder le state ──
  // ⭐ Flow MOBILE : le state est signé (HMAC) — la vérification est faite
  //    par decodeState (pas de cookie school_oauth_state disponible : /init
  //    a été appelé par le client HTTP natif de l'app, pas par le navigateur).
  const decoded = decodeState(state);
  if (!decoded) {
    const target = buildLoginRedirectUrl({
      error: "State Google corrompu. Veuillez réessayer.",
      tenant: undefined,
    });
    return NextResponse.redirect(new URL(target, request.url), 302);
  }

  // ── Vérifier le state CSRF (flow WEB uniquement — cookie) ──
  if (!decoded.mobile) {
    const cookieState = request.cookies.get('school_oauth_state')?.value;
    if (!cookieState || cookieState !== state) {
      const target = buildLoginRedirectUrl({
        error:
          "Session Google invalide (state CSRF). Veuillez relancer la connexion Google.",
      });
      return NextResponse.redirect(new URL(target, request.url), 302);
    }
  }

  const { tenantId, tenantSlug, schoolName } = decoded;

  // ⭐ Rédirection selon la plateforme : web → /login (modal OTP) ;
  //    mobile → deep link academiahelm:// (écran OTP de l'app).
  const redirectFor = (
    params: {
      otpPending?: boolean;
      email?: string;
      token?: string;
      tenant?: string;
      cv?: string;
      error?: string;
    },
  ): NextResponse => {
    if (decoded.mobile) {
      return NextResponse.redirect(buildMobileDeepLinkUrl(params), 302);
    }
    return NextResponse.redirect(new URL(buildLoginRedirectUrl(params), request.url), 302);
  };

  // ── Échanger le code Google ──
  const userInfo = await exchangeGoogleCode(code);
  if (!userInfo) {
    return redirectFor({
      error:
        "Échange du code Google échoué. Veuillez réessayer.",
      tenant: tenantSlug,
    });
  }

  // ── Vérifier l'utilisateur côté backend NestJS ──
  const checkResult = await checkSchoolUserExists(userInfo.email, tenantId);
  if (!checkResult.ok) {
    return redirectFor({
      error:
        checkResult.reason ||
        "Votre email Google n'est pas associé à un compte établissement. Contactez votre administration.",
      tenant: tenantSlug,
    });
  }

  // ── Créer la session pending + générer OTP ──
  const { pendingToken, otp, cookieValue } = createSchoolPendingSession({
    email: userInfo.email,
    name: userInfo.name,
    picture: userInfo.picture,
    tenantId,
    tenantSlug,
    schoolName,
  });

  // ── Envoyer l'OTP par email ──
  const sent = await sendSchoolOtpEmail(
    userInfo.email,
    otp,
    userInfo.name,
    schoolName,
  );
  if (!sent) {
    return redirectFor({
      error:
        "Impossible d'envoyer le code OTP par email. Réessayez plus tard.",
      tenant: tenantSlug,
    });
  }

  // ── Succès : otp_pending=1 + token (+ cv = pending session complète) ──
  const res = redirectFor({
    otpPending: true,
    email: userInfo.email,
    token: pendingToken,
    tenant: tenantSlug,
    cv: cookieValue,
  });
  // Pose le cookie pending contenant la session complète (pour Vercel
  // serverless — web) ; le mobile l'a déjà reçue via le deep link (cv).
  res.headers.set('Set-Cookie', serializeSchoolPendingCookie(cookieValue));
  // Supprime le cookie state CSRF (utilisé)
  res.cookies.delete('school_oauth_state');
  return res;
}

// ─── POST handler (compatibilité legacy) ──────────────────────────────────

export async function POST(request: NextRequest) {
  const body = (await request.json()) as { code?: string; state?: string };
  if (!body.code || !body.state) {
    return NextResponse.json({ error: 'Code et state requis' }, { status: 400 });
  }

  // Vérifier le state CSRF
  const cookieState = request.cookies.get('school_oauth_state')?.value;
  if (!cookieState || cookieState !== body.state) {
    return NextResponse.json({ error: 'State CSRF invalide' }, { status: 400 });
  }

  // Décoder le state pour récupérer le tenant + schoolName
  const decoded = decodeState(body.state);
  if (!decoded) {
    return NextResponse.json({ error: 'State CSRF corrompu' }, { status: 400 });
  }
  const { tenantId, tenantSlug, schoolName } = decoded;

  // Échanger le code Google
  const userInfo = await exchangeGoogleCode(body.code);
  if (!userInfo) {
    return NextResponse.json(
      { error: "Échange du code Google échoué. Veuillez réessayer." },
      { status: 400 },
    );
  }

  // Vérifier que l'utilisateur existe dans la DB pour ce tenant
  const checkResult = await checkSchoolUserExists(userInfo.email, tenantId);
  if (!checkResult.ok) {
    return NextResponse.json(
      {
        error:
          checkResult.reason ||
          "Votre email Google n'est pas associé à un compte établissement. Contactez votre administration.",
      },
      { status: 403 },
    );
  }

  // Créer la session pending + générer OTP
  const { pendingToken, otp, cookieValue } = createSchoolPendingSession({
    email: userInfo.email,
    name: userInfo.name,
    picture: userInfo.picture,
    tenantId,
    tenantSlug,
    schoolName,
  });

  // Envoyer l'OTP par email (avec schoolName pour personnalisation)
  const sent = await sendSchoolOtpEmail(userInfo.email, otp, userInfo.name, schoolName);
  if (!sent) {
    return NextResponse.json(
      { error: "Impossible d'envoyer le code OTP par email. Réessayez plus tard." },
      { status: 500 },
    );
  }

  const res = NextResponse.json({
    pendingToken,
    email: userInfo.email,
    message: 'Code OTP envoyé par email. Vérifiez votre boîte de réception.',
  });
  res.headers.set('Set-Cookie', serializeSchoolPendingCookie(cookieValue));
  res.cookies.delete('school_oauth_state');
  return res;
}
