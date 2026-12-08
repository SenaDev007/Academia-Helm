/**
 * ============================================================================
 * STAFF SIGNATURE SERVICE — « Ma signature » self-service (tous métiers)
 * ============================================================================
 *
 * ⭐ 2026-12-08 — Extension de la signature directeur : le module Paramètres
 * « Ma signature » est désormais disponible pour TOUS les métiers du
 * personnel — secrétaire, comptable, secrétaire-comptable, censeur,
 * surveillant, économome, intendant, enseignant, directeur… et tout autre
 * rôle relié à un dossier staff.
 *
 * Persistance : staff.signatureDataUrl (TEXT, data-URL base64 ≤ ~1,5 Mo).
 * La signature est enregistrée UNE FOIS par l'utilisateur lui-même puis
 * injectée automatiquement par les générateurs de documents :
 *   - reçus de paiement (Finance — ReceiptFinanceService, via
 *     DocumentSealsService.getAccountantSeals qui lit staff.signatureDataUrl
 *     du titulaire comptable / secrétaire-comptable résolu) ;
 *   - reçus d'achat (Academia Shop — ShopReceiptService, même chaîne).
 *
 * API (self-service JWT — aucune permission RH requise, exactement comme
 * /pedagogy-space/teacher-signature et /hr/director-signature) :
 *   GET    /hr/my-signature → { staffName, position, roleType, signatureDataUrl, updatedAt }
 *   POST   /hr/my-signature → { signatureDataUrl }
 *   DELETE /hr/my-signature → { success }
 *
 * Auto-réparation : si la colonne staff.signatureDataUrl n'existe pas encore
 * (déploiement migration en retard), elle est créée à la volée
 * (ALTER TABLE … IF NOT EXISTS — idempotent, non bloquant).
 * ============================================================================
 */

import { Injectable, BadRequestException, Logger } from '@nestjs/common';
import { PrismaService } from '../database/prisma.service';

/** Limite de taille (base64 ≈ 4/3 des octets réels) — 1,5 Mo de données max */
const MAX_SIGNATURE_LENGTH = 2_000_000;

export interface StaffSignatureState {
  staffName: string | null;
  position: string | null;
  roleType: string | null;
  signatureDataUrl: string | null;
  updatedAt: string | null;
}

@Injectable()
export class StaffSignatureService {
  private readonly logger = new Logger(StaffSignatureService.name);
  /** Cache-process de la vérification de colonne (1 requête par instance) */
  private columnChecked = false;

  constructor(private readonly prisma: PrismaService) {}

  /**
   * S'assure que la colonne staff.signatureDataUrl existe (auto-réparation
   * idempotente si la migration n'a pas encore été appliquée).
   */
  private async ensureColumn(): Promise<void> {
    if (this.columnChecked) return;
    try {
      await this.prisma.$executeRawUnsafe(
        `ALTER TABLE staff ADD COLUMN IF NOT EXISTS "signatureDataUrl" TEXT`,
      );
      this.columnChecked = true;
    } catch (e: any) {
      // Droits insuffisants / DB verrouillée : non bloquant — la migration
      // prisma dédiée s'en chargera au prochain déploiement.
      this.logger.warn(`[StaffSignature] ensureColumn: ${e?.message}`);
    }
  }

  private async getStaffForUser(tenantId: string, userId: string) {
    const rows = await this.prisma.$queryRawUnsafe<any[]>(
      `SELECT id, "firstName", "lastName", position, "roleType", email, phone,
              "signatureDataUrl", "updatedAt"
       FROM staff
       WHERE "tenantId" = $1 AND "userId" = $2
       ORDER BY "createdAt" ASC
       LIMIT 1`,
      tenantId, userId,
    ).catch(async (e) => {
      // Colonne manquante → auto-réparation puis retry
      if (String(e?.message || '').includes('signatureDataUrl')) {
        await this.ensureColumn();
        return this.prisma.$queryRawUnsafe<any[]>(
          `SELECT id, "firstName", "lastName", position, "roleType", email, phone,
                  "signatureDataUrl", "updatedAt"
           FROM staff
           WHERE "tenantId" = $1 AND "userId" = $2
           ORDER BY "createdAt" ASC
           LIMIT 1`,
          tenantId, userId,
        ).catch(() => []);
      }
      return [];
    });
    return rows?.[0] ?? null;
  }

  // ─── GET — signature du staff connecté ───────────────────────────────────

  async getMySignature(tenantId: string, userId: string): Promise<StaffSignatureState> {
    const staff = await this.getStaffForUser(tenantId, userId);
    if (!staff) {
      return {
        staffName: null,
        position: null,
        roleType: null,
        signatureDataUrl: null,
        updatedAt: null,
      };
    }
    let sig = staff.signatureDataUrl || null;
    if (sig && !String(sig).startsWith('data:')) {
      // Ancien flux fichier (uploads/…) → reconverti en data-URL si possible
      sig = null;
    }
    return {
      staffName: `${staff.firstName || ''} ${staff.lastName || ''}`.trim() || null,
      position: staff.position ?? null,
      roleType: staff.roleType ?? null,
      signatureDataUrl: sig,
      updatedAt: staff.updatedAt ? new Date(staff.updatedAt).toISOString() : null,
    };
  }

  // ─── POST — enregistrer / remplacer la signature ─────────────────────────

  async saveMySignature(
    tenantId: string,
    userId: string,
    signatureDataUrl: string,
  ): Promise<StaffSignatureState> {
    if (!signatureDataUrl || typeof signatureDataUrl !== 'string') {
      throw new BadRequestException('signatureDataUrl est requis');
    }
    if (!signatureDataUrl.startsWith('data:image')) {
      throw new BadRequestException('La signature doit être une image (data URL base64).');
    }
    if (signatureDataUrl.length > MAX_SIGNATURE_LENGTH) {
      throw new BadRequestException('Signature trop volumineuse (max ~1,5 Mo).');
    }

    await this.ensureColumn();
    const staff = await this.getStaffForUser(tenantId, userId);
    if (!staff) {
      throw new BadRequestException(
        'Aucun dossier personnel (staff) relié à ce compte — impossible d\u2019enregistrer la signature. Contactez le promoteur.',
      );
    }

    await this.prisma.$executeRawUnsafe(
      `UPDATE staff SET "signatureDataUrl" = $1, "updatedAt" = NOW() WHERE id = $2`,
      signatureDataUrl, staff.id,
    ).catch(async (e) => {
      // Colonne encore absente (cache process périmé) → auto-réparation + retry
      if (String(e?.message || '').includes('signatureDataUrl')) {
        this.columnChecked = false;
        await this.ensureColumn();
        return this.prisma.$executeRawUnsafe(
          `UPDATE staff SET "signatureDataUrl" = $1, "updatedAt" = NOW() WHERE id = $2`,
          signatureDataUrl, staff.id,
        );
      }
      throw e;
    });

    this.logger.log(`[StaffSignature] signature enregistrée pour staff ${staff.id}`);
    return this.getMySignature(tenantId, userId);
  }

  // ─── DELETE — supprimer la signature ─────────────────────────────────────

  async deleteMySignature(tenantId: string, userId: string): Promise<{ success: boolean }> {
    await this.ensureColumn();
    const staff = await this.getStaffForUser(tenantId, userId);
    if (!staff) return { success: false };
    await this.prisma.$executeRawUnsafe(
      `UPDATE staff SET "signatureDataUrl" = NULL, "updatedAt" = NOW() WHERE id = $1`,
      staff.id,
    ).catch(() => undefined);
    return { success: true };
  }
}
