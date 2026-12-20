/**
 * ============================================================================
 * DIRECTOR SIGNATURE SERVICE — « Ma signature » du directeur (self-service)
 * ============================================================================
 *
 * Miroir exact du pattern enseignant (bouton « Ma signature » du cahier de
 * texte → GET/POST/DELETE /pedagogy/teacher-signature persistés sur
 * Teacher.signatureUrl) : le directeur enregistre SA signature UNE FOIS et
 * elle s'applique automatiquement à TOUS les bulletins de SES niveaux
 * (maternelle + primaire si fusion MAT_PRI, secondaire pour les directeurs
 * secondaire), via la chaîne existante :
 *
 *   school_directors (niveau + langue) → getDirectorSeals (cachets/signatures
 *   officielles des documents) → bulletins PDF, registre d'appel, validation
 *   pédagogique, etc.
 *
 * Résolution des niveaux dirigés par l'utilisateur connecté (dans l'ordre) :
 *   1. Fiches school_directors existantes liées au staff de l'utilisateur
 *      (staffId) — cas normal (fiche créée par le promoteur dans Paramètres).
 *   2. ⭐ 2026-12-08 — Fiches school_directors rattachées PAR EMAIL ou PAR NOM
 *      (fiches créées sans lien staff — cas « promoteur aussi directeur » : le
 *      promoteur s'est ajouté comme directeur dans Paramètres sans dossier
 *      staff, ou l'école a créé la fiche au nom du promoteur) ; par niveau.
 *      → le module « Ma signature » apparaît dans l'UI du promoteur en double
 *        casquette et la signature est appliquée à TOUS les bulletins.
 *   3. staff_admin_assignments actives (DIRECTEUR, DIRECTEUR_ADJOINT,
 *      DIRECTEUR_GENERAL, PROVISEUR) → expansion du code de niveau :
 *      MAT→Maternelle, PRI→Primaire, SEC→Secondaire,
 *      MAT_PRI→Maternelle+Primaire (fusion), ALL→tous les niveaux.
 *   4. Suffixe du rôle de session (DIRECTEUR_MAT_PRI, DIRECTEUR_SECONDAIRE…)
 *      — défense en profondeur.
 *
 * Si aucune fiche n'existe, POST crée une fiche par niveau dirigé
 * (fullName résolu depuis le Staff — source de vérité). Si l'utilisateur
 * n'a PAS de dossier staff (ex. promoteur-directeur), la fiche est créée
 * avec son nom utilisateur — la chaîne getDirectorSeals lit school_directors.
 * ============================================================================
 */

import { Injectable, BadRequestException, Logger } from '@nestjs/common';
import * as crypto from 'crypto';
import { PrismaService } from '../database/prisma.service';

const DIRECTOR_ROLE_CODES = [
  'DIRECTEUR', 'DIRECTEUR_ADJOINT', 'DIRECTEUR_GENERAL', 'PROVISEUR',
  'DIRECTEUR_DES_ETUDES', 'DIRECTEUR_ETABLISSEMENT', 'DIRECTOR',
  'DIRECTEUR_MATERNELLE', 'DIRECTEUR_PRIMAIRE', 'DIRECTEUR_SECONDAIRE',
  'DIRECTEUR_MAT_PRI', 'SUPER_DIRECTOR',
  // ⭐ 2026-12-10 (retour promoteur) — le promoteur qui s'assigne (ou se voit
  //    assigner) un poste dans RH → Administration obtient la zone de signature
  //    sur LES NIVEAUX de cette affectation (strictement limitée au périmètre
  //    assigné — jamais « tous les niveaux » implicites) :
  'PROMOTEUR', 'PROMOTER', 'SCHOOL_OWNER',
];

/** Normalisation floue de noms (accents, casse, espaces/tirets) */
function normalizeName(raw: string | null | undefined): string {
  return (raw || '')
    .toLowerCase()
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/[^a-z]/g, '');
}

export interface DirectorSignatureLevel {
  ficheId: string | null;
  schoolLevelId: string;
  schoolLevelName: string;
  schoolLevelCode: string;
  language: string;
  holderName: string | null;
  hasSignature: boolean;
  signatureDataUrl: string | null;
}

export interface DirectorSignatureState {
  staffName: string | null;
  functionLabel: string | null;
  levels: DirectorSignatureLevel[];
  /** Signature effective (première non nulle — même sur tous les niveaux) */
  signatureDataUrl: string | null;
  /** true = fiches school_directors trouvées/créées ; false = aucune fiche */
  hasFiches: boolean;
}

@Injectable()
export class DirectorSignatureService {
  private readonly logger = new Logger(DirectorSignatureService.name);

  constructor(private readonly prisma: PrismaService) {}

  // ─── Résolution du staff connecté ────────────────────────────────────────

