/**
 * ============================================================================
 * CERTIFICATE DATA SERVICE — Certificat de scolarité (demande promoteur)
 * ============================================================================
 * ⭐ 2026-12-12 — Refonte de l'onglet « Certificat de scolarité » (web + mobile)
 * : la fiche n'est plus générée « à l'aveugle » — elle s'OUVRE dans un panneau
 * d'édition alimenté DYNAMIQUEMENT par ce service :
 *   · Date d'inscription (première entrée dans l'école) = MIN(enrollmentDate)
 *     sur TOUTES les inscriptions de l'élève ;
 *   · « Élève du cours X depuis le … » = date de l'inscription/portée de
 *     l'année courante (entryDate ?? enrollmentDate ?? createdAt) ;
 *   · Numéro EduMaster = Student.educMasterMatricule (plateforme MEMP) ;
 *   · Directeur/directrice DU NIVEAU de l'élève + cachets officiels =
 *     DocumentSealsService.getDirectorSeals (même source que les bulletins
 *     du module Examens : school_directors par niveau + langue).
 * Tout est MODIFIABLE côté client avant la génération du PDF A5.
 * ============================================================================
 */

import { Injectable, NotFoundException } from '@nestjs/common';
// ⚠️ Chemin relatif depuis src/students/services/ : ../../ = src/
//    (miroir des services voisins — un ../ de trop = MODULE_NOT_FOUND au
//    démarrage Railway, cf. crash du 2026-12-11 12:32).
import { PrismaService } from '../../database/prisma.service';
import { DocumentSealsService } from '../../settings/services/document-seals.service';

@Injectable()
export class CertificateDataService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly seals: DocumentSealsService,
  ) {}

  async getCertificateData(
    tenantId: string,
    studentId: string,
    academicYearId?: string | null,
  ) {
    const student = await this.prisma.student.findFirst({
      where: { id: studentId, tenantId },
      select: {
        id: true,
        firstName: true,
        lastName: true,
        gender: true,
        dateOfBirth: true,
        matricule: true,
        educMasterMatricule: true,
        createdAt: true,
      },
    });
    if (!student) throw new NotFoundException('Élève introuvable');

    // ── Date d'INSCRIPTION (première entrée dans l'école) : MIN sur toutes
    //    les inscriptions de l'élève, toutes années confondues.
    const firstAgg = await this.prisma.studentEnrollment.aggregate({
      where: { studentId, tenantId },
      _min: { enrollmentDate: true },
    });
    const firstEnrollmentDate =
      firstAgg?._min?.enrollmentDate ?? student.createdAt;

    // ── Inscription COURANTE (année fournie, sinon la plus récente) :
    //    « Élève du cours X depuis le … »
    const currentEnrollment = await this.prisma.studentEnrollment.findFirst({
      where: {
        studentId,
        tenantId,
        ...(academicYearId ? { academicYearId } : {}),
      },
      orderBy: { createdAt: 'desc' },
      include: {
        class: { select: { id: true, name: true } },
        academicClass: { select: { name: true } },
      },
    });
    const className =
      currentEnrollment?.class?.name ??
      currentEnrollment?.academicClass?.name ??
      null;
    const classSinceDate =
      currentEnrollment?.entryDate ??
      currentEnrollment?.enrollmentDate ??
      currentEnrollment?.createdAt ??
      null;
    const schoolLevelId = currentEnrollment?.schoolLevelId ?? null;

    // ── Directeur/directrice du NIVEAU + cachets officiels (source bulletins).
    let director: Record<string, any> | null = null;
    try {
      const seals = await this.seals.getDirectorSeals(tenantId, schoolLevelId, 'FR');
      director = {
        holderName: seals?.holderName ?? null,
        holderRole: seals?.holderRole ?? null,
        signatureDataUrl: seals?.signatureDataUrl ?? null,
        nominativeCircularDataUrl: seals?.nominativeCircularDataUrl ?? null,
        nominativeRectangularDataUrl: seals?.nominativeRectangularDataUrl ?? null,
        institutionalCircularDataUrl: seals?.institutionalCircularDataUrl ?? null,
      };
    } catch (e: any) {
      // Les cachets ne doivent JAMAIS bloquer la fiche (miroir bulletins).
      director = { holderName: null, holderRole: null, signatureDataUrl: null,
        nominativeCircularDataUrl: null, nominativeRectangularDataUrl: null,
        institutionalCircularDataUrl: null };
      console.warn(`[CertificateData] seals indisponibles: ${e?.message}`);
    }

    return {
      student,
      firstEnrollmentDate,
      classSinceDate,
      className,
      schoolLevelId,
      academicYearId: currentEnrollment?.academicYearId ?? academicYearId ?? null,
      director,
    };
  }
}
