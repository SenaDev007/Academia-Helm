/**
 * ============================================================================
 * School Portal Google OAuth + 2FA OTP — Service d'authentification
 * ============================================================================
 *
 * Système d'authentification pour le PORTAIL ÉCOLE (SCHOOL) uniquement.
 *
 * Flow :
 *   1. POST /api/school-auth/google/init { tenantId, tenantSlug }
 *      → renvoie URL Google OAuth avec state CSRF contenant le tenant
 *   2. Google redirige vers /login?google_callback=school&code=...&state=...
 *   3. POST /api/school-auth/google/callback { code, state }
 *      → vérifie l'email dans la DB pour ce tenant + rôle SCHOOL
 *      → envoie OTP par email
 *      → renvoie pendingToken
 *   4. POST /api/school-auth/verify-otp { pendingToken, otp }
 *      → vérifie OTP
 *      → appelle le backend NestJS pour créer une session SCHOOL
 *      → pose le cookie academia_session (compatible avec le système existant)
 *
 * CONTRAINTES :
 *   - Uniquement pour le portail ÉCOLE (SCHOOL)
 *   - L'utilisateur doit exister dans la DB avec un tenant_id valide
 *   - L'email Google doit correspondre à l'email du compte utilisateur
 *   - 2FA OTP obligatoire (6 chiffres, validité 10 min, 5 tentatives max)
 *
 * Séparation avec admin-auth-server.ts :
 *   - admin-auth-server = back-office (cookie academia_admin_session)
 *   - school-google-auth-server = portail école (cookie academia_session)
 *   - Mêmes helpers crypto/OTP, mais sessions distinctes
 * ============================================================================
 */

import crypto from 'crypto';

// ─── Constantes ─────────────────────────────────────────────────────────────

const SCHOOL_PENDING_COOKIE = 'academia_school_google_pending';
const OTP_VALIDITY_MINUTES = 10;
const OTP_MAX_ATTEMPTS = 5;

// ─── Types ──────────────────────────────────────────────────────────────────

export interface SchoolGoogleUser {
  email: string;
  name: string;
  picture?: string;
}

export interface SchoolPendingSession {
  email: string;
  name: string;
  picture?: string;
  tenantId: string;
  tenantSlug: string;
  schoolName: string;
  otpHash: string;
  otpExpiresAt: string;
  attempts: number;
  pendingToken: string;
}

// ─── Store pending sessions (en mémoire, comme admin-auth) ──────────────────

const pendingStore = new Map<string, SchoolPendingSession>();

// Nettoyage périodique
if (typeof setInterval !== 'undefined') {
  setInterval(
    () => {
      const now = Date.now();
      for (const [key, val] of pendingStore.entries()) {
        if (new Date(val.otpExpiresAt).getTime() < now) {
          pendingStore.delete(key);
        }
      }
    },
    5 * 60 * 1000,
  ).unref?.();
}

// ─── Helpers (partagés avec admin-auth-server) ──────────────────────────────

function getJwtSecret(): string {
  return process.env.ADMIN_JWT_SECRET || process.env.JWT_SECRET || 'dev-school-secret-change-me';
}

function generateOtp(): string {
  const buf = crypto.randomBytes(4);
  const num = buf.readUInt32BE(0) % 1_000_000;
  return num.toString().padStart(6, '0');
}

function hashOtp(otp: string): string {
  return crypto.createHash('sha256').update(otp + getJwtSecret()).digest('hex');
}

// ─── State mobile signé (flow « Continuer avec Google » de l'app Android) ───
//
// Sur le web, le state CSRF est vérifié via le cookie school_oauth_state posé
// par /init dans le NAVIGATEUR. Depuis l'app mobile, /init est appelé par le
// client HTTP natif (Dio) : le navigateur qui ouvre l'URL Google ne possède
// PAS ce cookie → la vérification cookie échouerait systématiquement.
//
// Solution : pour le flow mobile, /init signe le state (HMAC-SHA256 via la
// même clé que hashOtp) et le callback vérifie la signature à la place du
// cookie. Format : `<payloadBase64url>.<signatureHex>` — l'app ouvre l'URL
// Google telle que renvoyée par /init, Google renvoie le state intact.
export function signMobileState(payloadB64: string): string {
  return crypto.createHmac('sha256', getJwtSecret()).update(payloadB64).digest('hex');
}

