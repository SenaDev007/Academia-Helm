/**
 * ============================================================================
 * DOCUMENT HEADER SERVICE — EN-TÊTES OFFICIELS PAR PAYS (SOUS-RÉGION)
 * ============================================================================
 *
 * ⭐ 2026-12-04 (batch 212) — demande du promoteur : Academia Helm s'étend à
 * la sous-région (Côte d'Ivoire, Togo, Niger, Burkina Faso, Mali, Sénégal).
 * Tous les documents générés (élèves & scolarité, finance, RH, examens,
 * modules complémentaires…) doivent refléter LE PAYS DE L'ÉCOLE TENANTE :
 *
 *   « Au lieu de République du Bénin, ça doit être République du pays en
 *    question. Et on doit aller chercher, quand c'est la maternelle et le
 *    primaire dans ces pays, quel est le ministère en charge ; quand c'est
 *    le secondaire, quel est le ministère en charge — pour que ça soit
 *    vraiment automatique. »
 *
 * Ce service est LA SOURCE UNIQUE des en-têtes :
 *   - libellé de la République (officiel) ;
 *   - ministère de tutelle selon PAYS × PALIER (maternelle/primaire vs
 *     secondaire) — noms officiels vérifiés 12/2026 sur les sites
 *     gouvernementaux (gouv.ci, enseignementsecondaire.gouv.bj, education.gov.bf,
 *     enseignement.gov.tg, men.gov.sn, education.gouv.ne) ;
 *   - drapeau du pays en SVG data-URL (même mécanique que l'ancien drapeau
 *     béninois inline).
 *
 * Résolution du pays : tenant.countryId → Country (table countries).
 * Fallback : Bénin (compatibilité des écoles existantes sans pays).
 *
 * ⭐ Sources des noms de ministères (12/2026) :
 *   BJ  Mat./Prim. : Ministère des Enseignements Maternel et Primaire
 *       Secondaire  : Ministère de l'Enseignement Secondaire, de la Formation
 *                     Technique et Professionnelle, de la Reconversion et
 *                     l'Insertion des Jeunes
 *   CI  (tous paliers, un seul ministère — education.gouv.ci couvre
 *       préscolaire, primaire ET secondaire) :
 *       Ministère de l'Éducation Nationale, de l'Alphabétisation et de
 *       l'Enseignement Technique (décret 2026-509 du 05/08/2026)
 *   TG  (tous paliers) : Ministère des Enseignements Primaire, Secondaire,
 *       Technique et de l'Artisanat
 *   NE  Prim. : Ministère de l'Éducation Nationale
 *       Sec.  : Ministère des Enseignements Secondaire et Supérieur
 *   BF  Prim. : Ministère de l'Éducation Nationale, de l'Alphabétisation et
 *       de la Promotion des Langues Nationales
 *       Sec.  : Ministère de l'Enseignement Secondaire et de la Formation
 *               Professionnelle et Technique
 *   ML  (tous paliers) : Ministère de l'Éducation Nationale
 *   SN  (tous paliers) : Ministère de l'Éducation Nationale
 * ============================================================================
 */

import { Injectable, Logger } from '@nestjs/common';
import { PrismaService } from '../../database/prisma.service';

/** Palier de tutelle demandé par un générateur de document. */
export type DocumentTutelleTier = 'PRESCHOOL' | 'PRIMARY' | 'SECONDARY';

export interface DocumentHeader {
  /** « République du Bénin », « République de Côte d'Ivoire », … */
  republicLabel: string;
  /** Ministère de tutelle du pays, selon le palier. */
  ministry: string;
  /** Code ISO 2 du pays (BJ/TG/CI/NE/BF/ML/SN). */
  countryCode: string;
  /** Nom du pays (selon la table countries). */
  countryName: string;
  /** Drapeau du pays en data-URL SVG (prêt pour un <img src>). */
  flagDataUrl: string;
  /** Devise du pays (XOF pour toute la zone UEMOA/UEMOA-West). */
  currencyCode: string;
}

/** Indicatif téléphonique + longueur du numéro NATIONAL par pays (batch 212). */
export const COUNTRY_PHONE_SPECS: Record<
  string,
  { prefix: string; nationalLength: number }
> = {
  BJ: { prefix: '+229', nationalLength: 10 },
  TG: { prefix: '+228', nationalLength: 8 },
  CI: { prefix: '+225', nationalLength: 10 },
  SN: { prefix: '+221', nationalLength: 9 },
  ML: { prefix: '+223', nationalLength: 8 },
  NE: { prefix: '+227', nationalLength: 8 },
  BF: { prefix: '+226', nationalLength: 8 },
};

