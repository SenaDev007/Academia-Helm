/**
 * ============================================================================
 * SERVICE SETTINGS - API Client pour le module Paramètres
 * ============================================================================
 */

import { getClientAuthorizationHeader, tryRefreshAccessToken } from '@/lib/auth/client-access-token';
// ⛔ OFFLINE-FIRST DÉSACTIVÉ — fetch natif, plus de offlineFetch/offlineMutation
// import { offlineFetch, offlineMutation } from '@/lib/offline/offline-fetch';

const BASE_URL = '/api/settings';

function getTenantIdFromCookie(): string {
  if (typeof document === 'undefined') return '';
  const match = document.cookie.match(/(?:(?:^|.*;\s*)x-tenant-id\s*\=\s*([^;]*).*$)|^.*$/);
  return match ? decodeURIComponent(match[1]) : '';
}

function getErrorMessage(error: { message?: unknown; error?: string }, fallback: string): string {
  const msg = error.message;
  if (Array.isArray(msg) && msg.length) return String(msg[0]);
  if (typeof msg === 'string') return msg;
  if (error.error && typeof error.error === 'string') return error.error;
  return fallback;
}

function settingsAuthHeaders(extra?: HeadersInit): Record<string, string> {
  const base: Record<string, string> = {
    'Content-Type': 'application/json',
    ...getClientAuthorizationHeader(),
  };
  if (!extra) return base;
  if (extra instanceof Headers) {
    extra.forEach((v, k) => {
      base[k] = v;
    });
    return base;
  }
  if (Array.isArray(extra)) {
    for (const [k, v] of extra) base[k] = v;
    return base;
  }
  return { ...base, ...(extra as Record<string, string>) };
}

/**
 * ⛔ OFFLINE-FIRST DÉSACTIVÉ — fetchWithAuth utilise fetch natif directement.
 * Toutes les requêtes vont directement à Neon via le BFF Next.js.
 */
async function fetchWithAuth(url: string, options: RequestInit = {}) {
  let response = await fetch(url, {
    ...options,
    credentials: 'include',
    headers: settingsAuthHeaders(options.headers),
  });
  if (response.status === 401 && (await tryRefreshAccessToken())) {
    response = await fetch(url, {
      ...options,
      credentials: 'include',
      headers: settingsAuthHeaders(options.headers),
    });
  }
  if (!response.ok) {
    const error = await response.json().catch(() => ({ message: 'Une erreur est survenue' }));
    throw new Error(getErrorMessage(error, `HTTP ${response.status}`));
  }
  return response.json();
}

/** Appels sans cache pour données toujours à jour (ex. années scolaires depuis le backend) */
async function fetchWithAuthNoCache(url: string, options: RequestInit = {}) {
  const noCacheHeaders = (): Record<string, string> => ({
    ...settingsAuthHeaders(options.headers),
    'Cache-Control': 'no-cache',
    Pragma: 'no-cache',
  });

  let response = await fetch(url, {
    ...options,
    cache: 'no-store',
    credentials: 'include',
    headers: noCacheHeaders(),
  });
  if (response.status === 401 && (await tryRefreshAccessToken())) {
    response = await fetch(url, {
      ...options,
      cache: 'no-store',
      credentials: 'include',
      headers: noCacheHeaders(),
    });
  }
  if (!response.ok) {
    const error = await response.json().catch(() => ({ message: 'Une erreur est survenue' }));
    throw new Error(getErrorMessage(error, `HTTP ${response.status}`));
  }
  return response.json();
}

// ============================================================================
// IDENTITÉ & PARAMÈTRES GÉNÉRAUX
// ============================================================================

export async function getGeneralSettings(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/general${qs}`);
}

export async function updateGeneralSettings(data: {
  schoolName?: string;
  abbreviation?: string;
  establishmentType?: string;
  authorizationNumber?: string;
  authorizationDate?: string;
  foundingDate?: string;
  logoUrl?: string;
  sealUrl?: string;
  signatureUrl?: string;
  address?: string;
  city?: string;
  department?: string;
  country?: string;
  postalCode?: string;
  phone?: string;
  secondaryPhone?: string;
  fax?: string;
  email?: string;
  website?: string;
  whatsapp?: string;
  timezone?: string;
  defaultLanguage?: string;
  currency?: string;
  currencySymbol?: string;
  slogan?: string;
  primaryColor?: string;
  secondaryColor?: string;
}, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/general${qs}`, {
    method: 'PUT',
    body: JSON.stringify(data),
  });
}

// ============================================================================
// IDENTITÉ ÉTABLISSEMENT — SOURCE LÉGALE DE VÉRITÉ VERSIONNÉE
// ============================================================================

export async function getActiveIdentityProfile(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/identity${qs}`);
}

export async function getIdentityHistory(options?: { limit?: number; offset?: number }, tenantId?: string | null) {
  const params = new URLSearchParams();
  if (options?.limit) params.append('limit', options.limit.toString());
  if (options?.offset) params.append('offset', options.offset.toString());
  if (tenantId) params.append('tenant_id', tenantId);
  return fetchWithAuth(`${BASE_URL}/identity/history?${params.toString()}`);
}

export async function createIdentityVersion(data: {
  schoolName: string;
  schoolAcronym?: string;
  schoolType?: string;
  authorizationNumber?: string;
  foundationDate?: string;
  slogan?: string;
  address?: string;
  city?: string;
  department?: string;
  country?: string;
  postalCode?: string;
  phonePrimary?: string;
  phoneSecondary?: string;
  whatsapp?: string;
  email?: string;
  website?: string;
  currency?: string;
  timezone?: string;
  logoUrl?: string;
  stampUrl?: string;
  directorSignatureUrl?: string;
  changeReason?: string;
}, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/identity${qs}`, {
    method: 'POST',
    body: JSON.stringify(data),
  });
}

export async function activateIdentityVersion(versionId: string, reason?: string, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/identity/activate/${versionId}${qs}`, {
    method: 'PUT',
    body: JSON.stringify({ reason }),
  });
}

export async function getIdentityPreview(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/identity/preview${qs}`);
}

