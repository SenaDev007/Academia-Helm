/**
 * ============================================================================
 * CLASS LIST PDF SERVICE — Génération de listes de classe en PDF
 * ============================================================================
 *
 * Génère des PDF de listes d'élèves par classe avec l'en-tête officiel du
 * PAYS de l'école tenante (⭐ Batch 212 — DocumentHeaderService,
 * tenant.countryId → countries ; plus de ministères béninois codés en dur) :
 *   - Maternelle/Primaire : ministère de tutelle PRIMAIRE du pays
 *   - Secondaire : ministère de tutelle SECONDAIRE du pays
 *
 * ⭐ Deux modes de génération :
 *   - 'physical' (défaut) : regroupe par classe PHYSIQUE (Class, table `classes`).
 *     Utilisé par l'onglet « Liste des élèves » (sections physiques : CE1-A, CE1-B...).
 *     Les élèves sont récupérés via StudentEnrollment.classId.
 *   - 'official' : regroupe par classe OFFICIELLE (AcademicClass, table `pedagogy_academic_classes`).
 *     Utilisé par l'onglet « Inscriptions » (classes officielles : CE1, CP, 6ème...).
 *     Les élèves sont récupérés via StudentEnrollment.academicClassId.
 *
 * Utilise PuppeteerPoolService (HTML → PDF) comme les autres services PDF.
 * ============================================================================
 */

import { Injectable, Logger, NotFoundException } from '@nestjs/common';
import { PrismaService } from '../../database/prisma.service';
import { PuppeteerPoolService } from '../../common/services/puppeteer-pool.service';
import { ConfigService } from '@nestjs/config';
// ⭐ Batch 212 — en-têtes officiels par pays (République + ministère × palier)
import { DocumentHeaderService, DocumentHeader } from '../../common/services/document-header.service';
// ⭐ 2026-11-13 — Identité secondaire (écoles combinées) : helper partagé
//    d'override du branding pour les documents du niveau SECONDAIRE.
import {
  applyLevelIdentityOverlay,
  resolveLevelIdentityOverlay,
  LevelIdentityOverlay,
} from '../../common/context/resolve-level-identity';
// ⭐ FIX 2026-11-16 (1.0.15) — liste officielle : actifs + admis uniquement.
import {
  officialEnrollmentStatusFilter,
} from '../../common/constants/official-list-statuses';

export type ClassListPdfMode = 'physical' | 'official';

@Injectable()
export class ClassListPdfService {
  private readonly logger = new Logger(ClassListPdfService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly puppeteerPool: PuppeteerPoolService,
    private readonly configService: ConfigService,
    private readonly docHeader: DocumentHeaderService, // ⭐ Batch 212 — en-têtes par pays
  ) {}

  /**
   * ⭐ Batch 212 — résout les DEUX en-têtes du pays (paliers primaire +
   *    secondaire) pour choisir selon le niveau de CHAQUE classe dans les
   *    PDF globaux (DocumentHeaderService — cache 5 min).
   */
  private async resolveDocumentHeaders(
    tenantId: string,
  ): Promise<{ primary: DocumentHeader; secondary: DocumentHeader }> {
    const [primary, secondary] = await Promise.all([
      this.docHeader.getDocumentHeader(tenantId, 'PRIMARY'),
      this.docHeader.getDocumentHeader(tenantId, 'SECONDARY'),
    ]);
    return { primary, secondary };
  }

  /**
   * Génère le PDF de la liste d'élèves d'une classe.
   *
   * @param classId - ID de la classe (Class si mode='physical', AcademicClass si mode='official')
   * @param tenantId - ID du tenant
   * @param academicYearId - ID de l'année académique
   * @param mode - 'physical' (défaut) ou 'official'
   * @returns Objet contenant le buffer PDF et les métadonnées (className, schoolName, studentsCount)
   */
  async generateClassListPdf(
    classId: string,
    tenantId: string,
    academicYearId: string,
    mode: ClassListPdfMode = 'physical',
    statusFilter?: string,
  ): Promise<{ buffer: Buffer; className: string; schoolName: string; studentsCount: number }> {
    // 1. Récupérer les données selon le mode
    const ctx = await this.resolveClassContext(classId, tenantId, academicYearId, mode, statusFilter);

    // 2. Récupérer le branding du tenant
    let branding = await this.getTenantBranding(tenantId);

    // 3. Déterminer le niveau (Maternelle/Primaire vs Secondaire)
    const levelName = (ctx.schoolLevelName || '').toUpperCase();
    const isSecondary = levelName.includes('SECONDAIRE');

    // 3.bis ⭐ 2026-11-13 — Identité secondaire : classe du niveau SECONDAIRE →
    //    overlay de l'identité (nom/contacts/logo) si configurée. Overlay
    //    null (non configuré) → branding inchangé — zéro changement.
    if (isSecondary) {
      branding = this.applySecondaryOverlay(
        branding,
        await resolveLevelIdentityOverlay(this.prisma, tenantId, {
          isSecondary: true,
        }).catch(() => null),
      );
    }

    // 4. Construire le HTML
    // ⭐ Batch 212 — en-tête du pays (palier selon le niveau de la classe)
    const headers212 = await this.resolveDocumentHeaders(tenantId);
    const html = this.buildHtml({
      className: ctx.className,
      classNameSubtitle: ctx.classNameSubtitle,
      header: isSecondary ? headers212.secondary : headers212.primary,
      schoolName: branding.schoolName,
      schoolLogo: branding.schoolLogo,
      schoolAddress: branding.schoolAddress,
      schoolPhone: branding.schoolPhone,
      schoolEmail: branding.schoolEmail,
      schoolSlogan: branding.schoolSlogan,
      academicYearName: ctx.academicYearName,
      isSecondary,
      students: ctx.students.map((s, i) => ({
        num: i + 1,
        name: `${s.lastName.toUpperCase()} ${s.firstName}`,
        matricule: s.matricule || s.studentCode || '—',
        gender: s.gender === 'M' ? 'M' : s.gender === 'F' ? 'F' : '—',
        dateOfBirth: s.dateOfBirth
          ? new Date(s.dateOfBirth).toLocaleDateString('fr-FR')
          : '—',
      })),
    });

    // 5. Générer le PDF via le pool Puppeteer partagé
    const { page } = await this.puppeteerPool.acquirePage();
    let pdfBuffer: Buffer;
    try {
      await page.setContent(html, { waitUntil: 'networkidle0' });
      const rawPdf = await page.pdf({
        format: 'A4',
        margin: { top: '15mm', bottom: '15mm', left: '15mm', right: '15mm' },
        printBackground: true,
      });
      pdfBuffer = Buffer.from(rawPdf);
    } finally {
      await this.puppeteerPool.releasePage(page);
    }

    this.logger.log(
      `Class list PDF generated (mode=${mode}): class=${ctx.className}, ${ctx.students.length} students, ${pdfBuffer.length} bytes`,
    );

    return {
      buffer: pdfBuffer,
      className: ctx.className,
      schoolName: branding.schoolName,
      studentsCount: ctx.students.length,
    };
  }