/** Libellé officiel de la République par code pays. */
const REPUBLIC_LABELS: Record<string, string> = {
  BJ: 'République du Bénin',
  CI: 'République de Côte d\u2019Ivoire',
  TG: 'République togolaise',
  SN: 'République du Sénégal',
  ML: 'République du Mali',
  NE: 'République du Niger',
  BF: 'République du Burkina Faso',
};

/** Ministères de tutelle par pays × palier (noms officiels 12/2026). */
const MINISTRIES: Record<string, Record<DocumentTutelleTier | 'ALL', string>> = {
  BJ: {
    PRESCHOOL: 'Ministère des Enseignements Maternel et Primaire',
    PRIMARY: 'Ministère des Enseignements Maternel et Primaire',
    SECONDARY:
      'Ministère de l\u2019Enseignement Secondaire, de la Formation Technique et Professionnelle, de la Reconversion et l\u2019Insertion des Jeunes',
    ALL: '',
  },
  CI: {
    PRESCHOOL:
      'Ministère de l\u2019Éducation Nationale, de l\u2019Alphabétisation et de l\u2019Enseignement Technique',
    PRIMARY:
      'Ministère de l\u2019Éducation Nationale, de l\u2019Alphabétisation et de l\u2019Enseignement Technique',
    SECONDARY:
      'Ministère de l\u2019Éducation Nationale, de l\u2019Alphabétisation et de l\u2019Enseignement Technique',
    ALL: '',
  },
  TG: {
    PRESCHOOL:
      'Ministère des Enseignements Primaire, Secondaire, Technique et de l\u2019Artisanat',
    PRIMARY:
      'Ministère des Enseignements Primaire, Secondaire, Technique et de l\u2019Artisanat',
    SECONDARY:
      'Ministère des Enseignements Primaire, Secondaire, Technique et de l\u2019Artisanat',
    ALL: '',
  },
  NE: {
    PRESCHOOL: 'Ministère de l\u2019Éducation Nationale',
    PRIMARY: 'Ministère de l\u2019Éducation Nationale',
    SECONDARY: 'Ministère des Enseignements Secondaire et Supérieur',
    ALL: '',
  },
  BF: {
    PRESCHOOL:
      'Ministère de l\u2019Éducation Nationale, de l\u2019Alphabétisation et de la Promotion des Langues Nationales',
    PRIMARY:
      'Ministère de l\u2019Éducation Nationale, de l\u2019Alphabétisation et de la Promotion des Langues Nationales',
    SECONDARY:
      'Ministère de l\u2019Enseignement Secondaire et de la Formation Professionnelle et Technique',
    ALL: '',
  },
  ML: {
    PRESCHOOL: 'Ministère de l\u2019Éducation Nationale',
    PRIMARY: 'Ministère de l\u2019Éducation Nationale',
    SECONDARY: 'Ministère de l\u2019Éducation Nationale',
    ALL: '',
  },
  SN: {
    PRESCHOOL: 'Ministère de l\u2019Éducation Nationale',
    PRIMARY: 'Ministère de l\u2019Éducation Nationale',
    SECONDARY: 'Ministère de l\u2019Éducation Nationale',
    ALL: '',
  },
};