// ============================================================================
// IDENTITÉ DU NIVEAU SECONDAIRE (écoles combinées maternelle+primaire+secondaire)
// Override de l'identité globale UNIQUEMENT pour les documents du secondaire
// (bulletins, reçus, listes, PV, cartes scolaires, économat). Le site public
// institutionnel conserve l'identité globale. Backend strict
// (forbidNonWhitelisted) : n'envoyer QUE les clés du DTO.
// ============================================================================

/** Réponse GET /api/settings/identity/secondary */
export type SecondaryIdentityPayload = {
  configured: boolean;
  profile: {
    schoolName: string | null;
    schoolAcronym: string | null;
    slogan: string | null;
    phonePrimary: string | null;
    phoneSecondary: string | null;
    whatsapp: string | null;
    email: string | null;
    website: string | null;
    address: string | null;
    city: string | null;
    department: string | null;
    postalCode: string | null;
    country: string | null;
    logoUrl: string | null;
  } | null;
  message?: string;
};

/** Body PUT /api/settings/identity/secondary — clés exactes du DTO backend (champ vide = retour au global). */
export type SecondaryIdentityInput = {
  schoolName: string;
  schoolAcronym?: string;
  slogan?: string;
  phonePrimary?: string;
  phoneSecondary?: string;
  whatsapp?: string;
  email?: string;
  website?: string;
  address?: string;
  city?: string;
  department?: string;
  postalCode?: string;
  country?: string;
  logoUrl?: string;
  changeReason?: string;
};

export async function getSecondaryIdentity(tenantId?: string | null): Promise<SecondaryIdentityPayload> {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/identity/secondary${qs}`);
}

export async function saveSecondaryIdentity(
  data: SecondaryIdentityInput,
  tenantId?: string | null
): Promise<SecondaryIdentityPayload> {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/identity/secondary${qs}`, {
    method: 'PUT',
    body: JSON.stringify(data),
  });
}

export async function deleteSecondaryIdentity(
  reason: string,
  tenantId?: string | null
): Promise<SecondaryIdentityPayload> {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/identity/secondary${qs}`, {
    method: 'DELETE',
    body: JSON.stringify({ reason }),
  });
}

// ============================================================================
// CACHETS & SIGNATURES GÉNÉRÉS (tenant_stamps / tenant_signatures)
// Liés au niveau scolaire et aux rôles (départements administratifs).
// ============================================================================

export type StampFormat = 'circular' | 'rectangular' | 'oval';

/** Un set de cachets pour un niveau (ou global si educationLevelId null) */
export type StampsData = {
  educationLevelId: string | null;
  educationLevelName: string | null;
  circularStampUrl: string | null;
  rectangularStampUrl: string | null;
  ovalStampUrl: string | null;
  generatedAt: string | null;
};

/** Élément de la liste des cachets (tous niveaux) */
export type StampsListItem = StampsData & { id: string; tenantId: string };

/** Une signature : responsable par niveau et par rôle */
export type SignatureListItem = {
  id: string;
  tenantId: string;
  educationLevelId: string | null;
  educationLevelName: string | null;
  role: string;
  holderFirstName: string;
  holderLastName: string;
  holderName: string;
  signatureUrl: string | null;
  generatedAt: string | null;
};

/** Rôles (départements) pour les signatures */
export const SIGNATURE_ROLES = [
  { value: 'DIRECTEUR', label: 'Directeur / Directrice' },
  { value: 'DIRECTEUR_ADJOINT', label: 'Directeur adjoint' },
  { value: 'COMPTABLE', label: 'Comptable' },
  { value: 'SECRETAIRE', label: 'Secrétaire' },
  { value: 'RESPONSABLE_PEDAGOGIQUE', label: 'Responsable pédagogique' },
  { value: 'AUTRE', label: 'Autre' },
] as const;

function stampsQuery(tenantId?: string | null, educationLevelId?: string | null, list?: boolean): string {
  const params = new URLSearchParams();
  if (tenantId) params.set('tenant_id', tenantId);
  if (list) params.set('list', 'true');
  if (educationLevelId != null && educationLevelId !== '') params.set('education_level_id', educationLevelId);
  const qs = params.toString();
  return qs ? `?${qs}` : '';
}

/** Liste des cachets (tous niveaux + global) */
export async function getStampsList(tenantId?: string | null): Promise<StampsListItem[]> {
  const qs = stampsQuery(tenantId, undefined, true);
  return fetchWithAuth(`${BASE_URL}/stamps${qs}`);
}

/** Un set de cachets pour un niveau (ou global si educationLevelId null) */
export async function getStamps(
  tenantId?: string | null,
  educationLevelId?: string | null
): Promise<StampsData> {
  const qs = stampsQuery(tenantId, educationLevelId, false);
  return fetchWithAuth(`${BASE_URL}/stamps${qs}`);
}

export async function generateStamps(
  tenantId?: string | null,
  options?: { formats?: StampFormat[]; educationLevelId?: string | null }
): Promise<StampsData & { generatedAt: string }> {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/stamps/generate${qs}`, {
    method: 'POST',
    body: JSON.stringify({
      formats: options?.formats ?? ['circular', 'rectangular', 'oval'],
      educationLevelId: options?.educationLevelId ?? null,
    }),
  });
}

/** URL pour afficher l'image d'un cachet (par niveau) ou d'une signature (par id) */
export function getStampsAssetUrl(
  type: 'circular' | 'rectangular' | 'oval' | 'signature',
  tenantId?: string | null,
  educationLevelId?: string | null,
  signatureId?: string | null
): string {
  const params = new URLSearchParams();
  params.set('type', type);
  if (tenantId) params.set('tenant_id', tenantId);
  if (type !== 'signature' && educationLevelId != null && educationLevelId !== '')
    params.set('education_level_id', educationLevelId);
  if (type === 'signature' && signatureId) params.set('signature_id', signatureId);
  return `${BASE_URL}/stamps/asset?${params.toString()}`;
}

