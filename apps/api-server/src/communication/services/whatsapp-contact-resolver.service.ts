/**
 * ============================================================================
 * WHATSAPP CONTACT RESOLVER — contact DYNAMIQUE par module et niveau scolaire
 * ============================================================================
 * Directive promoteur (2026-12-20) : le numéro affiché dans les modèles
 * (« WhatsApp de l'école : {{x}} » / « Appeler l'école : {{y}} ») ne doit plus
 * être le numéro générique de l'établissement mais celui du bon interlocuteur,
 * récupéré DYNAMIQUEMENT selon le module émetteur et le niveau scolaire de
 * l'élève (le module RH « connaît » qui occupe chaque poste) :
 *
 *   - finance (encaissements, reçus, boutique, relances, mise en demeure)
 *       → SECRÉTAIRE COMPTABLE ou COMPTABLE du niveau scolaire de l'élève ;
 *   - students (absences, admissions, inscriptions, sanctions, identifiants)
 *       → SECRÉTAIRE (ou SECRÉTAIRE COMPTABLE) du niveau scolaire de l'élève ;
 *   - exams (bulletins, examens)
 *       → DIRECTEUR / DIRECTRICE du niveau scolaire de l'élève ;
 *   - hr (candidatures, entretiens, tests, embauches, contrats…)
 *       → RECRUTEUR configuré dans l'onglet Recruteur du module RH
 *         (recruiter_profiles — promoteur ou RH dédié), sinon poste Promoteur ;
 *   - autre module ou aucun interlocuteur trouvé
 *       → null (le service central garde le numéro de l'établissement).
 *
 * Priorité de recherche des postes : niveau scolaire de l'élève D'ABORD
 * (staff.school_level_id), puis établissement entier (même poste).
 * Le téléphone est normalisé en E.164 via WhatsappPhoneService (multi-pays,
 * indicatif jamais codé en dur).
 * ============================================================================
 */
import { Injectable, Logger } from '@nestjs/common';
import { PrismaService } from '../../database/prisma.service';
import { WhatsappPhoneService } from './whatsapp-phone.service';

export interface ContactResolution {
  /** Téléphone au format E.164 (ex. +2290195280086). */
  phoneDisplay: string;
  /** Lien wa.me sans « + » (ex. https://wa.me/2290195280086). */
  whatsappLink: string;
  /** Nom du contact trouvé (traçabilité / historique). */
  contactName: string;
  /** Poste ou profil d'origine de la résolution. */
  source: string;
}

interface PositionRule {
  /** Mots-clés TOUS requis dans le poste (normalisé sans accents). */
  must: string[];
  /** Mots-clés AUCUN requis (exclusions). */
  none?: string[];
}

/** Règles de poste par module, dans l'ordre de priorité (directive promoteur). */
const POSITION_RULES: Record<string, PositionRule[]> = {
  // Finance & économat : secrétaire comptable d'abord, puis comptable du niveau.
  finance: [{ must: ['secretaire comptable'] }, { must: ['comptable'] }],
  // Élèves & scolarité : secrétaire (hors comptable) puis secrétaire comptable.
  students: [
    { must: ['secretaire'], none: ['comptable'] },
    { must: ['secretaire'] },
  ],
  // Examens & bulletins : directeur / directrice du niveau.
  exams: [{ must: ['directeur'] }, { must: ['directrice'] }],
};

/** Modules qui résolvent un contact dynamique. */
export const CONTACT_AWARE_MODULES = ['finance', 'students', 'exams', 'hr'];

/** Poste normalisé : minuscules, sans accents, espaces compactés. */
function normalizePosition(value: string | null | undefined): string {
  return String(value || '')
    .toLowerCase()
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/\s+/g, ' ')
    .trim();
}

function matchesRule(position: string, rule: PositionRule): boolean {
  const ok = rule.must.every((kw) => position.includes(kw));
  if (!ok) return false;
  if (rule.none?.some((kw) => position.includes(kw))) return false;
  return true;
}

@Injectable()
export class WhatsAppContactResolverService {
  private readonly logger = new Logger(WhatsAppContactResolverService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly phone: WhatsappPhoneService,
  ) {}