/** Drapeaux SVG (75×50) par code pays — data-URL, même mécanique qu'avant. */
const FLAG_SVGS: Record<string, string> = {
  BJ: `<svg xmlns="http://www.w3.org/2000/svg" width="60" height="40" viewBox="0 0 75 50"><rect width="30" height="50" fill="#008751"/><rect x="30" width="45" height="25" fill="#FCD116"/><rect x="30" y="25" width="45" height="25" fill="#E8112D"/></svg>`,
  CI: `<svg xmlns="http://www.w3.org/2000/svg" width="60" height="40" viewBox="0 0 75 50"><rect width="25" height="50" fill="#ffffff"/><rect x="25" width="25" height="50" fill="#F77F00"/><rect x="50" width="25" height="50" fill="#009E60"/></svg>`,
  TG: `<svg xmlns="http://www.w3.org/2000/svg" width="60" height="40" viewBox="0 0 75 50"><rect width="75" height="10" fill="#006A4E"/><rect y="10" width="75" height="10" fill="#FFCE00"/><rect y="20" width="75" height="10" fill="#006A4E"/><rect y="30" width="75" height="10" fill="#FFCE00"/><rect y="40" width="75" height="10" fill="#006A4E"/><rect width="30" height="30" fill="#D21034"/><path d="M15 8.5l1.76 5.4h5.68l-4.6 3.34 1.76 5.4L15 19.3l-4.6 3.34 1.76-5.4-4.6-3.34h5.68z" fill="#ffffff"/></svg>`,
  SN: `<svg xmlns="http://www.w3.org/2000/svg" width="60" height="40" viewBox="0 0 75 50"><rect width="25" height="50" fill="#00853F"/><rect x="25" width="25" height="50" fill="#FDEF42"/><rect x="50" width="25" height="50" fill="#E31B23"/><path d="M37.5 20l1.7 5.23h5.5l-4.45 3.23 1.7 5.23-4.45-3.23-4.45 3.23 1.7-5.23-4.45-3.23h5.5z" fill="#00853F"/></svg>`,
  ML: `<svg xmlns="http://www.w3.org/2000/svg" width="60" height="40" viewBox="0 0 75 50"><rect width="25" height="50" fill="#14B53A"/><rect x="25" width="25" height="50" fill="#FCD116"/><rect x="50" width="25" height="50" fill="#CE1126"/></svg>`,
  NE: `<svg xmlns="http://www.w3.org/2000/svg" width="60" height="40" viewBox="0 0 75 50"><rect width="75" height="16.67" fill="#E05206"/><rect y="16.67" width="75" height="16.66" fill="#ffffff"/><rect y="33.33" width="75" height="16.67" fill="#0DB02B"/><circle cx="37.5" cy="25" r="7" fill="#E05206"/></svg>`,
  BF: `<svg xmlns="http://www.w3.org/2000/svg" width="60" height="40" viewBox="0 0 75 50"><rect width="75" height="25" fill="#EF2B2D"/><rect y="25" width="75" height="25" fill="#009E49"/><path d="M37.5 21l1.9 5.85h6.15l-4.98 3.62 1.9 5.86-4.97-3.61-4.97 3.61 1.9-5.86-4.98-3.62h6.15z" fill="#FCD116"/></svg>`,
};

/**
 * ⭐ Batch 213 — nom français du pays → code ISO 2 (fonction PURE, sans
 *    injection) : utilisée par le CONTRAT d'abonnement (le pays vient du
 *    DRAFT d'onboarding — le tenant n'existe pas encore à la génération).
 */
export function countryCodeForNamePure(countryName?: string | null): string {
  const n = (countryName || '').trim().toLowerCase();
  if (!n) return 'BJ';
  const map: Record<string, string> = {
    'bénin': 'BJ', benin: 'BJ',
    'côte d\u2019ivoire': 'CI', 'côte d\'ivoire': 'CI', 'cote d\'ivoire': 'CI', 'côte d’ivoire': 'CI',
    togo: 'TG', 'sénégal': 'SN', senegal: 'SN', mali: 'ML', niger: 'NE',
    'burkina faso': 'BF', burkina: 'BF',
  };
  return map[n] || 'BJ';
}

/** ⭐ Batch 213 — libellé de la République depuis le nom du pays (fonction pure). */
export function republicLabelForCountryNamePure(countryName?: string | null): string {
  return REPUBLIC_LABELS[countryCodeForNamePure(countryName)] || REPUBLIC_LABELS.BJ;
}

/** ⭐ Batch 213 — nom d'affichage du pays (sans formule « République ») — pur. */
export function countryDisplayNamePure(countryName?: string | null): string {
  const code = countryCodeForNamePure(countryName);
  const names: Record<string, string> = {
    BJ: 'Bénin', CI: 'Côte d\u2019Ivoire', TG: 'Togo', SN: 'Sénégal',
    ML: 'Mali', NE: 'Niger', BF: 'Burkina Faso',
  };
  return names[code] || (countryName || '').trim() || 'Bénin';
}

const FALLBACK_COUNTRY_CODE = 'BJ'; // Compatibilité écoles existantes sans pays

@Injectable()
export class DocumentHeaderService {
  private readonly logger = new Logger(DocumentHeaderService.name);
  /** tenantId → { countryCode, countryName, currencyCode } (cache 5 min). */
  private readonly cache = new Map<
    string,
    { data: { countryCode: string; countryName: string; currencyCode: string }; at: number }
  >();
  private readonly CACHE_TTL_MS = 5 * 60 * 1000;

