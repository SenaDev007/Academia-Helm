/**
 * ============================================================================
 * WHATSAPP CONTACT RESOLVER — contact DYNAMIQUE par module et niveau scolaire
 * ============================================================================
 * Directive promoteur (2026-12-20/23) : le numéro affiché dans les modèles
 * (« WhatsApp de l'école : {{x}} » / « Appeler l'école : {{y}} ») est celui du
 * bon interlocuteur, récupéré DYNAMIQUEMENT selon le module émetteur et le
 * NIVEAU SCOLAIRE DE L'ÉLÈVE — le même procédé que l'envoi des bulletins
 * (module examen → directeur du niveau) et l'envoi des reçus (module finance
 * → secrétaire comptable du niveau) :
 *
 *   - finance (encaissements, reçus, boutique, relances, mise en demeure)
 *       → SECRÉTAIRE COMPTABLE ou COMPTABLE du niveau scolaire de l'élève ;
 *   - students (absences, admissions, inscriptions, identifiants compte parent,
 *     auto-réponse WhatsApp)
 *       → SECRÉTAIRE ou SECRÉTAIRE COMPTABLE du niveau scolaire de l'élève ;
 *   - exams (messages du service central) → DIRECTEUR du niveau ;
 *   - hr → RECRUTEUR configuré (recruiter_profiles), sinon poste Promoteur.
 *
 * ⭐ 2026-12-23 (retour promoteur) — CORRECTION MAJEURE : le numéro était
 * FIGÉ à celui du secrétaire du secondaire pour tous les niveaux. Cause : les
 * replis « sans niveau » (postes texte établissement / rôles utilisateurs
 * génériques) attrapaient le secrétariat SECONDaire dès que le niveau de
 * l'élève n'avait aucun interlocuteur trouvé. La résolution est désormais
 * STRICTEMENT SCOPÉE PAR NIVEAU, sur le modèle getAccountantSeals /
 * school_directors (documents bulletins + reçus) :
 *
 *   niveau CONNU (élève MAT/PRI/SEC) :
 *     A. affectations RH > Administration du niveau (staff_admin_assignments,
 *        codes exact > MAT_PRI (mat/pri) > ALL) — priorité de rôle par module ;
 *     B. poste staff AU niveau (staff.school_level_id) ;
 *     C. compte utilisateur secrétariat du GROUPE du niveau
 *        (SECRETAIRE_*_MAT_PRI / SECRETAIRE_*_SEC, téléphone du staff homonyme) ;
 *     D. compte secrétariat générique NON CONTRADICT (aucune affectation RH
 *        l'affectant à un AUTRE niveau que celui de l'élève) ;
 *     E. identité du niveau (tenant_level_identity_profiles — secondaire ;
 *        maternel/primaire = identité globale gérée par le service central,
 *        comme les documents mat-pri) ;
 *     ⇒ sinon null — le service central garde le numéro de l'école. AUCUN
 *       repli « sans niveau » : jamais le secrétaire d'un AUTRE niveau.
 *
 *   niveau INCONNU (élève introuvable) : affectations ALL → génériques →
 *     postes établissement → null.
 *
 * Le téléphone est normalisé en E.164 via WhatsappPhoneService (multi-pays,
 * indicatif jamais codé en dur).
 * ============================================================================
 */
import { Injectable, Logger } from '@nestjs/common';
import { PrismaService } from '../../database/prisma.service';
import { WhatsappPhoneService } from './whatsapp-phone.service';
import { resolveLevelIdentityOverlay } from '../../common/context/resolve-level-identity';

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

/** Règles de poste texte par module, dans l'ordre de priorité (directive promoteur). */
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

/**
 * ⭐ 2026-12-23 — priorité des RÔLES ADMINISTRATIFS (staff_admin_assignments.
 * adminRole) par module — le même ordre que getAccountantSeals (reçus :
 * SECRETAIRE_COMPTABLE avant COMPTABLE) et que la hiérarchie des bulletins
 * (DIRECTEUR d'abord). Pour « students » le promoteur exige « le secrétaire
 * ou le secrétaire comptable du niveau ».
 */