  private async getStaffForUser(tenantId: string, userId: string, email?: string | null) {
    const normalizedEmail = String(email || '').trim().toLowerCase();
    // ⭐⭐ 2026-12-10 — DÉGEL DU BUG « aucun niveau dirigé » : la requête
    //    combinée (userId OU email) référence s."userId" — une base où la
    //    colonne physique n'existe pas encore (drift schéma/DB) levait 42703
    //    AVANT même l'évaluation du OR → catch → staff TOUJOURS null → toutes
    //    les affectations RH illisibles → zone de signature jamais affichée
    //    (directeurs ET promoteur auto-assigné). Le boot guard (main.ts) ajoute
    //    désormais la colonne ; ici on garde un repli email-only pour les
    //    démarrages antérieurs à la création de la colonne.
    const withUserId = await this.prisma.$queryRawUnsafe<any[]>(
      `SELECT s.id, s."firstName", s."lastName", s.position, s.email, s.phone,
              s."schoolLevelId", s."roleType", s."userId",
              EXISTS (
                SELECT 1 FROM staff_admin_assignments a
                 WHERE a."staffId" = s.id AND a."tenantId" = s."tenantId"
                   AND a."isActive" = true
                   AND UPPER(a."adminRole") = ANY($4::text[])
              ) AS "hasDirAssignment"
       FROM staff s
       WHERE s."tenantId" = $1
         AND (s."userId" = $2
              OR ($3::text <> '' AND s."email" IS NOT NULL AND LOWER(s."email") = $3))
       ORDER BY CASE WHEN s."userId" = $2 THEN 0 ELSE 1 END,
                CASE WHEN EXISTS (
                  SELECT 1 FROM staff_admin_assignments a
                   WHERE a."staffId" = s.id AND a."tenantId" = s."tenantId"
                     AND a."isActive" = true
                     AND UPPER(a."adminRole") = ANY($4::text[])
                ) THEN 0 ELSE 1 END,
                s."createdAt" ASC
       LIMIT 1`,
      tenantId, userId, normalizedEmail, DIRECTOR_ROLE_CODES,
    ).catch((e) => {
      this.logger.warn(
        `[DirectorSignature] getStaffForUser (avec userId) indisponible — repli email-only : ${e?.message}`,
      );
      return [];
    });
    if (withUserId?.[0]) return withUserId[0];

    if (!normalizedEmail) return null;
    const emailOnly = await this.prisma.$queryRawUnsafe<any[]>(
      `SELECT s.id, s."firstName", s."lastName", s.position, s.email, s.phone,
              s."schoolLevelId", s."roleType", NULL::text AS "userId",
              EXISTS (
                SELECT 1 FROM staff_admin_assignments a
                 WHERE a."staffId" = s.id AND a."tenantId" = s."tenantId"
                   AND a."isActive" = true
                   AND UPPER(a."adminRole") = ANY($3::text[])
              ) AS "hasDirAssignment"
       FROM staff s
       WHERE s."tenantId" = $1
         AND s."email" IS NOT NULL AND LOWER(s."email") = $2
       ORDER BY CASE WHEN EXISTS (
         SELECT 1 FROM staff_admin_assignments a
          WHERE a."staffId" = s.id AND a."tenantId" = s."tenantId"
            AND a."isActive" = true
            AND UPPER(a."adminRole") = ANY($3::text[])
       ) THEN 0 ELSE 1 END,
                s."createdAt" ASC
       LIMIT 1`,
      tenantId, normalizedEmail, DIRECTOR_ROLE_CODES,
    ).catch(() => []);
    return emailOnly?.[0] ?? null;
  }

  /** Identité de l'utilisateur connecté (fallback promoteur-directeur sans dossier staff). */
  private async getUserIdentity(tenantId: string, userId: string): Promise<{ email: string | null; fullName: string | null }> {
    const rows = await this.prisma.$queryRawUnsafe<any[]>(
      `SELECT email, "firstName", "lastName"
       FROM users
       WHERE "tenantId" = $1 AND id = $2
       LIMIT 1`,
      tenantId, userId,
    ).catch(() => []);
    const u = rows?.[0];
    if (!u) return { email: null, fullName: null };
    return {
      email: u.email ? String(u.email) : null,
      fullName: `${u.firstName || ''} ${u.lastName || ''}`.trim() || null,
    };
  }

  /** Codes de niveau effectifs (défense en profondeur) depuis le rôle session. */
  private roleSuffixToLevelCodes(role?: string | null): string[] | null {
    if (!role) return null;
    const m = role.toUpperCase().match(/_(MAT_PRI|MATERNELLE|PRIMAIRE|SECONDAIRE|MAT|PRI|SEC)$/);
    if (!m) return null;
    const suffix = m[1];
    if (suffix === 'MAT_PRI') return ['MAT', 'PRI'];
    if (suffix === 'MAT' || suffix === 'MATERNELLE') return ['MAT'];
    if (suffix === 'PRI' || suffix === 'PRIMAIRE') return ['PRI'];
    if (suffix === 'SEC' || suffix === 'SECONDAIRE') return ['SEC'];
    return null;
  }

  /** Rôle de session = poste de DIRECTION (toute variante, avec ou sans suffixe). */
  private isDirectionRole(role?: string | null): boolean {
    const r = String(role || '').toUpperCase().replace(/_(MAT_PRI|MATERNELLE|PRIMAIRE|SECONDAIRE|MAT|PRI|SEC|GEN|EN)$/, '');
    return ['DIRECTEUR', 'DIRECTOR', 'DIRECTEUR_GENERAL', 'DIRECTEUR_ETABLISSEMENT',
            'DIRECTEUR_ADJOINT', 'DIRECTEUR_DES_ETUDES', 'PROVISEUR', 'SUPER_DIRECTOR',
            'SCHOOL_DIRECTOR', 'DIRECTOR_GENERAL']
      .includes(r);
  }