/** Liste des signatures (optionnel filtre par niveau) */
export async function getSignaturesList(
  tenantId?: string | null,
  educationLevelId?: string | null
): Promise<SignatureListItem[]> {
  const params = new URLSearchParams();
  if (tenantId) params.set('tenant_id', tenantId);
  if (educationLevelId != null && educationLevelId !== '') params.set('education_level_id', educationLevelId);
  const qs = params.toString();
  return fetchWithAuth(`${BASE_URL}/signatures${qs ? `?${qs}` : ''}`);
}

/** Générer une signature pour un niveau et un rôle (département) */
export async function generateSignature(
  tenantId: string | null | undefined,
  data: {
    role: string;
    holderFirstName: string;
    holderLastName: string;
    educationLevelId?: string | null;
  }
): Promise<SignatureListItem & { generatedAt: string }> {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/signature/generate${qs}`, {
    method: 'POST',
    body: JSON.stringify({
      role: data.role,
      holderFirstName: data.holderFirstName,
      holderLastName: data.holderLastName,
      educationLevelId: data.educationLevelId ?? null,
    }),
  });
}

// ============================================================================
// STRUCTURE PÉDAGOGIQUE
// ============================================================================

export async function getPedagogicalStructure(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/pedagogical-structure${qs}`);
}

export async function updatePedagogicalStructure(
  data: {
    maternelleEnabled?: boolean;
    primaireEnabled?: boolean;
    secondaireEnabled?: boolean;
    cyclesConfiguration?: any;
    activeSeries?: string[];
    allowLevelModification?: boolean;
  },
  tenantId?: string | null
) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/pedagogical-structure${qs}`, {
    method: 'PUT',
    body: JSON.stringify(data),
  });
}

// Structure pedagogique hierarchique (niveaux -> cycles -> grades -> classes physiques)
export async function getEducationStructure(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuthNoCache(`${BASE_URL}/education/structure${qs}`);
}

export async function initializeEducationStructure(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/education/structure/initialize${qs}`, { method: 'POST' });
}

export async function getEducationClassrooms(academicYearId: string, tenantId?: string | null) {
  const qs = tenantId ? `&tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuthNoCache(`${BASE_URL}/education/classrooms?academic_year_id=${encodeURIComponent(academicYearId)}${qs}`);
}

export async function createEducationClassroom(
  data: { academicYearId: string; gradeId: string; name: string; code?: string; capacity?: number },
  tenantId?: string | null
) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/education/classrooms${qs}`, { method: 'POST', body: JSON.stringify(data) });
}

export async function updateEducationClassroom(
  id: string,
  data: { name?: string; code?: string; capacity?: number; isActive?: boolean; gradeId?: string },
  tenantId?: string | null
) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/education/classrooms/${id}${qs}`, { method: 'PUT', body: JSON.stringify(data) });
}

export async function archiveEducationClassroom(id: string, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/education/classrooms/${id}/archive${qs}`, { method: 'POST' });
}

/**
 * Suppression définitive d'une classe officielle (Classroom).
 * Le backend refusera si des élèves y sont inscrits ou si des sections
 * physiques y sont liées.
 */
export async function deleteEducationClassroom(id: string, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/education/classrooms/${id}${qs}`, { method: 'DELETE' });
}

export async function duplicateEducationClassrooms(
  oldAcademicYearId: string,
  newAcademicYearId: string,
  tenantId?: string | null
) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/education/classrooms/duplicate${qs}`, {
    method: 'POST',
    body: JSON.stringify({ oldAcademicYearId, newAcademicYearId }),
  });
}

export async function setEducationLevelEnabled(id: string, isEnabled: boolean, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/education/levels/${id}/enabled${qs}`, {
    method: 'PUT',
    body: JSON.stringify({ isEnabled }),
  });
}

/**
 * ⭐ Active/désactive individuellement une classe pédagogique (EducationGrade).
 *    Permet à l'école de n'activer que les classes réellement disponibles
 *    au niveau Secondaire (ex: 6e+5e mais pas 2nde si pas de 2nd cycle).
 */
export async function setEducationGradeEnabled(id: string, isEnabled: boolean, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/education/grades/${id}/enabled${qs}`, {
    method: 'PUT',
    body: JSON.stringify({ isEnabled }),
  });
}

// ============================================================================
// SÉRIES DU 2ND CYCLE SECONDAIRE — CRUD
// Permet d'ajouter/supprimer des séries (A1, A2, B, C, D, G1, G2, F1-F4, etc.)
// ============================================================================

export async function listEducationSeries(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/education/series${qs}`);
}

export async function createEducationSeries(
  data: { code: string; name?: string; order?: number },
  tenantId?: string | null,
) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/education/series${qs}`, {
    method: 'POST',
    body: JSON.stringify(data),
  });
}

export async function deleteEducationSeries(id: string, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/education/series/${encodeURIComponent(id)}${qs}`, {
    method: 'DELETE',
  });
}

// ============================================================================
// OPTION BILINGUE
// ============================================================================

export async function getBilingualSettings(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/bilingual${qs}`);
}

export async function updateBilingualSettings(data: {
  isEnabled?: boolean;
  separateSubjects?: boolean;
  separateGrades?: boolean;
  defaultLanguage?: string;
  defaultUILanguage?: string;
  billingImpactAcknowledged?: boolean;
  pricingSupplement?: number;
}, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/bilingual${qs}`, {
    method: 'PUT',
    body: JSON.stringify(data),
  });
}

export async function getBilingualCheckMigration(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/bilingual/check-migration${qs}`);
}

export async function getBilingualBillingImpact(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/bilingual/billing-impact${qs}`);
}

export async function startBilingualMigration(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/bilingual/migrate${qs}`, { method: 'POST' });
}

