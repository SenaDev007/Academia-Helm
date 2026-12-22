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
 *   - students (absences, admissions, inscriptions, sanctions, identifiants,
 *     auto-réponse WhatsApp)
 *       → SECRÉTAIRE (ou SECRÉTAIRE COMPTABLE) du niveau scolaire de l'élève ;
 *   - exams (bulletins, examens)
 *       → DIRECTEUR / DIRECTRICE du niveau scolaire de l'élève ;
 *   - hr (candidatures, entretiens, tests, embauches, contrats…)
 *       → RECRUTEUR configuré dans l'onglet Recruteur du module RH
 *         (recruiter_profiles — promoteur ou RH dédié), sinon poste Promoteur ;
 *   - autre module ou aucun interlocuteur trouvé
 *       → null (le service central garde le numéro de l'établissement).
 *
 * Priorité de recherche (directive promoteur 22/12 — « c'est le numéro du
 * secrétaire ou du secrétaire comptable du niveau, PAS le promoteur ») :
 *   1. poste staff AU niveau scolaire de l'élève (staff.school_level_id) ;
 *   2. ⭐ compte utilisateur du secrétariat du GROUPE de niveaux de l'élève
 *      (users.role SECRETAIRE_*_MAT_PRI / SECRETAIRE_*_SEC… — beaucoup
 *      d'écoles attribuent la fonction par RÔLE utilisateur plutôt que par
 *      poste RH ; le téléphone vient du staff homonyme) ;
 *   3. même poste staff à l'échelle de l'établissement ;
 *   4. ⭐ compte utilisateur du secrétariat sans niveau (SECRETAIRE /
 *      SECRETAIRE_COMPTABLE / SECRETARY…) ;
 *   5. ⭐ staff « Responsable Scolarité » / « Scolarité » / « Secrétariat ».
 * Aucun interlocuteur trouvé → null (le service central garde le numéro de
 * l'établissement).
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

/**
 * ⭐ 2026-12-22 (directive promoteur) — rôles UTILISATEUR du secrétariat par
 * groupe de niveaux scolaires. Le module RH « sait » qui occupe chaque poste,
 * mais beaucoup d'écoles (dont CSP Mon Avenir Plus NDali) portent la fonction
 * sur le RÔLE du compte utilisateur (SECRETAIRE_COMPTABLE_SEC…) sans poste RH
 * équivalent. Le téléphone est retrouvé via le staff homonyme (même personne).
 */
const SECRETARY_ROLE_LEVEL_GROUPS: Record<string, string[]> = {
  // Maternelle + primaire (un seul secrétariat pour les deux niveaux).
  MAT_PRI: [
    'SECRETAIRE_MAT_PRI', 'SECRETAIRE_COMPTABLE_MAT_PRI',
    'SECRETAIRE_MATERNELLE', 'SECRETAIRE_COMPTABLE_MATERNELLE',
    'SECRETAIRE_PRIMAIRE', 'SECRETAIRE_COMPTABLE_PRIMAIRE',
    'SECRETAIRE_MAT', 'SECRETAIRE_PRI',
  ],
  // Secondaire.
  SEC: [
    'SECRETAIRE_SEC', 'SECRETAIRE_COMPTABLE_SEC',
    'SECRETAIRE_SECONDAIRE', 'SECRETAIRE_COMPTABLE_SECONDAIRE',
  ],
};

/** Rôles utilisateurs du secrétariat sans niveau précis (tout niveau). */
const SECRETARY_ROLES_GENERIC = [
  'SECRETAIRE', 'SECRETAIRE_GENERAL', 'SECRETARY', 'SECRETARY_ACCOUNTANT',
  'SECRETAIRE_COMPTABLE',
];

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

      // Ordre de recherche (directive promoteur 22/12) — jamais le promoteur
      // tant qu'un interlocuteur du secrétariat existe :
      //   1. poste staff AU niveau scolaire de l'élève ;
      //   2. ⭐ user secrétariat du GROUPE de niveaux de l'élève (mat-pri / sec) ;
      //   3. même poste staff à l'échelle de l'établissement (école avec un
      //      seul comptable par ex.) ;
      //   4. ⭐ user secrétariat sans niveau (SECRETAIRE / SECRETAIRE_COMPTABLE) ;
      //   5. ⭐ staff « Responsable Scolarité » / « Scolarité » / « Secrétariat ».
      if (levelId) {
        const atLevel = await this.findStaffByRules(params.tenantId, rule, levelId);
        if (atLevel) return atLevel;
        const byRole = await this.resolveSecretariatByRole(params.tenantId, levelId);
        if (byRole) return byRole;
      }
      const schoolWide = await this.findStaffByRules(params.tenantId, rule, null);
      if (schoolWide) return schoolWide;
      const byRoleGeneric = await this.resolveSecretariatByRole(params.tenantId, null);
      if (byRoleGeneric) return byRoleGeneric;
      // Dernier repli du secrétariat : Responsable Scolarité / Secrétariat.
      return await this.findStaffByRules(
        params.tenantId,
        [{ must: ['scolarite'] }, { must: ['secretariat'] }],
        null,
      );
    } catch (e: any) {
      this.logger.warn(`resolve(${params.module}) : ${e?.message}`);
      return null;
    }
  }

  /**
   * ⭐ 2026-12-22 — résolution du secrétariat par RÔLE utilisateur.
   * Le promoteur porte la fonction secrétariat sur les rôles users
   * (SECRETAIRE_COMPTABLE_SEC…) et non sur le poste RH — les règles staff ne
   * les trouvaient donc jamais et l'envoi retombait sur le numéro du
   * promoteur. Le téléphone vient du staff homonyme (même nom normalisé).
   * @param levelId — niveau scolaire de l'élève (null = rôles génériques
   *        uniquement).
   */
  private async resolveSecretariatByRole(
    tenantId: string,
    levelId: string | null,
  ): Promise<ContactResolution | null> {
    try {
      // Groupe de niveaux de l'élève : MATERNELLE/PRIMAIRE → MAT_PRI,
      // SECONDAIRE → SEC (codes réels de la base ; on matche par préfixe).
      let group: string | null = null;
      if (levelId) {
        const level = await this.prisma.schoolLevel.findUnique({
          where: { id: levelId },
          select: { code: true, name: true },
        }).catch(() => null);
        const tag = normalizePosition(`${level?.code || ''} ${level?.name || ''}`);
        if (tag.includes('sec')) group = 'SEC';
        else if (tag.includes('mat') || tag.includes('pri')) group = 'MAT_PRI';
      }

      // Rôles ciblés : d'abord le groupe du niveau de l'élève, puis générique.
      const groupRoles = group ? SECRETARY_ROLE_LEVEL_GROUPS[group] || [] : [];
      const roleBuckets = [groupRoles, SECRETARY_ROLES_GENERIC].filter((b) => b.length > 0);
      if (roleBuckets.length === 0) return null;

      // Staff avec téléphone (dédupliqué par nom normalisé) — source du numéro.
      const staff = await this.prisma.staff.findMany({
        where: { tenantId, phone: { not: null } },
        select: { firstName: true, lastName: true, phone: true, position: true },
      }).catch(() => [] as Array<{ firstName: string; lastName: string; phone: string | null; position: string | null }>);
      // Staff avec téléphone — dédupliqué par nom normalisé, téléphones
      // normalisés E.164 UNE fois (boucle tableau, compatible cible ES5).
      const phoneByName = new Map<string, string>();
      for (const s of staff) {
        if (!s.phone) continue;
        const key = normalizePosition(`${s.firstName} ${s.lastName}`).replace(/\s+/g, '');
        if (!key || phoneByName.has(key)) continue;
        const norm = await this.normalizePhone(tenantId, s.phone);
        if (norm) phoneByName.set(key, norm);
      }

      // Users du secrétariat (statut actif) — un même user peut porter
      // plusieurs rôles (lignes par année scolaire) : on fusionne par nom.
      const allRoles = Array.from(new Set(roleBuckets.flat()));
      const users = await this.prisma.user.findMany({
        where: { tenantId, role: { in: allRoles }, status: 'active' },
        select: { firstName: true, lastName: true, role: true },
      }).catch(() => [] as Array<{ firstName: string | null; lastName: string | null; role: string | null }>);
      const usersByName = new Map<string, { roles: Set<string>; display: string }>();
      for (const u of users) {
        const key = normalizePosition(`${u.firstName || ''} ${u.lastName || ''}`).replace(/\s+/g, '');
        if (!key) continue;
        const display = `${(u.firstName || '').trim()} ${(u.lastName || '').trim()}`.trim();
        const entry = usersByName.get(key) || { roles: new Set<string>(), display };
        if (u.role) entry.roles.add(u.role);
        if (!entry.display) entry.display = display;
        usersByName.set(key, entry);
      }

      // Par priorité : user d'un rôle du groupe de l'élève d'abord, puis
      // générique — téléphone du staff homonyme (user n'a pas de téléphone).
      // Sélection sans itération de Map (compatible cible ES5) : forEach avec
      // première correspondance retenue, buckets dans l'ordre de priorité.
      let resolution: ContactResolution | null = null;
      for (const bucket of roleBuckets) {
        if (resolution) break;
        usersByName.forEach((entry, name) => {
          if (resolution) return;
          const hit = bucket.find((role) => entry.roles.has(role));
          if (!hit) return;
          const norm = phoneByName.get(name);
          if (!norm) return;
          resolution = {
            phoneDisplay: norm,
            whatsappLink: `https://wa.me/${norm.replace(/\+/g, '')}`,
            contactName: entry.display || 'Secrétariat',
            source: `user_role:${hit}`,
          };
        });
      }
      return resolution;
    } catch (e: any) {
      this.logger.warn(`resolveSecretariatByRole : ${e?.message}`);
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
