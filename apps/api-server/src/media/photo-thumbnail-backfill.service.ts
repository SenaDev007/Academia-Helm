/**
 * ============================================================================
 * PhotoThumbnailBackfillService — Réparation ONE-SHOT des photos plein format
 * ============================================================================
 *
 * ⭐ PERF 2026-12 — Contexte plaintes « les données mettent plusieurs minutes
 *    à charger » (secrétaires, comptables, directeurs, enseignants, parents) :
 *
 *    Avant ce correctif, uploadStudentPhotoDataUrl / uploadStaffPhotoDataUrl
 *    stockaient la MÊME photo base64 PLEINE TAILLE (jusqu'à 5 Mo, p. ex. une
 *    photo de 2,1 Mo constatée en production) dans :
 *      - StudentPhoto.originalUrl / hdUrl / thumbnailUrl (3 copies) ;
 *      - Student.photoUrl (4e copie, servie par CHAQUE liste d'élèves et par
 *        le pull de sync `SELECT * FROM students`).
 *    Sur une connexion école africaine (1-2 Mbps partagés), une liste de
 *    quelques dizaines d'élèves photographed représentait des DIZAINES de Mo
 *    → plusieurs minutes de chargement, web ET mobile (le mobile Charge le
 *    même web app via Capacitor).
 *
 *    Le service :
 *      1. régénère les photos déjà stockées trop lourdes :
 *         originalUrl/hdUrl ≤ 1024px (q80), thumbnailUrl ≤ 256px (q72) ;
 *      2. resynchronise Student.photoUrl sur la nouvelle vignette ;
 *      3. répare les Student.photoUrl « orphelins » (pas de ligne
 *         StudentPhoto) en créant la ligne photo correspondante.
 *
 *    Garanties :
 *      - IDEMPOTENT : la requête de sélection ne matche que les lignes encore
 *        trop lourdes → au boot suivant, plus rien à faire (scan gratuit) ;
 *      - RATE-LIMITÉ : 5 photos par lot, pause 300 ms entre lots, taille de
 *        page bornée → aucune pression prolongée sur Neon ;
 *      - FAIL-OPEN : une image illisible est recopiée telle quelle (aucune
 *        perte de données) ;
 *      - NE TOUCHE PAS aux URLs http(s) (stockage R2) ni aux petites images.
 *
 *    Lancement : automatique 45 s après le boot (laisser l'app démarrer),
 *    puis stop dès qu'un scan ne trouve plus rien.
 * ============================================================================
 */

import { Injectable, Logger, OnModuleInit } from '@nestjs/common';
import { PrismaService } from '../database/prisma.service';
import { ImageOptimizationService } from './image-optimization.service';

/** Vignette : on considère « déjà petite » une image ≤ 40 Ko. */
const THUMB_MAX_BYTES = 40 * 1024;
/** Original/hd : on considère « déjà petite » une image ≤ 150 Ko. */
const HD_MAX_BYTES = 150 * 1024;

@Injectable()
export class PhotoThumbnailBackfillService implements OnModuleInit {
  private readonly logger = new Logger('PhotoThumbnailBackfill');

  /** Délai avant le 1er balayage (laisser le boot + warmup DB finir). */
  private readonly startupDelayMs = 45_000;
  /** Photos traitées par lot. */
  private readonly batchSize = 5;
  /** Pause entre lots (ms) — éviter la pression Neon. */
  private readonly interBatchDelayMs = 300;

  constructor(
    private readonly prisma: PrismaService,
    private readonly imageOptimization: ImageOptimizationService,
  ) {}

  onModuleInit(): void {
    setTimeout(() => {
      this.run().catch((e) =>
        this.logger.error(`Backfill interrompu : ${e instanceof Error ? e.message : String(e)}`),
      );
    }, this.startupDelayMs).unref?.();
  }

  async run(): Promise<void> {
    const stats = { studentPhotos: 0, staffPhotos: 0, orphanStudentPhotoUrl: 0 };
    try {
      await this.backfillStudentPhotos(stats);
      await this.backfillStaffPhotos(stats);
      await this.backfillOrphanStudentPhotoUrl(stats);
    } catch (e) {
      this.logger.warn(
        `Backfill: erreur non fatale — ${e instanceof Error ? e.message : String(e)}`,
      );
    }
    if (stats.studentPhotos + stats.staffPhotos + stats.orphanStudentPhotoUrl > 0) {
      this.logger.log(
        `Backfill terminé : ${stats.studentPhotos} student_photos, ` +
          `${stats.staffPhotos} staff_photos, ${stats.orphanStudentPhotoUrl} photoUrl orphelins corrigés.`,
      );
    } else {
      this.logger.log('Backfill : aucune photo plein format à corriger (déjà à jour).');
    }
  }