/**
 * ⭐ Re-seed de la structure pédagogique EN (Nursery 1/2, Primary 1-6).
 *    Crée automatiquement les niveaux, cycles, grades, classrooms, AcademicClasses
 *    et ClassSubjects EN miroir de la structure FR existante.
 *    Opération idempotente — peut être appelée plusieurs fois sans effet de bord.
 *
 *    Utile si :
 *    - L'auto-seed à l'activation bilingue a échoué
 *    - De nouvelles classes FR ont été ajoutées après l'activation et on veut
 *      créer leurs miroirs EN
 */
export async function seedBilingualEnStructure(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/bilingual/seed-en-structure${qs}`, { method: 'POST' });
}

/**
 * ⭐ Demande d'un code OTP pour activer le mode bilingue.
 *    Le backend génère un code à 6 chiffres et l'envoie par email à
 *    s.akpovitohou@gmail.com (YEHI OR Tech). L'école doit ensuite contacter
 *    YEHI OR Tech (après paiement) pour obtenir le code et le saisir dans
 *    l'interface.
 *
 *    Le code est valable 30 minutes.
 */
export async function requestBilingualOtp(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/bilingual/request-otp${qs}`, { method: 'POST' });
}

/**
 * ⭐ Récupère le statut d'expiration du mode bilingue + le statut OTP.
 *    Renvoie :
 *    - isEnabled, isExpired, expiresAt, daysUntilExpiry
 *    - otpPending, otpExpiresAt, otpAttempts
 *
 *    Le backend vérifie l'expiration avant de renvoyer le statut (et désactive
 *    automatiquement le mode bilingue si expiré).
 */
export async function getBilingualExpiryStatus(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/bilingual/expiry-status${qs}`);
}

// ============================================================================
// FEATURE FLAGS (Modules & fonctionnalités)
// ============================================================================

export async function getFeatures(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/features${qs}`);
}

export async function enableFeature(featureCode: string, reason?: string, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/features/${featureCode}/enable${qs}`, {
    method: 'POST',
    body: JSON.stringify({ reason }),
  });
}

export async function disableFeature(featureCode: string, reason?: string, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/features/${featureCode}/disable${qs}`, {
    method: 'POST',
    body: JSON.stringify({ reason }),
  });
}

export async function enableAllModules(reason?: string, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/features/enable-all${qs}`, {
    method: 'POST',
    body: JSON.stringify({ reason: reason ?? 'Activation globale depuis les paramètres' }),
  });
}

export async function disableAllModules(reason?: string, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/features/disable-all${qs}`, {
    method: 'POST',
    body: JSON.stringify({ reason: reason ?? 'Désactivation globale depuis les paramètres' }),
  });
}

// ============================================================================
// WHATSAPP (CDC YEHI OR Tech — onglet Paramètres → WhatsApp, plans et quotas)
// ============================================================================

export interface WhatsappOverview {
  banner: 'actif' | 'quota_atteint' | 'expire' | 'aucun_plan';
  alertLevel: number;
  mode: 'simulation' | 'live';
  subscription: {
    hasSubscription: boolean;
    status: string;
    planCode?: string;
    planName?: string;
    billingCycle?: string;
    periodStart?: string;
    periodEnd?: string;
    creditsQuota: number;
    creditsUsed: number;
    creditsReserved: number;
    topupCredits: number;
    remaining: number;
    emailFallback: boolean;
    welcomeCreditsGranted: boolean;
    /** ⭐ 2026-12-07 — essais gratuits API Cloud restants */
    trialSendsRemaining?: number;
  };
  gauge: {
    creditsQuota: number;
    creditsUsed: number;
    creditsReserved: number;
    topupCredits: number;
    remaining: number;
    usedPct: number;
    resetDate?: string;
    topupExpiresAt?: string;
  };
  consentStats: { optedIn: number; optedOut: number };
  messagesTotal: number;
  /** ⭐ 2026-12-07 — essais gratuits API Cloud (2 offerts par abonnement) */
  trialSendsRemaining?: number;
  trialSendsPerSubscription?: number;
}

export interface WhatsappPlanCard {
  id: string;
  code: string;
  name: string;
  targetAudience?: string;
  monthlyCredits: number;
  priceMonthlyXof: number;
  priceAnnualXof: number;
  benefits?: string[];
  isCurrent: boolean;
}

export async function getWhatsappOverview(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/whatsapp${qs}`) as Promise<WhatsappOverview>;
}

export async function getWhatsappPlans(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/whatsapp/plans${qs}`) as Promise<{ plans: WhatsappPlanCard[]; billingCycle: string }>;
}

/** Initie le paiement FeexPay d'un plan (Mobile Money) — l'activation suit le webhook. */
/**
 * ⭐ 2026-12-07 (retour promoteur) — abonnement / recharge payés EN LIGNE :
 * crée la session FedaPay (même passerelle que le sign-up, l'argent est
 * encaissé directement sur le compte YEHI OR Tech) et renvoie l'URL de
 * checkout. L'activation suit la confirmation webhook / vérification de
 * statut — JAMAIS le retour du navigateur.
 */
export async function createWhatsappOnlinePayment(
  data: { type: 'PLAN' | 'TOPUP'; planId?: string; billingCycle?: 'MONTHLY' | 'ANNUAL' },
  tenantId?: string | null,
) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/whatsapp/online-payment${qs}`, {
    method: 'POST',
    body: JSON.stringify(data),
  }) as Promise<{
    paymentId: string;
    reference: string;
    amount: number;
    currency: string;
    description?: string;
    planName?: string;
    paymentUrl?: string;
    transactionId?: string | number;
    status: string;
    message?: string;
  }>;
}

// ─── ⭐ 2026-12-07 — MA SIGNATURE DE DIRECTION (directeur / directrice) ───
// Même mécanique que « Ma signature numérique » du portail enseignant :
// dessinée UNE FOIS dans Paramètres → Identité, apposée AUTOMATIQUEMENT sur
// les bulletins de tous les élèves du périmètre du directeur (le directeur du
// primaire signe la maternelle + le primaire ; le directeur du secondaire
// signe le secondaire ; le promoteur signe tous les niveaux). Le backend
// écrit school_directors.signatureDataUrl — déjà lu en priorité par la
// génération des bulletins (PDF) et leur affichage.

export interface DirectorSignatureLevel {
  id: string;
  code?: string | null;
  name?: string | null;
}

export interface DirectorSignatureInfo {
  signatureDataUrl: string | null;
  hasDirectorProfile: boolean;
  isPromoter?: boolean;
  isDirector?: boolean;
  adminRole?: string | null;
  holderName?: string | null;
  targetLevels?: DirectorSignatureLevel[];
}

export async function getDirectorSignature(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/director-signature${qs}`) as Promise<DirectorSignatureInfo>;
}