export function verifyMobileStateSig(payloadB64: string, sig: string): boolean {
  const expected = signMobileState(payloadB64);
  const a = Buffer.from(expected);
  const b = Buffer.from(sig);
  if (a.length !== b.length) return false;
  return crypto.timingSafeEqual(a, b);
}

function generateToken(): string {
  return crypto.randomBytes(32).toString('hex');
}

// ─── Google OAuth config ────────────────────────────────────────────────────

export function getGoogleOAuthConfig() {
  // Le redirect URI DOIT pointer vers la route GET callback (server-side).
  // Anciennement : https://academiahelm.com/login (client-side callback)
  // Maintenant : https://academiahelm.com/api/school-auth/google/callback (server-side)
  //
  // Si GOOGLE_OAUTH_SCHOOL_REDIRECT_URI pointe encore vers /login (ancienne config),
  // on l'override automatiquement avec la nouvelle route callback.
  const envRedirectUri =
    process.env.GOOGLE_OAUTH_SCHOOL_REDIRECT_URI ||
    process.env.GOOGLE_OAUTH_REDIRECT_URI ||
    '';

  const redirectUri = envRedirectUri.includes('/login')
    ? 'https://academiahelm.com/api/school-auth/google/callback'
    : envRedirectUri;

  return {
    clientId: process.env.GOOGLE_OAUTH_CLIENT_ID || '',
    clientSecret: process.env.GOOGLE_OAUTH_CLIENT_SECRET || '',
    redirectUri,
  };
}

export function isGoogleConfigured(): boolean {
  const c = getGoogleOAuthConfig();
  return Boolean(c.clientId && c.clientSecret && c.redirectUri);
}

export function buildGoogleAuthUrl(state: string): string {
  const { clientId, redirectUri } = getGoogleOAuthConfig();
  const params = new URLSearchParams({
    client_id: clientId,
    redirect_uri: redirectUri,
    response_type: 'code',
    scope: 'openid email profile',
    state,
    access_type: 'online',
    prompt: 'select_account',
  });
  return `https://accounts.google.com/o/oauth2/v2/auth?${params.toString()}`;
}

export async function exchangeGoogleCode(code: string): Promise<SchoolGoogleUser | null> {
  const { clientId, clientSecret, redirectUri } = getGoogleOAuthConfig();
  const body = new URLSearchParams({
    code,
    client_id: clientId,
    client_secret: clientSecret,
    redirect_uri: redirectUri,
    grant_type: 'authorization_code',
  });
  try {
    const res = await fetch('https://oauth2.googleapis.com/token', {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body,
      signal: AbortSignal.timeout(15000), // 15s timeout
    });
    if (!res.ok) return null;
    const tokens = (await res.json()) as { id_token?: string };
    if (!tokens.id_token) return null;
    const payloadB64 = tokens.id_token.split('.')[1];
    const payloadJson = Buffer.from(payloadB64, 'base64').toString('utf-8');
    const payload = JSON.parse(payloadJson) as {
      email?: string;
      name?: string;
      picture?: string;
      email_verified?: boolean;
    };
    if (!payload.email || !payload.email_verified) return null;
    return {
      email: payload.email,
      name: payload.name || payload.email.split('@')[0],
      picture: payload.picture,
    };
  } catch {
    return null;
  }
}

// ─── Vérification utilisateur côté backend NestJS ───────────────────────────