  /**
   * student_photos : lignes dont thumbnailUrl est lourd (== photo pleine
   * taille historique) ou manquant. Régénère les 3 colonnes + Student.photoUrl.
   */
  private async backfillStudentPhotos(stats: { studentPhotos: number }): Promise<void> {
    for (;;) {
      // raw SQL : Prisma ne sait pas filtrer sur length() d'un String
      const rows: Array<{ id: string; studentId: string }> =
        await this.prisma.$queryRawUnsafe(
          `SELECT id, "studentId" FROM student_photos
           WHERE ("thumbnailUrl" IS NULL OR length("thumbnailUrl") > $1)
             AND "originalUrl" LIKE 'data:%'
           ORDER BY length("originalUrl") DESC
           LIMIT $2`,
          THUMB_MAX_BYTES,
          this.batchSize,
        );
      if (!rows.length) return;

      for (const row of rows) {
        try {
          const photo = await this.prisma.studentPhoto.findUnique({
            where: { id: row.id },
            select: { id: true, studentId: true, originalUrl: true, hdUrl: true, thumbnailUrl: true },
          });
          if (!photo) continue;

          const originalUrl = await this.imageOptimization.resizeDataUrl(photo.originalUrl, {
            maxEdge: 1024, quality: 80, maxBytes: HD_MAX_BYTES,
          });
          const thumbnailUrl = await this.imageOptimization.resizeDataUrl(photo.originalUrl, {
            maxEdge: 256, quality: 72, maxBytes: THUMB_MAX_BYTES,
          });

          await this.prisma.studentPhoto.update({
            where: { id: photo.id },
            data: { originalUrl, hdUrl: originalUrl, thumbnailUrl },
          });

          // Student.photoUrl : si data URL lourde ou == ancienne vignette →
          // le raccrocher à la nouvelle vignette (URLs http(s) intactes).
          const student = await this.prisma.student.findUnique({
            where: { id: photo.studentId },
            select: { photoUrl: true },
          });
          const su = student?.photoUrl;
          if (
            su &&
            su.startsWith('data:') &&
            (su.length > THUMB_MAX_BYTES || su === photo.originalUrl || su === photo.thumbnailUrl)
          ) {
            await this.prisma.student.update({
              where: { id: photo.studentId },
              data: { photoUrl: thumbnailUrl },
            });
          }
          stats.studentPhotos++;
        } catch (e) {
          this.logger.warn(
            `student_photos ${row.id} ignorée : ${e instanceof Error ? e.message : String(e)}`,
          );
        }
        await this.sleep(this.interBatchDelayMs);
      }
    }
  }

  /** staff_photos : même traitement (Staff n'a pas de colonne photoUrl). */
  private async backfillStaffPhotos(stats: { staffPhotos: number }): Promise<void> {
    for (;;) {
      const rows: Array<{ id: string }> = await this.prisma.$queryRawUnsafe(
        `SELECT id FROM staff_photos
         WHERE ("thumbnailUrl" IS NULL OR length("thumbnailUrl") > $1)
           AND "originalUrl" LIKE 'data:%'
         ORDER BY length("originalUrl") DESC
         LIMIT $2`,
        THUMB_MAX_BYTES,
        this.batchSize,
      );
      if (!rows.length) return;

      for (const row of rows) {
        try {
          const photo = await this.prisma.staffPhoto.findUnique({
            where: { id: row.id },
            select: { id: true, originalUrl: true },
          });
          if (!photo) continue;

          const originalUrl = await this.imageOptimization.resizeDataUrl(photo.originalUrl, {
            maxEdge: 1024, quality: 80, maxBytes: HD_MAX_BYTES,
          });
          const thumbnailUrl = await this.imageOptimization.resizeDataUrl(photo.originalUrl, {
            maxEdge: 256, quality: 72, maxBytes: THUMB_MAX_BYTES,
          });

          await this.prisma.staffPhoto.update({
            where: { id: photo.id },
            // StaffPhoto n'a pas de champ updatedAt (cf. prismaCreateNoUpdatedAt)
            data: { originalUrl, hdUrl: originalUrl, thumbnailUrl },
          });
          stats.staffPhotos++;
        } catch (e) {
          this.logger.warn(
            `staff_photos ${row.id} ignorée : ${e instanceof Error ? e.message : String(e)}`,
          );
        }
        await this.sleep(this.interBatchDelayMs);
      }
    }
  }

  /**
   * Students avec photoUrl data-URL lourde mais SANS ligne StudentPhoto :
   * on régénère la vignette dans photoUrl ET on crée la ligne photo
   * (original/hd/thumbnail) pour rétablir l'invariant du modèle.
   */
  private async backfillOrphanStudentPhotoUrl(stats: { orphanStudentPhotoUrl: number }): Promise<void> {
    for (;;) {
      const rows: Array<{ id: string }> = await this.prisma.$queryRawUnsafe(
        `SELECT s.id FROM students s
         WHERE s."photoUrl" LIKE 'data:%'
           AND length(s."photoUrl") > $1
           AND NOT EXISTS (SELECT 1 FROM student_photos sp WHERE sp."studentId" = s.id)
         LIMIT $2`,
        THUMB_MAX_BYTES,
        this.batchSize,
      );
      if (!rows.length) return;

      for (const row of rows) {
        try {
          const student = await this.prisma.student.findUnique({
            where: { id: row.id },
            select: { id: true, tenantId: true, photoUrl: true },
          });
          if (!student?.photoUrl) continue;

          const originalUrl = await this.imageOptimization.resizeDataUrl(student.photoUrl, {
            maxEdge: 1024, quality: 80, maxBytes: HD_MAX_BYTES,
          });
          const thumbnailUrl = await this.imageOptimization.resizeDataUrl(student.photoUrl, {
            maxEdge: 256, quality: 72, maxBytes: THUMB_MAX_BYTES,
          });

          await this.prisma.studentPhoto.create({
            data: {
              tenantId: student.tenantId,
              studentId: student.id,
              originalUrl,
              hdUrl: originalUrl,
              thumbnailUrl,
            },
          });
          await this.prisma.student.update({
            where: { id: student.id },
            data: { photoUrl: thumbnailUrl },
          });
          stats.orphanStudentPhotoUrl++;
        } catch (e) {
          // Ligne créée par un autre boot en parallèle → unique constraint → ignorer
          this.logger.warn(
            `student ${row.id} (photoUrl orphelin) ignoré : ${e instanceof Error ? e.message : String(e)}`,
          );
        }
        await this.sleep(this.interBatchDelayMs);
      }
    }
  }

  private sleep(ms: number): Promise<void> {
    return new Promise((resolve) => setTimeout(resolve, ms));
  }
}