  /**
   * Résout le contact WhatsApp du bon interlocuteur pour un envoi donné.
   * Retourne null si aucun interlocuteur avec téléphone n'est trouvé —
   * l'appelant (service central) retombe alors sur le numéro de l'école.
   */
  async resolve(params: {
    tenantId: string;
    module: string;
    studentId?: string | null;
    schoolLevelId?: string | null;
  }): Promise<ContactResolution | null> {
    try {
      if (params.module === 'hr') {
        return await this.resolveRecruiter(params.tenantId);
      }
      const rule = POSITION_RULES[params.module];
      if (!rule) return null;

      // Niveau scolaire : fourni, ou déduit de l'élève (student.school_level_id).
      let levelId = params.schoolLevelId || null;
      if (!levelId && params.studentId) {
        const student = await this.prisma.student.findUnique({
          where: { id: params.studentId },
          select: { schoolLevelId: true },
        }).catch(() => null);
        levelId = student?.schoolLevelId || null;
      }

      // 1. Poste au niveau scolaire de l'élève, 2. même poste à l'échelle de
      //    l'établissement (école avec un seul comptable par ex.).
      if (levelId) {
        const atLevel = await this.findStaffByRules(params.tenantId, rule, levelId);
        if (atLevel) return atLevel;
      }
      return await this.findStaffByRules(params.tenantId, rule, null);
    } catch (e: any) {
      this.logger.warn(`resolve(${params.module}) : ${e?.message}`);
      return null;
    }
  }

  /** Module RH : onglet Recruteur (recruiter_profiles), sinon poste Promoteur. */
  private async resolveRecruiter(tenantId: string): Promise<ContactResolution | null> {
    const recruiter = await this.prisma.recruiterProfile.findFirst({
      where: { tenantId, isActive: true },
      select: { fullName: true, phone: true, functionLabel: true },
    }).catch(() => null);
    if (recruiter?.phone) {
      const norm = await this.normalizePhone(tenantId, recruiter.phone);
      if (norm) {
        return {
          phoneDisplay: norm,
          whatsappLink: `https://wa.me/${norm.replace(/\+/g, '')}`,
          contactName: recruiter.fullName || recruiter.functionLabel || 'Recruteur',
          source: 'recruiter_profile',
        };
      }
    }
    // Repli : staff au poste de Promoteur / Fondateur.
    return await this.findStaffByRules(
      tenantId,
      [{ must: ['promoteur'] }, { must: ['fondateur'] }],
      null,
    );
  }

  /** Cherche le staff dont le poste matche la 1ʳᵉ règle satisfaite (par priorité). */
  private async findStaffByRules(
    tenantId: string,
    rules: PositionRule[],
    schoolLevelId: string | null,
  ): Promise<ContactResolution | null> {
    const staff = await this.prisma.staff.findMany({
      where: {
        tenantId,
        phone: { not: null },
        position: { not: null },
        ...(schoolLevelId ? { schoolLevelId } : {}),
      },
      select: { firstName: true, lastName: true, phone: true, position: true },
    }).catch(() => [] as Array<{ firstName: string; lastName: string; phone: string | null; position: string | null }>);

    for (const rule of rules) {
      const found = staff.find(
        (s) => matchesRule(normalizePosition(s.position), rule),
      );
      if (!found?.phone) continue;
      const norm = await this.normalizePhone(tenantId, found.phone);
      if (!norm) continue;
      return {
        phoneDisplay: norm,
        whatsappLink: `https://wa.me/${norm.replace(/\+/g, '')}`,
        contactName: `${found.firstName || ''} ${found.lastName || ''}`.trim() || found.position || 'Contact',
        source: schoolLevelId ? `staff_level:${found.position}` : `staff_school:${found.position}`,
      };
    }
    return null;
  }

  /** Normalisation multi-pays (E.164) — indicatif jamais codé en dur. */
  private async normalizePhone(tenantId: string, raw: string): Promise<string | null> {
    try {
      const iso = await this.phone.resolveTenantCountryIso(tenantId);
      const norm = this.phone.normalize(raw, iso);
      return norm.ok && norm.e164 ? norm.e164 : null;
    } catch {
      return null;
    }
  }
}