export async function saveDirectorSignature(
  signatureDataUrl: string,
  tenantId?: string | null,
) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/director-signature${qs}`, {
    method: 'POST',
    body: JSON.stringify({ signatureDataUrl }),
  }) as Promise<{ success: boolean; message?: string; targetLevels?: DirectorSignatureLevel[] }>;
}

export async function deleteDirectorSignature(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/director-signature${qs}`, { method: 'DELETE' }) as Promise<{
    success: boolean;
    message?: string;
  }>;
}

/**
 * ⭐ LOT 225 — abonnement / réabonnement MANUEL (paiement en ESPÈCES) :
 * étape 1 — déclarer le paiement → un code OTP à 6 chiffres est envoyé sur le
 * COMPTE ACADEMIA HELM (email YEHI OR Tech, pattern de l'onglet Bilingue).
 * Aucun webhook : le code est la preuve de validation de l'admin.
 */
export async function requestWhatsappManualOtp(
  data: { type: 'PLAN' | 'TOPUP'; planId?: string; billingCycle?: 'MONTHLY' | 'ANNUAL' },
  tenantId?: string | null,
) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/whatsapp/manual-payment/request-otp${qs}`, {
    method: 'POST',
    body: JSON.stringify(data),
  }) as Promise<{ paymentId: string; reference: string; amount: number; expiresAt: string; message: string }>;
}

/** ⭐ LOT 225 — étape 2 : vérifier le code OTP → activation / renouvellement. */
export async function verifyWhatsappManualOtp(
  data: { reference: string; code: string },
  tenantId?: string | null,
) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/whatsapp/manual-payment/verify-otp${qs}`, {
    method: 'POST',
    body: JSON.stringify(data),
  }) as Promise<{ status: string; subscription?: any; message: string }>;
}

/** ⭐ LOT 225 — préférences d'envoi (Cloud prioritaire sur le lien / reçu auto). */
export async function getWhatsappPreferences(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/whatsapp/preferences${qs}`) as Promise<{
    cloudPreferred: boolean; autoSendReceipts: boolean; emailFallback: boolean;
    planActive: boolean; remaining: number; mode: string;
  }>;
}

export async function setWhatsappPreferences(
  prefs: { cloudPreferred?: boolean; autoSendReceipts?: boolean },
  tenantId?: string | null,
) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/whatsapp/preferences${qs}`, {
    method: 'POST',
    body: JSON.stringify(prefs),
  }) as Promise<{ cloudPreferred: boolean; autoSendReceipts: boolean }>;
}

/** Sondage du statut d'un paiement (repli du webhook FeexPay). */
export async function getWhatsappPaymentStatus(reference: string, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/whatsapp/payments/${encodeURIComponent(reference)}/status${qs}`);
}

export async function getWhatsappPayments(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/whatsapp/payments${qs}`);
}

export async function getWhatsappHistory(page = 1, pageSize = 20, tenantId?: string | null) {
  const qs = new URLSearchParams({ page: String(page), pageSize: String(pageSize) });
  if (tenantId) qs.set('tenant_id', tenantId);
  return fetchWithAuth(`${BASE_URL}/whatsapp/history?${qs.toString()}`);
}

export async function getWhatsappBlocked(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/whatsapp/blocked${qs}`) as Promise<{ items: WhatsappBlockedItem[] }>;
}

export interface WhatsappBlockedItem {
  id: string;
  createdAt: string;
  recipient: string;
  recipientName?: string;
  module?: string;
  templateKey?: string;
  status: string;
  errorCode?: string;
  errorMessage?: string;
  blockedReason?: string;
}

/** Renvoi MANUEL d'un message bloqué (jamais automatique, CDC §4.7). */
export async function resendWhatsappBlocked(id: string, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/whatsapp/blocked/${encodeURIComponent(id)}/resend${qs}`, {
    method: 'POST',
    body: JSON.stringify({}),
  });
}

// ⭐ 2026-12-20 — Sous-onglet « Numéros non WhatsApp » (avis Meta AI) :
// numéros consignés hors WhatsApp par le filtre contacts (pré-check Meta) et
// le filtre réactif (webhook 131026) — aucun crédit consommé, pas de retry auto.
export interface WhatsappInvalidNumberItem {
  id: string;
  phone: string;
  studentName?: string | null;
  className?: string | null;
  templateKey?: string | null;
  metaName?: string | null;
  reason: string;
  metaStatus?: string | null;
  attempts: number;
  detectedAt: string;
  lastAttemptAt: string;
}

export async function getWhatsappInvalidNumbers(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/whatsapp/invalid-numbers${qs}`) as Promise<{
    total: number;
    last30d: number;
    items: WhatsappInvalidNumberItem[];
  }>;
}

/** Déblocage MANUEL (parent a installé WhatsApp / numéro corrigé dans la fiche). */
export async function unlockWhatsappInvalidNumber(id: string, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/whatsapp/invalid-numbers/${encodeURIComponent(id)}/unlock${qs}`, {
    method: 'POST',
    body: JSON.stringify({}),
  });
}