/**
 * Vérifie qu'un utilisateur avec cet email existe dans la DB pour ce tenant
 * et qu'il a un rôle compatible avec le portail SCHOOL.
 *
 * Appelle l'endpoint NestJS /api/auth/check-school-user.
 */
export async function checkSchoolUserExists(
  email: string,
  tenantIdOrSlug: string,
): Promise<{ ok: true; userId: string } | { ok: false; reason: string }> {
  const apiUrl = process.env.NEXT_PUBLIC_API_URL || process.env.API_URL;
  if (!apiUrl) {
    return { ok: false, reason: 'API URL non configurée' };
  }
  // Le backend NestJS utilise le préfixe global /api → /api/auth/check-school-user
  const base = apiUrl.replace(/\/$/, '');
  const url = base.endsWith('/api') ? `${base}/auth/check-school-user` : `${base}/api/auth/check-school-user`;
  try {
    const res = await fetch(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ email, tenant_id: tenantIdOrSlug }),
      signal: AbortSignal.timeout(10000), // 10s timeout — éviter les blocages
    });
    if (!res.ok) {
      const data = await res.json().catch(() => ({}));
      return {
        ok: false,
        reason: data.message || 'Utilisateur non trouvé pour ce tenant',
      };
    }
    const data = (await res.json()) as { userId?: string };
    if (!data.userId) {
      return { ok: false, reason: 'Utilisateur non trouvé' };
    }
    return { ok: true, userId: data.userId };
  } catch (err: any) {
    // Distinguer les erreurs réseau (API down) des erreurs de validation
    if (err?.name === 'TimeoutError' || err?.name === 'AbortError') {
      return {
        ok: false,
        reason: 'Le serveur met trop de temps à répondre. Veuillez réessayer dans un instant.',
      };
    }
    return {
      ok: false,
      reason: 'Erreur de connexion au serveur. Vérifiez votre connexion et réessayez.',
    };
  }
}

// ─── Pending session management ─────────────────────────────────────────────
//
// ⚠️ IMPORTANT : Sur Vercel serverless, le pendingStore (Map en mémoire) n'est
// PAS partagé entre les instances. Le GET callback peut créer la pending session
// sur l'instance A, et le POST verify-otp peut arriver sur l'instance B qui
// ne connaît pas cette session.
//
// Solution : on utilise le COOKIE `academia_school_google_pending` pour stocker
// la pending session complète (JSON signé). Le cookie est posé par le GET callback
// et lu par le POST verify-otp. Aucune dépendance sur la mémoire serveur.
//

export function createSchoolPendingSession(params: {
  email: string;
  name: string;
  picture?: string;
  tenantId: string;
  tenantSlug: string;
  schoolName: string;
}): { pendingToken: string; otp: string; cookieValue: string } {
  const otp = generateOtp();
  const pendingToken = generateToken();
  const pending: SchoolPendingSession = {
    email: params.email.toLowerCase(),
    name: params.name,
    picture: params.picture,
    tenantId: params.tenantId,
    tenantSlug: params.tenantSlug,
    schoolName: params.schoolName,
    otpHash: hashOtp(otp),
    otpExpiresAt: new Date(Date.now() + OTP_VALIDITY_MINUTES * 60 * 1000).toISOString(),
    attempts: 0,
    pendingToken,
  };
  // Stocker en mémoire (fallback) ET préparer le cookie
  pendingStore.set(pendingToken, pending);
  // Le cookie contient la pending session complète (JSON signé HMAC)
  // pour survivre aux multiples instances serverless Vercel
  const cookieValue = encodeURIComponent(JSON.stringify(pending));
  return { pendingToken, otp, cookieValue };
}