const ROLE_PRIORITY: Record<string, string[]> = {
  finance: ['SECRETAIRE_COMPTABLE', 'COMPTABLE', 'ECONOME', 'INTENDANT'],
  students: ['SECRETAIRE', 'SECRETAIRE_COMPTABLE', 'COMPTABLE', 'ECONOME', 'INTENDANT'],
  exams: ['DIRECTEUR', 'DIRECTEUR_GENERAL', 'PROVISEUR', 'DIRECTEUR_DES_ETUDES', 'DIRECTEUR_ADJOINT'],
};

/** Modules qui résolvent un contact dynamique. */
export const CONTACT_AWARE_MODULES = ['finance', 'students', 'exams', 'hr'];

/** Codes de niveaux scolaires normalisés (school_levels.code). */
type LevelCode = 'MAT' | 'PRI' | 'SEC';

/** Normalise un code/name de niveau en MAT / PRI / SEC (null = inconnu). */
function normalizeLevelCode(...values: Array<string | null | undefined>): LevelCode | null {
  const tag = values
    .map((v) => String(v || '').toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, ''))
    .join(' ');
  if (!tag.trim()) return null;
  if (tag.includes('sec')) return 'SEC';
  if (tag.includes('mat_pri') || (tag.includes('mat') && tag.includes('pri'))) return 'PRI';
  if (tag.includes('mat')) return 'MAT';
  if (tag.includes('pri')) return 'PRI';
  return null;
}

/**
 * Groupe de codes staff_admin_assignments acceptables pour un niveau d'élève :
 * MAT → [MAT, MAT_PRI, ALL] ; PRI → [PRI, MAT_PRI, ALL] ; SEC → [SEC, ALL]
 * (même règle que document-seals.service getAccountantSeals/getDirectorSeals).
 */
function acceptableAssignmentCodes(code: LevelCode | null): string[] | null {
  if (code === 'MAT' || code === 'PRI') return [code, 'MAT_PRI', 'ALL'];
  if (code === 'SEC') return ['SEC', 'ALL'];
  return null; // niveau inconnu : uniquement les affectations ALL
}

/**
 * Groupe de niveaux porté par un RÔLE utilisateur niveau-spécifique
 * (resolveUserRoleWithLevel : `${baseRole}_${schoolLevelCode}` avec suffixe
 * MATERNELLE/PRIMAIRE/SECONDAIRE/MAT_PRI/MAT/PRI/SEC). Retourne le groupe
 * ('MAT_PRI' | 'SEC' | null pour un rôle générique) — le matching se fait sur
 * le SUFFIXE du rôle (SECRETAIRE_COMPTABLE contient « sec » sans être SEC !).
 */
function roleLevelGroup(role: string | null | undefined): 'MAT_PRI' | 'SEC' | null {
  const r = String(role || '').toUpperCase();
  if (!r.includes('SECRETAIRE') && !r.includes('COMPTABLE')) return null;
  if (/_?MAT_PRI$/.test(r) || /_?MATERNELLE$/.test(r) || /_?PRIMAIRE$/.test(r) || /_?MAT$/.test(r) || /_?PRI$/.test(r)) {
    return 'MAT_PRI';
  }
  if (/_?SEC$/.test(r) || /_?SECONDAIRE$/.test(r)) return 'SEC';
  return null;
}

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

interface AdminAssignmentRow {
  adminRole: string;
  schoolLevelCode: string;
  staffName: string;
  staffPhone: string | null;
}

interface SecretariatUserRow {
  name: string;
  display: string;
  roles: string[];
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
      const rolePriority = ROLE_PRIORITY[params.module];
      if (!rolePriority) return null;

      // ── Niveau scolaire de l'élève (fourni, ou déduit de l'élève) ──
      const level = await this.resolveStudentLevel(params.tenantId, params.studentId, params.schoolLevelId);
      const studentCode = level?.code || null;