export async function setWhatsappEmailFallback(enabled: boolean, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/whatsapp/email-fallback${qs}`, {
    method: 'POST',
    body: JSON.stringify({ enabled }),
  });
}

export async function syncWhatsappTemplates() {
  return fetchWithAuth(`${BASE_URL}/whatsapp/sync-templates`, { method: 'POST', body: JSON.stringify({}) }) as Promise<{
    syncedFromMeta: boolean;
    templates: Array<{ templateKey: string; metaName: string; category: string; creditCost: number; metaStatus: string }>;
  }>;
}

// ============================================================================
// SÉCURITÉ
// ============================================================================

export async function getSecuritySettings(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/security${qs}`);
}

export async function updateSecuritySettings(data: {
  passwordMinLength?: number;
  passwordRequireUppercase?: boolean;
  passwordRequireLowercase?: boolean;
  passwordRequireNumbers?: boolean;
  passwordRequireSpecial?: boolean;
  passwordExpirationDays?: number | null;
  sessionTimeoutMinutes?: number;
  maxLoginAttempts?: number;
  lockoutDurationMinutes?: number;
  twoFactorEnabled?: boolean;
  requireEmailVerification?: boolean;
  auditLogRetentionDays?: number;
  dataRetentionYears?: number;
  gdprCompliant?: boolean;
  allowInspectionAccess?: boolean;
  inactivityLockMinutes?: number;
  deviceFingerprintEnabled?: boolean;
  notifyOnNewDevice?: boolean;
}, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/security${qs}`, {
    method: 'PUT',
    body: JSON.stringify(data),
  });
}

// ============================================================================
// ORION
// ============================================================================

export async function getOrionSettings(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/orion${qs}`);
}

export async function updateOrionSettings(data: {
  isEnabled?: boolean;
  alertThresholdCritical?: number;
  alertThresholdWarning?: number;
  kpiCalculationFrequency?: string;
  autoGenerateInsights?: boolean;
  insightsFrequency?: string;
  visibleKPICategories?: string[];
  allowOrionExports?: boolean;
}, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/orion${qs}`, {
    method: 'PUT',
    body: JSON.stringify(data),
  });
}

// ============================================================================
// ATLAS
// ============================================================================

export async function getAtlasSettings(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/atlas${qs}`);
}

export async function updateAtlasSettings(data: {
  isEnabled?: boolean;
  scope?: string;
  allowedModules?: string[];
  allowHumanHandoff?: boolean;
  conversationHistoryDays?: number;
  maxConversationsPerDay?: number | null;
  language?: string;
}, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/atlas${qs}`, {
    method: 'PUT',
    body: JSON.stringify(data),
  });
}

// ============================================================================
// OFFLINE SYNC
// ============================================================================

export async function getOfflineSyncSettings(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/offline-sync${qs}`);
}

export async function updateOfflineSyncSettings(data: {
  isEnabled?: boolean;
  syncFrequencyMinutes?: number;
  conflictResolution?: string;
  autoSyncOnConnect?: boolean;
  maxOfflineDays?: number;
  allowOfflineModification?: boolean;
  syncOnBackground?: boolean;
}, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/offline-sync${qs}`, {
    method: 'PUT',
    body: JSON.stringify(data),
  });
}

// ============================================================================
// COMMUNICATION
// ============================================================================

export async function getCommunicationSettings(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/communication${qs}`);
}

export async function updateCommunicationSettings(data: {
  smsProvider?: string;
  smsCredentials?: any;
  smsEnabled?: boolean;
  whatsappProvider?: string;
  whatsappCredentials?: any;
  whatsappEnabled?: boolean;
  smtpHost?: string;
  smtpPort?: number;
  smtpUser?: string;
  smtpPassword?: string;
  smtpFromEmail?: string;
  smtpFromName?: string;
  smtpSecure?: boolean;
  emailEnabled?: boolean;
  defaultSenderName?: string;
  defaultSenderPhone?: string;
  dailySmsLimit?: number;
  dailyEmailLimit?: number;
}, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/communication${qs}`, {
    method: 'PUT',
    body: JSON.stringify(data),
  });
}

// ============================================================================
// ANNÉES SCOLAIRES
// ============================================================================

/** Optionnel : pour Plateforme Owner, passer l'ID de l'établissement à consulter (ou depuis l'URL ?tenant_id=) */
export async function getAcademicYears(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuthNoCache(`${BASE_URL}/academic-years${qs}`);
}

export async function getActiveAcademicYear(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuthNoCache(`${BASE_URL}/academic-years/active${qs}`);
}

export async function getAcademicYearStats(id: string) {
  return fetchWithAuth(`${BASE_URL}/academic-years/${id}/stats`);
}

export async function createAcademicYear(data: {
  name: string;
  label: string;
  preEntryDate?: string;
  startDate?: string;
  endDate?: string;
}) {
  return fetchWithAuth(`${BASE_URL}/academic-years`, {
    method: 'POST',
    body: JSON.stringify(data),
  });
}

export async function activateAcademicYear(id: string, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/academic-years/${id}/activate${qs}`, {
    method: 'POST',
  });
}

export async function closeAcademicYear(id: string, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/academic-years/${id}/close${qs}`, {
    method: 'POST',
  });
}

/**
 * PROMOTE — Clôture l'année active courante ET active la suivante en une seule
 * transaction. Crée aussi les enrollments PROMOTION pour chaque élève actif.
 * C'est l'action "Passer à l'année suivante".
 *
 * Différent de closeAcademicYear() qui refuse de clôturer l'année active.
 * Utiliser promoteAcademicYear() pour le workflow naturel fin d'année → rentrée.
 */
export async function promoteAcademicYear(id: string, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/academic-years/${id}/promote${qs}`, {
    method: 'POST',
  });
}

export async function generateNextAcademicYear(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/academic-years/generate-next${qs}`, {
    method: 'POST',
  });
}

export async function updateAcademicYear(id: string, data: {
  name?: string;
  label?: string;
  preEntryDate?: string;
  officialStartDate?: string;
  startDate?: string;
  endDate?: string;
}, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/academic-years/${id}${qs}`, {
    method: 'PUT',
    body: JSON.stringify(data),
  });
}

export async function deleteAcademicYear(id: string) {
  return fetchWithAuth(`${BASE_URL}/academic-years/${id}`, {
    method: 'DELETE',
  });
}

