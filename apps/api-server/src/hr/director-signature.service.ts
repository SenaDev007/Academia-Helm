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
 *   2. staff_admin_assignments actives (DIRECTEUR, DIRECTEUR_ADJOINT,
 *      DIRECTEUR_GENERAL, PROVISEUR) → expansion du code de niveau :
 *      MAT→Maternelle, PRI→Primaire, SEC→Secondaire,
 *      MAT_PRI→Maternelle+Primaire (fusion), ALL→tous les niveaux.
 *   3. Suffixe du rôle de session (DIRECTEUR_MAT_PRI, DIRECTEUR_SECONDAIRE…)
 *      — défense en profondeur.
 *
 * Si aucune fiche n'existe, POST crée une fiche par niveau dirigé
 * (fullName résolu depuis le Staff — source de vérité).
 * ============================================================================
 */

import { Injectable, BadRequestException, Logger } from '@nestjs/common';
import * as crypto from 'crypto';
import { PrismaService } from '../database/prisma.service';

const DIRECTOR_ROLE_CODES = ['DIRECTEUR', 'DIRECTEUR_ADJOINT', 'DIRECTEUR_GENERAL', 'PROVISEUR'];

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

  private async getStaffForUser(tenantId: string, userId: string) {
    const rows = await this.prisma.$queryRawUnsafe<any[]>(
      `SELECT id, "firstName", "lastName", position, email, phone
       FROM staff
       WHERE "tenantId" = $1 AND "userId" = $2
       ORDER BY "createdAt" ASC
       LIMIT 1`,
      tenantId, userId,
    ).catch(() => []);
    return rows?.[0] ?? null;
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

  /**
   * Niveaux dirigés (UUIDs school_levels) pour l'utilisateur connecté.
   * Ordre : fiches existantes → affectations actives → suffixe du rôle.
   */
  private async resolveDirectedLevelIds(
    tenantId: string,
    userId: string,
    role?: string | null,
  ): Promise<{ staff: any | null; ficheLevelIds: string[]; assignmentLevelIds: string[] }> {
    const staff = await this.getStaffForUser(tenantId, userId);

    // 1. Fiches school_directors existantes (staffId)
    let ficheLevelIds: string[] = [];
    if (staff) {
      const rows = await this.prisma.$queryRawUnsafe<any[]>(
        `SELECT DISTINCT sd."schoolLevelId"
         FROM school_directors sd
         WHERE sd."tenantId" = $1 AND sd."staffId" = $2 AND sd."isActive" = true`,
        tenantId, staff.id,
      ).catch(() => []);
      ficheLevelIds = (rows || []).map((r) => r.schoolLevelId).filter(Boolean);
    }

    // 2. Affectations administratives actives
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
        const code = String(a.schoolLevelCode || '').toUpperCase().trim();
        if (code === 'MAT' || code === 'MATERNELLE') wantedCodes.add('MATERNELLE');
        else if (code === 'PRI' || code === 'PRIMAIRE') wantedCodes.add('PRIMAIRE');
        else if (code === 'SEC' || code === 'SECONDAIRE') wantedCodes.add('SECONDAIRE');
        else if (code === 'MAT_PRI') { wantedCodes.add('MATERNELLE'); wantedCodes.add('PRIMAIRE'); }
        else if (code === 'ALL') {
          wantedCodes.add('MATERNELLE'); wantedCodes.add('PRIMAIRE'); wantedCodes.add('SECONDAIRE');
        }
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

    // 3. Défense en profondeur : suffixe du rôle de session
    if (ficheLevelIds.length === 0 && assignmentLevelIds.length === 0) {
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

    return { staff, ficheLevelIds, assignmentLevelIds };
  }

  // ─── GET — état actuel de la signature du directeur connecté ─────────────

  async getMySignature(tenantId: string, userId: string, role?: string | null): Promise<DirectorSignatureState> {
    const { staff, ficheLevelIds, assignmentLevelIds } = await this.resolveDirectedLevelIds(tenantId, userId, role);

    const allLevelIds: string[] = [];
    for (const id of [...ficheLevelIds, ...assignmentLevelIds]) {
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

    // Fiches existantes sur ces niveaux (toutes langues)
    const fiches = staff
      ? await this.prisma.$queryRawUnsafe<any[]>(
          `SELECT sd.*, sl.code AS "schoolLevelCode", sl.name AS "schoolLevelName"
           FROM school_directors sd
           LEFT JOIN school_levels sl ON sl.id = sd."schoolLevelId"
           WHERE sd."tenantId" = $1 AND sd."staffId" = $2 AND sd."isActive" = true
             AND sd."schoolLevelId" = ANY($3::text[])`,
          tenantId, staff.id, allLevelIds,
        ).catch(() => [])
      : [];

    const outLevels: DirectorSignatureLevel[] = [];
    let signature: string | null = null;

    for (const levelId of allLevelIds) {
      const lv = levelById.get(levelId);
      const levelFiches = (fiches || []).filter((f) => f.schoolLevelId === levelId);
      const frFiche = levelFiches.find((f) => (f.language || 'FR').toUpperCase() === 'FR') || levelFiches[0] || null;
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
    };
  }

  // ─── POST — enregistrer la signature du directeur connecté ───────────────

  async saveMySignature(
    tenantId: string,
    userId: string,
    signatureDataUrl: string,
    role?: string | null,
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

    const { staff, ficheLevelIds, assignmentLevelIds } = await this.resolveDirectedLevelIds(tenantId, userId, role);
    if (!staff) {
      throw new BadRequestException(
        'Aucun dossier personnel (staff) relié à ce compte — impossible d\u2019enregistrer la signature. Contactez le promoteur.',
      );
    }

    const levelIds: string[] = [];
    for (const id of [...ficheLevelIds, ...assignmentLevelIds]) {
      if (!levelIds.includes(id)) levelIds.push(id);
    }
    if (levelIds.length === 0) {
      throw new BadRequestException(
        'Aucun niveau scolaire dirigé trouvé pour ce compte — impossible de rattacher la signature.',
      );
    }

    const fullName = `${staff.firstName || ''} ${staff.lastName || ''}`.trim();
    const functionLabel = staff.position || 'DIRECTEUR';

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
               "staffId" = $4, "updatedAt" = NOW()
           WHERE id = $5`,
          signatureDataUrl, fullName, functionLabel, staff.id, fr.id,
        ).catch(() => undefined);
      } else {
        const id = crypto.randomUUID();
        await this.prisma.$executeRawUnsafe(
          `INSERT INTO school_directors (id, "tenantId", "schoolLevelId", "language",
             "fullName", "functionLabel", "email", "phone",
             "signatureDataUrl", "signatureUploadedUrl", "staffId",
             "isActive", "createdAt", "updatedAt")
           VALUES ($1, $2, $3, 'FR', $4, $5, $6, $7, $8, NULL, $9, true, NOW(), NOW())
           ON CONFLICT ("tenantId", "schoolLevelId", "language") DO UPDATE SET
             "signatureDataUrl" = $8,
             "signatureUploadedUrl" = NULL,
             "fullName" = COALESCE(NULLIF($4, ''), school_directors."fullName"),
             "functionLabel" = COALESCE(NULLIF($5, ''), school_directors."functionLabel"),
             "staffId" = $9,
             "isActive" = true,
             "updatedAt" = NOW()`,
          id, tenantId, levelId, fullName, functionLabel, staff.email || null, staff.phone || null,
          signatureDataUrl, staff.id,
        ).catch((e) => {
          this.logger.warn(`[DirectorSignature] upsert fiche FR ${levelId} : ${e?.message}`);
        });
      }

      if (en) {
        await this.prisma.$executeRawUnsafe(
          `UPDATE school_directors
           SET "signatureDataUrl" = $1, "signatureUploadedUrl" = NULL,
               "fullName" = COALESCE(NULLIF($2, ''), school_directors."fullName"),
               "staffId" = $3, "updatedAt" = NOW()
           WHERE id = $4`,
          signatureDataUrl, fullName, staff.id, en.id,
        ).catch(() => undefined);
      }
    }

    this.logger.log(`[DirectorSignature] signature enregistrée pour staff ${staff.id} sur ${levelIds.length} niveau(x)`);
    return this.getMySignature(tenantId, userId, role);
  }

  // ─── DELETE — supprimer la signature du directeur connecté ───────────────

  async deleteMySignature(tenantId: string, userId: string): Promise<{ success: boolean }> {
    const staff = await this.getStaffForUser(tenantId, userId);
    if (!staff) return { success: false };
    await this.prisma.$executeRawUnsafe(
      `UPDATE school_directors
       SET "signatureDataUrl" = NULL, "signatureUploadedUrl" = NULL, "updatedAt" = NOW()
       WHERE "tenantId" = $1 AND "staffId" = $2 AND "isActive" = true`,
      tenantId, staff.id,
    ).catch(() => undefined);
    return { success: true };
  }
}