      if (level?.levelId) {
        // ═══ NIVEAU CONNU — résolution STRICTEMENT scopée (jamais un autre
        // niveau, jamais le promoteur tant qu'un interlocuteur existe) ═══

        // A. Affectations RH > Administration du niveau (pattern reçus/bulletins).
        const byAssign = await this.resolveByAdminAssignments(params.tenantId, studentCode, rolePriority);
        if (byAssign) return byAssign;

        // B. Poste staff AU niveau scolaire de l'élève (fiche staff scopée).
        const atLevel = await this.findStaffByRules(params.tenantId, POSITION_RULES[params.module], level.levelId);
        if (atLevel) return atLevel;

        // C. Compte utilisateur du secrétariat du GROUPE du niveau
        //    (SECRETAIRE_*_MAT_PRI / SECRETAIRE_*_SEC).
        const byRole = await this.resolveSecretariatByRole(params.tenantId, studentCode);
        if (byRole) return byRole;

        // D. Compte secrétariat générique NON contradict (jamais le secrétaire
        //    d'un AUTRE niveau : vérification des affectations RH du homonyme).
        const byGeneric = await this.resolveGenericSecretariatUser(params.tenantId, studentCode);
        if (byGeneric) return byGeneric;

        // E. Identité du NIVEAU (tenant_level_identity_profiles — pattern
        //    bulletins/reçus). Secondaire uniquement ici : maternel/primaire
        //    utilise l'identité globale, gérée par le service central comme
        //    pour les documents mat-pri.
        const byIdentity = await this.resolveLevelIdentityContact(params.tenantId, studentCode);
        if (byIdentity) return byIdentity;

        // Aucun interlocuteur du niveau → null (numéro de l'école central).
        // ⚠ PAS de repli « établissement » : un poste/rôle sans niveau peut
        // appartenir à un AUTRE niveau — cause du numéro figé secondaire.
        return null;
      }

