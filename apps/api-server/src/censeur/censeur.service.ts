/**
 * ============================================================================
 * CENSEUR SERVICE — Espace Censeur (visites de classes, calendrier des
 * évaluations, conseils de classe)
 * ============================================================================
 *
 * ⭐ 2026-12-12 (audit global promoteur) — l'espace censeur était amputé web ET
 *    mobile : `CensorWorkspace.tsx` et `censeur_repository.dart` appelaient
 *    `/censeur/visits`, `/censeur/exams`, `/censeur/councils` qui N'EXISTAIENT
 *    PAS dans l'API (404 avalés silencieusement → listes videusement « vides »).
 *
 * Sources de données RÉELLES (aucune donnée fabriquée) :
 *   - exams    → table `evaluations` (Evaluation) — le calendrier réel des
 *                évaluations planifiées du niveau (classe, matière, type,
 *                date d'évaluation, statut workflow PLANNED → … → VALIDATED).
 *   - councils → table `class_councils` (ClassCouncil) — les conseils de
 *                classe réellement planifiés/tenus (même source que le module
 *                Examens → Conseils : councils.service.ts) + comptage des
 *                décisions (remarksCount).
 *   - visits   → PAS de modèle « visite de classe » en base aujourd'hui.
 *                On renvoie une liste vide HONNÊTE (200 []) plutôt qu'un 404
 *                silencieux : l'onglet affiche son état vide. Une future
 *                fonctionnalité « visites de classes » alimentera ce endpoint.
 */

import { Injectable, Logger } from '@nestjs/common';
import { PrismaService } from '../database/prisma.service';

@Injectable()
export class CenseurService {
  private readonly logger = new Logger(CenseurService.name);

  constructor(private readonly prisma: PrismaService) {}

  /**
   * Calendrier des évaluations du niveau — miroir ExamSchedule du web :
   * { id, className, subjectName, examType, examDate, duration, status }
   * Statuts UI attendus : PLANNED | IN_PROGRESS | COMPLETED.
   */
  async getExamSchedule(tenantId: string, academicYearId: string, schoolLevelId?: string) {
    const rows: any[] = await this.prisma.evaluation.findMany({
      where: {
        tenantId,
        academicYearId,
        ...(schoolLevelId ? { class: { schoolLevelId } } : {}),
        status: { not: 'CANCELLED' as any },
      },
      include: {
        class: { select: { id: true, name: true, schoolLevelId: true } },
        subject: { select: { id: true, name: true } },
        evaluationType: { select: { id: true, name: true, code: true } },
        period: { select: { id: true, name: true } },
      },
      orderBy: { evaluationDate: 'desc' },
      take: 200,
    });

    return rows.map((e) => ({
      id: e.id,
      className: e.class?.name ?? null,
      subjectName: e.subject?.name ?? null,
      examType: e.evaluationType?.name ?? e.evaluationType?.code ?? null,
      examDate: e.evaluationDate?.toISOString?.() ?? e.evaluationDate ?? null,
      duration: null as number | null,
      periodName: e.period?.name ?? null,
      status: this.mapExamStatus(e.status),
    }));
  }

  /**
   * Conseils de classe du niveau — miroir ClassCouncil du web :
   * { id, className, quarterName, councilDate, status, averageClass,
   *   topStudent, remarksCount }
   * (Même source que GET /institutional-exams/councils, reformattée pour
   * l'espace censeur web + mobile.)
   */
  async getCouncils(tenantId: string, academicYearId: string, schoolLevelId?: string) {
    const rows: any[] = await this.prisma.classCouncil.findMany({
      where: { tenantId, academicYearId, ...(schoolLevelId ? { schoolLevelId } : {}) },
      include: {
        class: { select: { id: true, name: true } },
        quarter: { select: { id: true, name: true } },
        _count: { select: { decisions: true, studentCouncilDecisions: true } },
      },
      orderBy: { councilDate: 'desc' },
      take: 200,
    });

    return rows.map((c) => ({
      id: c.id,
      className: c.class?.name ?? null,
      quarterName: c.quarter?.name ?? null,
      councilDate: c.councilDate?.toISOString?.() ?? c.councilDate ?? null,
      status: this.mapCouncilStatus(c.status),
      averageClass: null as number | null,
      topStudent: null as string | null,
      remarksCount: (c._count?.decisions ?? 0) + (c._count?.studentCouncilDecisions ?? 0),
    }));
  }

  /**
   * Visites de classes — AUCUN modèle en base aujourd'hui → liste vide
   * honnête (200 []). Le frontend affiche son état vide (« Aucune visite
   * planifiée ») au lieu d'avaler un 404.
   */
  async getVisits(_tenantId: string, _academicYearId: string, _schoolLevelId?: string) {
    return [] as Array<{
      id: string;
      className: string | null;
      teacherName: string | null;
      subjectName: string | null;
      visitDate: string | null;
      status: string;
      observations?: string | null;
      rating?: number | null;
    }>;
  }

  /** Statut workflow évaluation → statut UI censeur. */
  private mapExamStatus(status: string | null | undefined): string {
    switch (String(status ?? '').toUpperCase()) {
      case 'OPEN_FOR_GRADING':
        return 'IN_PROGRESS';
      case 'SUBMITTED':
      case 'VALIDATED':
      case 'LOCKED':
        return 'COMPLETED';
      default:
        return 'PLANNED'; // DRAFT, PLANNED, etc.
    }
  }

  /** Statut conseil → statut UI censeur (PLANNED | DONE). */
  private mapCouncilStatus(status: string | null | undefined): string {
    const s = String(status ?? '').toUpperCase();
    if (['DONE', 'HELD', 'COMPLETED', 'CLOSED'].includes(s)) return 'DONE';
    return 'PLANNED'; // SCHEDULED, PLANNED, PENDING, IN_PROGRESS…
  }
}