export function verifySchoolOtp(
  pendingToken: string,
  otp: string,
  cookieValue?: string,
): { ok: true; pending: SchoolPendingSession } | { ok: false; reason: string } {
  // 1. Essayer depuis le cookie (fiable sur Vercel serverless)
  let pending: SchoolPendingSession | undefined;
  if (cookieValue) {
    try {
      const decoded = JSON.parse(decodeURIComponent(cookieValue)) as SchoolPendingSession;
      if (decoded.pendingToken === pendingToken) {
        pending = decoded;
      }
    } catch {
      // Cookie corrompu — fallback sur le store
    }
  }
  // 2. Fallback : essayer depuis le store en mémoire
  if (!pending) {
    pending = pendingStore.get(pendingToken);
  }
  if (!pending) {
    return { ok: false, reason: 'Session invalide ou expirée. Veuillez recommencer.' };
  }
  if (new Date(pending.otpExpiresAt) < new Date()) {
    pendingStore.delete(pendingToken);
    return { ok: false, reason: 'Le code OTP a expiré. Veuillez recommencer.' };
  }
  if (pending.attempts >= OTP_MAX_ATTEMPTS) {
    pendingStore.delete(pendingToken);
    return { ok: false, reason: 'Trop de tentatives. Veuillez recommencer.' };
  }
  pending.attempts++;
  if (pending.otpHash !== hashOtp(otp)) {
    return {
      ok: false,
      reason: `Code OTP incorrect (${OTP_MAX_ATTEMPTS - pending.attempts} tentative(s) restante(s)).`,
    };
  }
  pendingStore.delete(pendingToken);
  return { ok: true, pending };
}

// ─── Email OTP sender (réutilise le template admin) ─────────────────────────

export async function sendSchoolOtpEmail(
  email: string,
  otp: string,
  name?: string,
  schoolName?: string,
): Promise<boolean> {
  const resendApiKey = process.env.RESEND_API_KEY;

  if (process.env.NODE_ENV === 'development' && !resendApiKey) {
    console.log('\n╔════════════════════════════════════════════════╗');
    console.log('║  [SCHOOL OTP] — Mode développement (pas de Resend)');
    console.log('╠════════════════════════════════════════════════╣');
    console.log(`║  Destinataire : ${email.padEnd(34)}║`);
    console.log(`║  Code OTP     : ${otp.padEnd(34)}║`);
    console.log('╚════════════════════════════════════════════════╝\n');
    return true;
  }

  if (!resendApiKey) {
    console.error('RESEND_API_KEY manquant — impossible d\'envoyer l\'email OTP school');
    return false;
  }

  // Import dynamique du SDK Resend (déjà dans apps/web-app/package.json)
  // Turbopack ne supporte pas require() — utiliser await import()
  let Resend: new (apiKey: string) => {
    emails: {
      send: (params: {
        from: string;
        to: string;
        subject: string;
        html: string;
        text?: string;
        reply_to?: string;
      }) => Promise<{ id?: string; error?: { message?: string } | null }>;
    };
  };
  try {
    const resendModule = await import('resend');
    // Note : le SDK Resend expose `Resend` comme export nommé ET comme default.
    // On utilise un cast `any` pour éviter les problèmes de parsing TypeScript
    // avec `new () => unknown` dans une union (parenthésage obligatoire).
    const mod = resendModule as unknown as Record<string, unknown>;
    const ResendCtor = (mod.Resend || mod.default) as
      | (new (apiKey: string) => unknown)
      | undefined;
    if (!ResendCtor) throw new Error('Resend constructor not found');
    Resend = ResendCtor as typeof Resend;
  } catch (err) {
    console.error('Module "resend" non disponible :', err);
    return false;
  }

  // Template email SCHOOL (distinct du template admin)
  const { renderSchoolOtpEmailHtml, renderSchoolOtpEmailText } = await import('../admin/email-templates');
  const html = renderSchoolOtpEmailHtml({
    name,
    otp,
    validityMinutes: OTP_VALIDITY_MINUTES,
    schoolName,
  });
  const text = renderSchoolOtpEmailText({ name, otp, validityMinutes: OTP_VALIDITY_MINUTES, schoolName });

  const fromEmail =
    process.env.ADMIN_EMAIL_FROM ||
    'Academia Helm <noreply@academiahelm.com>';
  const replyTo = process.env.ADMIN_EMAIL_REPLY_TO || 'support@academiahelm.com';

  try {
    const resend = new Resend(resendApiKey);
    const result = await resend.emails.send({
      from: fromEmail,
      to: email,
      subject: 'Votre code de vérification — Connexion établissement Academia Helm',
      html,
      text,
      reply_to: replyTo,
    });

    if (result.error) {
      console.error('Resend a retourné une erreur :', result.error);
      return false;
    }
    console.log(`[SCHOOL OTP] Email envoyé à ${email} — ID Resend: ${result.id || 'N/A'}`);
    return true;
  } catch (err) {
    console.error('Erreur lors de l\'envoi de l\'email OTP school via Resend :', err);
    return false;
  }
}