  /**
   * Codes de niveau cibles — expansion STRICTE d'un code d'unité administrative
   * (schoolLevelCode d'une affectation RH) :
   *   MAT → Maternelle · PRI → Primaire · SEC → Secondaire
   *   MAT_PRI → Maternelle + Primaire (fusion) · ALL → tous les niveaux.
   * ⭐ Plus aucun élargissement implicite (ex. primaire → + maternelle) : la
   *   signature ne couvre QUE les niveaux assignés (retour promoteur).
   */
  private unitCodeToLevelWanted(code: string, wanted: Set<string>): void {
    const c = String(code || '').toUpperCase().trim();
    if (c === 'MAT' || c === 'MATERNELLE' || c.startsWith('MAT')) wanted.add('MATERNELLE');
    else if (c === 'PRI' || c === 'PRIMAIRE' || c.startsWith('PRI')) wanted.add('PRIMAIRE');
    else if (c === 'SEC' || c === 'SECONDAIRE' || c.startsWith('SEC')) wanted.add('SECONDAIRE');
    else if (c === 'MAT_PRI') { wanted.add('MATERNELLE'); wanted.add('PRIMAIRE'); }
    else if (c === 'ALL') { wanted.add('MATERNELLE'); wanted.add('PRIMAIRE'); wanted.add('SECONDAIRE'); }
  }