  constructor(private readonly prisma: PrismaService) {}

  /**
   * En-tête officiel complet pour UN document de l'école tenante.
   *
   * @param tenantId   l'école tenante
   * @param tier       palier de tutelle (PRESCHOOL/PRIMARY → ministère
   *                   maternel/primaire du pays, SECONDARY → ministère
   *                   secondaire du pays)
   */
  async getDocumentHeader(
    tenantId: string,
    tier: DocumentTutelleTier = 'PRIMARY',
  ): Promise<DocumentHeader> {
    const country = await this.resolveCountry(tenantId);
    const code = country?.countryCode || FALLBACK_COUNTRY_CODE;
    const ministryEntry = MINISTRIES[code];
    const ministry =
      ministryEntry?.[tier] || ministryEntry?.PRIMARY || MINISTRIES.BJ.PRIMARY;

    return {
      republicLabel: REPUBLIC_LABELS[code] || REPUBLIC_LABELS.BJ,
      ministry,
      countryCode: code,
      countryName: country?.countryName || 'Bénin',
      flagDataUrl: this.flagDataUrl(code),
      currencyCode: country?.currencyCode || 'XOF',
    };
  }

  /** Libellé de la République du pays de l'école (méthode légère). */
  async getRepublicLabel(tenantId: string): Promise<string> {
    const country = await this.resolveCountry(tenantId);
    const code = country?.countryCode || FALLBACK_COUNTRY_CODE;
    return REPUBLIC_LABELS[code] || REPUBLIC_LABELS.BJ;
  }

  /**
   * ⭐ Batch 213 — libellé de la République depuis le NOM FRANÇAIS du pays
   *    (sans tenant) : utilisé par le CONTRAT d'abonnement, dont le pays
   *    vient du DRAFT d'onboarding — le tenant n'existe pas encore à la
   *    génération du contrat. Délègue à la fonction pure du module.
   */
  republicLabelForCountryName(countryName?: string | null): string {
    return republicLabelForCountryNamePure(countryName);
  }

  /** ⭐ Batch 213 — nom d'affichage du pays (sans « République ») — délègue à la fonction pure. */
  countryDisplayName(countryName?: string | null): string {
    return countryDisplayNamePure(countryName);
  }

  /** ⭐ Batch 213 — nom français du pays → code ISO 2 (délègue à la fonction pure). */
  countryCodeForName(countryName?: string | null): string {
    return countryCodeForNamePure(countryName);
  }

  /** Ministère de tutelle selon le palier (méthode légère). */
  async getMinistry(tenantId: string, tier: DocumentTutelleTier = 'PRIMARY'): Promise<string> {
    const country = await this.resolveCountry(tenantId);
    const code = country?.countryCode || FALLBACK_COUNTRY_CODE;
    const entry = MINISTRIES[code];
    return entry?.[tier] || entry?.PRIMARY || MINISTRIES.BJ.PRIMARY;
  }

  /** Drapeau du pays en data-URL (fallback : Bénin). */
  flagDataUrl(countryCode?: string): string {
    const code = countryCode || FALLBACK_COUNTRY_CODE;
    const svg = FLAG_SVGS[code] || FLAG_SVGS.BJ;
    return `data:image/svg+xml;base64,${Buffer.from(svg).toString('base64')}`;
  }

  /**
   * Résout le pays de l'école (tenant.countryId → Country).
   * Cache 5 min — le pays d'une école ne change pas de session à session.
   */
  async resolveCountry(tenantId: string): Promise<{
    countryCode: string;
    countryName: string;
    currencyCode: string;
  } | null> {
    const cached = this.cache.get(tenantId);
    if (cached && Date.now() - cached.at < this.CACHE_TTL_MS) {
      return cached.data;
    }
    try {
      const tenant = await this.prisma.tenant.findUnique({
        where: { id: tenantId },
        select: {
          countryId: true,
          country: { select: { code: true, name: true, currencyCode: true } },
        },
      });
      if (!tenant?.country) {
        return null; // fallback Bénin côté appelant
      }
      const data = {
        countryCode: tenant.country.code,
        countryName: tenant.country.name,
        currencyCode: tenant.country.currencyCode || 'XOF',
      };
      this.cache.set(tenantId, { data, at: Date.now() });
      return data;
    } catch (err: any) {
      this.logger.warn(
        `Résolution du pays impossible pour tenant ${tenantId} (fallback Bénin) : ${err?.message}`,
      );
      return null;
    }
  }
}