      // ═══ NIVEAU INCONNU (élève introuvable / sans niveau) ═══
      // Affectations ALL (établissement) → users génériques → postes établissement.
      const schoolAssign = await this.resolveByAdminAssignments(params.tenantId, null, rolePriority);
      if (schoolAssign) return schoolAssign;
      const byRoleGeneric = await this.resolveGenericSecretariatUser(params.tenantId, null);
      if (byRoleGeneric) return byRoleGeneric;
      return await this.findStaffByRules(params.tenantId, POSITION_RULES[params.module], null);
    } catch (e: any) {
      this.logger.warn(`resolve(${params.module}) : ${e?.message}`);
      return null;
    }
  }

  /**
   * Résout le niveau scolaire de l'élève. ⭐ 2026-12-23 (retour promoteur —
   * « numéro figé au primaire ») : quand un studentId est fourni, c'est le
   * niveau de CET élève qui PRIME — l'élève est la source de vérité, le même
   * procédé que les reçus et les bulletins (qui ne passent que le studentId).
   * Le schoolLevelId explicite ne sert qu'au cas où l'élève est introuvable
   * ou sans niveau (appelant sans élève identifiable), puis la dernière
   * inscription connue. Retourne l'UUID du niveau + son code (MAT/PRI/SEC).
   */
  private async resolveStudentLevel(
    tenantId: string,
    studentId?: string | null,
    schoolLevelId?: string | null,
  ): Promise<{ levelId: string; code: LevelCode | null } | null> {
    try {
      let levelId: string | null = null;
      let code: LevelCode | null = null;

      // 1. L'ÉLÈVE VISÉ — son propre niveau gagne toujours sur tout indice.
      if (studentId) {
        const student = await this.prisma.student.findUnique({
          where: { id: studentId },
          select: { schoolLevelId: true, schoolLevel: { select: { code: true, name: true } } },
        }).catch(() => null);
        levelId = student?.schoolLevelId || null;
        if (levelId) code = normalizeLevelCode(student?.schoolLevel?.code, student?.schoolLevel?.name);
      }

      // 2. Repli : schoolLevelId explicite de l'appelant (élève introuvable /
      //    sans niveau sur sa fiche).
      if (!levelId && schoolLevelId) {
        levelId = schoolLevelId;
      }

      // 3. Dernier repli : dernière inscription connue de l'élève (pattern receipt-finance).
      if (!levelId && studentId) {
        const enrollment = await this.prisma.studentEnrollment.findFirst({
          where: { studentId, tenantId, schoolLevelId: { not: null } },
          orderBy: { enrollmentDate: 'desc' },
          select: { schoolLevelId: true, schoolLevel: { select: { code: true, name: true } } },
        }).catch(() => null);
        levelId = (enrollment as any)?.schoolLevelId || null;
        if (levelId) {
          code = normalizeLevelCode((enrollment as any)?.schoolLevel?.code, (enrollment as any)?.schoolLevel?.name);
        }
      }

      if (!levelId) return null;
      if (!code) {
        const sl = await this.prisma.schoolLevel
          .findUnique({ where: { id: levelId }, select: { code: true, name: true } })
          .catch(() => null);
        code = normalizeLevelCode(sl?.code, sl?.name);
      }
      return { levelId, code };
    } catch {
      return null;
    }
  }

  /**
   * ⭐ ÉTAPE A — affectations RH > Administration du niveau (staff_admin_
   * assignments), MÊME PATTERN que getAccountantSeals (module finance) et le
   * repli directeur des bulletins : codes exact > MAT_PRI (mat/pri) > ALL,
   * puis priorité de rôle du module. Le téléphone vient du staff affecté.
   */
  private async resolveByAdminAssignments(
    tenantId: string,
    studentCode: LevelCode | null,
    rolePriority: string[],
  ): Promise<ContactResolution | null> {
    const rows = await this.prisma.staffAdminAssignment.findMany({
      where: { tenantId, isActive: true, staff: { tenantId } },
      include: { staff: { select: { firstName: true, lastName: true, phone: true } } },
    }).catch(() => [] as Array<{ adminRole: string; schoolLevelCode: string; staff: { firstName: string | null; lastName: string | null; phone: string | null } }>);

    const acceptable = acceptableAssignmentCodes(studentCode);
    const roleRank = (role: string): number => {
      const idx = rolePriority.indexOf(String(role || '').toUpperCase());
      return idx >= 0 ? idx : rolePriority.length;
    };

    // Candidats du niveau (ou ALL si niveau inconnu) avec téléphone.
    const candidates: AdminAssignmentRow[] = [];
    for (const a of rows as any[]) {
      const code = String(a.schoolLevelCode || '').toUpperCase().trim();
      const phone = a.staff?.phone;
      if (!phone) continue;
      if (studentCode) {
        if (!acceptable?.includes(code)) continue;
      } else if (code !== 'ALL') {
        continue;
      }
      candidates.push({
        adminRole: String(a.adminRole || '').toUpperCase(),
        schoolLevelCode: code,
        staffName: `${a.staff?.firstName || ''} ${a.staff?.lastName || ''}`.trim(),
        staffPhone: phone,
      });
    }
    if (candidates.length === 0) return null;

    // Priorité : niveau exact (0) > MAT_PRI (1) > ALL (2), puis rôle du module.
    // ⚠ Les rôles hors liste du module restent candidats (dernier filet) :
    // mieux vaut le premier administratif DU NIVEAU que personne — mais
    // JAMAIS un interlocuteur d'un AUTRE niveau (ni le promoteur).
    const levelRank = (code: string): number => {
      if (studentCode && code === studentCode) return 0;
      if (studentCode && studentCode !== 'SEC' && code === 'MAT_PRI') return 1;
      return 2; // ALL (ou niveau inconnu)
    };
    candidates.sort((x, y) => {
      const dLevel = levelRank(x.schoolLevelCode) - levelRank(y.schoolLevelCode);
      if (dLevel !== 0) return dLevel;
      return roleRank(x.adminRole) - roleRank(y.adminRole);
    });

    for (const c of candidates) {
      const norm = await this.normalizePhone(tenantId, c.staffPhone as string);
      if (!norm) continue;
      return {
        phoneDisplay: norm,
        whatsappLink: `https://wa.me/${norm.replace(/\+/g, '')}`,
        contactName: c.staffName || c.adminRole,
        source: `admin_assignment:${c.adminRole}@${c.schoolLevelCode}`,
      };
    }
    return null;
  }

  /**
   * ⭐ ÉTAPE C — compte utilisateur du secrétariat portant un rôle
   * NIVEAU-SPÉCIFIQUE du groupe de l'élève (SECRETAIRE_COMPTABLE_SEC…
   * resolveUserRoleWithLevel). Le téléphone vient du staff homonyme.
   * ⚠ Aujourd'hui : ne prend JAMAIS un rôle générique (sans niveau) — c'est
   * l'étape D qui les gère avec vérification de contradiction.
   */
  private async resolveSecretariatByRole(
    tenantId: string,
    studentCode: LevelCode | null,
  ): Promise<ContactResolution | null> {
    if (!studentCode) return null;
    const targetGroup = studentCode === 'SEC' ? 'SEC' : 'MAT_PRI';
    return await this.resolveSecretariatUsers(tenantId, targetGroup, studentCode);
  }

  /**
   * ⭐ ÉTAPE D — compte secrétariat GÉNÉRIQUE (SECRETAIRE / SECRETAIRE_
   * COMPTABLE sans suffixe de niveau) NON CONTRADICT : le staff homonyme ne
   * doit pas être affecté en RH à un AUTRE niveau que celui de l'élève.
   * (Cause du bug 23/12 : Narcisse, secrétariat SECONDaire portant le rôle
   * générique, était sélectionné pour les élèves maternel/primaire.)
   */
  private async resolveGenericSecretariatUser(
    tenantId: string,
    studentCode: LevelCode | null,
  ): Promise<ContactResolution | null> {
    return await this.resolveSecretariatUsers(tenantId, 'GENERIC', studentCode);
  }

  /**
   * Cœur commun C/D : cherche les users du secrétariat et résout leur
   * téléphone via le staff homonyme (même nom normalisé).
   * @param targetGroup 'SEC' | 'MAT_PRI' — rôle niveau-spécifique du groupe ;
   *        'GENERIC' — rôles sans suffixe de niveau (étape D).
   * @param studentCode niveau de l'élève (vérification de contradiction d'un
   *        générique : jamais le secrétariat d'un AUTRE niveau).
   */
  private async resolveSecretariatUsers(
    tenantId: string,
    targetGroup: 'SEC' | 'MAT_PRI' | 'GENERIC',
    studentCode: LevelCode | null,
  ): Promise<ContactResolution | null> {
    try {
      // Staff avec téléphone — dédupliqué par nom normalisé (pour retrouver
      // le téléphone du homonyme), avec ses affectations RH éventuelles.
      const staff = await this.prisma.staff.findMany({
        where: { tenantId, phone: { not: null } },
        select: { id: true, firstName: true, lastName: true, phone: true },
      }).catch(() => [] as Array<{ id: string; firstName: string; lastName: string; phone: string | null }>);
      const phoneByName = new Map<string, string>();
      const staffIdsByName = new Map<string, string>();
      for (const s of staff) {
        if (!s.phone) continue;
        const key = normalizePosition(`${s.firstName || ''} ${s.lastName || ''}`).replace(/\s+/g, '');
        if (!key || phoneByName.has(key)) continue;
        const norm = await this.normalizePhone(tenantId, s.phone);
        if (norm) {
          phoneByName.set(key, norm);
          staffIdsByName.set(key, s.id);
        }
      }

      // Affectations RH actives par staffId (contradiction d'un générique).
      const assignments = await this.prisma.staffAdminAssignment.findMany({
        where: { tenantId, isActive: true },
        select: { staffId: true, schoolLevelCode: true },
      }).catch(() => [] as Array<{ staffId: string; schoolLevelCode: string }>);

      // Users du secrétariat actifs — un même user peut porter plusieurs rôles
      // (lignes par année scolaire) : fusion par nom.
      const users = await this.prisma.user.findMany({
        where: {
          tenantId,
          status: 'active',
          OR: [
            { role: { contains: 'SECRETAIRE' } },
            { role: { contains: 'SECRETARY' } },
          ],
        },
        select: { firstName: true, lastName: true, role: true },
      }).catch(() => [] as Array<{ firstName: string | null; lastName: string | null; role: string | null }>);

      const usersByName = new Map<string, SecretariatUserRow>();
      for (const u of users) {
        const key = normalizePosition(`${u.firstName || ''} ${u.lastName || ''}`).replace(/\s+/g, '');
        if (!key) continue;
        const display = `${(u.firstName || '').trim()} ${(u.lastName || '').trim()}`.trim();
        const entry = usersByName.get(key) || { name: key, display, roles: [] };
        if (u.role && !entry.roles.includes(u.role)) entry.roles.push(u.role);
        if (!entry.display) entry.display = display;
        usersByName.set(key, entry);
      }

      // Parcours : d'abord les rôles niveau-spécifiés du groupe (étape C),
      // puis les génériques non contradictes (étape D).
      let resolution: ContactResolution | null = null;
      for (const entry of usersByName.values()) {
        if (resolution) break;
        for (const role of entry.roles) {
          const group = roleLevelGroup(role);
          let hit = false;
          if (targetGroup === 'GENERIC') {
            // Étape D : rôle générique NON contradict avec les affectations RH.
            if (group !== null) continue; // rôle niveau-spécifié d'un AUTRE traitement
            hit = !this.isContradicted(entry, staffIdsByName, assignments, studentCode);
          } else {
            // Étape C : rôle niveau-spécifié DU GROUPE de l'élève.
            hit = group === targetGroup;
          }
          if (!hit) continue;
          const norm = phoneByName.get(entry.name);
          if (!norm) continue;
          resolution = {
            phoneDisplay: norm,
            whatsappLink: `https://wa.me/${norm.replace(/\+/g, '')}`,
            contactName: entry.display || 'Secrétariat',
            source: `user_role:${role}`,
          };
          break;
        }
      }
      return resolution;
    } catch (e: any) {
      this.logger.warn(`resolveSecretariatUsers(${targetGroup}) : ${e?.message}`);
      return null;
    }
  }

  /**
   * Un user générique est CONTRADICT si son staff homonyme porte des
   * affectations RH actives qui NE couvrent PAS le groupe de l'élève
   * (ex. Narcisse affecté SEC → jamais pour un élève MAT/PRI).
   */
  private isContradicted(
    user: SecretariatUserRow,
    staffIdsByName: Map<string, string>,
    assignments: Array<{ staffId: string; schoolLevelCode: string }>,
    studentCode: LevelCode | null,
  ): boolean {
    const staffId = staffIdsByName.get(user.name);
    if (!staffId) return false; // pas de fiche RH → pas de contradiction connue
    const codes = assignments
      .filter((a) => a.staffId === staffId)
      .map((a) => String(a.schoolLevelCode || '').toUpperCase().trim())
      .filter((c) => c.length > 0);
    if (codes.length === 0) return false; // aucune affectation → acceptable
    const acceptable = acceptableAssignmentCodes(studentCode) || ['ALL'];
    return !codes.some((c) => acceptable.includes(c));
  }

  /**
   * ⭐ ÉTAPE E — identité du niveau (tenant_level_identity_profiles), le
   * même pattern que les bulletins et les reçus. Le secondaire porte son
   * identité propre ; maternel/primaire retombe sur l'identité globale
   * (gérée par le service central — identité par défaut des documents
   * mat-pri), donc retourne null pour ces niveaux.
   */
  private async resolveLevelIdentityContact(
    tenantId: string,
    studentCode: LevelCode | null,
  ): Promise<ContactResolution | null> {
    try {
      if (studentCode !== 'SEC') return null;
      const overlay = await resolveLevelIdentityOverlay(this.prisma, tenantId, { levelCode: 'SECONDAIRE' });
      const phone = overlay?.whatsapp || overlay?.phonePrimary;
      if (!phone) return null;
      const norm = await this.normalizePhone(tenantId, phone);
      if (!norm) return null;
      return {
        phoneDisplay: norm,
        whatsappLink: `https://wa.me/${norm.replace(/\+/g, '')}`,
        contactName: overlay.schoolName || 'Secrétariat du secondaire',
        source: 'level_identity:SECONDAIRE',
      };
    } catch {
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

  /** Cherche le staff dont le poste texte matche la 1ʳᵉ règle satisfaite. */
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

    for (const rule of rules || []) {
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
