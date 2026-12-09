/**
 * ============================================================================
 * DOCUMENT HEADER (WEB) — EN-TÊTES OFFICIELS PAR PAYS (SOUS-RÉGION)
 * ============================================================================
 *
 * ⭐ 2026-12-04 (batch 212) — demande du promoteur : extension à la
 * sous-région (Côte d'Ivoire, Togo, Niger, Burkina Faso, Mali, Sénégal).
 * Tous les documents générés côté web (exports Excel/PDF élèves, finance,
 * RH, bulletins, carte élève…) doivent refléter LE PAYS de l'école tenante :
 * « République du [pays] » + ministère de tutelle selon le palier
 * (maternelle/primaire vs secondaire).
 *
 * Miroir EXACT du DocumentHeaderService côté API
 * (apps/api-server/src/common/services/document-header.service.ts) — les
 * noms de ministères sont ceux des sites gouvernementaux (12/2026).
 *
 * Source du pays : contexte tenant (/context/bootstrap → tenant.country).
 * Résolu de façon SYNCHRONE via le cache offline (offlineCacheService) ou le
 * snapshot global window.__academiaTenantCountry posé par TenantContext.
 * Fallback : Bénin (compatibilité écoles existantes).
 * ============================================================================
 */

export type DocumentTutelleTier = 'PRESCHOOL' | 'PRIMARY' | 'SECONDARY';

export interface WebDocumentHeader {
  republicLabel: string;
  ministry: string;
  countryCode: string;
  countryName: string;
  flagSvg: string;
}

/** Indicatif + longueur du numéro national par code pays (signup/onboarding). */
export const COUNTRY_PHONE_SPECS: Record<string, { prefix: string; nationalLength: number }> = {
  BJ: { prefix: '+229', nationalLength: 10 },
  TG: { prefix: '+228', nationalLength: 8 },
  CI: { prefix: '+225', nationalLength: 10 },
  SN: { prefix: '+221', nationalLength: 9 },
  ML: { prefix: '+223', nationalLength: 8 },
  NE: { prefix: '+227', nationalLength: 8 },
  BF: { prefix: '+226', nationalLength: 8 },
};

/** Nom officiel de la République par code pays. */
const REPUBLIC_LABELS: Record<string, string> = {
  BJ: 'République du Bénin',
  CI: 'République de Côte d\u2019Ivoire',
  TG: 'République togolaise',
  SN: 'République du Sénégal',
  ML: 'République du Mali',
  NE: 'République du Niger',
  BF: 'République du Burkina Faso',
};

/** Ministère de tutelle par pays × palier (noms officiels 12/2026). */
const MINISTRIES: Record<string, Record<'PRESCHOOL' | 'PRIMARY' | 'SECONDARY', string>> = {
  BJ: {
    PRESCHOOL: 'Ministère des Enseignements Maternel et Primaire',
    PRIMARY: 'Ministère des Enseignements Maternel et Primaire',
    SECONDARY:
      'Ministère de l\u2019Enseignement Secondaire, de la Formation Technique et Professionnelle, de la Reconversion et l\u2019Insertion des Jeunes',
  },
  CI: {
    PRESCHOOL:
      'Ministère de l\u2019Éducation Nationale, de l\u2019Alphabétisation et de l\u2019Enseignement Technique',
    PRIMARY:
      'Ministère de l\u2019Éducation Nationale, de l\u2019Alphabétisation et de l\u2019Enseignement Technique',
    SECONDARY:
      'Ministère de l\u2019Éducation Nationale, de l\u2019Alphabétisation et de l\u2019Enseignement Technique',
  },
  TG: {
    PRESCHOOL:
      'Ministère des Enseignements Primaire, Secondaire, Technique et de l\u2019Artisanat',
    PRIMARY:
      'Ministère des Enseignements Primaire, Secondaire, Technique et de l\u2019Artisanat',
    SECONDARY:
      'Ministère des Enseignements Primaire, Secondaire, Technique et de l\u2019Artisanat',
  },
  NE: {
    PRESCHOOL: 'Ministère de l\u2019Éducation Nationale',
    PRIMARY: 'Ministère de l\u2019Éducation Nationale',
    SECONDARY: 'Ministère des Enseignements Secondaire et Supérieur',
  },
  BF: {
    PRESCHOOL:
      'Ministère de l\u2019Éducation Nationale, de l\u2019Alphabétisation et de la Promotion des Langues Nationales',
    PRIMARY:
      'Ministère de l\u2019Éducation Nationale, de l\u2019Alphabétisation et de la Promotion des Langues Nationales',
    SECONDARY:
      'Ministère de l\u2019Enseignement Secondaire et de la Formation Professionnelle et Technique',
  },
  ML: {
    PRESCHOOL: 'Ministère de l\u2019Éducation Nationale',
    PRIMARY: 'Ministère de l\u2019Éducation Nationale',
    SECONDARY: 'Ministère de l\u2019Éducation Nationale',
  },
  SN: {
    PRESCHOOL: 'Ministère de l\u2019Éducation Nationale',
    PRIMARY: 'Ministère de l\u2019Éducation Nationale',
    SECONDARY: 'Ministère de l\u2019Éducation Nationale',
  },
};