  /**
   * Niveaux dirigés (UUIDs school_levels) pour l'utilisateur connecté.
   *
   * ⭐ RÈGLE 2026-12-09 (retour promoteur — source de vérité RH) :
   *   1. SOURCE PRIMAIRE = affectations de direction ACTIVES du module RH →
   *      onglet Administration (staff_admin_assignments) — la section de
   *      signature n'apparaît QUE si un poste de directeur a été assigné,
   *      et elle est STRICTEMENT limitée au(x) niveau(x) de cette affectation
   *      (cas : autre directeur en maternelle+primaire, promoteur directeur
   *      uniquement au secondaire → signature secondaire uniquement).
   *   2. ⭐ 2026-12-09 — Filets de compatibilité OUVERTS À TOUS (y compris le
   *      promoteur en double casquette) quand AUCUNE affectation RH de
   *      direction n'est résoluble, avec matching STRICT :
   *      a. fiches school_directors liées au staff (staffId) ;
   *      b. fiches rattachées PAR EMAIL ou PAR NOM EXACT — staffId NULL OU
   *         staffId d'un dossier portant le même email / le même nom (fin du
   *         filtre staffId IS NULL : la fiche d'un directeur créé via
   *         Paramètres avec un dossier staff à email dérivé était introuvable
   *         → « pas de poste directeur » pour un directeur pourtant reconnu
   *         par le système) ;
   *      c. suffixe du rôle de session (DIRECTEUR_MAT_PRI, DIRECTEUR_SECONDAIRE…)
   *         — défense en profondeur ;
   *      d. ⭐ niveau du dossier staff (staff.schoolLevelId) quand le rôle de
   *         session est un poste de direction SANS suffixe (DIRECTEUR) et que
   *         le dossier n'est pas un profil enseignant.
   */
  private async resolveDirectedLevelIds(
    tenantId: string,
    userId: string,
    role?: string | null,
    userEmail?: string | null,
    userFullName?: string | null,
  ): Promise<{ staff: any | null; user: { email: string | null; fullName: string | null }; ficheLevelIds: string[]; nameMatchedLevelIds: string[]; assignmentLevelIds: string[]; isPromoter: boolean; hasRhAssignment: boolean }> {
    let staff = await this.getStaffForUser(tenantId, userId, userEmail);
    // ⭐⭐ 2026-12-10 — Identité utilisateur : le JWT ne porte PAS firstName/
    //    lastName (payload = sub/email/role/tenantId). L'ANCIENNE condition
    //    `if (!identity.email && !identity.fullName)` ne déclenchait donc JAMAIS
    //    la lecture DB (l'email JWT est toujours présent) → fullName restait
    //    null → TOUS les filets par NOM étaient morts (staff par nom, affectations
    //    par identité, fiches par nom) → « aucun niveau dirigé » pour tout
    //    dossier staff dont l'email ≠ email de connexion. Désormais on charge
    //    l'identité COMPLÈTE depuis la table users dès que le nom manque —
    //    le jwt.strategy renvoie aussi désormais firstName/lastName.
    let identity = { email: userEmail ?? null, fullName: userFullName ?? null };
    if (!identity.fullName) {
      const dbIdentity = await this.getUserIdentity(tenantId, userId);
      identity = {
        email: identity.email || dbIdentity.email,
        fullName: identity.fullName || dbIdentity.fullName,
      };
    }

    // ⭐ 2026-12-10 — LIEN DURABLE user ↔ staff : dès qu'un dossier est retrouvé
    //    (par email ou par nom) sans userId, on l'attache UNE FOIS pour toutes —
    //    les résolutions suivantes passent par userId (instantané, immune aux
    //    changements d'email). Best-effort : échec silencieux si la colonne
    //    n'existe pas encore (boot guard antérieur).
    if (staff && staff.id && identity.fullName) {
      await this.prisma.$executeRawUnsafe(
        `UPDATE staff SET "userId" = $1, "updatedAt" = NOW()
         WHERE id = $2 AND "tenantId" = $3
           AND ("userId" IS NULL OR "userId" = '')`,
        userId, staff.id, tenantId,
      ).catch(() => undefined);
    }

    // ⭐ 2026-12-09 (retour promoteur — « aucun niveau dirigé » alors que
    //    RH → Administration est défini) : filet de rattachement par NOM
    //    quand le dossier staff n'a ni userId ni email joignable (email
    //    dérivé différent du login). Matching strict sur le nom normalisé.
    if (!staff && identity.fullName && normalizeName(identity.fullName).length >= 6) {
      const all = await this.prisma.$queryRawUnsafe<any[]>(
        `SELECT s.id, s."firstName", s."lastName", s.position, s.email, s.phone,
                s."schoolLevelId", s."roleType"
         FROM staff s
         WHERE s."tenantId" = $1`,
        tenantId,
      ).catch(() => []);
      const want = normalizeName(identity.fullName);
      const m = (all || []).find(
        (s) => normalizeName(`${s.firstName || ''} ${s.lastName || ''}`) === want,
      );
      if (m) {
        staff = m;
        this.logger.log(
          `[DirectorSignature] staff rattaché par NOM normalisé (id ${String(m.id).slice(0, 8)}…)`,
        );
      }
    }

    const userRole = String(role || '').toUpperCase();
    const isPromoter =
      ['PROMOTEUR', 'PROMOTER', 'SCHOOL_OWNER'].includes(userRole);

    // 1. ⭐ SOURCE DE VÉRITÉ — affectations de direction actives (RH →
    //    Administration). Le périmètre est STRICTEMENT celui des affectations.
    let assignmentLevelIds: string[] = [];
    if (staff) {
      const assigns = await this.prisma.$queryRawUnsafe<any[]>(
        `SELECT a."schoolLevelCode"
         FROM staff_admin_assignments a
         WHERE a."tenantId" = $1 AND a."staffId" = $2 AND a."isActive" = true
           AND a."adminRole" = ANY($3::text[])`,
        tenantId, staff.id, DIRECTOR_ROLE_CODES,
      ).catch(() => []);

      const wantedCodes = new Set<string>();
      for (const a of assigns || []) {
        this.unitCodeToLevelWanted(String(a.schoolLevelCode || ''), wantedCodes);
      }

      if (wantedCodes.size > 0) {
        const levels = await this.prisma.$queryRawUnsafe<any[]>(
          `SELECT id, code FROM school_levels WHERE "tenantId" = $1`,
          tenantId,
        ).catch(() => []);
        assignmentLevelIds = (levels || [])
          .filter((l) => wantedCodes.has(String(l.code || '').toUpperCase()))
          .map((l) => l.id);
      }
    }

    // 1-bis. ⭐ 2026-12-09 — affectations de direction retrouvées PAR
    //    IDENTITÉ du compte (userId / email / nom) même quand le lien
    //    user↔staff pointe un DOUBLON de dossier sans affectation : la
    //    source de vérité reste staff_admin_assignments, seule la clé de
    //    jointure est élargie. Matching strict, jamais « tous les niveaux ».
    if (assignmentLevelIds.length === 0) {
      const rowsDirect = await this.prisma.$queryRawUnsafe<any[]>(
        `SELECT a."schoolLevelCode", s."firstName", s."lastName",
                s."email", s."userId"
         FROM staff_admin_assignments a
         JOIN staff s ON s.id = a."staffId"
         WHERE a."tenantId" = $1 AND a."isActive" = true
           AND UPPER(a."adminRole") = ANY($2::text[])`,
        tenantId, DIRECTOR_ROLE_CODES,
      ).catch(() => []);
      const emailNorm = String(identity.email || userEmail || '').toLowerCase().trim();
      const fullNameNorm = normalizeName(identity.fullName || '');
      const wantedDirect = new Set<string>();
      for (const r of rowsDirect || []) {
        const sEmail = String(r.email || '').toLowerCase().trim();
        const sName = normalizeName(`${r.firstName || ''} ${r.lastName || ''}`);
        const emailMatch = !!emailNorm && sEmail === emailNorm;
        const uidMatch = !!r.userId && String(r.userId) === String(userId);
        const nameMatch =
          fullNameNorm.length >= 6 && sName === fullNameNorm;
        if (emailMatch || uidMatch || nameMatch) {
          this.unitCodeToLevelWanted(String(r.schoolLevelCode || ''), wantedDirect);
        }
      }
      if (wantedDirect.size > 0) {
        const levels = await this.prisma.$queryRawUnsafe<any[]>(
          `SELECT id, code FROM school_levels WHERE "tenantId" = $1`,
          tenantId,
        ).catch(() => []);
        const direct = (levels || [])
          .filter((l) => wantedDirect.has(String(l.code || '').toUpperCase()))
          .map((l) => l.id);
        if (direct.length > 0) {
          assignmentLevelIds = direct;
          this.logger.log(
            `[DirectorSignature] affectations de direction résolues par IDENTITÉ (${direct.length} niveau(x))`,
          );
        }
      }
    }

    // 2. Filets de compatibilité — uniquement SANS affectation RH de direction.
    //    ⭐ 2026-12-09 : appliqués AUSSI au promoteur (double casquette) — le
    //    matching reste strict (email exact / nom normalisé exact), donc le
    //    promoteur ne récupère que SES niveaux dirigés, jamais tous les
    //    niveaux de l'école.
    let ficheLevelIds: string[] = [];
    let nameMatchedLevelIds: string[] = [];
    if (assignmentLevelIds.length === 0) {
      // 2a. Fiches school_directors existantes (staffId)
      if (staff) {
        const rows = await this.prisma.$queryRawUnsafe<any[]>(
          `SELECT DISTINCT sd."schoolLevelId"
           FROM school_directors sd
           WHERE sd."tenantId" = $1 AND sd."staffId" = $2 AND sd."isActive" = true`,
          tenantId, staff.id,
        ).catch(() => []);
        ficheLevelIds = (rows || []).map((r) => r.schoolLevelId).filter(Boolean);
      }

      // 2b. Fiches rattachées PAR EMAIL ou PAR NOM — staffId NULL OU staffId
      //      d'un dossier joignable portant le même email / le même nom.
      if (ficheLevelIds.length === 0) {
        const emailCandidates = [staff?.email, identity.email, userEmail]
          .filter((e) => e && String(e).trim())
          .map((e) => String(e).toLowerCase().trim());
        const nameCandidates = [identity.fullName, userFullName]
          .filter((n) => n && String(n).trim())
          .map((n) => normalizeName(n));
        if (staff) {
          const staffName = normalizeName(`${staff.firstName || ''} ${staff.lastName || ''}`);
          if (staffName.length >= 6) nameCandidates.push(staffName);
        }
        if (emailCandidates.length > 0 || nameCandidates.length > 0) {
          const fiches = await this.prisma.$queryRawUnsafe<any[]>(
            `SELECT sd."schoolLevelId", sd."email", sd."fullName", sd."staffId"
             FROM school_directors sd
             LEFT JOIN staff s2 ON s2.id = sd."staffId"
             WHERE sd."tenantId" = $1
               AND sd."isActive" = true
               AND (sd."staffId" IS NULL
                    OR ($2::text <> '' AND s2."email" IS NOT NULL AND LOWER(s2."email") = $2)
                    OR ($3::text <> '' AND s2."userId" = $3))`,
            tenantId,
            String(identity.email || userEmail || '').toLowerCase().trim(),
            userId,
          ).catch(() => []);
          for (const f of fiches || []) {
            if (!f?.schoolLevelId) continue;
            const ficheEmail = String(f.email || '').toLowerCase().trim();
            const ficheName = normalizeName(f.fullName);
            const emailMatch = !!ficheEmail && emailCandidates.includes(ficheEmail);
            const nameMatch =
              !!ficheName && nameCandidates.some((n) => n.length >= 6 && ficheName === n);
            if ((emailMatch || nameMatch) && !nameMatchedLevelIds.includes(f.schoolLevelId)) {
              nameMatchedLevelIds.push(f.schoolLevelId);
            }
          }
        }
      }

      // 2c. Défense en profondeur : suffixe du rôle de session
      if (ficheLevelIds.length === 0 && nameMatchedLevelIds.length === 0) {
        const suffixCodes = this.roleSuffixToLevelCodes(role);
        if (suffixCodes) {
          const levels = await this.prisma.$queryRawUnsafe<any[]>(
            `SELECT id, code FROM school_levels WHERE "tenantId" = $1`,
            tenantId,
          ).catch(() => []);
          assignmentLevelIds = (levels || [])
            .filter((l) => suffixCodes.includes(String(l.code || '').toUpperCase()))
            .map((l) => l.id);
        }
      }

      // 2d. ⭐ Dernier filet : niveau du dossier staff quand le rôle de session
      //     est un poste de DIRECTION sans suffixe (ex : « DIRECTEUR ») — le
      //     directeur du système (sidebar) sans affectation RH lisible garde
      //     sa zone de signature sur LE niveau de son dossier. Jamais pour un
      //     profil enseignant (un teacher ne devient pas directeur par accident).
      if (
        assignmentLevelIds.length === 0 && ficheLevelIds.length === 0 &&
        nameMatchedLevelIds.length === 0 &&
        staff && staff.schoolLevelId &&
        this.isDirectionRole(role) &&
        String(staff.roleType || '').toUpperCase() !== 'TEACHER'
      ) {
        const lv = await this.prisma.$queryRawUnsafe<any[]>(
          `SELECT id, code FROM school_levels
           WHERE "tenantId" = $1 AND id = $2 AND "isActive" = true`,
          tenantId, staff.schoolLevelId,
        ).catch(() => []);
        if (lv && lv[0]?.id) {
          assignmentLevelIds = [String(lv[0].id)];
          this.logger.log(
            `[DirectorSignature] niveau dirigé résolu depuis staff.schoolLevelId (${String(lv[0].code)}) pour le rôle ${role}`,
          );
        }
      }

      // 2e. ⭐ FIX 2026-12-19 (retour promoteur — « la zone de signature du
      //     promoteur qui a la casquette de directeur est introuvable ») :
      //     filet PROPRIÉTAIRE — un promoteur/propriétaire de l'école SANS
      //     aucune résolution (pas d'affectation RH de direction lisible, pas
      //     de fiche school_directors à son nom/email, pas de suffixe de rôle,
      //     pas de dossier staff joignable) récupère les niveaux de SON école
      //     NON DIRIGÉS par un autre directeur :
      //       · affectations de direction actives d'un AUTRE dossier staff ;
      //       · fiches school_directors actives portant l'email/nom d'un
      //         AUTRE titulaire.
      //     → il peut apposer SA signature sur les niveaux restés sans
      //     directeur (souvent TOUS les niveaux quand il est le seul), sans
      //     jamais écraser la signature d'un collègue directeur.
      if (
        assignmentLevelIds.length === 0 && ficheLevelIds.length === 0 &&
        nameMatchedLevelIds.length === 0 && isPromoter
      ) {
        const emailNorm = String(identity.email || userEmail || '').toLowerCase().trim();
        const fullNameNorm = normalizeName(identity.fullName || '');
        const uidNorm = String(userId || '');

        // Niveaux revendiqués par des AFFECTATIONS de direction d'autres staffs.
        const otherAssignRows = await this.prisma.$queryRawUnsafe<any[]>(
          `SELECT a."schoolLevelCode", s.id AS "staffId", s.email, s."firstName", s."lastName", s."userId"
           FROM staff_admin_assignments a
           JOIN staff s ON s.id = a."staffId"
           WHERE a."tenantId" = $1 AND a."isActive" = true
             AND UPPER(a."adminRole") = ANY($2::text[])`,
          tenantId, DIRECTOR_ROLE_CODES,
        ).catch(() => []);
        const claimedCodes = new Set<string>();
        for (const r of otherAssignRows || []) {
          const mine =
            (r.staffId && staff && String(r.staffId) === String(staff.id)) ||
            (!!r.userId && String(r.userId) === uidNorm) ||
            (!!emailNorm && String(r.email || '').toLowerCase().trim() === emailNorm) ||
            (fullNameNorm.length >= 6 &&
              normalizeName(`${r.firstName || ''} ${r.lastName || ''}`) === fullNameNorm);
          if (mine) continue; // mon propre poste → déjà couvert par 1/1-bis
          this.unitCodeToLevelWanted(String(r.schoolLevelCode || ''), claimedCodes);
        }

        // Niveaux revendiqués par des FICHES school_directors d'autres titulaires.
        const ficheRows = await this.prisma.$queryRawUnsafe<any[]>(
          `SELECT sd."schoolLevelId", sd."email", sd."fullName", sd."staffId",
                  s.email AS "staffEmail", s."firstName" AS "staffFirst",
                  s."lastName" AS "staffLast", s."userId" AS "staffUserId"
           FROM school_directors sd
           LEFT JOIN staff s ON s.id = sd."staffId"
           WHERE sd."tenantId" = $1 AND sd."isActive" = true`,
          tenantId,
        ).catch(() => []);
        const claimedLevelIds = new Set<string>();
        for (const f of ficheRows || []) {
          const ownerEmail = String(f.staffEmail || f.email || '').toLowerCase().trim();
          const ownerName = normalizeName(
            `${f.staffFirst || ''} ${f.staffLast || ''}`.trim() || String(f.fullName || ''),
          );
          const mine =
            (f.staffId && staff && String(f.staffId) === String(staff.id)) ||
            (!!f.staffUserId && String(f.staffUserId) === uidNorm) ||
            (!!emailNorm && ownerEmail === emailNorm) ||
            (fullNameNorm.length >= 6 && ownerName === fullNameNorm);
          if (mine) continue;
          if (f.schoolLevelId) claimedLevelIds.add(String(f.schoolLevelId));
        }

        if (claimedCodes.size > 0 || claimedLevelIds.size > 0) {
          const levels = await this.prisma.$queryRawUnsafe<any[]>(
            `SELECT id, code FROM school_levels WHERE "tenantId" = $1 AND "isActive" = true`,
            tenantId,
          ).catch(() => []);
          const free = (levels || []).filter((l) => {
            if (claimedLevelIds.has(String(l.id))) return false;
            if (claimedCodes.has(String(l.code || '').toUpperCase())) return false;
            return true;
          });
          if (free.length > 0) {
            assignmentLevelIds = free.map((l) => String(l.id));
            this.logger.log(
              `[DirectorSignature] filet promoteur-propriétaire : ${free.length} niveau(x) sans autre directeur (${free.map((l) => l.code).join(', ')})`,
            );
          }
        }
      }
    }

    return {
      staff, user: identity, ficheLevelIds, nameMatchedLevelIds, assignmentLevelIds,
      isPromoter, hasRhAssignment: assignmentLevelIds.length > 0,
    };
  }