  /**
   * ⭐ Génère un PDF de TOUTES les classes officielles d'un niveau.
   * Chaque classe est sur une nouvelle page, avec en-tête officiel.
   * Les classes sont regroupées par niveau.
   *
   * @param tenantId
   * @param academicYearId
   * @param code Code du niveau (MATERNELLE/PRIMAIRE/SECONDAIRE)
   * @param schoolLevelId Fallback UUID
   */
  async generateAllClassesPdf(
    tenantId: string,
    academicYearId: string,
    code?: string,
    schoolLevelId?: string,
    statusFilter?: string,
  ): Promise<{ buffer: Buffer; filename: string }> {
    // 1. Résoudre le SchoolLevel
    const schoolLevel = await this.resolveSchoolLevelForAllClasses(tenantId, code, schoolLevelId);
    if (!schoolLevel) {
      throw new NotFoundException(
        `Niveau scolaire non trouvé${code ? ` (code=${code})` : ''}${schoolLevelId ? ` (id=${schoolLevelId})` : ''}`,
      );
    }

    // 2. Récupérer les classes officielles (AcademicClass) de ce niveau
    const schoolLevelCode = (schoolLevel.code || '').toUpperCase();
    const academicClasses = await this.prisma.academicClass.findMany({
      where: {
        tenantId,
        academicYearId,
        isActive: true,
        level: {
          name: { contains: schoolLevel.name, mode: 'insensitive' },
        },
      },
      orderBy: { name: 'asc' },
    });

    if (academicClasses.length === 0) {
      throw new NotFoundException(
        `Aucune classe officielle trouvée pour le niveau ${schoolLevel.code}.`,
      );
    }

    // 3. Récupérer le branding
    let branding = await this.getTenantBranding(tenantId);
    const isSecondary = schoolLevelCode.includes('SECONDAIRE');
    // ⭐ Batch 212 — en-têtes du pays (primaire + secondaire)
    const headers212 = await this.resolveDocumentHeaders(tenantId);

    // ⭐ 2026-11-13 — Identité secondaire : document du niveau SECONDAIRE →
    //    overlay de l'identité (nom/contacts/logo) si configurée. Overlay
    //    null (non configuré) → branding inchangé — zéro changement.
    if (isSecondary) {
      branding = this.applySecondaryOverlay(
        branding,
        await resolveLevelIdentityOverlay(this.prisma, tenantId, {
          isSecondary: true,
        }).catch(() => null),
      );
    }

    // 4. Récupérer l'année scolaire
    const academicYear = await this.prisma.academicYear.findFirst({
      where: { id: academicYearId, tenantId },
    });

    // 5. Construire un seul HTML avec toutes les classes (séparées par page-break)
    // ⭐ BRIEF PERF 3.4 — inscriptions chargées en BATCH (1 requête IN (…))
    // au lieu d'une requête par classe.
    const enrollmentsByClass = await this.loadEnrollmentsByClass(
      tenantId,
      academicYearId,
      academicClasses.map((ac) => ac.id),
      'academicClassId',
      statusFilter,
    );
    const allHtml: string[] = [];
    for (const ac of academicClasses) {
      // Élèves de cette classe officielle (regroupés depuis le batch)
      const enrollments = enrollmentsByClass.get(ac.id) || [];

      const bodyContent = this.buildBodyContent({
        className: ac.name,
        classNameSubtitle: `Classe officielle — ${enrollments.length} élève(s)`,
        // ⭐ Batch 212 — en-tête du pays (palier selon le niveau)
        header: isSecondary ? headers212.secondary : headers212.primary,
        schoolName: branding.schoolName,
        schoolLogo: branding.schoolLogo,
        schoolAddress: branding.schoolAddress,
        schoolPhone: branding.schoolPhone,
        schoolEmail: branding.schoolEmail,
        schoolSlogan: branding.schoolSlogan,
        academicYearName: academicYear?.name || '',
        isSecondary,
        students: enrollments.map((e, i) => ({
          num: i + 1,
          name: `${e.student.lastName.toUpperCase()} ${e.student.firstName}`,
          matricule: e.student.matricule || e.student.studentCode || '—',
          gender: e.student.gender === 'M' ? 'M' : e.student.gender === 'F' ? 'F' : '—',
          dateOfBirth: e.student.dateOfBirth
            ? new Date(e.student.dateOfBirth).toLocaleDateString('fr-FR')
            : '—',
        })),
        // ⭐ Force un page-break après cette classe (sauf la dernière)
        pageBreakAfter: true,
      });
      allHtml.push(bodyContent);
    }

    // 6. Combiner tous les HTML en un seul document
    // ⭐ Utilise SHARED_CSS (le même CSS que buildHtml) pour que le formatage
    // soit identique au PDF par classe — en-tête officiel, tableau stylé, etc.
    const combinedHtml = `<!DOCTYPE html>
<html lang="fr">
<head>
<meta charset="UTF-8">
<style>
${this.SHARED_CSS}
  .class-section { page-break-after: always; }
  .class-section:last-child { page-break-after: auto; }
</style>
</head>
<body>
${allHtml.map((body) => `<div class="class-section">${body}</div>`).join('\n')}
</body>
</html>`;

    // 7. Générer le PDF
    const { page } = await this.puppeteerPool.acquirePage();
    let pdfBuffer: Buffer;
    try {
      await page.setContent(combinedHtml, { waitUntil: 'networkidle0' });
      const rawPdf = await page.pdf({
        format: 'A4',
        margin: { top: '15mm', bottom: '15mm', left: '15mm', right: '15mm' },
        printBackground: true,
      });
      pdfBuffer = Buffer.from(rawPdf);
    } finally {
      await this.puppeteerPool.releasePage(page);
    }

    // 8. Nom du fichier
    const niveauScolaire = this.levelNameForFile(schoolLevel.name || schoolLevel.code || 'Niveau');
    const nomEcole = (branding.schoolName || 'Ecole').replace(/[/\\:*?"<>|]/g, ' ').replace(/\s+/g, '_').trim().slice(0, 40);
    const filename = `Listes_${niveauScolaire}_${nomEcole}.pdf`;

    this.logger.log(
      `All-classes PDF generated: level=${schoolLevel.code}, ${academicClasses.length} classes, ${pdfBuffer.length} bytes`,
    );

    return { buffer: pdfBuffer, filename };
  }

  /**
   * ⭐ Génère un PDF GLOBAL avec TOUTES les classes officielles de TOUS les niveaux.
   * Chaque classe commence sur une nouvelle page.
   * Utilisé par le bouton "PDF global" dans l'onglet Inscriptions.
   */
  async generateGlobalPdf(
    tenantId: string,
    academicYearId: string,
  ): Promise<{ buffer: Buffer; filename: string }> {
    // 1. Récupérer TOUTES les classes officielles (AcademicClass) de ce tenant
    const academicClasses = await this.prisma.academicClass.findMany({
      where: {
        tenantId,
        academicYearId,
        isActive: true,
      },
      include: {
        level: true,
      },
      orderBy: [
        { level: { name: 'asc' } },
        { name: 'asc' },
      ],
    });

    if (academicClasses.length === 0) {
      throw new NotFoundException(
        `Aucune classe officielle trouvée pour cette année scolaire.`,
      );
    }

    // 2. Récupérer le branding
    // ⭐ 2026-11-13 — Identité secondaire : document GLOBAL (tous niveaux
    //    confondus) → identité par défaut (maternelle/primaire), PAS
    //    d'overlay — exigence produit.
    const branding = await this.getTenantBranding(tenantId);
    // ⭐ Batch 212 — en-têtes du pays (primaire + secondaire) : le niveau
    //    étant mixte dans un PDF global, on résout les DEUX paliers et on
    //    choisit selon le niveau de CHAQUE classe dans la boucle.
    const headers212 = await this.resolveDocumentHeaders(tenantId);
    const academicYear = await this.prisma.academicYear.findFirst({
      where: { id: academicYearId, tenantId },
    });

    // 3. Construire le HTML combiné
    // ⭐ BRIEF PERF 3.4 — inscriptions chargées en BATCH (1 requête IN (…))
    const enrollmentsByClass = await this.loadEnrollmentsByClass(
      tenantId,
      academicYearId,
      academicClasses.map((ac) => ac.id),
      'academicClassId',
    );
    const allHtml: string[] = [];
    for (const ac of academicClasses) {
      const levelName = (ac.level?.name || '').toUpperCase();
      const isSecondary = levelName.includes('SECONDAIRE');

      const enrollments = enrollmentsByClass.get(ac.id) || [];

      const bodyContent = this.buildBodyContent({
        className: ac.name,
        classNameSubtitle: `Classe officielle — ${enrollments.length} élève(s)`,
        // ⭐ Batch 212 — en-tête du pays selon le niveau de la classe
        header: isSecondary ? headers212.secondary : headers212.primary,
        schoolName: branding.schoolName,
        schoolLogo: branding.schoolLogo,
        schoolAddress: branding.schoolAddress,
        schoolPhone: branding.schoolPhone,
        schoolEmail: branding.schoolEmail,
        schoolSlogan: branding.schoolSlogan,
        academicYearName: academicYear?.name || '',
        isSecondary,
        students: enrollments.map((e, i) => ({
          num: i + 1,
          name: `${e.student.lastName.toUpperCase()} ${e.student.firstName}`,
          matricule: e.student.matricule || e.student.studentCode || '—',
          gender: e.student.gender === 'M' ? 'M' : e.student.gender === 'F' ? 'F' : '—',
          dateOfBirth: e.student.dateOfBirth
            ? new Date(e.student.dateOfBirth).toLocaleDateString('fr-FR')
            : '—',
        })),
        pageBreakAfter: true,
      });
      allHtml.push(bodyContent);
    }

    const combinedHtml = `<!DOCTYPE html>
<html lang="fr">
<head>
<meta charset="UTF-8">
<style>
${this.SHARED_CSS}
  .class-section { page-break-after: always; }
  .class-section:last-child { page-break-after: auto; }
</style>
</head>
<body>
${allHtml.map((body) => `<div class="class-section">${body}</div>`).join('\n')}
</body>
</html>`;

    const { page } = await this.puppeteerPool.acquirePage();
    let pdfBuffer: Buffer;
    try {
      await page.setContent(combinedHtml, { waitUntil: 'networkidle0' });
      const rawPdf = await page.pdf({
        format: 'A4',
        margin: { top: '15mm', bottom: '15mm', left: '15mm', right: '15mm' },
        printBackground: true,
      });
      pdfBuffer = Buffer.from(rawPdf);
    } finally {
      await this.puppeteerPool.releasePage(page);
    }

    const nomEcole = (branding.schoolName || 'Ecole').replace(/[/\\:*?"<>|]/g, ' ').replace(/\s+/g, '_').trim().slice(0, 40);
    const filename = `Listes_ToutesClasses_${nomEcole}.pdf`;

    this.logger.log(
      `Global PDF generated: ${academicClasses.length} classes, ${pdfBuffer.length} bytes`,
    );

    return { buffer: pdfBuffer, filename };
  }

  /**
   * ⭐ Génère un PDF GLOBAL avec TOUTES les classes PHYSIQUES (sections).
   * Chaque section commence sur une nouvelle page.
   * Utilisé par le bouton "PDF global" dans l'onglet "Liste des Élèves".
   */
  async generateGlobalPhysicalPdf(
    tenantId: string,
    academicYearId: string,
  ): Promise<{ buffer: Buffer; filename: string }> {
    // 1. Récupérer TOUTES les classes physiques (Class) de ce tenant
    const physicalClasses = await this.prisma.class.findMany({
      where: { tenantId, academicYearId },
      include: {
        schoolLevel: true,
        officialClass: true,
      },
      orderBy: [
        { schoolLevel: { order: 'asc' } },
        { name: 'asc' },
      ],
    });

    if (physicalClasses.length === 0) {
      throw new NotFoundException(
        `Aucune classe physique trouvée pour cette année scolaire.`,
      );
    }

    // 2. Récupérer le branding
    // ⭐ 2026-11-13 — Identité secondaire : document GLOBAL (toutes sections,
    //    tous niveaux) → identité par défaut (maternelle/primaire), PAS
    //    d'overlay — exigence produit.
    const branding = await this.getTenantBranding(tenantId);
    // ⭐ Batch 212 — en-têtes du pays (primaire + secondaire) : le niveau
    //    étant mixte dans un PDF global, on choisit selon le niveau de
    //    CHAQUE section dans la boucle.
    const headers212 = await this.resolveDocumentHeaders(tenantId);
    const academicYear = await this.prisma.academicYear.findFirst({
      where: { id: academicYearId, tenantId },
    });

    // 3. Construire le HTML combiné
    // ⭐ BRIEF PERF 3.4 — inscriptions chargées en BATCH (1 requête IN (…))
    const enrollmentsByPhysicalClass = await this.loadEnrollmentsByClass(
      tenantId,
      academicYearId,
      physicalClasses.map((cls) => cls.id),
      'classId',
    );
    const allHtml: string[] = [];
    for (const cls of physicalClasses) {
      const levelName = (cls.schoolLevel?.name || '').toUpperCase();
      const isSecondary = levelName.includes('SECONDAIRE');

      const enrollments = enrollmentsByPhysicalClass.get(cls.id) || [];

      const subtitle = cls.officialClass?.name
        ? `Section physique — classe officielle : ${cls.officialClass.name}`
        : 'Section physique';

      const bodyContent = this.buildBodyContent({
        className: cls.name,
        classNameSubtitle: `${subtitle} — ${enrollments.length} élève(s)`,
        // ⭐ Batch 212 — en-tête du pays selon le niveau de la section
        header: isSecondary ? headers212.secondary : headers212.primary,
        schoolName: branding.schoolName,
        schoolLogo: branding.schoolLogo,
        schoolAddress: branding.schoolAddress,
        schoolPhone: branding.schoolPhone,
        schoolEmail: branding.schoolEmail,
        schoolSlogan: branding.schoolSlogan,
        academicYearName: academicYear?.name || '',
        isSecondary,
        students: enrollments.map((e, i) => ({
          num: i + 1,
          name: `${e.student.lastName.toUpperCase()} ${e.student.firstName}`,
          matricule: e.student.matricule || e.student.studentCode || '—',
          gender: e.student.gender === 'M' ? 'M' : e.student.gender === 'F' ? 'F' : '—',
          dateOfBirth: e.student.dateOfBirth
            ? new Date(e.student.dateOfBirth).toLocaleDateString('fr-FR')
            : '—',
        })),
        pageBreakAfter: true,
      });
      allHtml.push(bodyContent);
    }

    const combinedHtml = `<!DOCTYPE html>
<html lang="fr">
<head>
<meta charset="UTF-8">
<style>
${this.SHARED_CSS}
  .class-section { page-break-after: always; }
  .class-section:last-child { page-break-after: auto; }
</style>
</head>
<body>
${allHtml.map((body) => `<div class="class-section">${body}</div>`).join('\n')}
</body>
</html>`;

    const { page } = await this.puppeteerPool.acquirePage();
    let pdfBuffer: Buffer;
    try {
      await page.setContent(combinedHtml, { waitUntil: 'networkidle0' });
      const rawPdf = await page.pdf({
        format: 'A4',
        margin: { top: '15mm', bottom: '15mm', left: '15mm', right: '15mm' },
        printBackground: true,
      });
      pdfBuffer = Buffer.from(rawPdf);
    } finally {
      await this.puppeteerPool.releasePage(page);
    }

    const nomEcole = (branding.schoolName || 'Ecole').replace(/[/\\:*?"<>|]/g, ' ').replace(/\s+/g, '_').trim().slice(0, 40);
    const filename = `Listes_ToutesSections_${nomEcole}.pdf`;

    this.logger.log(
      `Global physical PDF generated: ${physicalClasses.length} sections, ${pdfBuffer.length} bytes`,
    );

    return { buffer: pdfBuffer, filename };
  }

  /**
   * Résout un SchoolLevel par code ou par id (pour generateAllClassesPdf).
   */
  private async resolveSchoolLevelForAllClasses(
    tenantId: string,
    code?: string,
    schoolLevelId?: string,
  ) {
    if (code && code.trim()) {
      const upperCode = code.trim().toUpperCase();
      const byCode = await this.prisma.schoolLevel.findFirst({
        where: { tenantId, code: upperCode },
      });
      if (byCode) return byCode;
      const byName = await this.prisma.schoolLevel.findFirst({
        where: {
          tenantId,
          OR: [
            { name: { equals: code, mode: 'insensitive' } },
            { label: { equals: code, mode: 'insensitive' } },
          ],
        },
      });
      if (byName) return byName;
    }
    if (schoolLevelId) {
      const byId = await this.prisma.schoolLevel.findFirst({
        where: { id: schoolLevelId, tenantId },
      });
      if (byId) return byId;
    }
    return null;
  }

  /** Extrait le contenu du <body> d'un document HTML. */
  private extractBodyContent(html: string): string {
    const bodyMatch = html.match(/<body[^>]*>([\s\S]*)<\/body>/i);
    return bodyMatch ? bodyMatch[1] : html;
  }

  /** Libellé du niveau pour le nom de fichier. */
  private levelNameForFile(codeOrName: string): string {
    const upper = codeOrName.toUpperCase();
    if (upper === 'MATERNELLE') return 'Maternelle';
    if (upper === 'PRIMAIRE') return 'Primaire';
    if (upper === 'SECONDAIRE') return 'Secondaire';
    return codeOrName.trim() || 'Niveau';
  }

  /**
   * Résout le contexte de la classe (physique ou officielle) et récupère les élèves.
   */
  private async resolveClassContext(
    classId: string,
    tenantId: string,
    academicYearId: string,
    mode: ClassListPdfMode,
    statusFilter?: string,
  ): Promise<{
    className: string;
    classNameSubtitle?: string;
    schoolLevelName: string;
    academicYearName: string;
    students: Array<{
      id: string;
      firstName: string;
      lastName: string;
      matricule: string | null;
      studentCode: string | null;
      gender: string | null;
      dateOfBirth: Date | null;
    }>;
  }> {
    if (mode === 'official') {
      // ── Mode OFFICIEL : AcademicClass + StudentEnrollment.academicClassId ──
      const ac = await this.prisma.academicClass.findFirst({
        where: { id: classId, tenantId },
        include: {
          level: true,
          academicYear: true,
        },
      });
      if (!ac) {
        throw new NotFoundException('Classe officielle non trouvée');
      }

      const enrollments = await this.prisma.studentEnrollment.findMany({
        where: {
          tenantId,
          academicClassId: classId,
          academicYearId,
          // ⭐ Si statusFilter est fourni (ex: 'WITHDRAWN' pour liste d'abandons),
          //    filtrer uniquement ce statut. Sinon : LISTE OFFICIELLE = élèves
          //    actifs + admis uniquement (FIX 2026-11-16, 1.0.15 — les abandons,
          //    exclusions, sorties de fin d'année, dossiers PENDING et
          //    pré-inscriptions ne figurent plus dans les listes officielles).
          ...(statusFilter
            ? { status: statusFilter }
            : officialEnrollmentStatusFilter()),
        },
        include: {
          student: {
            select: {
              id: true,
              firstName: true,
              lastName: true,
              matricule: true,
              studentCode: true,
              gender: true,
              dateOfBirth: true,
            },
          },
        },
        orderBy: { student: { lastName: 'asc' } },
      });

      // Sous-titre : indiquer qu'on affiche tous les élèves de la classe officielle
      // (toutes sections physiques confondues)
      const sectionsCount = await this.prisma.class.count({
        where: { tenantId, academicYearId, officialClassId: classId },
      });
      const classNameSubtitle =
        sectionsCount > 0
          ? `Classe officielle — ${sectionsCount} section${sectionsCount > 1 ? 's' : ''} physique${sectionsCount > 1 ? 's' : ''}`
          : 'Classe officielle';

      return {
        className: ac.name,
        classNameSubtitle,
        schoolLevelName: ac.level?.name || '',
        academicYearName: ac.academicYear?.name || '',
        students: enrollments.map((e) => ({
          id: e.student.id,
          firstName: e.student.firstName,
          lastName: e.student.lastName,
          matricule: e.student.matricule,
          studentCode: e.student.studentCode,
          gender: e.student.gender,
          dateOfBirth: e.student.dateOfBirth,
        })),
      };
    }

    // ── Mode PHYSIQUE (défaut) : Class + StudentEnrollment.classId ──
    const cls = await this.prisma.class.findFirst({
      where: { id: classId, tenantId },
      include: {
        schoolLevel: true,
        academicYear: true,
        officialClass: true,
      },
    });
    if (!cls) throw new NotFoundException('Classe non trouvée');

    const enrollments = await this.prisma.studentEnrollment.findMany({
      where: {
        tenantId,
        classId,
        academicYearId,
        // ⭐ Si statusFilter est fourni (ex: 'WITHDRAWN'), filtrer uniquement
        //    ce statut. Sinon : LISTE OFFICIELLE = élèves actifs + admis
        //    uniquement (FIX 2026-11-16, 1.0.15 — cf. official-list-statuses.ts).
        ...(statusFilter
          ? { status: statusFilter }
          : officialEnrollmentStatusFilter()),
      },
      include: {
        student: {
          select: {
            id: true,
            firstName: true,
            lastName: true,
            matricule: true,
            studentCode: true,
            gender: true,
            dateOfBirth: true,
          },
        },
      },
      orderBy: { student: { lastName: 'asc' } },
    });

    return {
      className: cls.name,
      classNameSubtitle: cls.officialClass?.name
        ? `Section physique — classe officielle : ${cls.officialClass.name}`
        : 'Section physique',
      schoolLevelName: cls.schoolLevel?.name || '',
      academicYearName: cls.academicYear?.name || '',
      students: enrollments.map((e) => ({
        id: e.student.id,
        firstName: e.student.firstName,
        lastName: e.student.lastName,
        matricule: e.student.matricule,
        studentCode: e.student.studentCode,
        gender: e.student.gender,
        dateOfBirth: e.student.dateOfBirth,
      })),
    };
  }

  /**
   * Construit le HTML de la liste de classe avec l'en-tête officiel.
   */
  private buildHtml(data: {
    className: string;
    classNameSubtitle?: string;
    /** ⭐ Batch 212 — en-tête du pays de l'école (République + drapeau + ministère). */
    header: DocumentHeader;
    schoolName: string;
    schoolLogo?: string | null;
    schoolAddress?: string | null;
    schoolPhone?: string | null;
    schoolEmail?: string | null;
    schoolSlogan?: string | null;
    academicYearName: string;
    isSecondary: boolean;
    students: Array<{
      num: number;
      name: string;
      matricule: string;
      gender: string;
      dateOfBirth: string;
    }>;
    /** ⭐ Si true, ajoute un page-break après ce bloc (utilisé par generateAllClassesPdf). */
    pageBreakAfter?: boolean;
  }): string {
    return `<!DOCTYPE html>
<html lang="fr">
<head>
<meta charset="UTF-8">
<style>
${this.SHARED_CSS}
</style>
</head>
<body>
${this.buildBodyContent(data)}
</body>
</html>`;
  }

  /** CSS partagé par toutes les listes de classe (officiel + physique + global). */
  private readonly SHARED_CSS = `
  * { margin: 0; padding: 0; box-sizing: border-box; }
  body { font-family: 'Times New Roman', Georgia, serif; color: #1a1a1a; font-size: 13px; }

  /* ── En-tête officiel ── */
  .header { margin-bottom: 20px; padding-bottom: 12px; border-bottom: 3px double #0D1F6E; }
  .header-table { width: 100%; border-collapse: collapse; }
  .header-table td { vertical-align: middle; padding: 4px 8px; }
  .header-left { text-align: center; width: 18%; }
  .header-center { text-align: center; width: 64%; }
  .header-right { text-align: center; width: 18%; }

  .republique {
    font-size: 14px; font-weight: bold; text-transform: uppercase; letter-spacing: 0.5px;
  }
  .divider {
    margin: 6px auto; width: 55%;
    display: flex; align-items: center; justify-content: center; gap: 6px;
  }
  .divider-line { flex: 1; height: 1px; background: #0D1F6E; }
  .divider-diamond {
    width: 6px; height: 6px; background: #0D1F6E;
    transform: rotate(45deg); flex-shrink: 0;
  }
  .ministere {
    font-size: 12px; font-weight: bold; text-transform: uppercase; letter-spacing: 0.3px;
    line-height: 1.4;
  }
  .school-name {
    font-size: 15px; font-weight: bold; text-transform: uppercase;
    margin-top: 6px; line-height: 1.3;
  }
  .school-info {
    font-size: 10px; color: #555; margin-top: 4px; line-height: 1.4;
  }

  /* ── Titre du document ── */
  .document-title {
    text-align: center; font-size: 18px; font-weight: bold;
    text-transform: uppercase; margin: 25px 0 15px; color: #0D1F6E;
    text-decoration: underline; text-underline-offset: 4px;
  }

  /* ── Infos classe (3 colonnes) ── */
  .class-info {
    display: flex; justify-content: space-between; align-items: center;
    font-size: 13px; margin-bottom: 20px; padding: 0 5px;
  }
  .class-info-left { text-align: left; font-weight: 600; }
  .class-info-center { text-align: center; font-weight: 600; }
  .class-info-right { text-align: right; font-weight: 600; }
  .label-underlined {
    text-decoration: underline; text-underline-offset: 3px; font-weight: 700;
  }

  /* ── Tableau ── */
  table.students { width: 100%; border-collapse: collapse; margin-top: 5px; }
  table.students th {
    background: #0D1F6E; color: #fff; padding: 8px;
    border: 1px solid #0D1F6E; font-size: 12px; text-transform: uppercase;
  }
  table.students td { font-size: 12px; }
  table.students tr:nth-child(even) { background: #f8fafc; }

  /* ── Footer ── */
  .footer { margin-top: 30px; text-align: center; font-size: 10px; color: #999; border-top: 1px solid #eee; padding-top: 10px; }
  .signature { margin-top: 50px; display: flex; justify-content: space-between; }
  .signature-block { text-align: center; font-size: 12px; }
  .signature-line { margin-top: 45px; border-top: 1px solid #333; width: 200px; margin-left: auto; margin-right: auto; }
`;

  /**
   * Construit le contenu du <body> pour une liste de classe.
   * Utilisé par buildHtml (PDF par classe) ET par generateGlobalPdf/generateGlobalPhysicalPdf
   * (PDF global avec plusieurs classes combinées).
   */
  private buildBodyContent(data: {
    className: string;
    classNameSubtitle?: string;
    /** ⭐ Batch 212 — en-tête du pays de l'école (République + drapeau + ministère). */
    header: DocumentHeader;
    schoolName: string;
    schoolLogo?: string | null;
    schoolAddress?: string | null;
    schoolPhone?: string | null;
    schoolEmail?: string | null;
    schoolSlogan?: string | null;
    academicYearName: string;
    isSecondary: boolean;
    students: Array<{
      num: number;
      name: string;
      matricule: string;
      gender: string;
      dateOfBirth: string;
    }>;
    pageBreakAfter?: boolean;
  }): string {
    // ⭐ Batch 212 — ministère de tutelle du PAYS de l'école tenante, palier
    //    selon le niveau de la classe (résolu par le DocumentHeaderService
    //    dans les méthodes appelantes) — plus de libellés béninois en dur.
    const ministry = data.header.ministry;

    // ⭐ Batch 212 — drapeau du pays de l'école (data-URL du service central)
    const flagDataUrl = data.header.flagDataUrl;

    // Logo de l'école à droite (si disponible, sinon initiales)
    const schoolLogoBlock = data.schoolLogo
      ? `<img src="${data.schoolLogo}" alt="Logo" style="max-width:60px;max-height:60px;object-fit:contain;" />`
      : `<div style="width:55px;height:55px;border:2px solid #0D1F6E;border-radius:50%;display:flex;align-items:center;justify-content:center;font-size:16px;font-weight:bold;color:#0D1F6E;">${(data.schoolName || 'EC').substring(0, 2).toUpperCase()}</div>`;

    const contactInfo = [
      data.schoolSlogan ? `« ${data.schoolSlogan} »` : null,
      data.schoolAddress,
      data.schoolPhone ? `Tél : ${data.schoolPhone}` : null,
      data.schoolEmail ? `Email : ${data.schoolEmail}` : null,
    ].filter(Boolean).join(' · ');

    const rows = data.students.length > 0
      ? data.students.map(s => `
        <tr>
          <td style="text-align:center;padding:8px 10px;border:1px solid #ddd;">${s.num}</td>
          <td style="padding:8px 10px;border:1px solid #ddd;font-weight:600;">${s.name}</td>
          <td style="text-align:center;padding:8px 6px;border:1px solid #ddd;font-size:10px;white-space:nowrap;">${s.matricule}</td>
          <td style="text-align:center;padding:8px 10px;border:1px solid #ddd;">${s.gender}</td>
          <td style="text-align:center;padding:8px 10px;border:1px solid #ddd;">${s.dateOfBirth}</td>
        </tr>
      `).join('')
      : `<tr><td colspan="5" style="text-align:center;padding:20px;border:1px solid #ddd;color:#999;">Aucun élève inscrit dans cette classe</td></tr>`;

    const subtitleBlock = data.classNameSubtitle
      ? `<div style="text-align:center;font-size:11px;color:#666;margin-bottom:15px;font-style:italic;">${data.classNameSubtitle}</div>`
      : '';

    return `
  <!-- EN-TÊTE OFFICIEL -->
  <div class="header">
    <table class="header-table">
      <tr>
        <td class="header-left">
          <img src="${flagDataUrl}" alt="Drapeau" style="width:50px;height:34px;" />
        </td>
        <td class="header-center">
          <div class="republique">${data.header.republicLabel}</div>
          <div class="divider"><div class="divider-line"></div><div class="divider-diamond"></div><div class="divider-line"></div></div>
          <div class="ministere">${ministry}</div>
          <div class="divider"><div class="divider-line"></div><div class="divider-diamond"></div><div class="divider-line"></div></div>
          <div class="school-name">${data.schoolName || 'Établissement'}</div>
          ${contactInfo ? `<div class="school-info">${contactInfo}</div>` : ''}
        </td>
        <td class="header-right">
          ${schoolLogoBlock}
        </td>
      </tr>
    </table>
  </div>

  <!-- TITRE DU DOCUMENT -->
  <div class="document-title">Liste des Élèves</div>

  ${subtitleBlock}

  <!-- INFOS CLASSE — 3 colonnes alignées -->
  <div class="class-info">
    <span class="class-info-left"><span class="label-underlined">Classe</span> : ${data.className}</span>
    <span class="class-info-center"><span class="label-underlined">Effectif</span> : ${data.students.length} élève(s)</span>
    <span class="class-info-right"><span class="label-underlined">Année scolaire</span> : ${data.academicYearName}</span>
  </div>

  <!-- TABLEAU DES ÉLÈVES -->
  <table class="students">
    <thead>
      <tr>
        <th style="width:40px;">N°</th>
        <th>Nom et Prénom(s)</th>
        <th style="width:120px;">Matricule</th>
        <th style="width:50px;">Sexe</th>
        <th style="width:100px;">Date Naiss.</th>
      </tr>
    </thead>
    <tbody>
      ${rows}
    </tbody>
  </table>

  <!-- SIGNATURES -->
  <div class="signature">
    <div class="signature-block">
      Le Responsable<br/>
      <div class="signature-line"></div>
    </div>
    <div class="signature-block">
      Le Directeur / La Directrice<br/>
      <div class="signature-line"></div>
    </div>
  </div>

  <!-- PIED DE PAGE -->
  <div class="footer">
    Document généré par Academia Helm — ${new Date().toLocaleDateString('fr-FR')}
  </div>
${data.pageBreakAfter ? '<div style="page-break-after: always;"></div>' : ''}
`;
  }

  /**
   * ⭐ BRIEF PERF 3.4 — Chargement BATCH des inscriptions (N+1 éliminé).
   *
   * Avant : une requête studentEnrollment.findMany PAR classe dans une
   * boucle (N classes = N requêtes + N allers-retours sur le pool).
   * Maintenant : 1 seule requête avec classId IN (…), résultats regroupés
   * en mémoire par classe. L'orderBy global student.lastName est préservé
   * dans chaque groupe (tri stable du tri global).
   */
  private async loadEnrollmentsByClass(
    tenantId: string,
    academicYearId: string,
    classIds: string[],
    classIdField: 'academicClassId' | 'classId',
    statusFilter?: string,
  ): Promise<Map<string, any[]>> {
    const map = new Map<string, any[]>();
    if (classIds.length === 0) return map;
    const rows = await this.prisma.studentEnrollment.findMany({
      where: {
        tenantId,
        academicYearId,
        [classIdField]: { in: classIds },
        // ⭐ Si statusFilter est fourni (ex: 'WITHDRAWN'), filtrer uniquement
        //    ce statut. Sinon : LISTE OFFICIELLE = élèves actifs + admis
        //    uniquement (FIX 2026-11-16, 1.0.15 — avec garde Student.status
        //    anti-dé-synchronisation, cf. official-list-statuses.ts).
        ...(statusFilter
          ? { status: statusFilter }
          : officialEnrollmentStatusFilter()),
      },
      include: {
        student: {
          select: {
            id: true,
            firstName: true,
            lastName: true,
            matricule: true,
            studentCode: true,
            gender: true,
            dateOfBirth: true,
          },
        },
      },
      orderBy: { student: { lastName: 'asc' } },
    }).catch(() => []);
    for (const row of rows) {
      const key = (row as any)[classIdField];
      const list = map.get(key) || [];
      list.push(row);
      map.set(key, list);
    }
    return map;
  }

  /**
   * ⭐ 2026-11-13 — Identité secondaire : applique l'overlay du niveau
   * SECONDAIRE (helper partagé common/context/resolve-level-identity) sur
   * le branding, puis projette les champs sur les clés consommées par
   * buildHtml / buildBodyContent (schoolLogo / schoolAddress / schoolPhone /
   * schoolEmail / schoolSlogan) — le HTML des en-têtes n'est pas modifié.
   * Overlay null (identité secondaire non configurée) → branding inchangé.
   */
  private applySecondaryOverlay(
    branding: {
      schoolName: string;
      schoolLogo?: string | null;
      schoolAddress?: string | null;
      schoolPhone?: string | null;
      schoolEmail?: string | null;
      schoolSlogan?: string | null;
    },
    overlay: LevelIdentityOverlay | null,
  ) {
    const merged = applyLevelIdentityOverlay(branding, overlay);
    if (!overlay) return merged;
    const out: any = { ...merged };
    if (overlay.logoUrl) {
      // Même normalisation que shop-pdf getTenantBranding : chemin relatif →
      // URL publique (les templates chargent le logo via HTTP/networkidle0).
      const publicUrl =
        this.configService.get<string>('APP_PUBLIC_URL') || 'https://api.academiahelm.com';
      out.schoolLogo = /^(https?:|data:)/.test(overlay.logoUrl)
        ? overlay.logoUrl
        : `${publicUrl}/${overlay.logoUrl.replace(/^\/+/, '')}`;
    }
    if (overlay.address) out.schoolAddress = overlay.address;
    if (overlay.phonePrimary) out.schoolPhone = overlay.phonePrimary;
    if (overlay.email) out.schoolEmail = overlay.email;
    if (overlay.slogan) out.schoolSlogan = overlay.slogan;
    return out as typeof branding;
  }

  /**
   * Récupère le branding du tenant (logo, nom, contact).
   */
  private async getTenantBranding(tenantId: string): Promise<{
    schoolName: string;
    schoolLogo?: string | null;
    schoolAddress?: string | null;
    schoolPhone?: string | null;
    schoolEmail?: string | null;
    schoolSlogan?: string | null;
  }> {
    try {
      const profile = await this.prisma.tenantIdentityProfile.findFirst({
        where: { tenantId, isActive: true },
        select: {
          schoolName: true,
          logoUrl: true,
          address: true,
          phonePrimary: true,
          email: true,
          slogan: true,
        },
      });

      if (profile?.schoolName) {
        const apiBaseUrl = this.configService.get<string>('APP_PUBLIC_URL')
          || 'https://api.academiahelm.com';
        const logoUrl = profile.logoUrl
          ? `${apiBaseUrl}/api/tenants/${tenantId}/logo`
          : null;
        return {
          schoolName: profile.schoolName,
          schoolLogo: logoUrl,
          schoolAddress: profile.address,
          schoolPhone: profile.phonePrimary,
          schoolEmail: profile.email,
          schoolSlogan: profile.slogan,
        };
      }

      const tenant = await this.prisma.tenant.findUnique({
        where: { id: tenantId },
        select: { name: true },
      });
      return { schoolName: tenant?.name || 'Établissement' };
    } catch (err: any) {
      this.logger.warn(`getTenantBranding failed: ${err.message}`);
      return { schoolName: 'Établissement' };
    }
  }
}