export async function duplicateAcademicYear(sourceId: string, data: {
  name: string;
  label: string;
  startDate: string;
  endDate: string;
  preEntryDate?: string;
  duplicateClasses?: boolean;
  duplicateFees?: boolean;
  duplicateSubjects?: boolean;
}) {
  return fetchWithAuth(`${BASE_URL}/academic-years/${sourceId}/duplicate`, {
    method: 'POST',
    body: JSON.stringify(data),
  });
}

// ============================================================================
// PÉRIODES ACADÉMIQUES (trimestres / semestres / séquences)
// ============================================================================

export type AcademicPeriodType = 'TRIMESTER' | 'SEMESTER' | 'SEQUENCE' | 'CUSTOM';

export interface AcademicPeriod {
  id: string;
  tenantId: string;
  academicYearId: string;
  name: string;
  type: AcademicPeriodType;
  periodOrder: number;
  startDate: string;
  endDate: string;
  isActive: boolean;
  isClosed: boolean;
  createdAt: string;
  updatedAt: string;
}

export async function getAcademicYearPeriods(academicYearId: string, tenantId?: string | null): Promise<AcademicPeriod[]> {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  const res = await fetchWithAuthNoCache(`${BASE_URL}/academic-years/${academicYearId}/periods${qs}`);
  return Array.isArray(res) ? res : [];
}

/** Crée les 3 trimestres par défaut pour une année qui n'a pas encore de périodes. */
export async function createDefaultAcademicPeriods(academicYearId: string, tenantId?: string | null): Promise<AcademicPeriod[]> {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  // ⚠️ La route BFF Next s'appelle « bootstrap » (le dossier create-default provoquait
  // PageNotFoundError avec le routeur Next) et proxifie vers Nest .../periods/create-default.
  // Appeler « create-default » ici renvoyait la page HTML 404 de Next →
  // « Unexpected token '<', "<!DOCTYPE "... is not valid JSON ».
  const res = await fetchWithAuth(`${BASE_URL}/academic-years/${academicYearId}/periods/bootstrap${qs}`, { method: 'POST' });
  return Array.isArray(res) ? res : [];
}

export async function getCurrentAcademicPeriod(academicYearId: string, tenantId?: string | null): Promise<AcademicPeriod | null> {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuthNoCache(`${BASE_URL}/academic-years/${academicYearId}/periods/current${qs}`);
}

export async function createAcademicPeriod(
  academicYearId: string,
  data: { name: string; type: AcademicPeriodType; periodOrder: number; startDate: string; endDate: string },
  tenantId?: string | null
) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/academic-years/${academicYearId}/periods${qs}`, {
    method: 'POST',
    body: JSON.stringify(data),
  });
}

export async function updateAcademicPeriod(
  id: string,
  data: { name?: string; type?: AcademicPeriodType; periodOrder?: number; startDate?: string; endDate?: string },
  tenantId?: string | null
) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/periods/${id}${qs}`, {
    method: 'PUT',
    body: JSON.stringify(data),
  });
}

export async function activateAcademicPeriod(id: string, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/periods/${id}/activate${qs}`, { method: 'POST' });
}

export async function closeAcademicPeriod(id: string, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/periods/${id}/close${qs}`, { method: 'POST' });
}

// ============================================================================
// CONFIGURATION DU CALENDRIER SCOLAIRE (par tenant)
// ============================================================================

export interface SchoolCalendarConfig {
  startMonth: number;
  preEntryWeekNumber: number;
  preEntryDayOfWeek: number;
  entryWeekOffset: number;
  endMonth: number;
  endDayOfWeek: number;
  quarter1EndMonth: number;
  quarter1EndDay: number;
  quarter2EndMonth: number;
  quarter2EndDay: number;
  quarter3EndMonth: number;
  quarter3EndDay: number;
}

export interface SchoolCalendarConfigResponse {
  config: SchoolCalendarConfig;
  isCustom: boolean;
  raw: any;
}

export async function getSchoolCalendarConfig(tenantId?: string | null): Promise<SchoolCalendarConfigResponse> {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuthNoCache(`${BASE_URL}/school-calendar-config${qs}`);
}

export async function updateSchoolCalendarConfig(
  data: Partial<SchoolCalendarConfig>,
  tenantId?: string | null,
) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/school-calendar-config${qs}`, {
    method: 'PUT',
    body: JSON.stringify(data),
  });
}

export async function resetSchoolCalendarConfig(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/school-calendar-config/reset${qs}`, {
    method: 'POST',
  });
}

// ============================================================================
// HISTORIQUE — ⭐ 2026-11-27 : getSettingsHistory SUPPRIMÉ (onglet Historique
// retiré définitivement des Paramètres, retour promoteur). Le backend continue
// d'écrire SettingsHistory à chaque changement (piste d'audit), seul l'accès
// lecture UI a été retiré.
// ============================================================================

// ============================================================================
// RÔLES & PERMISSIONS (RBAC multi-tenant)
// ============================================================================

function rolesQs(tenantId?: string | null) {
  return tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
}

/** Force la création des permissions et rôles système en BDD si absents (production, idempotent). */
export async function ensureRbacInitialized() {
  return fetchWithAuth(`${BASE_URL}/rbac/ensure-initialized`, { method: 'POST' });
}

export async function getRoles(tenantId?: string | null) {
  return fetchWithAuth(`${BASE_URL}/roles${rolesQs(tenantId)}`);
}

export async function getPermissions() {
  return fetchWithAuth(`${BASE_URL}/permissions`);
}

export async function getPermissionsGrouped() {
  return fetchWithAuth(`${BASE_URL}/permissions/grouped`);
}

export async function createRole(data: {
  name: string;
  description?: string;
  isSystemRole?: boolean;
  canAccessOrion?: boolean;
  canAccessAtlas?: boolean;
  allowedLevelIds?: string[];
  permissionIds?: string[];
}, tenantId?: string | null) {
  return fetchWithAuth(`${BASE_URL}/roles${rolesQs(tenantId)}`, {
    method: 'POST',
    body: JSON.stringify(data),
  });
}