  // ─── GET — état actuel de la signature du directeur connecté ─────────────

  async getMySignature(
    tenantId: string,
    userId: string,
    role?: string | null,
    userEmail?: string | null,
    userFullName?: string | null,
  ): Promise<DirectorSignatureState> {
    const { staff, ficheLevelIds, nameMatchedLevelIds, assignmentLevelIds } =
      await this.resolveDirectedLevelIds(tenantId, userId, role, userEmail, userFullName);

    const allLevelIds: string[] = [];
    for (const id of [...ficheLevelIds, ...nameMatchedLevelIds, ...assignmentLevelIds]) {
      if (!allLevelIds.includes(id)) allLevelIds.push(id);
    }

    if (allLevelIds.length === 0) {
      return {
        staffName: staff ? `${staff.firstName || ''} ${staff.lastName || ''}`.trim() : null,
        functionLabel: staff?.position ?? null,
        levels: [],
        signatureDataUrl: null,
        hasFiches: false,
      };
    }

    const levels = await this.prisma.$queryRawUnsafe<any[]>(
      `SELECT id, code, name FROM school_levels WHERE "tenantId" = $1`,
      tenantId,
    ).catch(() => []);
    const levelById = new Map<string, any>();
    for (const l of levels || []) levelById.set(l.id, l);

    // Fiches existantes sur ces niveaux (toutes langues) — liées au staff
    // OU rattachées par email/nom (fiches sans staffId, promoteur-directeur)
    const fiches = await this.prisma.$queryRawUnsafe<any[]>(
      `SELECT sd.*, sl.code AS "schoolLevelCode", sl.name AS "schoolLevelName"
       FROM school_directors sd
       LEFT JOIN school_levels sl ON sl.id = sd."schoolLevelId"
       WHERE sd."tenantId" = $1 AND sd."isActive" = true
         AND sd."schoolLevelId" = ANY($2::text[])
         AND ($3::boolean = true OR sd."staffId" = $4::text OR sd."staffId" IS NULL)`,
      tenantId, allLevelIds, !!staff, staff?.id ?? null,
    ).catch(() => []);

    const outLevels: DirectorSignatureLevel[] = [];
    let signature: string | null = null;

    for (const levelId of allLevelIds) {
      const lv = levelById.get(levelId);
      const levelFiches = (fiches || []).filter((f) => f.schoolLevelId === levelId);
      // Priorité à MA fiche (staffId), sinon fiche rattachée par nom/email
      const myFiche =
        (staff ? levelFiches.find((f) => f.staffId === staff.id) : null) ||
        levelFiches.find((f) => !f.staffId) ||
        levelFiches[0] ||
        null;
      const frFiche =
        levelFiches.find((f) => (f.language || 'FR').toUpperCase() === 'FR') || myFiche;
      const sig = frFiche ? (frFiche.signatureDataUrl || frFiche.signatureUploadedUrl || null) : null;
      if (!signature && sig) signature = sig;
      outLevels.push({
        ficheId: frFiche?.id ?? null,
        schoolLevelId: levelId,
        schoolLevelName: lv?.name || frFiche?.schoolLevelName || 'Niveau',
        schoolLevelCode: String(lv?.code || frFiche?.schoolLevelCode || '').toUpperCase(),
        language: frFiche?.language || 'FR',
        holderName: frFiche?.fullName ?? null,
        hasSignature: !!sig,
        signatureDataUrl: sig,
      });
    }

    return {
      staffName: staff ? `${staff.firstName || ''} ${staff.lastName || ''}`.trim() : null,
      functionLabel: staff?.position ?? null,
      levels: outLevels,
      signatureDataUrl: signature,
      hasFiches: (fiches || []).length > 0,
      // ⭐ 2026-12-21 — diagnostic exposé (les frontends le lisaient déjà sans
      //    le recevoir : garde mobile _allowed + carte web) : true dès qu'un
      //    périmètre de direction est résolu (niveaux, fiches directeurs ou
      //    signature existante). L'UI applique le pattern enseignants : la zone
      //    se rend toujours, ce champ ne sert qu'au bandeau informatif.
      hasDirectorProfile:
        outLevels.length > 0 || (fiches || []).length > 0 || !!signature,
    };
  }