/** Drapeaux SVG (75×50) par code pays. */
const FLAG_SVGS: Record<string, string> = {
  BJ: '<svg xmlns="http://www.w3.org/2000/svg" width="60" height="40" viewBox="0 0 75 50"><rect width="30" height="50" fill="#008751"/><rect x="30" width="45" height="25" fill="#FCD116"/><rect x="30" y="25" width="45" height="25" fill="#E8112D"/></svg>',
  CI: '<svg xmlns="http://www.w3.org/2000/svg" width="60" height="40" viewBox="0 0 75 50"><rect width="25" height="50" fill="#ffffff"/><rect x="25" width="25" height="50" fill="#F77F00"/><rect x="50" width="25" height="50" fill="#009E60"/></svg>',
  TG: '<svg xmlns="http://www.w3.org/2000/svg" width="60" height="40" viewBox="0 0 75 50"><rect width="75" height="10" fill="#006A4E"/><rect y="10" width="75" height="10" fill="#FFCE00"/><rect y="20" width="75" height="10" fill="#006A4E"/><rect y="30" width="75" height="10" fill="#FFCE00"/><rect y="40" width="75" height="10" fill="#006A4E"/><rect width="30" height="30" fill="#D21034"/><path d="M15 8.5l1.76 5.4h5.68l-4.6 3.34 1.76 5.4L15 19.3l-4.6 3.34 1.76-5.4-4.6-3.34h5.68z" fill="#ffffff"/></svg>',
  SN: '<svg xmlns="http://www.w3.org/2000/svg" width="60" height="40" viewBox="0 0 75 50"><rect width="25" height="50" fill="#00853F"/><rect x="25" width="25" height="50" fill="#FDEF42"/><rect x="50" width="25" height="50" fill="#E31B23"/><path d="M37.5 20l1.7 5.23h5.5l-4.45 3.23 1.7 5.23-4.45-3.23-4.45 3.23 1.7-5.23-4.45-3.23h5.5z" fill="#00853F"/></svg>',
  ML: '<svg xmlns="http://www.w3.org/2000/svg" width="60" height="40" viewBox="0 0 75 50"><rect width="25" height="50" fill="#14B53A"/><rect x="25" width="25" height="50" fill="#FCD116"/><rect x="50" width="25" height="50" fill="#CE1126"/></svg>',
  NE: '<svg xmlns="http://www.w3.org/2000/svg" width="60" height="40" viewBox="0 0 75 50"><rect width="75" height="16.67" fill="#E05206"/><rect y="16.67" width="75" height="16.66" fill="#ffffff"/><rect y="33.33" width="75" height="16.67" fill="#0DB02B"/><circle cx="37.5" cy="25" r="7" fill="#E05206"/></svg>',
  BF: '<svg xmlns="http://www.w3.org/2000/svg" width="60" height="40" viewBox="0 0 75 50"><rect width="75" height="25" fill="#EF2B2D"/><rect y="25" width="75" height="25" fill="#009E49"/><path d="M37.5 21l1.9 5.85h6.15l-4.98 3.62 1.9 5.86-4.97-3.61-4.97 3.61 1.9-5.86-4.98-3.62h6.15z" fill="#FCD116"/></svg>',
};