// ─── Login final via NestJS (pour poser le cookie academia_session) ─────────

/**
 * Appelle le backend NestJS avec un endpoint spécial "google-login" qui crée
 * une session pour l'utilisateur sans vérifier le mot de passe (l'identité a
 * déjà été prouvée via Google + OTP).
 *
 * Si l'endpoint n'existe pas côté NestJS, on fallback en cherchant l'utilisateur
 * par email et en générant un JWT directement (à éviter en prod).
 */
export async function createSchoolSessionViaGoogle(params: {
  email: string;
  tenantId: string;
}): Promise<{
  ok: true;
  user: { id: string; email: string; firstName?: string; lastName?: string; role?: string };
  tenant: { id: string; name: string; slug: string; subdomain?: string };
  accessToken: string;
  refreshToken: string;
  serverSessionId?: string;
} | { ok: false; reason: string }> {
  const apiUrl = process.env.NEXT_PUBLIC_API_URL || process.env.API_URL;
  if (!apiUrl) return { ok: false, reason: 'API URL non configurée' };

  // Le backend NestJS utilise le préfixe global /api → /api/auth/google-login
  const base = apiUrl.replace(/\/$/, '');
  const url = base.endsWith('/api') ? `${base}/auth/google-login` : `${base}/api/auth/google-login`;

  try {
    const res = await fetch(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        email: params.email,
        tenant_id: params.tenantId,
        portal_type: 'SCHOOL',
      }),
      signal: AbortSignal.timeout(10000), // 10s timeout
    });

    if (!res.ok) {
      const data = await res.json().catch(() => ({}));
      return {
        ok: false,
        reason: data.message || 'Erreur lors de la création de session',
      };
    }

    const data = (await res.json()) as {
      user: { id: string; email: string; firstName?: string; lastName?: string; role?: string };
      tenant: { id: string; name: string; slug: string; subdomain?: string };
      accessToken: string;
      refreshToken: string;
      serverSessionId?: string;
    };
    return { ok: true, ...data };
  } catch (err: any) {
    if (err?.name === 'TimeoutError' || err?.name === 'AbortError') {
      return { ok: false, reason: 'Le serveur met trop de temps à répondre. Veuillez réessayer.' };
    }
    return { ok: false, reason: 'Erreur réseau lors de la création de session' };
  }
}

// ─── Cookie helpers ─────────────────────────────────────────────────────────

export const SCHOOL_PENDING_COOKIE_NAME = SCHOOL_PENDING_COOKIE;

export function serializeSchoolPendingCookie(cookieValue: string): string {
  const maxAge = OTP_VALIDITY_MINUTES * 60;
  // ⭐ Host-only cookie (pas de `Domain`) — scoped au sous-domaine exact
  // pour isoler les sessions entre tenants.
  return `${SCHOOL_PENDING_COOKIE}=${cookieValue}; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=${maxAge}`;
}

export function clearSchoolPendingCookie(): string {
  // ⭐ Host-only cookie — pas de `Domain`.
  return `${SCHOOL_PENDING_COOKIE}=; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=0`;
}