  // ─── POST — enregistrer la signature du directeur connecté ───────────────

  async saveMySignature(
    tenantId: string,
    userId: string,
    signatureDataUrl: string,
    role?: string | null,
    userEmail?: string | null,
    userFullName?: string | null,
  ): Promise<DirectorSignatureState> {
    if (!signatureDataUrl || typeof signatureDataUrl !== 'string') {
      throw new BadRequestException('signatureDataUrl est requis');
    }
    if (!signatureDataUrl.startsWith('data:image')) {
      throw new BadRequestException('La signature doit être une image (data URL base64).');
    }
    // Garde-fou taille (base64 ≈ 4/3 des octets) — 1,5 Mo de données max
    if (signatureDataUrl.length > 2_000_000) {
      throw new BadRequestException('Signature trop volumineuse (max ~1,5 Mo).');
    }

    const { staff, user: identity, ficheLevelIds, nameMatchedLevelIds, assignmentLevelIds } =
      await this.resolveDirectedLevelIds(tenantId, userId, role, userEmail, userFullName);

    const levelIds: string[] = [];
    for (const id of [...ficheLevelIds, ...nameMatchedLevelIds, ...assignmentLevelIds]) {
      if (!levelIds.includes(id)) levelIds.push(id);
    }
    if (levelIds.length === 0) {
      throw new BadRequestException(
        'Aucun niveau scolaire dirigé trouvé pour ce compte — la signature de direction est disponible dès que le poste de directeur a été assigné via le module RH → onglet Administration.',
      );
    }

    // Identité affichée sur la fiche : dossier staff (source de vérité), sinon
    // nom de l'utilisateur connecté (promoteur-directeur sans dossier staff).
    const fullName = staff
      ? `${staff.firstName || ''} ${staff.lastName || ''}`.trim() || identity.fullName || 'DIRECTEUR'
      : (identity.fullName || 'DIRECTEUR').trim();
    const functionLabel = staff?.position || 'DIRECTEUR';
    const ownerStaffId = staff?.id ?? null;
    const ownerEmail = staff?.email || identity.email || null;

    for (const levelId of levelIds) {
      // Upsert sur la fiche FR (langue par défaut) + synchroniser la fiche EN
      // si elle existe déjà (ne PAS créer de doublon EN à vide).
      const rows = await this.prisma.$queryRawUnsafe<any[]>(
        `SELECT id, language FROM school_directors
         WHERE "tenantId" = $1 AND "schoolLevelId" = $2 AND "isActive" = true`,
        tenantId, levelId,
      ).catch(() => []);
      const existing = rows || [];
      const fr = existing.find((f) => (f.language || 'FR').toUpperCase() === 'FR');
      const en = existing.find((f) => (f.language || '').toUpperCase() === 'EN');

      if (fr) {
        await this.prisma.$executeRawUnsafe(
          `UPDATE school_directors
           SET "signatureDataUrl" = $1, "signatureUploadedUrl" = NULL,
               "fullName" = COALESCE(NULLIF($2, ''), school_directors."fullName"),
               "functionLabel" = COALESCE(NULLIF($3, ''), school_directors."functionLabel"),
               "staffId" = COALESCE($4::text, school_directors."staffId"),
               "email" = COALESCE(NULLIF($5, ''), school_directors."email"),
               "updatedAt" = NOW()
           WHERE id = $6`,
          signatureDataUrl, fullName, functionLabel, ownerStaffId, ownerEmail, fr.id,
        ).catch(() => undefined);
      } else {
        // ⭐ Pas de ON CONFLICT : la table school_directors n'a AUCUNE contrainte
        //    unique — l'existence vient d'être vérifiée ci-dessus ; un doublon
        //    résiduel frapperait une erreur SQL50 avec ON CONFLICT et ferait
        //    échouer l'enregistrement en silence.
        const id = crypto.randomUUID();
        await this.prisma.$executeRawUnsafe(
          `INSERT INTO school_directors (id, "tenantId", "schoolLevelId", "language",
             "fullName", "functionLabel", "email", "phone",
             "signatureDataUrl", "signatureUploadedUrl", "staffId",
             "isActive", "createdAt", "updatedAt")
           VALUES ($1, $2, $3, 'FR', $4, $5, $6, NULL, $7, NULL, $8::text, true, NOW(), NOW())`,
          id, tenantId, levelId, fullName, functionLabel, ownerEmail,
          signatureDataUrl, ownerStaffId,
        ).catch((e) => {
          this.logger.warn(`[DirectorSignature] insert fiche FR ${levelId} : ${e?.message}`);
        });
      }

      if (en) {
        await this.prisma.$executeRawUnsafe(
          `UPDATE school_directors
           SET "signatureDataUrl" = $1, "signatureUploadedUrl" = NULL,
               "fullName" = COALESCE(NULLIF($2, ''), school_directors."fullName"),
               "staffId" = COALESCE($3::text, school_directors."staffId"),
               "updatedAt" = NOW()
           WHERE id = $4`,
          signatureDataUrl, fullName, ownerStaffId, en.id,
        ).catch(() => undefined);
      }
    }

    this.logger.log(`[DirectorSignature] signature enregistrée (staff=${ownerStaffId ?? 'sans dossier'}) sur ${levelIds.length} niveau(x)`);
    return this.getMySignature(tenantId, userId, role, userEmail, userFullName);
  }