/**
 * Snapshot global posé par TenantContext à chaque chargement du contexte
 * (voir TenantContextProvider — setTenantCountrySnapshot) ; utilisé par les
 * générateurs d'exports (fonctions synchrones hors React).
 */
declare global {
  interface Window {
    __academiaTenantCountry?: { code: string; name: string } | null;
  }
}

/** Lit le code pays du tenant courant (synchrone — cache offline / snapshot global). */
export function resolveCurrentCountryCode(): string | null {
  if (typeof window === 'undefined') return null;
  // 1. Snapshot posé par le TenantContext (source de vérité la plus fraîche)
  if (window.__academiaTenantCountry?.code) return window.__academiaTenantCountry.code;
  // 2. Cache offline du contexte bootstrap
  try {
    const cached = (window as any)?.offlineCacheService?.getCachedContext?.();
    const code = cached?.tenant?.country?.code;
    if (code) return code;
  } catch {
    /* cache indisponible */
  }
  return null;
}

/**
 * En-tête officiel pour le tenant courant (ou Bénin par défaut).
 * @param tier palier de tutelle du document (PRESCHOOL/PRIMARY/SECONDARY)
 */
export function buildDocumentHeaderForCurrentTenant(
  tier: DocumentTutelleTier = 'PRIMARY',
): WebDocumentHeader {
  const code = resolveCurrentCountryCode() || 'BJ';
  const entry = MINISTRIES[code] || MINISTRIES.BJ;
  return {
    republicLabel: REPUBLIC_LABELS[code] || REPUBLIC_LABELS.BJ,
    ministry: entry[tier] || entry.PRIMARY,
    countryCode: code,
    countryName: REPUBLIC_LABELS[code] || 'Bénin',
    flagSvg: FLAG_SVGS[code] || FLAG_SVGS.BJ,
  };
}

/** En-tête pour un code pays explicite (onboarding, wizards…). */
export function buildDocumentHeaderForCountry(
  countryCode: string | null | undefined,
  tier: DocumentTutelleTier = 'PRIMARY',
): WebDocumentHeader {
  const code = countryCode || 'BJ';
  const entry = MINISTRIES[code] || MINISTRIES.BJ;
  return {
    republicLabel: REPUBLIC_LABELS[code] || REPUBLIC_LABELS.BJ,
    ministry: entry[tier] || entry.PRIMARY,
    countryCode: code,
    countryName: REPUBLIC_LABELS[code] || 'Bénin',
    flagSvg: FLAG_SVGS[code] || FLAG_SVGS.BJ,
  };
}

/** Normalise un nom de pays (texte du wizard) vers le code ISO 2. */
export function countryNameToCode(name: string | null | undefined): string | null {
  if (!name) return null;
  const n = name.trim().toLowerCase();
  const map: Record<string, string> = {
    'bénin': 'BJ', benin: 'BJ',
    "côte d'ivoire": 'CI', 'cote d\'ivoire': 'CI', 'côte d’ivoire': 'CI',
    'togo': 'TG',
    'sénégal': 'SN', 'senegal': 'SN',
    'mali': 'ML',
    'niger': 'NE',
    'burkina faso': 'BF', 'burkina': 'BF',
  };
  return map[n] || null;
}

/** Drapeau d'un pays en data-URL (utilisé dans les documents HTML). */
export function countryFlagDataUrl(countryCode?: string | null): string {
  const code = countryCode || 'BJ';
  const svg = FLAG_SVGS[code] || FLAG_SVGS.BJ;
  return `data:image/svg+xml;base64,${typeof btoa !== 'undefined' ? btoa(unescape(encodeURIComponent(svg))) : Buffer.from(svg).toString('base64')}`;
}