export async function updateRole(roleId: string, data: {
  name?: string;
  description?: string;
  canAccessOrion?: boolean;
  canAccessAtlas?: boolean;
  allowedLevelIds?: string[];
}, tenantId?: string | null) {
  return fetchWithAuth(`${BASE_URL}/roles/${roleId}${rolesQs(tenantId)}`, {
    method: 'PUT',
    body: JSON.stringify(data),
  });
}

export async function deleteRole(roleId: string, tenantId?: string | null) {
  return fetchWithAuth(`${BASE_URL}/roles/${roleId}${rolesQs(tenantId)}`, {
    method: 'DELETE',
  });
}

export async function updateRolePermissions(roleId: string, permissionIds: string[], tenantId?: string | null) {
  return fetchWithAuth(`${BASE_URL}/roles/${roleId}/permissions${rolesQs(tenantId)}`, {
    method: 'PUT',
    body: JSON.stringify({ permissionIds }),
  });
}

/** Liste des utilisateurs du tenant avec leurs rôles (Paramètres → Utilisateurs & rôles) */
export async function getUsersWithRoles(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/users${qs}`);
}

/** Assigne un rôle à un utilisateur */
export async function assignRoleToUser(userId: string, roleId: string, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/users/${userId}/assign-role${qs}`, {
    method: 'POST',
    body: JSON.stringify({ roleId }),
  });
}

/** Révoque un rôle d'un utilisateur */
export async function revokeRoleFromUser(userId: string, roleId: string, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/users/${userId}/revoke-role${qs}`, {
    method: 'POST',
    body: JSON.stringify({ roleId }),
  });
}

// ============================================================================
// TESTS DE COMMUNICATION
// ============================================================================

export async function testSms() {
  return fetchWithAuth(`${BASE_URL}/communication/test-sms`, {
    method: 'POST',
  });
}

export async function testEmail() {
  return fetchWithAuth(`${BASE_URL}/communication/test-email`, {
    method: 'POST',
  });
}

export async function testWhatsapp() {
  return fetchWithAuth(`${BASE_URL}/communication/test-whatsapp`, {
    method: 'POST',
  });
}

// ============================================================================
// FACTURATION & ABONNEMENT SaaS
// ============================================================================

export async function getBillingSettings(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/billing${qs}`);
}

export async function getBillingSummary(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/billing/summary${qs}`);
}

export async function getAvailablePlans() {
  return fetchWithAuth(`${BASE_URL}/billing/plans`);
}

export async function updateBillingSettings(data: {
  billingCycle?: string;
  autoRenew?: boolean;
  bilingualEnabled?: boolean;
}, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/billing${qs}`, {
    method: 'PUT',
    body: JSON.stringify(data),
  });
}

export async function changePlan(planCode: string, tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/billing/change-plan${qs}`, {
    method: 'POST',
    body: JSON.stringify({ planCode }),
  });
}

export async function getBillingInvoices(options?: { status?: string; limit?: number }, tenantId?: string | null) {
  const params = new URLSearchParams();
  if (options?.status) params.append('status', options.status);
  if (options?.limit) params.append('limit', options.limit.toString());
  if (tenantId) params.append('tenant_id', tenantId);
  return fetchWithAuth(`${BASE_URL}/billing/invoices?${params.toString()}`);
}

export async function getFeaturesBillingImpact(tenantId?: string | null) {
  const qs = tenantId ? `?tenant_id=${encodeURIComponent(tenantId)}` : '';
  return fetchWithAuth(`${BASE_URL}/billing/features-impact${qs}`);
}

// ─── Devices / Appareils autorisés ───
// ⭐ 2026-11-27 — getDevices (/api/sync/devices) SUPPRIMÉ : le SyncController
//    n'a jamais exposé d'endpoint « devices » → 404 systématique. Les données
//    réelles viennent de getConnectedDevices (route BFF enfin créée).

export async function revokeDevice(deviceId: string) {
  return fetchWithAuth(`/api/auth/devices/${deviceId}`, {
    method: 'DELETE',
  });
}

/**
 * Récupère les appareils connectés récents (30 derniers jours par défaut)
 * avec filtre optionnel par période : 'month' | 'quarter' | 'year'
 */
export async function getConnectedDevices(
  options?: { period?: 'month' | 'quarter' | 'year' | '30d'; tenantId?: string | null },
) {
  const params = new URLSearchParams();
  if (options?.period) params.append('period', options.period);
  if (options?.tenantId) params.append('tenant_id', options.tenantId);
  return fetchWithAuth(`/api/auth/devices/connected?${params.toString()}`);
}

/**
 * Récupère l'historique complet des connexions (toutes dates confondues).
 * Inclut le nom de l'appareil, type, IP, user-agent, statut.
 * Paginé : page (1-indexed) + limit (default 50).
 */
export async function getLoginHistory(
  options?: {
    page?: number;
    limit?: number;
    userId?: string;
    action?: string;
    status?: string;
    tenantId?: string | null;
    from?: string; // ISO date
    to?: string; // ISO date
  },
) {
  const params = new URLSearchParams();
  if (options?.page) params.append('page', String(options.page));
  if (options?.limit) params.append('limit', String(options.limit));
  if (options?.userId) params.append('userId', options.userId);
  if (options?.action) params.append('action', options.action);
  if (options?.status) params.append('status', options.status);
  if (options?.tenantId) params.append('tenant_id', options.tenantId);
  if (options?.from) params.append('from', options.from);
  if (options?.to) params.append('to', options.to);
  return fetchWithAuth(`/api/auth/devices/login-history?${params.toString()}`);
}

/**
 * Approuve manuellement un appareil en attente (validation admin).
 */
export async function approveDevice(deviceId: string) {
  return fetchWithAuth(`/api/auth/devices/${deviceId}/approve`, {
    method: 'POST',
  });
}