  // ─── DELETE — supprimer la signature du directeur connecté ───────────────

  async deleteMySignature(
    tenantId: string,
    userId: string,
    userEmail?: string | null,
  ): Promise<{ success: boolean }> {
    const staff = await this.getStaffForUser(tenantId, userId);
    if (!staff) {
      // Promoteur-directeur sans dossier staff : effacer uniquement les fiches
      // qui portent SON nom / email (jamais celles d'un autre directeur).
      const identity = await this.getUserIdentity(tenantId, userId);
      const mine = normalizeName(identity.fullName);
      const emailCandidates = [userEmail, identity.email]
        .filter((e) => e && String(e).trim())
        .map((e) => String(e).toLowerCase().trim());
      const fiches = await this.prisma.$queryRawUnsafe<any[]>(
        `SELECT id, "fullName", "email" FROM school_directors
         WHERE "tenantId" = $1 AND "isActive" = true AND "staffId" IS NULL`,
        tenantId,
      ).catch(() => []);
      const myIds = (fiches || [])
        .filter((f) => {
          const fe = String(f.email || '').toLowerCase().trim();
          if (fe && emailCandidates.includes(fe)) return true;
          const fn = normalizeName(f.fullName);
          return !!fn && mine.length >= 6 && fn === mine;
        })
        .map((f) => f.id);
      for (const id of myIds) {
        await this.prisma.$executeRawUnsafe(
          `UPDATE school_directors
           SET "signatureDataUrl" = NULL, "signatureUploadedUrl" = NULL, "updatedAt" = NOW()
           WHERE id = $1`,
          id,
        ).catch(() => undefined);
      }
      return { success: true };
    }
    await this.prisma.$executeRawUnsafe(
      `UPDATE school_directors
       SET "signatureDataUrl" = NULL, "signatureUploadedUrl" = NULL, "updatedAt" = NOW()
       WHERE "tenantId" = $1 AND "staffId" = $2 AND "isActive" = true`,
      tenantId, staff.id,
    ).catch(() => undefined);
    return { success: true };
  }
}
