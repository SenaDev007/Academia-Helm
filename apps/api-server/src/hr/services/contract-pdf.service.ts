/**
 * ============================================================================
 * CONTRACT PDF SERVICE - MODULE 5 (HR)
 * ============================================================================
 *
 * Génère des contrats de travail en PDF à partir de modèles Handlebars.
 * Supporte les types : CDD, CDI, VACATAIRE, STAGE
 * Inclut un QR Code de vérification et une zone de signature électronique.
 *
 * ============================================================================
 */

import { Injectable, Logger, NotFoundException, BadRequestException, Inject, forwardRef } from '@nestjs/common';
import { PrismaService } from '../../database/prisma.service';
import { PuppeteerPoolService } from '../../common/services/puppeteer-pool.service';
import { StorageService } from '../../common/services/storage.service';
// ⭐ Batch 212 — en-têtes officiels par pays (République + ministère × palier)
import { DocumentHeaderService, DocumentHeader } from '../../common/services/document-header.service';
import { StaffCredentialService } from './staff-credential.service';
import { RecruitmentNotificationService } from '../recruitment-notification.service';
import * as Handlebars from 'handlebars';
import * as fs from 'fs';
import * as path from 'path';
import * as crypto from 'crypto';
import {
  CONTRAT_TRAVAIL_TEMPLATE,
  CONTRAT_TRAVAIL_TEMPLATE_V1,
  CONTRAT_TRAVAIL_TEMPLATE_V2,
  CONTRAT_PRESTATION_TEMPLATE,
  CONTRAT_TRAVAIL_VARIABLES,
  CONTRAT_PRESTATION_VARIABLES,
  renderStatutTemplate,
  statutToTemplateType,
  STATUT_CONTRACTUEL_LABELS,
  DOCUMENT_PAIE_LABELS,
  CATEGORY_LABELS,
  categoryKeyFromRoleType,
  TEMPLATE_TYPE_CONTRAT_TRAVAIL,
} from './employment-contract-templates';
import {
  CONVENTION_STAGE_TEMPLATE,
  CONVENTION_STAGE_VARIABLES,
  TEMPLATE_TYPE_CONVENTION_STAGE,
} from './internship-convention-template';
import {
  isValidTypeForStatut,
  typesDisponiblesPourStatut,
  deriveWatermarkText,
  watermarkFontSize,
  computeCddChains,
  activeCddChain,
  CddLikeContract,
} from './contract-rules';
import { PayrollEngineService } from './payroll-engine.service';

// ─── Handlebars Helpers ───────────────────────────────────────────────────────
Handlebars.registerHelper('formatDate', (date: Date | string) => {
  if (!date) return 'N/A';
  const d = new Date(date);
  return d.toLocaleDateString('fr-FR', { day: '2-digit', month: 'long', year: 'numeric' });
});

Handlebars.registerHelper('formatMoney', (amount: any, currency: string = 'XOF') => {
  if (amount == null) return '0';
  return `${Number(amount).toLocaleString('fr-FR')} ${currency}`;
});

Handlebars.registerHelper('paymentModeLabel', (mode: string) => {
  const labels: Record<string, string> = {
    BANK: 'Virement bancaire',
    CASH: 'Paiement en espèces',
    MOBILE_MONEY: 'Mobile Money',
  };
  return labels[mode] || mode;
});

Handlebars.registerHelper('genderLabel', (gender: string) => {
  return gender === 'FEMALE' ? 'Madame' : 'Monsieur';
});

Handlebars.registerHelper('eq', (a: any, b: any) => a === b);
Handlebars.registerHelper('or', (a: any, b: any) => a || b);
// ─────────────────────────────────────────────────────────────────────────────

@Injectable()
export class ContractPdfService {
  private readonly logger = new Logger(ContractPdfService.name);
  private qrcode: any = null;

  constructor(
    private readonly prisma: PrismaService,
    private readonly puppeteerPool: PuppeteerPoolService,
    private readonly storageService: StorageService,
    private readonly docHeader: DocumentHeaderService, // ⭐ Batch 212 — en-têtes par pays
    @Inject(forwardRef(() => StaffCredentialService))
    private readonly credentialService: StaffCredentialService,
    @Inject(forwardRef(() => RecruitmentNotificationService))
    private readonly notificationService: RecruitmentNotificationService,
    private readonly payrollEngine: PayrollEngineService,
  ) {
    this.loadDependencies();
  }

  private async loadDependencies() {
    try {
      this.qrcode = await import('qrcode');
      this.logger.log('QRCode loaded for contract verification');
    } catch {
      this.logger.warn('QRCode not available');
    }
  }

  /**
   * ⭐ Batch 212 — les gabarits historiques seedés en base (V1/V2/V3 et
   *    conventions) contiennent encore « République du Bénin » codé en dur.
   *    Ce libellé est remplacé par la variable {{republique}} (résolue selon
   *    le pays de l'école tenante — DocumentHeaderService) au moment du rendu,
   *    y compris pour un gabarit personnalisé par l'école qui l'aurait gardé.
   */
  private applyBatch212Republique(source: string, republicLabel: string | null | undefined): string {
    if (!source || !republicLabel) return source;
    if (!source.includes('République du Bénin')) return source;
    return source.split('République du Bénin').join('{{republique}}');
  }

  // ─── Template CRUD ──────────────────────────────────────────────────────────

  async listTemplates(tenantId: string) {
    return this.prisma.contractTemplate.findMany({
      where: { tenantId, isActive: true },
      orderBy: { contractType: 'asc' },
    });
  }

  async getTemplate(id: string, tenantId: string) {
    const tmpl = await this.prisma.contractTemplate.findFirst({ where: { id, tenantId } });
    if (!tmpl) throw new NotFoundException('Template introuvable');
    return tmpl;
  }

  async createTemplate(tenantId: string, data: {
    name: string;
    contractType: string;
    template: string;
    variables?: Record<string, any>;
  }) {
    return this.prisma.contractTemplate.create({
      data: { ...data, tenantId },
    });
  }

  async updateTemplate(id: string, tenantId: string, data: Partial<{
    name: string;
    template: string;
    variables: Record<string, any>;
    isActive: boolean;
  }>) {
    await this.getTemplate(id, tenantId);
    return this.prisma.contractTemplate.update({ where: { id }, data });
  }

  async deleteTemplate(id: string, tenantId: string) {
    await this.getTemplate(id, tenantId);
    return this.prisma.contractTemplate.update({
      where: { id },
      data: { isActive: false },
    });
  }

  // ─── Contract Generation ────────────────────────────────────────────────────

  /**
   * Génère un PDF de contrat pour un contrat donné.
   * Utilise le template lié si disponible, sinon le template par défaut selon le type.
   */
  async generateContractPdf(contractId: string, tenantId: string): Promise<{
    pdfBuffer: Buffer;
    pdfUrl: string;
    contract: any;
  }> {
    // 1. Charger le contrat complet
    // NOTE: Certaines relations/colonnes peuvent ne pas exister en base si les
    // migrations n'ont pas été appliquées. On essaie d'abord avec les includes
    // complets, puis on fallback vers des requêtes de plus en plus simples.
    let contract: any;
    try {
      contract = await this.prisma.contract.findFirst({
        where: { id: contractId, tenantId },
        include: {
          staff: { include: { employeeCNSS: true } },
          tenant: { include: { country: true, schools: true } },
          academicYear: true,
          template: true,
        },
      });
    } catch (prismaErr: any) {
      this.logger.warn(`Full include query failed, trying without employeeCNSS: ${prismaErr?.message}`);
      try {
        contract = await this.prisma.contract.findFirst({
          where: { id: contractId, tenantId },
          include: {
            staff: true,
            tenant: { include: { country: true, schools: true } },
            academicYear: true,
            template: true,
          },
        });
      } catch (prismaErr2: any) {
        this.logger.warn(`Second query failed, trying minimal includes: ${prismaErr2?.message}`);
        // Dernier recours : requête minimale sans aucune jointure potentiellement manquante
        contract = await this.prisma.contract.findFirst({
          where: { id: contractId, tenantId },
          include: {
            staff: true,
          },
        });
      }
    }

    if (!contract) throw new NotFoundException(`Contrat ${contractId} introuvable`);

    // ⭐ Statut contractuel (RH Bénin) — générateur DÉDIÉ :
    // 2 gabarits distincts (contrat_travail avec bloc CNSS conditionnel /
    // contrat_prestation_service), jamais un template unique à champs masqués.
    if (contract.statutContractuel) {
      return this.generateStatutContractPdf(contract, tenantId);
    }

    // 1b. Charger les données complètes de l'école depuis SchoolSettings / TenantIdentityProfile
    // Wrap dans try/catch : si une colonne manque (ex: fedapayShopId), on fallback vers null
    let schoolSettings: any = null;
    try {
      schoolSettings = await this.prisma.schoolSettings.findFirst({
        where: { tenantId },
      });
    } catch (ssErr: any) {
      this.logger.warn(`SchoolSettings query failed, continuing without it: ${ssErr?.message}`);
    }

    let identityProfile: any = null;
    try {
      identityProfile = await this.prisma.tenantIdentityProfile.findFirst({
        where: { tenantId, isActive: true },
        orderBy: { version: 'desc' },
      });
    } catch (ipErr: any) {
      this.logger.warn(`TenantIdentityProfile query failed, continuing without it: ${ipErr?.message}`);
    }

    let school: any = contract.tenant?.schools || null;
    if (!school) {
      try {
        school = await this.prisma.school.findFirst({ where: { tenantId } });
      } catch (schoolErr: any) {
        this.logger.warn(`School query failed, continuing without it: ${schoolErr?.message}`);
      }
    }

    // Priorité : SchoolSettings > TenantIdentityProfile > School > Tenant
    const schoolName = schoolSettings?.schoolName || identityProfile?.schoolName || school?.name || contract.tenant?.name || 'L\'École';
    const schoolAddress = schoolSettings?.address || identityProfile?.address || school?.address || '';
    const schoolPhone = schoolSettings?.phone || identityProfile?.phonePrimary || school?.primaryPhone || '';
    const schoolEmail = schoolSettings?.email || identityProfile?.email || school?.primaryEmail || '';
    const schoolLogo = schoolSettings?.logoUrl || identityProfile?.logoUrl || school?.logo || '';
    const schoolCity = schoolSettings?.city || identityProfile?.city || '';
    // schoolCountry : si schoolSettings.country est un code ISO (2 lettres),
    // on préfère le nom complet du pays depuis le tenant.country.name.
    const rawSchoolCountry = schoolSettings?.country || identityProfile?.country || '';
    const schoolCountry = (rawSchoolCountry && rawSchoolCountry.length === 2)
      ? (contract.tenant?.country?.name || rawSchoolCountry)
      : (rawSchoolCountry || contract.tenant?.country?.name || '');
    const directorName = school?.directorPrimary || schoolSettings?.abbreviation || identityProfile?.schoolAcronym || 'Le Directeur';
    const schoolAuthorizationNumber = schoolSettings?.authorizationNumber || identityProfile?.authorizationNumber || '';
    const schoolAbbreviation = schoolSettings?.abbreviation || identityProfile?.schoolAcronym || school?.abbreviation || '';

    // ⭐ ministry et schoolSlogan — pour l'en-tête officiel aligné avec module élèves.
    //    Le ministère dépend du niveau scolaire du staff (Maternelle/Primaire → Ministère
    //    des Enseignements Maternel et Primaire ; Secondaire → Ministère de
    //    l'Enseignement Secondaire, etc.). Si pas de niveau, fallback générique.
    const staffLevelCode = (contract.staff?.schoolLevel?.code || '').toUpperCase();
    const isSecondary = staffLevelCode.includes('SECONDAIRE') || staffLevelCode.includes('SECOND');
    // ⭐ Batch 212 — ministère de tutelle du PAYS de l'école tenante
    //    (DocumentHeaderService — tenant.countryId → countries), palier selon
    //    le niveau du staff : plus de libellés béninois codés en dur.
    const docHeader212 = await this.docHeader.getDocumentHeader(
      tenantId,
      isSecondary ? 'SECONDARY' : 'PRIMARY',
    );
    const ministry = docHeader212.ministry;
    const schoolSlogan = identityProfile?.slogan || schoolSettings?.slogan || '';

    // Résoudre le logo en URL complète si nécessaire
    // safety: school?.logo might be a JSON object (Prisma Json field), ensure we only use strings
    const schoolLogoStr = typeof schoolLogo === 'string' ? schoolLogo : (schoolLogo as any)?.url || '';
    let schoolLogoUrl = '';
    if (schoolLogoStr) {
      try {
        schoolLogoUrl = await this.storageService.resolveFileUrl(schoolLogoStr);
      } catch {
        schoolLogoUrl = schoolLogoStr; // Use raw URL if resolveFileUrl fails
      }
    }

    // 2. Sélectionner le template Handlebars
    let templateSource: string;
    if (contract.template?.template) {
      templateSource = contract.template.template;
    } else {
      // Chercher un template actif pour ce type de contrat
      const activeTemplate = await this.prisma.contractTemplate.findFirst({
        where: { tenantId, contractType: contract.contractType, isActive: true },
        orderBy: { createdAt: 'desc' },
      });
      templateSource = activeTemplate?.template || JSON.stringify(this.getDefaultArticles(contract.contractType));
    }

    // Si c'est un modèle structuré en JSON (articles), construire le HTML correspondant
    if (templateSource.trim().startsWith('[')) {
      try {
        const articles = JSON.parse(templateSource);
        // La configuration visuelle des contrats a été supprimée — utilisation des valeurs par défaut.
        // Filigrane : acronyme de l'école (CDC — jamais « Academia Helm »)
        templateSource = this.buildHtmlFromArticles(articles, contract.contractType, undefined, deriveWatermarkText(schoolAbbreviation, schoolName));
      } catch (err) {
        this.logger.error('Failed to parse articles JSON template, falling back to legacy HTML template', err);
        templateSource = this.getDefaultTemplate(contract.contractType);
      }
    }

    // 3. Générer le QR Code de vérification
    const verificationUrl = `${process.env.APP_URL || 'https://academia-helm.app'}/verify/contract/${contractId}`;
    let qrCodeDataUrl = '';
    if (this.qrcode) {
      try {
        qrCodeDataUrl = await this.qrcode.toDataURL(verificationUrl, {
          width: 100,
          margin: 1,
          color: { dark: '#1A2BA6', light: '#ffffff' },
        });
      } catch (e) {
        this.logger.warn('QR Code generation failed', e);
      }
    }

    // 4. Préparer les variables du template
    // Devise affichée en clair (FCFA pour l'Afrique de l'Ouest, sinon code ISO).
    // On affiche "FCFA" plutôt que "XOF" car c'est le terme usuel au Bénin et dans la zone UEMOA.
    const rawCurrency = contract.tenant?.country?.currencyCode || schoolSettings?.currency || 'XOF';
    const currency = rawCurrency === 'XOF' ? 'FCFA' : rawCurrency;
    const templateVars = {
      // École / Employeur
      schoolName,
      schoolAddress,
      schoolPhone,
      schoolEmail,
      schoolCountry,
      schoolCity,
      schoolLogoUrl,
      // ⭐ Variables pour l'en-tête officiel (pattern module élèves)
      // ⭐ Batch 212 — République + drapeau du pays de l'école tenante
      republique: docHeader212.republicLabel,
      flagDataUrl: docHeader212.flagDataUrl,
      ministry,
      schoolSlogan,
      directorName,
      directorPosition: 'Directeur(rice)',
      schoolAuthorizationNumber,
      schoolAbbreviation,
      // Filigrane = acronyme de l'école (CDC — jamais « Academia Helm »)
      schoolWatermark: deriveWatermarkText(schoolAbbreviation, schoolName),
      // Employé
      civilite: contract.staff?.gender === 'FEMALE' ? 'Madame' : 'Monsieur',
      staffFirstName: contract.staff?.firstName || '',
      staffLastName: contract.staff?.lastName || '',
      staffFullName: `${contract.staff?.firstName} ${contract.staff?.lastName}`,
      staffPosition: contract.staff?.position || 'Personnel',
      employeeNumber: contract.staff?.employeeNumber || '',
      staffMatricule: contract.staff?.tenantMatricule || contract.staff?.globalMatricule || contract.staff?.employeeNumber || '',
      staffRoleType: contract.staff?.roleType || '',
      staffEmail: contract.staff?.email || '',
      staffPhone: contract.staff?.phone || '',
      staffBirthDate: contract.staff?.birthDate
        ? new Date(contract.staff.birthDate).toLocaleDateString('fr-FR')
        : '',
      staffBirthPlace: contract.staff?.address || '',
      staffNationality: contract.staff?.nationality || '',
      staffMaritalStatus: contract.staff?.maritalStatus || '',
      staffNumberOfChildren: contract.staff?.numberOfChildren ?? '',
      staffAddress: contract.staff?.address || '',
      staffIdType: contract.staff?.nationalId ? 'CNI / Passeport' : '',
      staffIdNumber: contract.staff?.nationalId || '',
      cnssNumber: contract.staff?.employeeCNSS?.cnssNumber || contract.staff?.cnssNumber || 'Non encore attribué',
      staffIfuNumber: contract.staff?.ifuNumber || '',
      staffBankName: (contract.staff?.bankDetails as any)?.bankName || '',
      staffBankAccountNumber: (contract.staff?.bankDetails as any)?.accountNumber || '',
      staffBankAccountName: (contract.staff?.bankDetails as any)?.accountName || '',
      // Contrat — Utiliser le matricule comme référence (jamais l'ID backend)
      contractId: contract.id,
      contractReference: contract.staff?.tenantMatricule || contract.staff?.globalMatricule || `CTR-${new Date(contract.startDate).getFullYear()}-${contract.staff?.employeeNumber || ''}`,
      contractType: contract.contractType,
      contractTypeLabel:
        { CDI: 'Contrat à Durée Indéterminée (CDI)', CDD: 'Contrat à Durée Déterminée (CDD)', VACATAIRE: 'Contrat de Vacation', STAGE: 'Convention de Stage', CONSULTANT: 'Contrat de Consultation' }[contract.contractType] || contract.contractType,
      startDate: new Date(contract.startDate).toLocaleDateString('fr-FR', { day: '2-digit', month: 'long', year: 'numeric' }),
      endDate: contract.endDate
        ? new Date(contract.endDate).toLocaleDateString('fr-FR', { day: '2-digit', month: 'long', year: 'numeric' })
        : null,
      isCDI: contract.contractType === 'CDI',
      isStage: contract.contractType === 'STAGE',
      isVacataire: contract.contractType === 'VACATAIRE',
      probationDuration: 'un (1) mois (30 jours)',
      jobResponsibilities: await this.getJobResponsibilitiesForStaff(contract.staffId),
      workLocation: schoolAddress || schoolCity || 'L\'établissement',
      weeklyHours: '40',
      workSchedule: 'Du lundi au vendredi, selon les horaires affichés par la Direction',
      baseSalary: this.toNumber(contract.baseSalary).toLocaleString('fr-FR'),
      functionBonus: '0',
      transportBonus: '0',
      otherBenefits: 'Aucun',
      grossSalary: this.toNumber(contract.baseSalary).toLocaleString('fr-FR'),
      currency,
      paymentMode: { BANK: 'Virement bancaire', CASH: 'Espèces', MOBILE_MONEY: 'Mobile Money' }[contract.paymentMode] || contract.paymentMode,
      academicYear: contract.academicYear?.name || '',
      country: schoolCountry || docHeader212?.countryName || 'Bénin',
      city: schoolCity || '',
      signatureDate: new Date().toLocaleDateString('fr-FR', { day: '2-digit', month: 'long', year: 'numeric' }),
      // Signature
      signedAt: contract.signedAt
        ? new Date(contract.signedAt).toLocaleDateString('fr-FR', { day: '2-digit', month: 'long', year: 'numeric' })
        : null,
      signatureData: (contract.terms as any)?.signatureData || null,
      employerSignatureData: (contract.terms as any)?.employerSignatureData || null,
      employerSignerName: (contract.terms as any)?.employerSignerName || directorName,
      employerSignedAt: (contract.terms as any)?.employerSignedAt ? new Date((contract.terms as any).employerSignedAt).toLocaleDateString('fr-FR', { day: '2-digit', month: 'long', year: 'numeric' }) : null,
      isSigned: !!contract.signedAt,
      isEmployerSigned: !!(contract.terms as any)?.employerSignedAt,
      // QR Code & meta
      qrCodeDataUrl,
      verificationUrl,
      generatedAt: new Date().toLocaleDateString('fr-FR', { day: '2-digit', month: 'long', year: 'numeric' }),
      generatedTime: new Date().toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' }),
    };

    // 5. Nettoyer le template des restes de variables {{}} mal formées
    // (peut arriver si des articles ont été sauvegardés avec des valeurs
    // au lieu de variables, et que ces valeurs contiennent des accolades)
    // Remplacer les {{nombre}} ou {{texte}} qui ne sont pas des helpers connus
    // par leur valeur littérale (enlever les accolades)
    //
    // IMPORTANT: On préserve TOUJOURS les blocs helpers {{#helper ...}},
    // {{/helper}}, {{else}}, {{^}}, et les helpers avec arguments
    // (ex: {{lookup foo bar}}, {{eq a b}}), sinon on casse la structure
    // du template (ex: {{else}} sans {{#if}} → erreur de parse Handlebars).
    const knownHelpers = ['if', 'each', 'unless', 'else', 'with', 'lookup', 'log', 'block', 'partial', 'content', 'insert', 'eq', 'ne', 'gt', 'lt', 'and', 'or', 'not', 'this'];
    templateSource = templateSource.replace(/\{\{([^}]+)\}\}/g, (match, inner) => {
      const trimmed = inner.trim();

      // 1) Préserver les blocs ouvrants {{#helper ...}} et fermants {{/helper}}
      //    et les inverses {{^}}, ainsi que {{else}}
      if (/^(#|\/|\^)/.test(trimmed) || trimmed === 'else') {
        return match;
      }

      const firstWord = trimmed.split(/\s+/)[0];

      // 2) Préserver les helpers connus (avec ou sans arguments)
      if (knownHelpers.includes(firstWord)) return match;

      // 3) Préserver les appels de helper avec parenthèses, ex: {{(helper foo)}}
      if (/^\(/.test(trimmed)) return match;

      // 4) Préserver les variables connues dans templateVars
      if (templateVars.hasOwnProperty(trimmed)) return match;

      // 5) Préserver les accès avec point, ex: contract.id, staff.firstName, @root.foo
      if (trimmed.includes('.') || trimmed.startsWith('@')) return match;

      // 6) Sinon, c'est probablement une valeur résiduelle — enlever les accolades
      this.logger.warn(`Removing unknown Handlebars expression: ${match}`);
      return trimmed;
    });

    // 6. Compiler le template Handlebars → HTML
    const compiledHtml = Handlebars.compile(templateSource)(templateVars);

    // 6. Générer le PDF via Puppeteer Pool
    // (PuppeteerPoolService handles browser availability)

    let pdfBuffer: Buffer;
    try {
      pdfBuffer = await this.renderPdf(compiledHtml);
    } catch (renderError: any) {
      this.logger.error('PDF rendering failed', renderError?.message || renderError);
      throw new BadRequestException(
        `Impossible de générer le PDF du contrat. Détail : ${renderError?.message || 'Erreur inconnue'}`,
      );
    }

    // 7. Sauvegarder sur le filesystem
    const pdfUrl = await this.savePdf(tenantId, contractId, pdfBuffer);

    // 8. Mettre à jour le contrat avec l'URL du PDF + hash d'intégrité (SHA-256)
    //    Le hash prouve qu'aucune modification n'a eu lieu après signature.
    const contentHash = crypto.createHash('sha256').update(pdfBuffer).digest('hex');
    await this.prisma.contract.update({
      where: { id: contractId },
      data: {
        terms: {
          ...((contract.terms as any) || {}),
          pdfUrl,
          pdfGeneratedAt: new Date().toISOString(),
          contentHash,
        },
      },
    });

    this.logger.log(`Contrat PDF généré: ${pdfUrl}`);
    return { pdfBuffer, pdfUrl, contract };
  }

  // ─── HTML Preview (no PDF generation) ─────────────────────────────────────

  /**
   * Génère uniquement le HTML du contrat pour prévisualisation,
   * sans produire de PDF ni mettre à jour l'URL.
   * Utilisé pour l'édition interactive avant signature.
   */
  async generateContractHtml(contractId: string, tenantId: string): Promise<{
    html: string;
    contract: any;
    templateVars: Record<string, any>;
  }> {
    const contract = await this.prisma.contract.findFirst({
      where: { id: contractId, tenantId },
      include: {
        staff: { include: { employeeCNSS: true } },
        tenant: { include: { country: true, schools: true } },
        academicYear: true,
        template: true,
      },
    }).catch(async (prismaErr: any) => {
      // Fallback if employeeCNSS relation or column is missing
      if (prismaErr?.code === 'P2022' || prismaErr?.code === 'P2009' || prismaErr?.message?.includes('column') || prismaErr?.message?.includes('does not exist')) {
        this.logger.warn(`generateContractHtml: Full include failed, falling back: ${prismaErr.message}`);
        return this.prisma.contract.findFirst({
          where: { id: contractId, tenantId },
          include: {
            staff: true,
            tenant: { include: { country: true, schools: true } },
            academicYear: true,
            template: true,
          },
        });
      }
      throw prismaErr;
    });

    if (!contract) throw new NotFoundException(`Contrat ${contractId} introuvable`);

    // ⭐ Statut contractuel : gabarit dédié (contrat_travail / contrat_prestation)
    if (contract.statutContractuel) {
      const { html, templateVars } = await this.generateStatutContractHtml(contract, tenantId);
      return { html, contract, templateVars };
    }

    const schoolSettings = await this.prisma.schoolSettings.findFirst({ where: { tenantId } });
    const identityProfile = await this.prisma.tenantIdentityProfile.findFirst({
      where: { tenantId, isActive: true },
      orderBy: { version: 'desc' },
    });
    const school = contract.tenant?.schools || await this.prisma.school.findFirst({ where: { tenantId } });

    const schoolName = schoolSettings?.schoolName || identityProfile?.schoolName || school?.name || contract.tenant?.name || "L'École";
    const schoolAddress = schoolSettings?.address || identityProfile?.address || school?.address || '';
    const schoolPhone = schoolSettings?.phone || identityProfile?.phonePrimary || school?.primaryPhone || '';
    const schoolEmail = schoolSettings?.email || identityProfile?.email || school?.primaryEmail || '';
    const schoolLogo = schoolSettings?.logoUrl || identityProfile?.logoUrl || school?.logo || '';
    const schoolCity = schoolSettings?.city || identityProfile?.city || '';
    // schoolCountry : si schoolSettings.country est un code ISO (2 lettres),
    // on préfère le nom complet du pays depuis le tenant.country.name.
    const rawSchoolCountry = schoolSettings?.country || identityProfile?.country || '';
    const schoolCountry = (rawSchoolCountry && rawSchoolCountry.length === 2)
      ? (contract.tenant?.country?.name || rawSchoolCountry)
      : (rawSchoolCountry || contract.tenant?.country?.name || '');
    const directorName = school?.directorPrimary || schoolSettings?.abbreviation || identityProfile?.schoolAcronym || 'Le Directeur';
    const schoolAuthorizationNumber = schoolSettings?.authorizationNumber || identityProfile?.authorizationNumber || '';
    const schoolAbbreviation = schoolSettings?.abbreviation || identityProfile?.schoolAcronym || school?.abbreviation || '';

    // ⭐ ministry et schoolSlogan — pour l'en-tête officiel aligné avec module élèves.
    //    Le ministère dépend du niveau scolaire du staff (Maternelle/Primaire → Ministère
    //    des Enseignements Maternel et Primaire ; Secondaire → Ministère de
    //    l'Enseignement Secondaire, etc.). Si pas de niveau, fallback générique.
    const staffLevelCode = (contract.staff?.schoolLevel?.code || '').toUpperCase();
    const isSecondary = staffLevelCode.includes('SECONDAIRE') || staffLevelCode.includes('SECOND');
    // ⭐ Batch 212 — ministère de tutelle du PAYS de l'école tenante
    //    (DocumentHeaderService — tenant.countryId → countries), palier selon
    //    le niveau du staff : plus de libellés béninois codés en dur.
    const docHeader212 = await this.docHeader.getDocumentHeader(
      tenantId,
      isSecondary ? 'SECONDARY' : 'PRIMARY',
    );
    const ministry = docHeader212.ministry;
    const schoolSlogan = identityProfile?.slogan || schoolSettings?.slogan || '';

    let schoolLogoUrl = '';
    const schoolLogoStr = typeof schoolLogo === 'string' ? schoolLogo : (schoolLogo as any)?.url || '';
    if (schoolLogoStr) {
      try {
        schoolLogoUrl = await this.storageService.resolveFileUrl(schoolLogoStr);
      } catch {
        schoolLogoUrl = schoolLogoStr;
      }
    }

    // Sélectionner le template
    let templateSource: string;
    if (contract.template?.template) {
      templateSource = contract.template.template;
    } else {
      const activeTemplate = await this.prisma.contractTemplate.findFirst({
        where: { tenantId, contractType: contract.contractType, isActive: true },
        orderBy: { createdAt: 'desc' },
      });
      templateSource = activeTemplate?.template || JSON.stringify(this.getDefaultArticles(contract.contractType));
    }

    if (templateSource.trim().startsWith('[')) {
      try {
        const articles = JSON.parse(templateSource);
        // La configuration visuelle des contrats a été supprimée — utilisation des valeurs par défaut.
        templateSource = this.buildHtmlFromArticles(articles, contract.contractType, undefined, deriveWatermarkText(schoolAbbreviation, schoolName));
      } catch {
        templateSource = this.getDefaultTemplate(contract.contractType);
      }
    }

    // QR Code
    const verificationUrl = `${process.env.APP_URL || 'https://academia-helm.app'}/verify/contract/${contractId}`;
    let qrCodeDataUrl = '';
    if (this.qrcode) {
      try {
        qrCodeDataUrl = await this.qrcode.toDataURL(verificationUrl, { width: 100, margin: 1, color: { dark: '#1A2BA6', light: '#ffffff' } });
      } catch { /* ignore */ }
    }

    // Réutiliser les mêmes variables que generateContractPdf
    const rawCurrency2 = contract.tenant?.country?.currencyCode || schoolSettings?.currency || 'XOF';
    const currency = rawCurrency2 === 'XOF' ? 'FCFA' : rawCurrency2;
    const templateVars = {
      schoolName, schoolAddress, schoolPhone, schoolEmail, schoolCountry, schoolCity, schoolLogoUrl,
      directorName, directorPosition: 'Directeur(rice)', schoolAuthorizationNumber, schoolAbbreviation,
      // ⭐ Batch 212 — République + drapeau du pays de l'école tenante
      republique: docHeader212.republicLabel,
      flagDataUrl: docHeader212.flagDataUrl,
      ministry: docHeader212.ministry,
      // Filigrane = acronyme de l'école (CDC — jamais « Academia Helm »)
      schoolWatermark: deriveWatermarkText(schoolAbbreviation, schoolName),
      civilite: contract.staff?.gender === 'FEMALE' ? 'Madame' : 'Monsieur',
      staffFirstName: contract.staff?.firstName || '',
      staffLastName: contract.staff?.lastName || '',
      staffFullName: `${contract.staff?.firstName} ${contract.staff?.lastName}`,
      staffPosition: contract.staff?.position || 'Personnel',
      employeeNumber: contract.staff?.employeeNumber || '',
      staffMatricule: contract.staff?.tenantMatricule || contract.staff?.globalMatricule || contract.staff?.employeeNumber || '',
      staffRoleType: contract.staff?.roleType || '',
      staffEmail: contract.staff?.email || '',
      staffPhone: contract.staff?.phone || '',
      staffBirthDate: contract.staff?.birthDate ? new Date(contract.staff.birthDate).toLocaleDateString('fr-FR') : '',
      staffBirthPlace: contract.staff?.address || '',
      staffNationality: contract.staff?.nationality || '',
      staffMaritalStatus: contract.staff?.maritalStatus || '',
      staffNumberOfChildren: contract.staff?.numberOfChildren ?? '',
      staffAddress: contract.staff?.address || '',
      staffIdType: contract.staff?.nationalId ? 'CNI / Passeport' : '',
      staffIdNumber: contract.staff?.nationalId || '',
      cnssNumber: contract.staff?.employeeCNSS?.cnssNumber || contract.staff?.cnssNumber || 'Non encore attribué',
      staffIfuNumber: contract.staff?.ifuNumber || '',
      staffBankName: (contract.staff?.bankDetails as any)?.bankName || '',
      staffBankAccountNumber: (contract.staff?.bankDetails as any)?.accountNumber || '',
      staffBankAccountName: (contract.staff?.bankDetails as any)?.accountName || '',
      contractId: contract.id,
      contractReference: contract.staff?.tenantMatricule || contract.staff?.globalMatricule || `CTR-${new Date(contract.startDate).getFullYear()}-${contract.staff?.employeeNumber || ''}`,
      contractType: contract.contractType,
      contractTypeLabel: { CDI: 'Contrat à Durée Indéterminée (CDI)', CDD: 'Contrat à Durée Déterminée (CDD)', VACATAIRE: 'Contrat de Vacation', STAGE: 'Convention de Stage' }[contract.contractType] || contract.contractType,
      startDate: new Date(contract.startDate).toLocaleDateString('fr-FR', { day: '2-digit', month: 'long', year: 'numeric' }),
      endDate: contract.endDate ? new Date(contract.endDate).toLocaleDateString('fr-FR', { day: '2-digit', month: 'long', year: 'numeric' }) : null,
      isCDI: contract.contractType === 'CDI',
      isStage: contract.contractType === 'STAGE',
      isVacataire: contract.contractType === 'VACATAIRE',
      probationDuration: 'un (1) mois (30 jours)',
      jobResponsibilities: await this.getJobResponsibilitiesForStaff(contract.staffId),
      workLocation: schoolAddress || schoolCity || "L'établissement",
      weeklyHours: '40',
      workSchedule: 'Du lundi au vendredi, selon les horaires affichés par la Direction',
      baseSalary: this.toNumber(contract.baseSalary).toLocaleString('fr-FR'),
      functionBonus: '0',
      transportBonus: '0',
      otherBenefits: 'Aucun',
      grossSalary: this.toNumber(contract.baseSalary).toLocaleString('fr-FR'),
      currency,
      paymentMode: { BANK: 'Virement bancaire', CASH: 'Espèces', MOBILE_MONEY: 'Mobile Money' }[contract.paymentMode] || contract.paymentMode,
      academicYear: contract.academicYear?.name || '',
      country: schoolCountry || docHeader212?.countryName || 'Bénin',
      city: schoolCity || '',
      signatureDate: new Date().toLocaleDateString('fr-FR', { day: '2-digit', month: 'long', year: 'numeric' }),
      signedAt: contract.signedAt ? new Date(contract.signedAt).toLocaleDateString('fr-FR', { day: '2-digit', month: 'long', year: 'numeric' }) : null,
      signatureData: (contract.terms as any)?.signatureData || null,
      employerSignatureData: (contract.terms as any)?.employerSignatureData || null,
      employerSignerName: (contract.terms as any)?.employerSignerName || directorName,
      employerSignedAt: (contract.terms as any)?.employerSignedAt ? new Date((contract.terms as any).employerSignedAt).toLocaleDateString('fr-FR', { day: '2-digit', month: 'long', year: 'numeric' }) : null,
      isSigned: !!contract.signedAt,
      isEmployerSigned: !!(contract.terms as any)?.employerSignedAt,
      qrCodeDataUrl,
      verificationUrl,
      generatedAt: new Date().toLocaleDateString('fr-FR', { day: '2-digit', month: 'long', year: 'numeric' }),
      generatedTime: new Date().toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' }),
    };

    // Nettoyer le template (même logique que generateContractPdf)
    // IMPORTANT: préserver les blocs helpers {{#if}}, {{/if}}, {{else}}, {{^}}
    // pour ne pas casser la structure du template.
    const knownHelpers2 = ['if', 'each', 'unless', 'else', 'with', 'lookup', 'log', 'block', 'partial', 'content', 'insert', 'eq', 'ne', 'gt', 'lt', 'and', 'or', 'not', 'this'];
    templateSource = templateSource.replace(/\{\{([^}]+)\}\}/g, (match, inner) => {
      const trimmed = inner.trim();

      // 1) Préserver blocs ouvrants/fermants et inverses
      if (/^(#|\/|\^)/.test(trimmed) || trimmed === 'else') {
        return match;
      }

      const firstWord = trimmed.split(/\s+/)[0];

      // 2) Préserver helpers connus
      if (knownHelpers2.includes(firstWord)) return match;

      // 3) Préserver appels helper avec parenthèses
      if (/^\(/.test(trimmed)) return match;

      // 4) Préserver variables connues
      if (templateVars.hasOwnProperty(trimmed)) return match;

      // 5) Préserver accès avec point ou @root
      if (trimmed.includes('.') || trimmed.startsWith('@')) return match;

      return trimmed;
    });

    const html = Handlebars.compile(templateSource)(templateVars);
    return { html, contract, templateVars };
  }

  // ─── Get Existing PDF (no re-generation) ────────────────────────────────────

  /**
   * Récupère un PDF de contrat déjà généré sans le régénérer.
   * Retourne null si le PDF n'existe pas encore.
   */  
  async getExistingContractPdf(contractId: string, tenantId: string): Promise<{
    pdfBuffer: Buffer;
    contract: any;
  } | null> {
    const contract = await this.prisma.contract.findFirst({
      where: { id: contractId, tenantId },
      include: {
        staff: { include: { employeeCNSS: true } },
        tenant: { include: { country: true } },
      },
    }).catch(async (prismaErr: any) => {
      if (prismaErr?.code === 'P2022' || prismaErr?.code === 'P2009' || prismaErr?.message?.includes('column') || prismaErr?.message?.includes('does not exist')) {
        this.logger.warn(`getExistingContractPdf: Full include failed, falling back: ${prismaErr.message}`);
        return this.prisma.contract.findFirst({
          where: { id: contractId, tenantId },
          include: {
            staff: true,
            tenant: { include: { country: true } },
          },
        });
      }
      throw prismaErr;
    });

    if (!contract) throw new NotFoundException(`Contrat ${contractId} introuvable`);

    const pdfUrl = (contract.terms as any)?.pdfUrl;
    if (!pdfUrl) return null;

    // Try cloud storage first (R2/S3)
    try {
      if (this.storageService.getStorageType() === 'r2' || this.storageService.getStorageType() === 's3') {
        const pdfBuffer = await this.storageService.downloadFile(pdfUrl);
        return { pdfBuffer, contract };
      }
    } catch {
      // Cloud download failed, try other methods
      this.logger.warn(`Cloud download failed for ${pdfUrl}, trying alternative methods`);
    }

    // Try Vercel Blob or any HTTPS URL — fetch the URL server-side and return the buffer
    if (pdfUrl.startsWith('https://')) {
      try {
        const response = await fetch(pdfUrl);
        if (response.ok) {
          const arrayBuf = await response.arrayBuffer();
          const pdfBuffer = Buffer.from(arrayBuf);
          this.logger.log(`Retrieved PDF from remote URL (${pdfBuffer.length} bytes)`);
          return { pdfBuffer, contract };
        }
        this.logger.warn(`Failed to fetch PDF from ${pdfUrl}: HTTP ${response.status}`);
      } catch (fetchErr: any) {
        this.logger.warn(`Failed to fetch PDF from ${pdfUrl}: ${fetchErr.message}`);
      }
      // Don't return null immediately — try local filesystem as well
    }

    // Local filesystem fallback
    const absolutePath = path.join(process.cwd(), pdfUrl);
    if (fs.existsSync(absolutePath)) {
      const pdfBuffer = fs.readFileSync(absolutePath);
      return { pdfBuffer, contract };
    }

    return null;
  }

  // ─── Electronic Signature ───────────────────────────────────────────────────

  /**
   * Enregistre la signature électronique d'un contrat.
   * Supporte la double signature : EMPLOYEUR signe en premier, EMPLOYE signe en second.
   * - signerRole = 'EMPLOYEUR' → enregistre la signature employeur, contrat reste PENDING
   * - signerRole = 'EMPLOYE' (ou absent) → enregistre la signature employé, contrat → ACTIVE
   * signatureData: base64 image de la signature (depuis canvas)
   */
  async signContract(contractId: string, tenantId: string, data: {
    signatureData: string;   // base64 PNG from canvas
    signerName: string;
    signerRole?: string;
    ipAddress?: string;
  }) {
    const contract = await this.prisma.contract.findFirst({
      where: { id: contractId, tenantId },
    });
    if (!contract) throw new NotFoundException('Contrat introuvable');

    // Vérifier que le contrat peut être signé (pas expiré, résilié ou supprimé)
    if (contract.status === 'EXPIRED' || contract.status === 'TERMINATED' || contract.status === 'DELETED') {
      throw new BadRequestException(`Impossible de signer un contrat avec le statut "${contract.status}". Veuillez d'abord réactiver le contrat.`);
    }

    // Vérifier que le contrat n'est pas déjà signé
    if (contract.signedAt) {
      throw new BadRequestException('Ce contrat a déjà été signé.');
    }

    const terms = (contract.terms as any) || {};
    // Normaliser le rôle : EMPLOYEUR / EMPLOYE (gérer accents et casse)
    const rawRole = (data.signerRole || 'EMPLOYE').toString();
    const signerRole = rawRole
      .toUpperCase()
      .normalize('NFD')
      .replace(/[\u0300-\u036f]/g, '') // retire les diacritiques (É→E, é→e)
      .replace(/[^A-Z]/g, '');           // ne garde que les lettres

    // ─── EMPLOYEUR signs first ───────────────────────────────────────────────
    if (signerRole === 'EMPLOYEUR') {
      if (terms.employerSignedAt) {
        throw new BadRequestException("L'employeur a déjà signé ce contrat.");
      }

      // ⭐ RH Bénin — validation backend : un SALARIÉ DÉCLARÉ ne peut pas voir son
      //    contrat signé sans numéro CNSS (la déclaration CNSS est le cœur du statut).
      if (contract.statutContractuel === 'SALARIE_DECLARE') {
        const staffRow = await this.prisma.staff.findUnique({ where: { id: contract.staffId } }).catch(() => null);
        const employeeCNSS: any = await this.prisma.employeeCNSS.findUnique({ where: { staffId: contract.staffId } }).catch(() => null);
        const cnssNumber = staffRow?.cnssNumber || employeeCNSS?.cnssNumber;
        if (!cnssNumber) {
          throw new BadRequestException(
            "Impossible de signer : ce salarié est déclaré à la CNSS mais aucun numéro CNSS n'est renseigné sur sa fiche. Renseignez le numéro CNSS avant la signature.",
          );
        }
      }

      const updatedContract = await this.prisma.contract.update({
        where: { id: contractId },
        data: {
          status: 'PENDING',  // Still pending employee signature
          terms: {
            ...terms,
            employerSignatureData: data.signatureData,
            employerSignerName: data.signerName,
            employerSignedAt: new Date().toISOString(),
            employerIpAddress: data.ipAddress || null,
            employerSignatureMethod: 'ELECTRONIC_CANVAS',
          },
        },
        include: { staff: true },
      });

      // Re-générer le PDF avec la signature employeur
      await this.generateContractPdf(contractId, tenantId);

      this.logger.log(`Contrat ${contractId} signé par l'employeur: ${data.signerName}`);
      return {
        ...updatedContract,
        _signResult: { signed: true, signerRole: 'EMPLOYEUR', contractStatus: 'PENDING' },
      };
    }

    // ─── EMPLOYE signs second ────────────────────────────────────────────────
    // L'employeur doit avoir signé en premier
    if (!terms.employerSignedAt) {
      throw new BadRequestException("L'employeur doit signer le contrat en premier.");
    }
    if (contract.signedAt) {
      throw new BadRequestException('Ce contrat a déjà été signé par l\'employé.');
    }

    const signedAt = new Date();
    const updatedContract = await this.prisma.contract.update({
      where: { id: contractId },
      data: {
        signedAt,
        signedBy: data.signerName,
        status: 'ACTIVE',  // Le contrat n'est en vigueur qu'après signature de l'employé
        terms: {
          ...terms,
          signatureData: data.signatureData,
          signerName: data.signerName,
          signerRole: data.signerRole || 'EMPLOYE',
          signedAt: signedAt.toISOString(),
          ipAddress: data.ipAddress || null,
          signatureMethod: 'ELECTRONIC_CANVAS',
        },
      },
      include: { staff: { include: { employeeCNSS: true } } },
    }).catch(async (prismaErr: any) => {
      if (prismaErr?.code === 'P2022' || prismaErr?.code === 'P2009' || prismaErr?.message?.includes('column') || prismaErr?.message?.includes('does not exist')) {
        return this.prisma.contract.update({
          where: { id: contractId },
          data: {
            signedAt,
            signedBy: data.signerName,
            status: 'ACTIVE',
            terms: {
              ...terms,
              signatureData: data.signatureData,
              signerName: data.signerName,
              signerRole: data.signerRole || 'EMPLOYE',
              signedAt: signedAt.toISOString(),
              ipAddress: data.ipAddress || null,
              signatureMethod: 'ELECTRONIC_CANVAS',
            },
          },
          include: { staff: true },
        });
      }
      throw prismaErr;
    });

    // Re-générer le PDF avec les deux signatures
    await this.generateContractPdf(contractId, tenantId);

    // Mettre à jour le statut du personnel : PENDING_HIRE/PENDING_SIGNATURE → ACTIVE
    // ⭐ Élargi pour inclure PENDING_HIRE (statut par défaut depuis la
    //    refonte du flux d'embauche directe) en plus de PENDING_SIGNATURE
    //    (statut historique encore présent dans le flux public ÉLIGIBLE).
    // ⭐ 22/11/2026 — + ONBOARDING_DRAFT (brouillon du wizard repris puis signé).
    const staffId = updatedContract.staffId;
    if (staffId) {
      try {
        const currentStaff = await this.prisma.staff.findFirst({ where: { id: staffId } });
        if (currentStaff && ['ONBOARDING_DRAFT', 'PENDING_HIRE', 'PENDING_SIGNATURE'].includes(currentStaff.status)) {
          await this.prisma.staff.update({
            where: { id: staffId },
            data: { status: 'ACTIVE' },
          });
          this.logger.log(`Staff ${staffId} status updated: ${currentStaff.status} → ACTIVE (contract signed)`);

          // ── Création automatique des credentials ──
          try {
            const credResult = await this.credentialService.createCredentialsForStaff(staffId, tenantId);
            if (credResult?.created) {
              this.logger.log(`Credentials created for staff ${staffId}: user=${credResult.userId}, role=${credResult.role}, emailSent=${credResult.emailSent}`);
            } else if (credResult?.error) {
              this.logger.warn(`Credential creation skipped for staff ${staffId}: ${credResult.error}`);
            }
          } catch (credErr: any) {
            this.logger.error(`Credential creation failed for staff ${staffId} (non-blocking): ${credErr?.message}`);
          }
        }
      } catch (staffErr: any) {
        this.logger.warn(`Failed to update staff status after contract signing: ${staffErr?.message}`);
      }

      // ⭐ Alignement avec le flux de recrutement public (signature à distance) :
      //    Quand l'employé signe à distance (via le lien envoyé par email dans
      //    completeOnboarding asyncSign=true), le contrat passe à ACTIVE et le
      //    staff passe à ACTIVE. Il faut aussi avancer HrApplication de ÉLIGIBLE
      //    à EMBAUCHÉ pour que le candidat quitte "Éligibles en préparation"
      //    et apparaisse cohéremment dans l'onglet Embauche.
      //    (Idempotent : si l'application est déjà à EMBAUCHÉ, on ne fait rien.)
      try {
        const application = await this.prisma.hrApplication.findFirst({
          where: { staffId, tenantId },
          orderBy: { createdAt: 'desc' },
          take: 1,
        });
        if (application && application.status === 'ÉLIGIBLE') {
          await this.prisma.hrApplication.update({
            where: { id: application.id },
            data: { status: 'EMBAUCHÉ' },
          });
          this.logger.log(
            `[signContract EMPLOYE] HrApplication ${application.id} advanced to EMBAUCHÉ for staff ${staffId} (signature à distance)`,
          );
        }
      } catch (appErr: any) {
        // Non bloquant — l'embauche directe sans HrApplication est possible
        this.logger.warn(
          `[signContract EMPLOYE] Failed to update HrApplication status (non-blocking): ${appErr?.message}`,
        );
      }
    }

    this.logger.log(`Contrat ${contractId} signé par l'employé: ${data.signerName}`);

    // ─── EMAIL NOTIFICATION — contrat signé ──────────────────────────────
    // Fire-and-forget — never blocks the response.
    try {
      const contractWithStaff = await this.prisma.contract.findFirst({
        where: { id: contractId, tenantId },
        select: {
          type: true,
          signedAt: true,
          staffId: true,
        },
      });
      if (contractWithStaff?.staffId) {
        // Find the candidate that became this staff member (via email match)
        // OR find the staff's email directly.
        const staff = await this.prisma.staff.findUnique({
          where: { id: contractWithStaff.staffId },
          select: { email: true, firstName: true, lastName: true },
        });
        if (staff?.email) {
          // Try to find a HrCandidate with the same email (covers the recruit→hire path)
          const candidate = await this.prisma.hrCandidate.findFirst({
            where: { email: staff.email },
            select: { id: true },
          });
          if (candidate?.id) {
            const jobId = await this.notificationService.getJobIdForCandidate(candidate.id);
            if (jobId) {
              this.notificationService
                .notifyContractSigned({
                  candidateId: candidate.id,
                  tenantId,
                  jobId,
                  contractType: contractWithStaff.type || undefined,
                  signedAt: contractWithStaff.signedAt || signedAt,
                })
                .catch((err) => {
                  this.logger.error(`signContract: failed to send notification: ${err.message}`);
                });
            }
          }
        }
      }
    } catch (err: any) {
      this.logger.warn(`signContract: notification pre-check failed: ${err.message}`);
    }

    return {
      ...updatedContract,
      _signResult: { signed: true, signerRole: 'EMPLOYE', contractStatus: 'ACTIVE' },
    };
  }

  // ─── Onboarding Completion ─────────────────────────────────────────────────

  /**
   * ⭐ 22/11/2026 — SIGNATURE MANUELLE (retour promoteur) : « il faut qu'il y ait
   * l'option signer à main pour qu'on ne soit pas forcément obligé de faire la
   * signature en ligne… si le RH sélectionne déjà signé manuellement, le système
   * considère que c'est déjà signé et on continue. »
   *
   * Enregistre le contrat comme signé SUR PAPIER par les deux parties (aucune
   * signature électronique requise) : mention MANUSCRITE_PAPIER tracée, contrat
   * → ACTIVE, staff → ACTIVE, credentials créés — puis le wizard continue vers
   * la finalisation normale (completeOnboarding). Aucune restriction bloquante
   * au-delà des gardes légales de base (contrat non déjà signé ; CNSS présente
   * pour un salarié déclaré — déjà exigée à l'étape 4).
   */
  async signContractManual(
    contractId: string,
    tenantId: string,
    data: { signerName?: string; employeeName?: string; ipAddress?: string } = {},
  ) {
    const contract = await this.prisma.contract.findFirst({
      where: { id: contractId, tenantId },
    });
    if (!contract) throw new NotFoundException('Contrat introuvable');

    if (contract.signedAt) {
      throw new BadRequestException('Ce contrat a déjà été signé.');
    }
    if (['TERMINATED', 'DELETED', 'EXPIRED'].includes(contract.status)) {
      throw new BadRequestException(
        `Impossible d'enregistrer une signature sur un contrat avec le statut "${contract.status}".`,
      );
    }

    const terms = (contract.terms as any) || {};

    // Garde légale miroir de la signature électronique : un salarié déclaré
    // doit avoir son numéro CNSS avant toute signature.
    if (contract.statutContractuel === 'SALARIE_DECLARE') {
      const staffRow: any = await this.prisma.staff.findUnique({ where: { id: contract.staffId } }).catch(() => null);
      const employeeCNSS: any = await this.prisma.employeeCNSS.findUnique({ where: { staffId: contract.staffId } }).catch(() => null);
      const cnssNumber = staffRow?.cnssNumber || employeeCNSS?.cnssNumber;
      if (!cnssNumber) {
        throw new BadRequestException(
          "Impossible d'enregistrer la signature : ce salarié est déclaré à la CNSS mais aucun numéro CNSS n'est renseigné sur sa fiche.",
        );
      }
    }

    const signedAt = new Date();
    const manualAt = signedAt.toISOString();
    const staffSnapshot: any = await this.prisma.staff.findFirst({
      where: { id: contract.staffId },
      select: { firstName: true, lastName: true, position: true },
    });
    const employeeName = data.employeeName?.trim() ||
      `${staffSnapshot?.firstName ?? ''} ${staffSnapshot?.lastName ?? ''}`.trim() || 'Employé(e)';
    const signerName = data.signerName?.trim() || 'Représentant de l\u2019employeur';

    const updatedContract = await this.prisma.contract.update({
      where: { id: contractId },
      data: {
        signedAt,
        signedBy: signerName,
        status: 'ACTIVE',
        terms: {
          ...terms,
          // Partie employeur — manuscrite
          employerSignerName: signerName,
          employerSignedAt: manualAt,
          employerIpAddress: data.ipAddress || null,
          employerSignatureMethod: 'MANUSCRITE_PAPIER',
          // Partie employé — manuscrite
          signerName: employeeName,
          signerRole: 'EMPLOYE',
          signedAt: manualAt,
          ipAddress: data.ipAddress || null,
          signatureMethod: 'MANUSCRITE_PAPIER',
          signatureMode: 'MANUEL',
          signatureNote:
            'Contrat signé manuellement sur papier par les deux parties — enregistrement déclaré par le service RH.',
        },
      },
      include: { staff: true },
    });

    // Re-générer le PDF avec la mention de signature manuscrite
    try {
      await this.generateContractPdf(contractId, tenantId);
    } catch (err: any) {
      this.logger.warn(`[signContractManual] PDF regeneration skipped (non-blocking): ${err?.message}`);
    }

    // Statut du personnel → ACTIVE + credentials (miroir de la signature électronique)
    if (contract.staffId) {
      try {
        const currentStaff = await this.prisma.staff.findFirst({ where: { id: contract.staffId } });
        if (currentStaff && ['ONBOARDING_DRAFT', 'PENDING_HIRE', 'PENDING_SIGNATURE'].includes(currentStaff.status)) {
          await this.prisma.staff.update({
            where: { id: contract.staffId },
            data: { status: 'ACTIVE' },
          });
          this.logger.log(`Staff ${contract.staffId} → ACTIVE (signature manuelle)`);
          try {
            const credResult = await this.credentialService.createCredentialsForStaff(contract.staffId, tenantId);
            if (credResult?.created) {
              this.logger.log(`Credentials created for staff ${contract.staffId} (signature manuelle)`);
            } else if (credResult?.error) {
              this.logger.warn(`Credential creation skipped: ${credResult.error}`);
            }
          } catch (credErr: any) {
            this.logger.error(`Credential creation failed (non-blocking): ${credErr?.message}`);
          }
        }
      } catch (staffErr: any) {
        this.logger.error(`[signContractManual] staff activation failed: ${staffErr?.message}`);
      }
    }

    this.logger.log(`Contrat ${contractId} enregistré comme signé MANUELLEMENT (papier) par ${signerName}`);
    return {
      ...updatedContract,
      _signResult: { signed: true, signatureMethod: 'MANUSCRITE_PAPIER', contractStatus: 'ACTIVE' },
    };
  }

  /**
   * ⭐ 22/11/2026 — ABANDON D'EMBAUCHE (retour promoteur) : « lorsqu'on clique
   * sur annuler, ça ne doit rien enregistrer » — purge INTÉGRALE du brouillon :
   * fiche personnel, contrat(s) non signé(s), pièces justificatives téléversées,
   * indemnités, candidature liée. Après l'appel, il ne reste AUCUNE trace de
   * l'embauche abandonnée (rien « en attente », rien dans les listes).
   *
   * Gardes :
   *   - refuse un staff déjà ACTIF / INACTIVE (embauche finalisée ou historique) ;
   *   - refuse si un contrat SIGNÉ existe (le contrat signé est immuable —
   *     une annulation passe par la procédure de débauche).
   */
  async abortOnboarding(staffId: string, tenantId: string) {
    const staff = await this.prisma.staff.findFirst({ where: { id: staffId, tenantId } });
    if (!staff) throw new NotFoundException('Personnel introuvable');

    if (['ACTIVE', 'INACTIVE', 'SUSPENDED'].includes(staff.status)) {
      throw new BadRequestException(
        `Ce personnel est « ${staff.status} » (embauche déjà finalisée ou historique) — ` +
        'l\u2019abandon ne concerne qu\u2019un processus d\u2019embauche en cours. ' +
        'Utilisez la procédure de débauche pour un personnel en poste.',
      );
    }

    // Contrat signé/actif → immuable : on refuse l'abandon (l'embauche est
    // déjà juridiquement conclue, il faut la dénoncer via la débauche).
    // ⭐ FIX 165 : le select référençait « documentNumber », champ ABSENT du
    //    modèle Contract (il n'existe que sur PayrollDocument/OnboardingDocument)
    //    → PrismaClientValidationError « Invalid prisma.contract.findFirst()
    //    invocation » sur CHAQUE abandon depuis le build 1.0.34. Le select ne
    //    sert qu'à tester l'existence : champs réels du modèle uniquement.
    const signedContract = await this.prisma.contract.findFirst({
      where: { staffId, tenantId, OR: [{ signedAt: { not: null } }, { status: 'ACTIVE' }] },
      select: { id: true, signedAt: true },
    });
    if (signedContract) {
      throw new BadRequestException(
        'Un contrat signé (ou déjà en vigueur) existe pour ce personnel — ' +
        'l\u2019embauche ne peut plus être abandonnée : utilisez la procédure de débauche.',
      );
    }

    // ── Purge (best-effort, chaque étape protégée) ──────────────────────────
    const purged: Record<string, number> = {};

    // 1. Candidature liée. ⭐ FIX 165 : le lien staff↔candidature vit désormais
    //    sur HrApplication.staffId (HrCandidate n'a PLUS de staffId depuis la
    //    reprise du recrutement) — l'ancien where { staffId } sur hrCandidate
    //    levait une PrismaClientValidationError silencieusement avalée par ce
    //    try/catch, laissant la candidature survivre en orphelin « ÉLIGIBLE »
    //    dans l'onglet Embauche après l'abandon. On remonte donc les
    //    applications liées au staff, et l'on supprime les candidats dont
    //    TOUTES les applications appartiennent à cette embauche (candidature
    //    pure du wizard) — leurs HrApplication cascaden avec eux. Un candidat
    //    public multi-offres garde son historique : seule son application
    //    liée est détachée (SetNull) au moment du DELETE staff.
    try {
      const linkedApps = await this.prisma.hrApplication.findMany({
        where: { staffId, tenantId },
        select: { id: true, candidateId: true },
      });
      let purgedCandidates = 0;
      if (linkedApps.length > 0) {
        const candidateIds = [...new Set(linkedApps.map((a) => a.candidateId).filter(Boolean))];
        const candidateRows = await this.prisma.hrCandidate.findMany({
          where: { id: { in: candidateIds } },
          select: { id: true, applications: { select: { id: true, staffId: true } } },
        });
        const pureCandidateIds = candidateRows
          .filter((c) => c.applications.length > 0 && c.applications.every((a) => a.staffId === staffId))
          .map((c) => c.id);
        if (pureCandidateIds.length > 0) {
          await this.prisma.hrCandidate.deleteMany({ where: { id: { in: pureCandidateIds } } });
          purgedCandidates = pureCandidateIds.length;
        }
      }
      purged.candidates = purgedCandidates;
    } catch (err: any) {
      this.logger.warn(`[abortOnboarding] purge candidature ignorée : ${err?.message}`);
    }

    // 2. Indemnités (StaffAllowance cascade avec le staff, mais on les compte
    //    pour le retour à l'utilisateur).
    try {
      purged.allowances = await this.prisma.staffAllowance.count({ where: { staffId, tenantId } });
    } catch { purged.allowances = 0; }

    // 3. Documents téléversés (cascade avec le staff — comptés pour le retour).
    try {
      purged.documents = await this.prisma.staffDocument.count({ where: { staffId, tenantId } });
    } catch { purged.documents = 0; }

    // 4. Contrats brouillons (cascade avec le staff — comptés pour le retour).
    try {
      purged.contracts = await this.prisma.contract.count({ where: { staffId, tenantId } });
    } catch { purged.contracts = 0; }

    // 4b. ⭐ 169 — Miroir pédagogique (teachers) : le pont RH→Pédagogie crée
    //     un Teacher par matricule DÈS le brouillon du wizard — sans cette
    //     purge, l'abandon laisse le fantôme listé dans Pédagogie >
    //     Enseignants / Affectations (cas réel CSPMON-P-26-00021 : dictée
    //     collée dans les champs nom, fiche purgée mais miroir survivant).
    try {
      purged.pedagogyTeachers = await this.purgePedagogyTeacherMirror(tenantId, staff.employeeNumber);
    } catch (err: any) {
      purged.pedagogyTeachers = 0;
      this.logger.warn(`[abortOnboarding] purge miroir pédagogie ignorée : ${err?.message}`);
    }

    // 5. Fiche personnel — suppression DURE : TOUT le reste (contrats,
    //    documents, indemnités, presences, paies éventuelles) cascade.
    await this.prisma.staff.delete({ where: { id: staffId } });

    this.logger.log(
      `🗑️ Embauche abandonnée et purgée (staff ${staffId}) : ` +
      `${purged.contracts ?? 0} contrat(s), ${purged.documents ?? 0} document(s), ` +
      `${purged.allowances ?? 0} indemnité(s), ${purged.candidates ?? 0} candidature(s), ` +
      `${purged.pedagogyTeachers ?? 0} miroir(s) pédagogique(s)`,
    );

    return {
      success: true,
      staffId,
      purged: {
        staff: 1,
        contracts: purged.contracts ?? 0,
        documents: purged.documents ?? 0,
        allowances: purged.allowances ?? 0,
        candidates: purged.candidates ?? 0,
        pedagogyTeachers: purged.pedagogyTeachers ?? 0,
      },
    };
  }

  /**
   * ⭐ 169 — Purge du miroir pédagogique (teachers) d'un staff abandonné.
   *
   * Le pont RH→Pédagogie (doCreateStaff) crée un Teacher par matricule
   * (employeeNumber) dès la création de la fiche — brouillon du wizard
   * d'embauche inclus. L'abandon DOIT purger ce miroir, sinon le personnel
   * reste listé comme enseignant dans Pédagogie > Enseignants / Affectations
   * (fantôme CSPMON-P-26-00021). FK Restrict purgées avant le Teacher.
   */
  private async purgePedagogyTeacherMirror(
    tenantId: string,
    employeeNumber: string | null | undefined,
  ): Promise<number> {
    if (!employeeNumber) return 0;
    let deleted = 0;
    const mirrors = await this.prisma.teacher.findMany({
      where: { tenantId, matricule: employeeNumber },
      select: { id: true },
    });
    for (const m of mirrors) {
      try {
        await this.prisma.multigradeAssignment.deleteMany({ where: { tenantId, teacherId: m.id } });
        await this.prisma.teacherMaterialAssignment.deleteMany({ where: { tenantId, teacherId: m.id } });
        await this.prisma.annualTeacherSupply.deleteMany({ where: { tenantId, teacherId: m.id } });
        await this.prisma.teacher.delete({ where: { id: m.id } });
        deleted++;
        this.logger.log(`🗑️ Miroir pédagogique Teacher ${m.id} purgé (matricule ${employeeNumber})`);
      } catch (err: any) {
        this.logger.warn(`Miroir pédagogique Teacher ${m.id} non purgé : ${err?.message}`);
      }
    }
    return deleted;
  }

  /**
   * Finalise le processus d'embauche d'un employé.
   *
   * 2 modes supportés (alignés sur le flux de recrutement public) :
   *
   *   - Mode présentiel (asyncSign=false, défaut) :
   *     Vérifie que le contrat est signé par les deux parties, active le staff
   *     (PENDING_HIRE → ACTIVE), avance HrApplication à EMBAUCHÉ, génère les
   *     matricules, crée les credentials (User + mdp) et envoie notifyHired.
   *     Utilisé quand l'employé signe en présence du recruteur pendant le wizard.
   *
   *   - Mode différé (asyncSign=true) :
   *     Vérifie que l'employeur a signé, génère un token de signature, envoie
   *     notifyHired avec le lien de signature au candidat. Le staff reste
   *     PENDING_HIRE et HrApplication reste ÉLIGIBLE jusqu'à ce que l'employé
   *     signe à distance via le lien. Lors de cette signature à distance,
   *     signContract(EMPLOYE) activera le staff, avancera HrApplication à
   *     EMBAUCHÉ et créera les credentials — exactement comme dans le flux
   *     de recrutement public.
   */
  async completeOnboarding(
    staffId: string,
    contractId: string,
    tenantId: string,
    options: { sendEmail?: boolean; asyncSign?: boolean } = {},
  ) {
    // Vérifier le personnel
    const staff = await this.prisma.staff.findFirst({ where: { id: staffId, tenantId } });
    if (!staff) throw new NotFoundException('Personnel introuvable');

    // Vérifier le contrat
    const contract = await this.prisma.contract.findFirst({
      where: { id: contractId, tenantId, staffId },
    });
    if (!contract) throw new NotFoundException('Contrat introuvable');

    const terms = (contract.terms as any) || {};

    // Vérifier que l'employeur a signé
    if (!terms.employerSignedAt) {
      throw new BadRequestException("L'employeur n'a pas encore signé le contrat. Veuillez compléter la signature de l'employeur avant de finaliser.");
    }

    const asyncSign = options.asyncSign === true;

    // ─── Mode différé : envoyer le contrat pour signature à distance ──────
    if (asyncSign) {
      // Le contrat doit encore être PENDING (l'employé n'a pas signé)
      if (contract.status === 'ACTIVE' && contract.signedAt) {
        // Déjà signé par l'employé → on tombe dans le cas présentiel, on continue
        // vers la finalisation classique ci-dessous.
        this.logger.log(
          `[completeOnboarding] asyncSign=true mais contrat déjà ACTIVE — fallback vers mode présentiel`,
        );
      } else {
        // Générer un token de signature pour l'employé
        let contractUrl: string | undefined;
        try {
          const tokenResult = await this.contractSignTokenService.generateToken(
            contract.id,
            tenantId,
          );
          contractUrl = tokenResult.signUrl;
          this.logger.log(
            `[completeOnboarding] asyncSign: token de signature généré pour contrat ${contract.id} — URL: ${contractUrl}`,
          );
        } catch (tokenErr: any) {
          this.logger.error(
            `[completeOnboarding] asyncSign: échec génération token pour contrat ${contract.id}: ${tokenErr.message}`,
          );
          throw new BadRequestException(
            `Impossible de générer le lien de signature : ${tokenErr.message}. Veuillez réessayer.`,
          );
        }

        // Générer les matricules si pas encore fait (utile pour les emails)
        if (!staff.globalMatricule || !staff.tenantMatricule) {
          try {
            const matriculeService = (this as any).matriculeService;
            if (matriculeService) {
              await matriculeService.generateMatricules(staffId, tenantId);
            }
          } catch (err: any) {
            this.logger.warn(`Matricule generation failed (non-blocking): ${err?.message}`);
          }
        }

        // Envoyer notifyHired avec le lien de signature (comme dans le flux public)
        if (options.sendEmail !== false) {
          try {
            const application = await this.prisma.hrApplication.findFirst({
              where: { staffId, tenantId },
              include: { candidate: true, job: true },
              orderBy: { createdAt: 'desc' },
              take: 1,
            });
            if (application?.candidateId && application?.jobId) {
              await this.notificationService.notifyHired({
                candidateId: application.candidateId,
                tenantId,
                jobId: application.jobId,
                contractType: contract.contractType,
                startDate: contract.startDate,
                salary: String(contract.baseSalary ?? ''),
                contractUrl,
              });
              this.logger.log(
                `[completeOnboarding] asyncSign: notifyHired email sent for staff ${staffId} with sign URL`,
              );
            } else {
              this.logger.warn(
                `[completeOnboarding] asyncSign: pas de HrApplication liée à staff ${staffId} — notifyHired non envoyé`,
              );
            }
          } catch (err: any) {
            this.logger.warn(
              `[completeOnboarding] asyncSign: notifyHired email failed (non-blocking): ${err?.message}`,
            );
          }
        }

        this.logger.log(
          `[completeOnboarding] asyncSign mode terminé — staff ${staffId} reste PENDING_HIRE, HrApplication reste ÉLIGIBLE, en attente de signature à distance par l'employé`,
        );

        return {
          success: true,
          staffId,
          contractId,
          staffStatus: staff.status, // reste PENDING_HIRE
          contractStatus: contract.status, // reste PENDING
          employerSignedAt: terms.employerSignedAt,
          employeeSignedAt: null, // pas encore signé
          pdfUrl: terms.pdfUrl || null,
          asyncSign: true,
          signUrl: contractUrl,
          message: 'Email de signature envoyé à l\'employé. Le contrat sera activé après sa signature à distance.',
        };
      }
    }

    // ─── Mode présentiel (par défaut) : vérifier signature employé + finaliser ──
    // Vérifier que l'employé a signé
    if (!contract.signedAt) {
      throw new BadRequestException("L'employé n'a pas encore signé le contrat. Veuillez compléter la signature de l'employé avant de finaliser, ou activez le mode 'signature à distance'.");
    }

    // S'assurer que le statut du personnel est ACTIVE
    if (staff.status !== 'ACTIVE') {
      await this.prisma.staff.update({
        where: { id: staffId },
        data: { status: 'ACTIVE' },
      });
      this.logger.log(`Staff ${staffId} status updated to ACTIVE during onboarding completion`);
    }

    // ⭐ Alignement du flux d'embauche directe avec le flux public :
    //    Avancer HrApplication.status de 'ÉLIGIBLE' à 'EMBAUCHÉ' si une
    //    application est liée à ce staff. Sans cela, le candidat reste
    //    éternellement dans "Éligibles en préparation" de l'onglet Embauche
    //    même si le staff est ACTIF et le contrat ACTIF.
    try {
      const application = await this.prisma.hrApplication.findFirst({
        where: { staffId, tenantId },
        orderBy: { createdAt: 'desc' },
        take: 1,
      });
      if (application && application.status === 'ÉLIGIBLE') {
        await this.prisma.hrApplication.update({
          where: { id: application.id },
          data: { status: 'EMBAUCHÉ' },
        });
        this.logger.log(
          `[completeOnboarding] HrApplication ${application.id} advanced to EMBAUCHÉ for staff ${staffId}`,
        );
      }
    } catch (err: any) {
      // Non bloquant — l'embauche directe sans HrApplication est possible
      this.logger.warn(
        `[completeOnboarding] Failed to update HrApplication status (non-blocking): ${err?.message}`,
      );
    }

    // Générer les matricules si pas encore fait
    if (!staff.globalMatricule || !staff.tenantMatricule) {
      try {
        const matriculeService = (this as any).matriculeService;
        if (matriculeService) {
          await matriculeService.generateMatricules(staffId, tenantId);
        }
      } catch (err: any) {
        this.logger.warn(`Matricule generation failed (non-blocking): ${err?.message}`);
      }
    }

    const result = {
      success: true,
      staffId,
      contractId,
      staffStatus: 'ACTIVE',
      contractStatus: contract.status,
      employerSignedAt: terms.employerSignedAt,
      employeeSignedAt: contract.signedAt,
      pdfUrl: terms.pdfUrl || null,
    };

    // Envoi email optionnel et création des credentials
    if (options.sendEmail && staff.email) {
      try {
        // Créer les credentials (inclut l'envoi d'email)
        const credResult = await this.credentialService.createCredentialsForStaff(staffId, tenantId);
        if (credResult?.created) {
          this.logger.log(`Credentials created during onboarding completion for staff ${staffId}`);
          (result as any).credentials = { userId: credResult.userId, username: credResult.username, role: credResult.role, emailSent: credResult.emailSent };
        } else if (credResult?.error) {
          this.logger.warn(`Credential creation during onboarding for staff ${staffId}: ${credResult.error}`);
        }
      } catch (err: any) {
        this.logger.warn(`Failed to create credentials during onboarding (non-blocking): ${err?.message}`);
      }

      // ⭐ Envoi de l'email "Vous êtes embauché(e)" pour aligner avec le flux public.
      //    Le contrat est déjà signé synchrone dans l'onboarding direct, donc on
      //    n'envoie pas d'URL de signature (le candidat a déjà le PDF).
      try {
        const application = await this.prisma.hrApplication.findFirst({
          where: { staffId, tenantId },
          include: { candidate: true, job: true },
          orderBy: { createdAt: 'desc' },
          take: 1,
        });
        if (application?.candidateId && application?.jobId) {
          await this.notificationService.notifyHired({
            candidateId: application.candidateId,
            tenantId,
            jobId: application.jobId,
            contractType: contract.contractType,
            startDate: contract.startDate,
            salary: String(contract.baseSalary ?? ''),
          });
          this.logger.log(`[completeOnboarding] notifyHired email sent for staff ${staffId}`);
        }
      } catch (err: any) {
        // Non bloquant
        this.logger.warn(
          `[completeOnboarding] notifyHired email failed (non-blocking): ${err?.message}`,
        );
      }
    } else if (!options.sendEmail) {
      // Même si sendEmail est false, créer les credentials sans envoyer d'email
      try {
        const credResult = await this.credentialService.createCredentialsForStaff(staffId, tenantId);
        if (credResult?.created) {
          this.logger.log(`Credentials created (without email) during onboarding for staff ${staffId}`);
          (result as any).credentials = { userId: credResult.userId, username: credResult.username, role: credResult.role };
        }
      } catch (err: any) {
        this.logger.warn(`Credential creation during onboarding failed (non-blocking): ${err?.message}`);
      }
    }

    return result;
  }

  // ─── Private helpers ────────────────────────────────────────────────────────

  /**
   * Récupère les missions et responsabilités du poste associé au staff.
   *
   * Le staff n'a pas de lien direct vers HrJob, mais on peut remonter via
   * HrApplication.staffId → HrApplication.jobId → HrJob.missions +
   * HrJob.responsibilities.
   *
   * Si le staff a été créé hors processus de recrutement (ex: saisie directe),
   * il n'y aura pas d'HrApplication → on fallback sur staff.qualifications
   * (ancien comportement), puis sur un message générique.
   *
   * @returns Une chaîne formatée avec les missions + responsabilités du poste
   */
  private async getJobResponsibilitiesForStaff(staffId: string): Promise<string> {
    try {
      // Chercher l'application qui a créé ce staff (la plus récente)
      const application = await this.prisma.hrApplication.findFirst({
        where: { staffId },
        include: {
          job: {
            select: {
              title: true,
              missions: true,
              responsibilities: true,
              description: true,
            },
          },
        },
        orderBy: { createdAt: 'desc' },
      });

      if (application?.job) {
        const job = application.job;
        const parts: string[] = [];

        // Missions principales (convertir le HTML en texte brut)
        if (job.missions?.trim()) {
          parts.push(this.htmlToPlainText(job.missions.trim()));
        }

        // Responsabilités (convertir le HTML en texte brut)
        if (job.responsibilities?.trim()) {
          parts.push(this.htmlToPlainText(job.responsibilities.trim()));
        }

        // Si ni missions ni responsabilités, fallback sur la description du poste
        if (parts.length === 0 && job.description?.trim()) {
          const desc = this.htmlToPlainText(job.description.trim());
          parts.push(desc.length > 500 ? desc.substring(0, 500) + '...' : desc);
        }

        if (parts.length > 0) {
          return parts.join(' — ');
        }
      }
    } catch (err: any) {
      this.logger.warn(`Failed to fetch job responsibilities for staff ${staffId}: ${err.message}`);
    }

    // Fallback : missions génériques
    return 'Les missions définies par la Direction de l\'établissement';
  }

  /**
   * Convertit du HTML en texte brut propre.
   *
   * Pourquoi : les missions et responsabilités stockées dans HrJob sont du
   * HTML (ex: <ul><li><p>Mission 1</p></li></ul>). Si on injecte ce HTML
   * tel quel dans {{jobResponsibilities}}, Handlebars l'échappe en
   * &lt;ul&gt;&lt;li&gt;... ce qui s'affiche comme texte brut dans le PDF.
   *
   * Cette méthode :
   *   1. Convertit <li> en "- " (puces)
   *   2. Convertit <br> en saut de ligne
   *   3. Convertit <p> en saut de ligne
   *   4. Supprime toutes les autres balises HTML
   *   5. Nettoie les espaces multiples et sauts de ligne excessifs
   */
  private htmlToPlainText(html: string): string {
    if (!html) return '';
    return html
      // Convertir <li> en puces
      .replace(/<li[^>]*>/gi, '\n- ')
      // Convertir <br> en saut de ligne
      .replace(/<br\s*\/?>/gi, '\n')
      // Convertir <p> en saut de ligne (fermeture uniquement, l'ouverture est gérée par <li>)
      .replace(/<\/p>/gi, '\n')
      .replace(/<p[^>]*>/gi, '')
      // Supprimer toutes les autres balises HTML
      .replace(/<[^>]+>/g, '')
      // Décoder les entités HTML courantes
      .replace(/&nbsp;/g, ' ')
      .replace(/&amp;/g, '&')
      .replace(/&lt;/g, '<')
      .replace(/&gt;/g, '>')
      .replace(/&quot;/g, '"')
      .replace(/&#39;/g, "'")
      // Nettoyer les espaces multiples
      .replace(/[ \t]+/g, ' ')
      // Nettoyer les sauts de ligne excessifs (max 2 consécutifs)
      .replace(/\n{3,}/g, '\n\n')
      // Trim chaque ligne
      .split('\n')
      .map(line => line.trim())
      .join('\n')
      .trim();
  }

  /**
   * Convertit une valeur Prisma Decimal (qui peut être string, number, ou
   * objet { $numberDecimal: "50000" }) en number JavaScript.
   */
  private toNumber(val: any): number {
    if (val == null) return 0;
    if (typeof val === 'number') return val;
    if (typeof val === 'string') return parseFloat(val) || 0;
    if (typeof val === 'object' && val.$numberDecimal) return parseFloat(val.$numberDecimal) || 0;
    if (typeof val === 'object' && val.toString) return parseFloat(val.toString()) || 0;
    return 0;
  }

  // ═════════════════════════════════════════════════════════════════════════
  // GÉNÉRATEUR « STATUT CONTRACTUEL » (RH Bénin — 3 statuts, 2 gabarits)
  //   SALARIE_DECLARE / SALARIE_NON_DECLARE → CONTRAT_TRAVAIL (bloc CNSS conditionnel)
  //   PRESTATAIRE_SERVICE                  → CONTRAT_PRESTATION (AIB, pas de CNSS)
  // Gabarits stockés dans contract_templates (contractType = CONTRAT_TRAVAIL |
  // CONTRAT_PRESTATION), jamais en dur dans ce composant (bootstrap-on-demand).
  // ═════════════════════════════════════════════════════════════════════════

  /** Récupère (et seed si absent) le template en base pour le statut du contrat. */
  private async getStatutTemplate(tenantId: string, statut: string): Promise<{ templateId: string | null; source: string }> {
    const templateType = statutToTemplateType(statut);
    let tmpl: any = await this.prisma.contractTemplate.findFirst({
      where: { tenantId, contractType: templateType, isActive: true },
      orderBy: { createdAt: 'desc' },
    }).catch(() => null);

    if (!tmpl) {
      // Bootstrap-on-demand : seed idempotent du gabarit par défaut pour ce tenant
      try {
        tmpl = await this.prisma.contractTemplate.create({
          data: {
            tenantId,
            name: templateType === TEMPLATE_TYPE_CONTRAT_TRAVAIL
              ? 'Contrat de travail (salariés — avec ou sans CNSS)'
              : 'Contrat de prestation de services (prestataires)',
            contractType: templateType,
            template: templateType === TEMPLATE_TYPE_CONTRAT_TRAVAIL
              ? CONTRAT_TRAVAIL_TEMPLATE
              : CONTRAT_PRESTATION_TEMPLATE,
            variables: (templateType === TEMPLATE_TYPE_CONTRAT_TRAVAIL
              ? CONTRAT_TRAVAIL_VARIABLES
              : CONTRAT_PRESTATION_VARIABLES) as any,
            isActive: true,
          },
        });
        this.logger.log(`Template ${templateType} seedé pour le tenant ${tenantId}`);
      } catch (err: any) {
        this.logger.warn(`Seed template ${templateType} échoué : ${err?.message}`);
      }
    } else if (
      templateType === TEMPLATE_TYPE_CONTRAT_TRAVAIL &&
      typeof tmpl.template === 'string' &&
      tmpl.template.trim() === CONTRAT_TRAVAIL_TEMPLATE_V1.trim()
    ) {
      // ⭐ Refonte CDC — mise à niveau V1 → V2 UNIQUEMENT si le gabarit en base
      //    est STRICTEMENT identique au gabarit V1 d'origine (jamais personnalisé) :
      //    clauses renouvellement/durée cumulée (art. 2) + indemnité de fin de
      //    contrat (art. 9). Un template personnalisé par l'école reste intact.
      try {
        await this.prisma.contractTemplate.update({
          where: { id: tmpl.id },
          data: {
            template: CONTRAT_TRAVAIL_TEMPLATE,
            variables: CONTRAT_TRAVAIL_VARIABLES as any,
          },
        });
        tmpl = { ...tmpl, template: CONTRAT_TRAVAIL_TEMPLATE, variables: CONTRAT_TRAVAIL_VARIABLES };
        this.logger.log(`Template CONTRAT_TRAVAIL migré V1 → V2 (clauses CDD CDC) pour le tenant ${tenantId}`);
      } catch (err: any) {
        this.logger.warn(`Migration template V1 → V2 échouée : ${err?.message}`);
      }
    } else if (
      templateType === TEMPLATE_TYPE_CONTRAT_TRAVAIL &&
      typeof tmpl.template === 'string' &&
      tmpl.template.trim() === CONTRAT_TRAVAIL_TEMPLATE_V2.trim()
    ) {
      // ⭐ 13/11/2026 — mise à niveau V2 → V3 (Article 5 : bloc indemnités du
      //    personnel — onglet « Indemnités » / workflow d'embauche), UNIQUEMENT
      //    si le gabarit en base est STRICTEMENT identique au V2 (jamais
      //    personnalisé). Un template personnalisé par l'école reste intact.
      try {
        await this.prisma.contractTemplate.update({
          where: { id: tmpl.id },
          data: {
            template: CONTRAT_TRAVAIL_TEMPLATE,
            variables: CONTRAT_TRAVAIL_VARIABLES as any,
          },
        });
        tmpl = { ...tmpl, template: CONTRAT_TRAVAIL_TEMPLATE, variables: CONTRAT_TRAVAIL_VARIABLES };
        this.logger.log(`Template CONTRAT_TRAVAIL migré V2 → V3 (bloc indemnités art. 5) pour le tenant ${tenantId}`);
      } catch (err: any) {
        this.logger.warn(`Migration template V2 → V3 échouée : ${err?.message}`);
      }
    }
    return {
      templateId: tmpl?.id ?? null,
      source: tmpl?.template
        || (templateType === TEMPLATE_TYPE_CONTRAT_TRAVAIL ? CONTRAT_TRAVAIL_TEMPLATE : CONTRAT_PRESTATION_TEMPLATE),
    };
  }

  /** Génère le HTML du contrat selon le statut contractuel (sans PDF). */
  private async generateStatutContractHtml(
    contract: any,
    tenantId: string,
  ): Promise<{ html: string; templateVars: Record<string, any> }> {
    const statut: string = contract.statutContractuel;
    const isPrestation = statut === 'PRESTATAIRE_SERVICE';

    // ⭐ CDC §7 — CONTRÔLE DE COHÉRENCE avant génération : il est techniquement
    //    IMPOSSIBLE de générer un template de contrat de travail salarié pour un
    //    profil prestataire, et inversement. La combinaison (statut × type) est
    //    validée AVANT tout rendu — quelle que soit la source des données.
    if (!isValidTypeForStatut(statut, contract.contractType)) {
      const allowed = typesDisponiblesPourStatut(statut).join(' / ');
      throw new BadRequestException(
        `Incohérence statut/template : le contrat « ${contract.contractType} » ne peut pas être généré pour un ` +
        `${statut === 'PRESTATAIRE_SERVICE' ? 'prestataire de services (gabarit attendu : contrat de prestation)' : 'salarié (gabarit attendu : contrat de travail)'}. ` +
        `Combinaison attendue pour ce statut : ${allowed}.`,
      );
    }

    const terms = (contract.terms as any) || {};
    const staff = contract.staff || {};
    const BLANK = '________________';

    // ── Identité école / employeur (SchoolSettings > IdentityProfile > School > Tenant) ──
    const schoolSettings: any = await this.prisma.schoolSettings.findFirst({ where: { tenantId } }).catch(() => null);
    const identityProfile: any = await this.prisma.tenantIdentityProfile.findFirst({
      where: { tenantId, isActive: true }, orderBy: { version: 'desc' },
    }).catch(() => null);
    let school: any = contract.tenant?.schools || null;
    if (!school) school = await this.prisma.school.findFirst({ where: { tenantId } }).catch(() => null);
    // Fiche R1 (module Impôts) : identité légale de l'employeur
    const financialHeader: any = await this.prisma.financialReportHeader.findFirst({
      where: { tenantId }, orderBy: { updatedAt: 'desc' },
    }).catch(() => null);
    const recruiter: any = await this.prisma.recruiterProfile.findFirst({ where: { tenantId } }).catch(() => null);

    // ⭐ Batch 212 — en-tête du pays de l'école tenante (DocumentHeaderService)
    const docHeader212 = await this.docHeader.getDocumentHeader(tenantId, 'PRIMARY').catch(() => null);

    const schoolName = schoolSettings?.schoolName || identityProfile?.schoolName || school?.name || contract.tenant?.name || "L'École";
    const schoolAddress = schoolSettings?.address || identityProfile?.address || school?.address || BLANK;
    const schoolCity = schoolSettings?.city || identityProfile?.city || '';
    const rawSchoolCountry = schoolSettings?.country || identityProfile?.country || '';
    const schoolCountry = (rawSchoolCountry && rawSchoolCountry.length === 2)
      ? (contract.tenant?.country?.name || rawSchoolCountry)
      // ⭐ Batch 212 — repli pays via DocumentHeaderService (plus de « Bénin » en dur)
      : (rawSchoolCountry || contract.tenant?.country?.name || docHeader212?.countryName || 'Bénin');
    const schoolPhone = schoolSettings?.phone || identityProfile?.phonePrimary || school?.primaryPhone || '';
    const schoolEmail = schoolSettings?.email || identityProfile?.email || school?.primaryEmail || '';
    const directorName = recruiter?.fullName || school?.directorPrimary || 'Le Directeur';
    const directorQualite = recruiter?.functionLabel || 'Directeur(trice)';

    let schoolLogoUrl = '';
    const rawLogo = schoolSettings?.logoUrl || identityProfile?.logoUrl || school?.logo || '';
    const logoStr = typeof rawLogo === 'string' ? rawLogo : (rawLogo as any)?.url || '';
    if (logoStr) {
      try { schoolLogoUrl = await this.storageService.resolveFileUrl(logoStr); } catch { schoolLogoUrl = logoStr; }
    }

    // ── Barème fiscal en vigueur (payroll_fiscal_rates — jamais en dur) ──
    const rates = await this.payrollEngine.getFiscalRates();
    const categoryRule = this.payrollEngine.getCategoryRule(rates, staff.roleType);

    // ── Paramétrage RH de l'école (hr_contract_settings — CDC §9) : seuil durée
    //    cumulée CDD + taux de l'indemnité de fin de contrat, JAMAIS en dur ──
    let hrSettings: any = null;
    try {
      hrSettings = await this.prisma.hrContractSettings.findUnique({ where: { tenantId } });
    } catch { hrSettings = null; }
    const cddDureeMaxMois = Number(hrSettings?.cddDureeMaxMois) > 0 ? Number(hrSettings.cddDureeMaxMois) : 24;
    const indemniteFinContratPct = hrSettings?.indemniteFinContratPct != null ? Number(hrSettings.indemniteFinContratPct) : 6;

    // ── Chaîne CDD du personnel (§4.3) : compteur + durée cumulée, CHAMPS
    //    CALCULÉS depuis les contrats du personnel (jamais saisis) ──
    let cddChain: { renouvellements: number; dureeCumuleeMois: number; dateInitial: Date | null } = {
      renouvellements: Number(contract.cddRenouvellements) || 0,
      dureeCumuleeMois: 0,
      dateInitial: null,
    };
    if (!isPrestation && contract.contractType === 'CDD') {
      try {
        const siblings = await this.prisma.contract.findMany({
          where: {
            staffId: contract.staffId,
            tenantId,
            contractType: 'CDD',
            status: { not: 'DELETED' },
          },
          orderBy: { startDate: 'asc' },
        });
        const chains = computeCddChains(siblings as unknown as CddLikeContract[]);
        const ownChain = chains.find((ch) => ch.chainId && ch.chainId === (contract.cddChainId || contract.id));
        const chain = ownChain || activeCddChain(siblings as unknown as CddLikeContract[]);
        if (chain) {
          const chainContracts = siblings.filter(
            (c: any) => (c.cddChainId || c.id) === (contract.cddChainId || contract.id),
          );
          cddChain = {
            renouvellements: Math.max(Number(contract.cddRenouvellements) || 0, chain.renouvellements),
            dureeCumuleeMois: chain.dureeCumuleeMois,
            dateInitial: chainContracts[0]?.startDate ? new Date(chainContracts[0].startDate) : null,
          };
        }
      } catch { /* chaîne indisponible → valeurs du contrat seul */ }
    }

    // ── Filigrane : ACRONYME DE L'ÉCOLE (CDC §7 NB — jamais « Academia Helm ») ──
    const watermarkText = deriveWatermarkText(
      schoolSettings?.abbreviation || identityProfile?.schoolAcronym || school?.abbreviation,
      schoolName,
    );

    // ── Template en base ──
    const { source: templateSource } = await this.getStatutTemplate(tenantId, statut);

    // ── QR code de vérification ──
    const verificationUrl = `${process.env.APP_URL || 'https://academia-helm.app'}/verify/contract/${contract.id}`;
    let qrCodeDataUrl = '';
    if (this.qrcode) {
      try {
        qrCodeDataUrl = await this.qrcode.toDataURL(verificationUrl, {
          width: 100, margin: 1, color: { dark: '#1A2BA6', light: '#ffffff' },
        });
      } catch (e) { this.logger.warn('QR Code generation failed', e); }
    }

    // ── Formatage ──
    const fmtDate = (d: any) => d
      ? new Date(d).toLocaleDateString('fr-FR', { day: '2-digit', month: 'long', year: 'numeric' })
      : BLANK;
    const fmtMoney = (n: any) => (n == null ? '0' : Number(n).toLocaleString('fr-FR'));
    const isCDI = contract.contractType === 'CDI';
    const paymentModeLabel: Record<string, string> = {
      BANK: 'virement bancaire', CASH: 'espèces', MOBILE_MONEY: 'Mobile Money',
    };

    // ── Identité employeur (fiche R1 en priorité, sinon à compléter) ──
    const employeur = {
      raison_sociale: financialHeader?.denominationSociale || schoolName,
      forme_juridique: financialHeader?.formeJuridique || terms.employer?.formeJuridique || BLANK,
      capital: financialHeader?.capitalSocial || terms.employer?.capital || BLANK,
      rccm: financialHeader?.numeroRC || terms.employer?.rccm || BLANK,
      ifu: financialHeader?.numeroIF || terms.employer?.ifu || BLANK,
      adresse: schoolAddress + (schoolCity ? `, ${schoolCity}` : '') + (schoolCountry ? `, ${schoolCountry}` : ''),
      representant_nom: terms.employerSignerName || directorName,
      representant_qualite: terms.employer?.representantQualite || directorQualite,
    };

    // ── Identité salarié / prestataire ──
    const personne = {
      civilite: staff.gender === 'FEMALE' ? 'Madame' : 'Monsieur',
      nom: staff.lastName || BLANK,
      prenoms: staff.firstName || BLANK,
      date_naissance: fmtDate(staff.birthDate || staff.dateOfBirth),
      lieu_naissance: terms.personne?.lieuNaissance || BLANK,
      nationalite: staff.nationality || 'béninoise',
      type_piece: staff.nationalId ? 'CNI / Passeport' : BLANK,
      numero_piece: staff.nationalId || BLANK,
      adresse: staff.address || BLANK,
    };

    const cnssNumber = staff.employeeCNSS?.cnssNumber || staff.cnssNumber || BLANK;
    const ifuNumber = staff.ifuNumber || '';

    // ── Règles de catégorie (essai / préavis) depuis payroll_fiscal_rates ──
    const periodeEssai = categoryRule?.essai || 'un (1) mois';
    const periodeEssaiRenouv = categoryRule?.renouvellement || 'une (1) fois';
    const dureePreavis = categoryRule?.preavis || 'un (1) mois';

    const signatureDate = contract.signedAt || terms.employerSignedAt || new Date();
    const lieuSignature = schoolCity || schoolCountry || BLANK;

    // ── ⭐ 13/11/2026 — Indemnités actives du personnel (onglet « Indemnités »
    //    / workflow d'embauche) : reprises ligne par ligne dans l'Article 5 du
    //    contrat (bloc {{#if_indemnites}}), avec leur montant et le total ──
    let staffAllowanceRows: any[] = [];
    try {
      staffAllowanceRows = await this.prisma.staffAllowance.findMany({
        where: { staffId: contract.staffId, tenantId, status: 'ACTIVE' },
        include: { allowanceType: true },
        orderBy: { effectiveDate: 'asc' },
      });
    } catch (e: any) {
      this.logger.warn(`Indemnités du personnel indisponibles : ${e?.message}`);
    }
    const indemniteLines = staffAllowanceRows.map((a: any) => {
      const label = a.allowanceType?.name || 'Indemnité';
      return `- ${label} : ${fmtMoney(a.amount)} FCFA`;
    });
    const totalIndemnites = staffAllowanceRows.reduce(
      (sum: number, a: any) => sum + Number(a.amount || 0), 0,
    );

    // ── Variables selon le gabarit ──
    let templateVars: Record<string, any>;
    if (isPrestation) {
      const p = (terms.prestation as any) || {};
      const tauxAib = ifuNumber ? (rates?.aibAvecIfu ?? 5) : (rates?.aibSansIfu ?? 5);
      templateVars = {
        // Client = école
        // ⭐ Batch 212 — République du pays de l'école tenante
        republique: docHeader212?.republicLabel,
        client_raison_sociale: employeur.raison_sociale,
        client_forme_juridique: employeur.forme_juridique,
        client_ifu: employeur.ifu,
        client_adresse: employeur.adresse,
        client_representant_nom: employeur.representant_nom,
        client_representant_qualite: employeur.representant_qualite,
        // Prestataire
        prestataire_civilite: personne.civilite,
        prestataire_nom: personne.nom,
        prestataire_prenoms: personne.prenoms,
        prestataire_adresse: personne.adresse,
        prestataire_type_piece: personne.type_piece,
        prestataire_numero_piece: personne.numero_piece,
        if_prestataire_ifu: !!ifuNumber,
        prestataire_ifu: ifuNumber || BLANK,
        // Prestation
        description_prestation: p.description || staff.position || 'Prestation de services (à préciser)',
        calendrier_interventions: p.calendrier || 'selon un calendrier arrêté d\u2019un commun accord entre les parties',
        date_debut: fmtDate(contract.startDate),
        date_fin: fmtDate(contract.endDate),
        if_renouvelable: p.renouvelable === true,
        if_forfait: contract.prestationPaymentMode !== 'HORAIRE',
        if_horaire: contract.prestationPaymentMode === 'HORAIRE',
        montant_forfait: fmtMoney(contract.prestationAmount ?? contract.baseSalary),
        taux_horaire: fmtMoney(contract.prestationAmount),
        periodicite_paiement: p.periodicite || 'mensuellement',
        // Régime fiscal — taux AIB TOUJOURS calculé depuis payroll_fiscal_rates
        taux_aib: tauxAib,
        if_confidentialite: p.confidentialite !== false,
        if_propriete_contenus: p.proprieteContenus !== false,
        delai_mise_en_demeure: p.delaiMiseEnDemeure || 'quinze (15) jours',
        juridiction_competente: p.juridiction || schoolCity || 'Cotonou',
        lieu_signature: lieuSignature,
        nombre_exemplaires: 'deux (2)',
        date_signature: fmtDate(signatureDate),
      };
    } else {
      // Salarié (déclaré ou non déclaré) — durée CDD/CDI sur le contrat
      let cddDuree = BLANK;
      if (!isCDI && contract.startDate && contract.endDate) {
        const months = Math.max(1, Math.round(
          (new Date(contract.endDate).getTime() - new Date(contract.startDate).getTime()) / (1000 * 60 * 60 * 24 * 30.44),
        ));
        cddDuree = `${months} mois`;
      }
      const cddMotifDefault: Record<string, string> = {
        VACATAIRE: 'remplacement / enseignement en vacation',
        STAGE: 'stage académique',
        CDD: 'surcroît d\u2019activité',
      };
      // ⭐ CDC §4.3 — vars chaîne CDD (champs calculés) + taux paramétrables
      const cddRenouvellements = cddChain.renouvellements || 0;
      const cddDureeCumulee = cddChain.dureeCumuleeMois
        ? `${Math.round(cddChain.dureeCumuleeMois)} mois`
        : (cddDuree !== BLANK ? cddDuree : BLANK);
      const cddDateInitial = cddChain.dateInitial ? fmtDate(cddChain.dateInitial) : fmtDate(contract.startDate);
      const essaiMois = contract.periodeEssaiMois != null ? `${contract.periodeEssaiMois} mois` : periodeEssai;
      templateVars = {
        // Employeur
        // ⭐ Batch 212 — République du pays de l'école tenante
        republique: docHeader212?.republicLabel,
        employeur_raison_sociale: employeur.raison_sociale,
        employeur_forme_juridique: employeur.forme_juridique,
        employeur_capital: employeur.capital,
        employeur_rccm: employeur.rccm,
        employeur_ifu: employeur.ifu,
        employeur_adresse: employeur.adresse,
        employeur_representant_nom: employeur.representant_nom,
        employeur_representant_qualite: employeur.representant_qualite,
        // Salarié
        salarie_civilite: personne.civilite,
        salarie_nom: personne.nom,
        salarie_prenoms: personne.prenoms,
        salarie_date_naissance: personne.date_naissance,
        salarie_lieu_naissance: personne.lieu_naissance,
        salarie_nationalite: personne.nationalite,
        salarie_type_piece: personne.type_piece,
        salarie_numero_piece: personne.numero_piece,
        salarie_adresse: personne.adresse,
        // Poste
        poste_intitule: staff.position || BLANK,
        poste_categorie: CATEGORY_LABELS[categoryKeyFromRoleType(staff.roleType)] || 'Ouvriers et employés',
        poste_echelon: terms.poste?.echelon || BLANK,
        lieu_affectation: schoolAddress || schoolCity || 'l\u2019établissement',
        // Durée
        type_contrat_libelle: isCDI ? 'à Durée Indéterminée (CDI)' : 'à Durée Déterminée (CDD)',
        if_cdi: isCDI,
        if_cdd: !isCDI,
        cdd_duree: cddDuree,
        cdd_motif: terms.cddMotif || contract.cddMotif || cddMotifDefault[contract.contractType] || 'surcroît d\u2019activité',
        // ⭐ CDC §4.3 — chaîne de renouvellements (champs calculés automatiquement)
        if_cdd_renouvele: !isCDI && cddRenouvellements > 0,
        cdd_renouvellements: String(cddRenouvellements),
        cdd_date_initial: cddDateInitial,
        cdd_duree_cumulee: cddDureeCumulee,
        cdd_duree_max: `${cddDureeMaxMois} mois (renouvellement compris)`,
        indemnite_fin_contrat_pct: indemniteFinContratPct,
        date_debut: fmtDate(contract.startDate),
        date_fin: fmtDate(contract.endDate),
        // Essai / préavis — dérivés de payroll_fiscal_rates.categoryRules
        // (période d'essai CDI : valeur saisie à l'étape 4 §4.3 si fournie)
        periode_essai_duree: isCDI ? essaiMois : periodeEssai,
        periode_essai_renouvelable: periodeEssaiRenouv,
        duree_preavis: dureePreavis,
        // Travail
        duree_hebdomadaire: String(terms.weeklyHours || 40),
        repartition_horaires: terms.workSchedule || 'du lundi au vendredi, selon les horaires affichés par la Direction',
        // Rémunération
        salaire_brut: fmtMoney(contract.baseSalary),
        periodicite_paiement: 'mensuellement',
        mode_paiement: paymentModeLabel[contract.paymentMode] || contract.paymentMode || 'virement bancaire',
        if_primes: !!terms.primes,
        liste_primes: terms.primes || '',
        // ⭐ Indemnités actives (onglet « Indemnités » / workflow d'embauche) —
        //    reprises dans l'Article 5 du contrat et sur la fiche de paie
        if_indemnites: indemniteLines.length > 0,
        liste_indemnites: indemniteLines.join('\n'),
        total_indemnites: fmtMoney(totalIndemnites),
        // Protection sociale — if_cnss_declare DÉRIVÉ strictement du statut, jamais saisi
        if_cnss_declare: statut === 'SALARIE_DECLARE',
        cnss_numero: cnssNumber,
        // Congés
        jours_conges_par_mois: terms.joursCongesParMois || '1,5',
        // Divers
        nombre_exemplaires: 'deux (2)',
        lieu_signature: lieuSignature,
        date_signature: fmtDate(signatureDate),
      };
    }

    // ── Rendu (syntaxe maison {{#if_x}} → blocs Handlebars) ──
    // ⭐ Batch 212 — les gabarits historiques en base gardent « République du
    //    Bénin » en dur : remplacé par la variable {{republique}} du pays.
    const bodyText = renderStatutTemplate(
      this.applyBatch212Republique(templateSource, docHeader212?.republicLabel),
      templateVars,
    );

    // ── Shell HTML professionnel (en-tête école, filigrane, signatures, QR) ──
    const html = this.buildStatutDocumentHtml({
      bodyText,
      schoolName,
      ministry: null,
      schoolLogoUrl,
      watermarkText,
      schoolAddress,
      schoolCity,
      schoolCountry,
      schoolPhone,
      schoolEmail,
      contractReference:
        staff.tenantMatricule || staff.globalMatricule || staff.employeeNumber || contract.id,
      statutLabel: STATUT_CONTRACTUEL_LABELS[statut] || statut,
      documentPaieLabel: DOCUMENT_PAIE_LABELS[contract.documentPaieType || (isPrestation ? 'ETAT_DE_PAIEMENT' : 'FICHE_DE_PAIE')] || '',
      isPrestation,
      employerLabel: isPrestation ? 'Pour le Client' : 'Pour l\u2019Employeur',
      employeeLabel: isPrestation ? 'Le Prestataire' : 'Le Salarié',
      employerSignerName: terms.employerSignerName || employeur.representant_nom,
      employerSignatureData: terms.employerSignatureData || null,
      employerSignedAt: terms.employerSignedAt ? fmtDate(terms.employerSignedAt) : null,
      employeeSignerName: contract.signedBy || `${staff.firstName || ''} ${staff.lastName || ''}`.trim(),
      employeeSignatureData: terms.signatureData || null,
      employeeSignedAt: contract.signedAt ? fmtDate(contract.signedAt) : null,
      qrCodeDataUrl,
      verificationUrl,
    });

    return { html, templateVars };
  }

  /** Génère le PDF du contrat « statut contractuel » + hash d'intégrité. */
  private async generateStatutContractPdf(
    contract: any,
    tenantId: string,
  ): Promise<{ pdfBuffer: Buffer; pdfUrl: string; contract: any }> {
    const { html } = await this.generateStatutContractHtml(contract, tenantId);

    let pdfBuffer: Buffer;
    try {
      pdfBuffer = await this.renderPdf(html);
    } catch (renderError: any) {
      this.logger.error('PDF rendering failed (statut)', renderError?.message || renderError);
      throw new BadRequestException(
        `Impossible de générer le PDF du contrat. Détail : ${renderError?.message || 'Erreur inconnue'}`,
      );
    }

    const pdfUrl = await this.savePdf(tenantId, contract.id, pdfBuffer);
    // Hash SHA-256 du PDF : prouve qu'aucune modification n'a eu lieu après signature
    const contentHash = crypto.createHash('sha256').update(pdfBuffer).digest('hex');

    await this.prisma.contract.update({
      where: { id: contract.id },
      data: {
        terms: {
          ...((contract.terms as any) || {}),
          pdfUrl,
          pdfGeneratedAt: new Date().toISOString(),
          contentHash,
          generator: 'STATUT_V1',
        },
      },
    });

    this.logger.log(
      `Contrat PDF (statut ${contract.statutContractuel}) généré : ${pdfUrl} — hash ${contentHash.slice(0, 12)}…`,
    );
    const updated = await this.prisma.contract.findFirst({ where: { id: contract.id, tenantId } });
    return { pdfBuffer, pdfUrl, contract: updated || contract };
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // CONVENTION DE STAGE (CDC §6) — flux séparé, MÊME moteur de documents
  // (template juridique DISTINCT : Décret n°2018-196, pas un contrat de travail)
  // ═══════════════════════════════════════════════════════════════════════════

  /**
   * Génère la convention de stage : gabarit CONVENTION_STAGE (seedé dans
   * contract_templates par tenant), rendu du texte, shell commun (en-tête
   * école, filigrane ACRONYME, signatures, QR), PDF Puppeteer + SHA-256.
   * Un stagiaire n'est pas un salarié : aucune génération de fiche de paie,
   * le flux ne touche jamais le moteur de paie.
   */
  async generateInternshipConvention(internshipId: string, tenantId: string): Promise<{
    pdfBuffer: Buffer;
    conventionUrl: string;
    contentHash: string;
    internship: any;
  }> {
    const internship: any = await this.prisma.hrInternship.findFirst({
      where: { id: internshipId, tenantId },
      include: { tuteur: { select: { firstName: true, lastName: true, position: true } } },
    });
    if (!internship) throw new NotFoundException(`Stage ${internshipId} introuvable`);
    if (internship.status === 'DRAFT') {
      throw new BadRequestException(
        'Validez le stage (assurance accident du travail obligatoire — Décret n°2018-196) avant de générer la convention.',
      );
    }

    // ── Identité école (même chaîne de repli que les contrats) ──
    const schoolSettings: any = await this.prisma.schoolSettings.findFirst({ where: { tenantId } }).catch(() => null);
    const identityProfile: any = await this.prisma.tenantIdentityProfile.findFirst({
      where: { tenantId, isActive: true }, orderBy: { version: 'desc' },
    }).catch(() => null);
    let school: any = await this.prisma.school.findFirst({ where: { tenantId } }).catch(() => null);
    const recruiter: any = await this.prisma.recruiterProfile.findFirst({ where: { tenantId } }).catch(() => null);

    // ⭐ Batch 212 — en-tête du pays de l'école tenante (DocumentHeaderService)
    const docHeader212 = await this.docHeader.getDocumentHeader(tenantId, 'PRIMARY').catch(() => null);

    const schoolName = schoolSettings?.schoolName || identityProfile?.schoolName || school?.name || "L'École";
    const schoolAddress = schoolSettings?.address || identityProfile?.address || school?.address || '________________';
    const schoolCity = schoolSettings?.city || identityProfile?.city || '';
    const rawSchoolCountry = schoolSettings?.country || identityProfile?.country || '';
    // ⭐ Batch 212 — repli pays via DocumentHeaderService (plus de « Bénin » en dur)
    const schoolCountry = (rawSchoolCountry && rawSchoolCountry.length === 2)
      ? (rawSchoolCountry || docHeader212?.countryName || 'Bénin')
      : (rawSchoolCountry || docHeader212?.countryName || 'Bénin');
    const schoolPhone = schoolSettings?.phone || identityProfile?.phonePrimary || school?.primaryPhone || '';
    const schoolEmail = schoolSettings?.email || identityProfile?.email || school?.primaryEmail || '';
    const directorName = recruiter?.fullName || school?.directorPrimary || 'Le Directeur';
    const directorQualite = recruiter?.functionLabel || 'Directeur(trice)';

    let schoolLogoUrl = '';
    const rawLogo = schoolSettings?.logoUrl || identityProfile?.logoUrl || school?.logo || '';
    const logoStr = typeof rawLogo === 'string' ? rawLogo : (rawLogo as any)?.url || '';
    if (logoStr) {
      try { schoolLogoUrl = await this.storageService.resolveFileUrl(logoStr); } catch { schoolLogoUrl = logoStr; }
    }

    // ── Filigrane : ACRONYME de l'école (CDC — jamais « Academia Helm ») ──
    const watermarkText = deriveWatermarkText(
      schoolSettings?.abbreviation || identityProfile?.schoolAcronym || school?.abbreviation,
      schoolName,
    );

    // ── Gabarit CONVENTION_STAGE en base (bootstrap-on-demand) ──
    const { source: templateSource } = await this.getConventionStageTemplate(tenantId);

    // ── QR de vérification ──
    const verificationUrl = `${process.env.APP_URL || 'https://academia-helm.app'}/verify/internship/${internship.id}`;
    let qrCodeDataUrl = '';
    if (this.qrcode) {
      try {
        qrCodeDataUrl = await this.qrcode.toDataURL(verificationUrl, {
          width: 100, margin: 1, color: { dark: '#1A2BA6', light: '#ffffff' },
        });
      } catch { /* QR indisponible */ }
    }

    const fmtDate = (d: any) => d
      ? new Date(d).toLocaleDateString('fr-FR', { day: '2-digit', month: 'long', year: 'numeric' })
      : '________________';
    const fmtMoney = (n: any) => (n == null ? '0' : Number(n).toLocaleString('fr-FR'));
    const BLANK = '________________';

    // Durée du stage en libellé lisible (mois)
    const mois = Math.max(
      1,
      Math.round((new Date(internship.endDate).getTime() - new Date(internship.startDate).getTime()) / (1000 * 60 * 60 * 24 * 30.44)),
    );
    const stageDuree = `${mois} mois`;

    const tuteurNom = internship.tuteurNom
      || (internship.tuteur ? `${internship.tuteur.firstName} ${internship.tuteur.lastName}` : '');

    const templateVars: Record<string, any> = {
      // ⭐ Batch 212 — République du pays de l'école tenante
      republique: docHeader212?.republicLabel,
      etablissement_accueil: schoolName,
      etablissement_adresse: schoolAddress + (schoolCity ? `, ${schoolCity}` : '') + (schoolCountry ? `, ${schoolCountry}` : ''),
      representant_nom: directorName,
      representant_qualite: directorQualite,
      stagiaire_civilite: 'Le/La stagiaire',
      stagiaire_nom: internship.lastName || BLANK,
      stagiaire_prenoms: internship.firstName || BLANK,
      stagiaire_date_naissance: internship.birthDate ? fmtDate(internship.birthDate) : BLANK,
      stagiaire_nationalite: 'béninoise',
      stagiaire_type_piece: internship.nationalId ? 'CNI / Passeport' : BLANK,
      stagiaire_numero_piece: internship.nationalId || BLANK,
      stagiaire_adresse: BLANK,
      stagiaire_telephone: internship.phone || BLANK,
      stagiaire_email: internship.email || BLANK,
      if_etablissement_origine: !!internship.etablissementOrigine,
      etablissement_origine: internship.etablissementOrigine || BLANK,
      type_stage: internship.typeStage || 'stage professionnel',
      stage_duree: stageDuree,
      date_debut: fmtDate(internship.startDate),
      date_fin: fmtDate(internship.endDate),
      mission: internship.position || 'mission de stage définie par la convention pédagogique',
      if_gratification: internship.gratificationAmount != null && Number(internship.gratificationAmount) > 0,
      gratification_montant: fmtMoney(internship.gratificationAmount),
      periodicite_gratification: internship.gratificationPeriodicite || 'mensuellement',
      assurance_compagnie: internship.assuranceCompagnie || 'la compagnie d\u2019assurance déclarée par l\u2019établissement',
      assurance_police: internship.assurancePoliceRef || BLANK,
      if_tuteur: !!tuteurNom,
      tuteur_nom: tuteurNom || BLANK,
      nombre_exemplaires: 'trois (3)',
      lieu_signature: schoolCity || schoolCountry || BLANK,
      date_signature: fmtDate(new Date()),
    };

    // ⭐ Batch 212 — le gabarit historique en base garde « République du
    //    Bénin » en dur : remplacé par la variable {{republique}} du pays.
    const bodyText = renderStatutTemplate(
      this.applyBatch212Republique(templateSource, docHeader212?.republicLabel),
      templateVars,
    );

    const html = this.buildStatutDocumentHtml({
      bodyText,
      schoolName,
      ministry: null,
      schoolLogoUrl,
      watermarkText,
      schoolAddress,
      schoolCity,
      schoolCountry,
      schoolPhone,
      schoolEmail,
      contractReference: `STG-${internship.id.slice(0, 8).toUpperCase()}`,
      statutLabel: 'Convention de stage (Décret n°2018-196)',
      documentPaieLabel: 'Sans document de paie — gratification',
      isPrestation: false,
      employerLabel: 'Pour l\u2019Établissement d\u2019accueil',
      employeeLabel: 'Le/La Stagiaire',
      employerSignerName: directorName,
      employerSignatureData: null,
      employerSignedAt: null,
      employeeSignerName: `${internship.firstName || ''} ${internship.lastName || ''}`.trim(),
      employeeSignatureData: null,
      employeeSignedAt: null,
      qrCodeDataUrl,
      verificationUrl,
      documentTitle: 'CONVENTION DE STAGE PROFESSIONNEL',
    });

    let pdfBuffer: Buffer;
    try {
      pdfBuffer = await this.renderPdf(html);
    } catch (renderError: any) {
      throw new BadRequestException(
        `Impossible de générer le PDF de la convention. Détail : ${renderError?.message || 'Erreur inconnue'}`,
      );
    }

    const conventionUrl = await this.savePdf(tenantId, internship.id, pdfBuffer);
    const contentHash = crypto.createHash('sha256').update(pdfBuffer).digest('hex');

    const updated = await this.prisma.hrInternship.update({
      where: { id: internship.id },
      data: {
        terms: {
          ...((internship.terms as any) || {}),
          conventionUrl,
          conventionHash: contentHash,
          conventionGeneratedAt: new Date().toISOString(),
          generator: 'CONVENTION_STAGE_V1',
        },
      },
    });

    this.logger.log(
      `Convention de stage générée : ${conventionUrl} — hash ${contentHash.slice(0, 12)}…`,
    );
    return { pdfBuffer, conventionUrl, contentHash, internship: updated };
  }

  /** Récupère (seed si absent) le gabarit CONVENTION_STAGE pour le tenant. */
  private async getConventionStageTemplate(tenantId: string): Promise<{ templateId: string | null; source: string }> {
    let tmpl: any = await this.prisma.contractTemplate.findFirst({
      where: { tenantId, contractType: TEMPLATE_TYPE_CONVENTION_STAGE, isActive: true },
      orderBy: { createdAt: 'desc' },
    }).catch(() => null);

    if (!tmpl) {
      try {
        tmpl = await this.prisma.contractTemplate.create({
          data: {
            tenantId,
            name: 'Convention de stage professionnel (Décret n°2018-196)',
            contractType: TEMPLATE_TYPE_CONVENTION_STAGE,
            template: CONVENTION_STAGE_TEMPLATE,
            variables: CONVENTION_STAGE_VARIABLES as any,
            isActive: true,
          },
        });
        this.logger.log(`Template CONVENTION_STAGE seedé pour le tenant ${tenantId}`);
      } catch (err: any) {
        this.logger.warn(`Seed CONVENTION_STAGE échoué : ${err?.message}`);
      }
    }
    return { templateId: tmpl?.id ?? null, source: tmpl?.template || CONVENTION_STAGE_TEMPLATE };
  }

  /** Téléchargement du PDF de convention TEL QUE GÉNÉRÉ + contrôle SHA-256. */
  async downloadConventionFile(
    conventionUrl: string,
    expectedHash: string,
    internshipId: string,
    tenantId: string,
  ): Promise<Buffer> {
    let buffer: Buffer | null = null;
    try {
      buffer = await this.storageService.downloadFile(conventionUrl);
    } catch {
      buffer = null;
    }
    if (!buffer) {
      // Repli local /uploads (même logique que les contrats)
      try {
        const localPath = path.join(process.cwd(), 'uploads', conventionUrl.replace(/^\/+/, ''));
        if (fs.existsSync(localPath)) buffer = fs.readFileSync(localPath);
      } catch { buffer = null; }
    }
    if (!buffer) throw new NotFoundException(`Convention du stage ${internshipId} introuvable (fichier archivé)`);

    const actualHash = crypto.createHash('sha256').update(buffer).digest('hex');
    if (expectedHash && actualHash !== expectedHash) {
      throw new BadRequestException(
        'Empreinte SHA-256 du fichier de convention non conforme — le document a pu être altéré. Contactez l\u2019administrateur.',
      );
    }
    return buffer;
  }

  /** Shell HTML du contrat statutaire (même langage visuel que les autres documents). */
  private buildStatutDocumentHtml(o: {
    bodyText: string;
    schoolName: string; ministry?: string | null; schoolLogoUrl: string;
    /** Filigrane = ACRONYME de l'école (CDC — jamais « Academia Helm ») */
    watermarkText: string;
    schoolAddress: string; schoolCity: string; schoolCountry: string;
    schoolPhone: string; schoolEmail: string;
    contractReference: string; statutLabel: string; documentPaieLabel: string;
    isPrestation: boolean;
    employerLabel: string; employeeLabel: string;
    employerSignerName?: string; employerSignatureData?: string | null; employerSignedAt?: string | null;
    employeeSignerName?: string; employeeSignatureData?: string | null; employeeSignedAt?: string | null;
    qrCodeDataUrl: string; verificationUrl: string;
    documentTitle?: string;
  }): string {
    const esc = (s: string) => String(s == null ? '' : s)
      .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

    // Texte rendu → paragraphes ; 1re ligne « CONTRAT … » détectée comme titre
    const rawParagraphs = o.bodyText.split(/\n\s*\n/).map((p) => p.trim()).filter(Boolean);
    let title = o.isPrestation ? 'CONTRAT DE PRESTATION DE SERVICES' : 'CONTRAT DE TRAVAIL';
    if (o.documentTitle) title = o.documentTitle;
    const paragraphs: string[] = [];
    for (const p of rawParagraphs) {
      if (/^CONTRAT\b/i.test(p) && paragraphs.length === 0) {
        title = p.split('\n')[0].trim();
        const rest = p.split('\n').slice(1).join('\n').trim();
        if (rest) paragraphs.push(rest);
        continue;
      }
      paragraphs.push(p);
    }

    let bodyHtml = '';
    for (const p of paragraphs) {
      if (/^ARTICLE\s+\d+\s*—/i.test(p)) {
        const lines = p.split('\n');
        bodyHtml += `<div class="article-title">${esc(lines[0].trim())}</div>`;
        const content = lines.slice(1).join('\n').trim();
        if (content) bodyHtml += `<p class="article-body">${esc(content).replace(/\n/g, '<br/>')}</p>`;
      } else {
        bodyHtml += `<p class="article-body">${esc(p).replace(/\n/g, '<br/>')}</p>`;
      }
    }

    const sigCell = (
      label: string, name?: string, img?: string | null, date?: string | null,
    ) => `
      <div class="sig-cell">
        <div class="sig-label">${esc(label)}</div>
        <div class="sig-name">${esc(name || '')}</div>
        ${img ? `<img class="sig-img" src="${img.replace(/"/g, '&quot;')}" alt="signature" />` : '<div class="sig-box">Signature</div>'}
        ${date ? `<div class="sig-date">Signé le ${esc(date)}</div>` : ''}
      </div>`;

    const generatedAt = new Date().toLocaleDateString('fr-FR', { day: '2-digit', month: 'long', year: 'numeric' });
    const generatedTime = new Date().toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' });
    const wmText = (o.watermarkText || 'ÉCOLE').toUpperCase();
    const wmFontSize = watermarkFontSize(wmText);

    return `<!DOCTYPE html>
<html lang="fr">
<head>
  <meta charset="UTF-8">
  <style>
    * { margin: 0; padding: 0; box-sizing: border-box; }
    body { font-family: 'Times New Roman', serif; color: #1a1a1a; font-size: 11pt; line-height: 1.65; background: white; }
    .watermark {
      position: fixed; top: 50%; left: 50%;
      transform: translate(-50%, -50%) rotate(-45deg);
      font-size: ${wmFontSize}pt; color: #1A2BA6; opacity: 0.04; font-weight: bold;
      z-index: 0; white-space: nowrap; pointer-events: none;
    }
    .page { position: relative; z-index: 1; }
    .header { margin-bottom: 20px; padding-bottom: 10px; border-bottom: 3px double #1A2BA6; }
    .header-table { width: 100%; border-collapse: collapse; }
    .header-table td { vertical-align: middle; padding: 4px 8px; }
    .header-left { text-align: center; width: 18%; }
    .header-center { text-align: center; width: 64%; }
    .school-name { font-size: 14pt; font-weight: bold; text-transform: uppercase; color: #1A2BA6; line-height: 1.3; }
    .school-info { font-size: 8.5pt; color: #555; margin-top: 4px; line-height: 1.4; }
    .logo { max-height: 70px; max-width: 120px; }
    .contract-meta { text-align: right; margin-bottom: 14px; }
    .contract-meta .ref, .contract-meta .badge {
      font-size: 8pt; color: #555; border: 1px solid #ddd; padding: 3px 8px;
      border-radius: 4px; display: inline-block; margin-bottom: 3px; margin-left: 4px;
    }
    .contract-meta .badge { background: #EEF2FB; color: #1A2BA6; border-color: #C6D2EE; font-weight: bold; }
    .contract-title { text-align: center; margin: 18px 0 16px; }
    .contract-title h2 {
      font-size: 13.5pt; font-weight: bold; text-transform: uppercase; letter-spacing: 1.5px;
      border: 2px solid #1A2BA6; color: #0D1F6E; padding: 8px 18px; display: inline-block;
    }
    .article-title {
      font-size: 10.5pt; font-weight: bold; text-transform: uppercase; color: #0D1F6E;
      margin: 14px 0 4px; padding-bottom: 2px; border-bottom: 1px solid #C6D2EE;
    }
    p.article-body { text-align: justify; margin-bottom: 8px; }
    .parties { margin: 10px 0 4px; }
    .signature-section { margin-top: 26px; page-break-inside: avoid; }
    .sig-table { width: 100%; border-collapse: collapse; margin-top: 6px; }
    .sig-table td { width: 50%; vertical-align: top; padding: 8px 14px; }
    .sig-cell { text-align: center; }
    .sig-label { font-size: 9.5pt; font-weight: bold; color: #0D1F6E; margin-bottom: 4px; }
    .sig-name { font-size: 9pt; color: #333; min-height: 14px; }
    .sig-box {
      margin: 6px auto 0; width: 220px; height: 80px; border: 1px dashed #999;
      border-radius: 6px; display: flex; align-items: center; justify-content: center;
      color: #aaa; font-size: 9pt; font-style: italic;
    }
    .sig-img { margin-top: 6px; max-width: 220px; max-height: 80px; }
    .sig-date { font-size: 8.5pt; color: #555; margin-top: 4px; }
    .footer {
      margin-top: 24px; padding-top: 10px; border-top: 2px solid #0D1F6E;
      display: flex; align-items: center; justify-content: space-between;
    }
    .footer-info { font-size: 7.5pt; color: #666; line-height: 1.5; }
    .footer-info .url { color: #1A2BA6; font-weight: bold; }
    .footer-qr { text-align: center; }
    .footer-qr img { width: 74px; height: 74px; }
    .footer-qr .verify { font-size: 6.5pt; color: #666; margin-top: 2px; max-width: 90px; }
  </style>
</head>
<body>
  <div class="watermark">${esc(wmText)}</div>
  <div class="page">
    <div class="header">
      <table class="header-table">
        <tr>
          <td class="header-left">
            ${o.schoolLogoUrl ? `<img class="logo" src="${o.schoolLogoUrl.replace(/"/g, '&quot;')}" alt="logo" />` : ''}
          </td>
          <td class="header-center">
            <div class="school-name">${esc(o.schoolName)}</div>
            <div class="school-info">
              ${esc(o.schoolAddress)}${o.schoolCity ? ` — ${esc(o.schoolCity)}` : ''}${o.schoolCountry ? ` (${esc(o.schoolCountry)})` : ''}<br/>
              ${o.schoolPhone ? `${esc(o.schoolPhone)} — ` : ''}${esc(o.schoolEmail)}
            </div>
          </td>
          <td class="header-right"></td>
        </tr>
      </table>
    </div>

    <div class="contract-meta">
      <span class="ref">Réf. ${esc(o.contractReference)}</span>
      <span class="badge">${esc(o.statutLabel)}</span>
      ${o.documentPaieLabel ? `<span class="badge">Document de paie : ${esc(o.documentPaieLabel)}</span>` : ''}
    </div>

    <div class="contract-title"><h2>${esc(title)}</h2></div>

    <div class="parties">${bodyHtml}</div>

    <div class="signature-section">
      <table class="sig-table">
        <tr>
          <td>${sigCell(o.employerLabel, o.employerSignerName, o.employerSignatureData, o.employerSignedAt)}</td>
          <td>${sigCell(o.employeeLabel, o.employeeSignerName, o.employeeSignatureData, o.employeeSignedAt)}</td>
        </tr>
      </table>
    </div>

    <div class="footer">
      <div class="footer-info">
        Document généré par Academia Helm le ${esc(generatedAt)} à ${esc(generatedTime)}.<br/>
        Contrôle d'intégrité : hash SHA-256 archivé avec le contrat signé.<br/>
        Vérification en ligne : <span class="url">${esc(o.verificationUrl)}</span>
      </div>
      <div class="footer-qr">
        ${o.qrCodeDataUrl ? `<img src="${o.qrCodeDataUrl}" alt="QR" />` : ''}
        <div class="verify">Scanner pour vérifier</div>
      </div>
    </div>
  </div>
</body>
</html>`;
  }

  private async renderPdf(html: string): Promise<Buffer> {
    // ─── Configuration du rendu PDF ──
    // On utilise 'domcontentloaded' au lieu de 'networkidle0' pour éviter
    // les timeouts quand des images externes (logo école) mettent trop de
    // temps à charger ou sont inaccessibles depuis le conteneur serverless.
    // On ajoute un petit délai après le chargement du DOM pour laisser les
    // images locales (data URLs) et les styles se stabiliser.
    const pdfOptions = {
      format: 'A4' as const,
      printBackground: true,
      margin: { top: '20mm', bottom: '20mm', left: '15mm', right: '15mm' },
    };

    const setContent = async (page: any) => {
      // 'domcontentloaded' = attend que le DOM soit parsé (pas les images externes)
      await page.setContent(html, {
        waitUntil: 'domcontentloaded',
        timeout: 30000, // 30s max pour le setContent
      });
      // Petit délai (500ms) pour laisser les fonts et data URLs se charger
      await new Promise((resolve) => setTimeout(resolve, 500));
    };

    const generateFromPage = async (page: any): Promise<Buffer> => {
      await setContent(page);
      const pdf = await page.pdf(pdfOptions);
      return Buffer.from(pdf);
    };

    try {
      const { page } = await this.puppeteerPool.acquirePage();
      try {
        return await generateFromPage(page);
      } finally {
        await this.puppeteerPool.releasePage(page);
      }
    } catch (acquireError: any) {
      this.logger.error(`Puppeteer acquire/render failed: ${acquireError?.message || acquireError}`);
      // Try to reset browser pool and retry once
      try {
        await this.puppeteerPool.closeBrowser();
        this.logger.log('Browser pool reset, retrying PDF generation...');
        const { page } = await this.puppeteerPool.acquirePage();
        try {
          return await generateFromPage(page);
        } finally {
          await this.puppeteerPool.releasePage(page);
        }
      } catch (retryError: any) {
        this.logger.error(`PDF retry also failed: ${retryError?.message || retryError}`);
        throw new Error(`Le service de rendu PDF est indisponible. Détail : ${retryError?.message || 'Erreur inconnue'}`);
      }
    }
  }

  private async savePdf(tenantId: string, contractId: string, pdfBuffer: Buffer): Promise<string> {
    const storageKey = `contracts/${tenantId}/contract-${contractId}.pdf`;
    try {
      // Upload to cloud storage (R2/S3/Vercel Blob) for persistence across redeployments
      const result = await this.storageService.uploadBuffer(pdfBuffer, storageKey, 'application/pdf');
      return result;
    } catch (cloudError) {
      // Fallback to local filesystem if cloud upload fails
      this.logger.warn(`Cloud upload failed, falling back to local filesystem: ${cloudError.message}`);
      const dir = path.join(process.cwd(), 'uploads', 'contracts', tenantId);
      if (!fs.existsSync(dir)) fs.mkdirSync(dir, { recursive: true });
      const fileName = `contract-${contractId}.pdf`;
      fs.writeFileSync(path.join(dir, fileName), pdfBuffer);
      return `/uploads/contracts/${tenantId}/${fileName}`;
    }
  }

  /**
   * Sauvegarde les articles personnalisés d'un contrat non signé.
   * Stocke les articles dans le champ `terms` du contrat sous forme de JSON.
   * Si un template existe, le met à jour avec les nouveaux articles.
   */
  async saveContractArticles(contractId: string, tenantId: string, articles: Array<{ title: string; content: string }>) {
    const contract = await this.prisma.contract.findFirst({
      where: { id: contractId, tenantId },
    });

    if (!contract) throw new NotFoundException(`Contrat ${contractId} introuvable`);
    if (contract.signedAt) throw new BadRequestException('Impossible de modifier un contrat déjà signé');

    // Validate articles
    if (!Array.isArray(articles) || articles.length === 0) {
      throw new BadRequestException('Au moins un article est requis');
    }

    for (const art of articles) {
      if (!art.title || typeof art.title !== 'string') {
        throw new BadRequestException('Chaque article doit avoir un titre valide');
      }
      if (!art.content || typeof art.content !== 'string') {
        throw new BadRequestException('Chaque article doit avoir un contenu valide');
      }
    }

    // ─── Stocker les articles UNIQUEMENT dans contract.terms.customArticles ───
    // Les articles personnalisés sont propres à CE contrat (ce candidat),
    // pas à un template réutilisable. On ne crée JAMAIS de nouveau
    // ContractTemplate ici — c'était l'ancien comportement qui causait :
    //   1. Prolifération de templates (un par sauvegarde)
    //   2. Valeurs figées en dur (le template stockait les articles résolus)
    //
    // Les templates de base (CDI/CDD/Stage/...) sont gérés séparément via
    // les endpoints dédiés (POST /contracts/templates) et contiennent des
    // variables {{...}} qui sont résolues à chaque génération.
    const updatedTerms = {
      ...((contract.terms as any) || {}),
      customArticles: articles,
      articlesUpdatedAt: new Date().toISOString(),
    };

    // Mettre à jour le contrat avec les articles personnalisés
    // ⚠️ On ne touche PAS au templateId — le contrat garde son template lié
    // (s'il en a un) ou null (s'il utilise les articles par défaut).
    const updated = await this.prisma.contract.update({
      where: { id: contractId },
      data: { terms: updatedTerms as any },
      include: { staff: true, template: true },
    });

    this.logger.log(`Articles sauvegardés pour le contrat ${contractId}: ${articles.length} articles (stockés dans contract.terms.customArticles — pas de nouveau template créé)`);
    return { success: true, articlesCount: articles.length, contract: updated };
  }

  /**
   * Récupère les articles à afficher dans l'éditeur de contrat.
   *
   * Si le contrat a déjà des articles personnalisés sauvegardés (customArticles),
   * on les renvoie tels quels — l'utilisateur les a déjà édités.
   *
   * Sinon, on prend les articles par défaut (getDefaultArticles) et on résout
   * toutes les variables {{...}} avec les vraies données du contrat (staff,
   * école, contrat). Ainsi, l'éditeur affiche du texte lisible, pas des
   * placeholders techniques.
   *
   * L'éditeur n'a plus qu'à gérer la modification de quelques champs
   * spécifiques (prime de fonction, transport, etc.) — toutes les autres
   * informations sont déjà pré-remplies.
   */
  async getResolvedArticles(contractId: string, tenantId: string): Promise<{
    articles: Array<{ title: string; content: string }>;
    isCustom: boolean;
    templateVars: Record<string, any>;
  }> {
    // Charger le contrat complet (même logique que generateContractPdf)
    let contract: any;
    try {
      contract = await this.prisma.contract.findFirst({
        where: { id: contractId, tenantId },
        include: {
          staff: { include: { employeeCNSS: true } },
          tenant: { include: { country: true, schools: true } },
          academicYear: true,
          template: true,
        },
      });
    } catch (prismaErr: any) {
      if (prismaErr?.code === 'P2022' || prismaErr?.code === 'P2009' || prismaErr?.message?.includes('column') || prismaErr?.message?.includes('does not exist')) {
        this.logger.warn(`getResolvedArticles: Full include failed, falling back: ${prismaErr.message}`);
        contract = await this.prisma.contract.findFirst({
          where: { id: contractId, tenantId },
          include: {
            staff: true,
            tenant: { include: { country: true, schools: true } },
            academicYear: true,
            template: true,
          },
        });
      } else {
        throw prismaErr;
      }
    }

    if (!contract) throw new NotFoundException(`Contrat ${contractId} introuvable`);

    // 1) Si articles personnalisés déjà sauvegardés → les renvoyer tels quels
    const customArticles = (contract.terms as any)?.customArticles;
    if (Array.isArray(customArticles) && customArticles.length > 0) {
      // On renvoie quand même templateVars pour permettre une éventuelle
      // re-résolution côté frontend si besoin.
      const { templateVars } = await this.generateContractHtml(contractId, tenantId);
      return { articles: customArticles, isCustom: true, templateVars };
    }

    // 2) Sinon, résoudre les articles par défaut avec les vraies données
    const { templateVars } = await this.generateContractHtml(contractId, tenantId);

    const defaultArticles = this.getDefaultArticles(contract.contractType);

    // Résoudre {{variable}} → valeur réelle
    const resolveVars = (text: string): string => {
      if (!text) return '';
      return text.replace(/\{\{(\w+(?:\.\w+)*)\}\}/g, (match, key) => {
        // Gérer les accès avec point (ex: staff.firstName)
        const parts = key.split('.');
        let val: any = templateVars;
        for (const p of parts) {
          if (val == null) break;
          val = val[p];
        }
        if (val == null || val === '') return '____';
        if (typeof val === 'boolean') return val ? 'Oui' : 'Non';
        return String(val);
      });
    };

    const resolvedArticles = defaultArticles.map((art) => ({
      title: resolveVars(art.title),
      content: resolveVars(art.content),
    }));

    return { articles: resolvedArticles, isCustom: false, templateVars };
  }

  // ─── Default Templates ──────────────────────────────────────────────────────

  getDefaultTemplate(contractType: string): string {
    // Couleur institutionnelle — même défaut que cfg.style_primary_color
    // (sans cette const, le template levait "ReferenceError: primaryColor is
    // not defined" au moment de générer le HTML du contrat par défaut).
    const primaryColor = '#1A2BA6';
    return `<!DOCTYPE html>
<html lang="fr">
<head>
  <meta charset="UTF-8">
  <style>
    * { margin: 0; padding: 0; box-sizing: border-box; }
    body {
      font-family: 'Times New Roman', serif;
      color: #1a1a1a;
      font-size: 11pt;
      line-height: 1.7;
      background: white;
    }
    .watermark {
      position: fixed;
      top: 50%;
      left: 50%;
      transform: translate(-50%, -50%) rotate(-45deg);
      font-size: 72pt;
      color: rgba(26, 43, 166, 0.04);
      font-weight: bold;
      z-index: 0;
      white-space: nowrap;
      pointer-events: none;
    }
    .page { position: relative; z-index: 1; }
    /* Header */
    .header {
      display: flex;
      justify-content: space-between;
      align-items: flex-start;
      border-bottom: 3px solid #1A2BA6;
      padding-bottom: 16px;
      margin-bottom: 20px;
    }
    .school-info { display: flex; align-items: center; gap: 14px; }
    .school-info img.logo { max-height: 60px; max-width: 60px; object-fit: contain; }
    .school-info h1 { font-size: 16pt; color: #1A2BA6; font-weight: bold; }
    .school-info p { font-size: 8.5pt; color: #555; margin-top: 1px; }
    .contract-meta { text-align: right; }
    .contract-meta .ref {
      font-size: 8pt;
      color: #888;
      border: 1px solid #ddd;
      padding: 4px 8px;
      border-radius: 4px;
      display: inline-block;
      margin-bottom: 4px;
    }
    /* Title */
    .contract-title {
      text-align: center;
      margin: 20px 0 20px;
    }
    .contract-title h2 {
      font-size: 14pt;
      font-weight: bold;
      text-transform: uppercase;
      letter-spacing: 2px;
      border: 2px solid #1A2BA6;
      display: inline-block;
      padding: 8px 28px;
      color: #1A2BA6;
    }
    /* Reference */
    .ref-line {
      text-align: center;
      font-size: 10pt;
      color: #555;
      margin-bottom: 16px;
    }
    /* Preamble */
    .preamble { margin-bottom: 20px; }
    .preamble h3 { font-size: 11pt; color: #1A2BA6; margin-bottom: 8px; text-transform: uppercase; }
    .party-block { margin: 12px 0; padding: 10px 14px; background: #f8fafc; border-left: 4px solid #1A2BA6; border-radius: 0 6px 6px 0; }
    .party-block h4 { font-size: 10pt; color: #1A2BA6; margin-bottom: 6px; text-transform: uppercase; letter-spacing: 1px; }
    .party-block .field { display: flex; gap: 6px; margin: 2px 0; }
    .party-block .label { font-weight: bold; color: #444; min-width: 160px; font-size: 9.5pt; }
    .party-block .value { color: #1a1a1a; font-size: 9.5pt; }
    .party-role { font-style: italic; font-size: 9.5pt; color: #555; margin-top: 6px; }
    /* Articles */
    .article { margin-bottom: 16px; page-break-inside: avoid; }
    .article-title {
      font-weight: bold;
      color: #1A2BA6;
      font-size: 11pt;
      border-bottom: 1px solid #e2e8f0;
      padding-bottom: 4px;
      margin-bottom: 8px;
      text-transform: uppercase;
      letter-spacing: 0.5px;
    }
    .article p { font-size: 10pt; text-align: justify; margin-top: 4px; }
    .article .field { display: flex; gap: 6px; margin: 2px 0; }
    .article .label { font-weight: bold; color: #444; min-width: 200px; font-size: 10pt; }
    .article .value { color: #1a1a1a; font-size: 10pt; }
    .checkbox { margin: 4px 0; font-size: 10pt; }
    .checkbox span { margin-right: 8px; }
    /* Salary box */
    .salary-box {
      background: #f8fafc;
      border: 1px solid #e2e8f0;
      border-left: 4px solid #1A2BA6;
      padding: 14px 18px;
      border-radius: 6px;
      margin: 10px 0;
    }
    .salary-row { display: flex; justify-content: space-between; margin: 4px 0; font-size: 10pt; }
    .salary-row.total { border-top: 2px solid #1A2BA6; padding-top: 6px; margin-top: 6px; font-weight: bold; font-size: 12pt; color: #1A2BA6; }
    .salary-label { color: #444; }
    .salary-value { font-weight: bold; }
    /* Signature area */
    .signature-section {
      margin-top: 36px;
      page-break-inside: avoid;
    }
    .sig-grid {
      display: grid;
      grid-template-columns: 1fr 1fr;
      gap: 30px;
      margin-top: 20px;
    }
    .sig-box {
      border: 1px dashed #cbd5e1;
      border-radius: 8px;
      padding: 16px;
      min-height: 130px;
      display: flex;
      flex-direction: column;
    }
    .sig-title {
      font-size: 9pt;
      font-weight: bold;
      text-transform: uppercase;
      color: #64748b;
      letter-spacing: 1px;
      margin-bottom: 8px;
    }
    .sig-name { font-size: 10pt; font-weight: bold; color: #1a1a1a; }
    .sig-role { font-size: 9pt; color: #666; }
    .sig-date { font-size: 8.5pt; color: #888; margin-top: 4px; }
    .sig-image { max-height: 70px; max-width: 180px; margin-top: 6px; }
    .sig-placeholder {
      flex: 1;
      display: flex;
      align-items: flex-end;
      font-size: 8.5pt;
      color: #94a3b8;
      font-style: italic;
    }
    /* Footer — pattern aligné avec module élèves (pied de page officiel) */
    .footer {
      margin-top: 36px;
      padding-top: 12px;
      border-top: 1px solid ${primaryColor};
      display: flex;
      justify-content: space-between;
      align-items: flex-end;
    }
    .footer-left { font-size: 8pt; color: #94a3b8; }
    .footer-qr { text-align: right; }
    .footer-qr img { width: 64px; height: 64px; }
    .footer-qr p { font-size: 7pt; color: #94a3b8; margin-top: 2px; }
    .footer-official {
      text-align: center; font-size: 9pt; color: #94a3b8;
      margin-top: 12px; padding-top: 8px; border-top: 1px dashed #e2e8f0;
    }
    /* Status badge */
    .status-badge {
      display: inline-block;
      padding: 3px 10px;
      border-radius: 20px;
      font-size: 8pt;
      font-weight: bold;
      background: #dcfce7;
      color: #166534;
      border: 1px solid #bbf7d0;
    }
    .status-badge.unsigned {
      background: #fef9c3;
      color: #854d0e;
      border-color: #fef08a;
    }
  </style>
</head>
<body>
<div class="watermark">{{schoolWatermark}}</div>
<div class="page">

  <!-- Header with logo -->
  <div class="header">
    <div class="school-info">
      {{#if schoolLogoUrl}}<img class="logo" src="{{schoolLogoUrl}}" alt="Logo" />{{/if}}
      <div>
        <h1>{{schoolName}}</h1>
        <p>{{schoolAddress}}</p>
        <p>Tél. : {{schoolPhone}} | Email : {{schoolEmail}}</p>
      </div>
    </div>
    <div class="contract-meta">
      <div class="ref">Réf. : {{contractReference}}</div>
      <p style="font-size:8pt;color:#888;">Émis le {{generatedAt}} à {{generatedTime}}</p>
      {{#if isSigned}}
        <span class="status-badge">✓ SIGNÉ</span>
      {{else}}
        <span class="status-badge unsigned">EN ATTENTE DE SIGNATURE</span>
      {{/if}}
    </div>
  </div>

  <!-- Title -->
  <div class="contract-title">
    <h2>CONTRAT DE TRAVAIL</h2>
  </div>

  <div class="ref-line"><strong>Référence :</strong> {{contractReference}}</div>

  <!-- Preamble: Parties -->
  <div class="preamble">
    <p style="text-align:center; margin-bottom:12px;">Entre les soussignés :</p>

    <div class="party-block">
      <h4>L'Employeur</h4>
      <div class="field"><span class="label">Établissement scolaire :</span><span class="value">{{schoolName}}</span></div>
      <div class="field"><span class="label">Adresse :</span><span class="value">{{schoolAddress}}</span></div>
      <div class="field"><span class="label">Téléphone :</span><span class="value">{{schoolPhone}}</span></div>
      <div class="field"><span class="label">Email :</span><span class="value">{{schoolEmail}}</span></div>
      <div class="field"><span class="label">Représenté par :</span><span class="value">{{directorName}}</span></div>
      <div class="field"><span class="label">Fonction :</span><span class="value">{{directorPosition}}</span></div>
      <p class="party-role">Ci-après dénommé(e) « l'Employeur », <strong>D'une part,</strong></p>
    </div>

    <p style="text-align:center; margin:8px 0;">Et</p>

    <div class="party-block">
      <h4>Le Salarié</h4>
      <div class="field"><span class="label">Nom et Prénoms :</span><span class="value">{{staffFullName}}</span></div>
      <div class="field"><span class="label">Date de naissance :</span><span class="value">{{staffBirthDate}}</span></div>
      <div class="field"><span class="label">Nationalité :</span><span class="value">{{staffNationality}}</span></div>
      <div class="field"><span class="label">Adresse :</span><span class="value">{{staffAddress}}</span></div>
      <div class="field"><span class="label">Téléphone :</span><span class="value">{{staffPhone}}</span></div>
      <div class="field"><span class="label">Email :</span><span class="value">{{staffEmail}}</span></div>
      <div class="field"><span class="label">Pièce d'identité :</span><span class="value">{{staffIdType}}</span></div>
      <div class="field"><span class="label">N° de pièce :</span><span class="value">{{staffIdNumber}}</span></div>
      <p class="party-role">Ci-après dénommé(e) « le Salarié », <strong>D'autre part.</strong></p>
    </div>

    <p style="text-align:center; margin-top:12px; font-style:italic;">Il a été convenu ce qui suit :</p>
  </div>

  <!-- Article 1: Objet -->
  <div class="article">
    <div class="article-title">Article 1 : Objet du contrat</div>
    <p>Le présent contrat a pour objet l'engagement du Salarié en qualité de :</p>
    <div class="field"><span class="label">Poste occupé :</span><span class="value"><strong>{{staffPosition}}</strong></span></div>
    <p style="margin-top:6px;">Le Salarié exercera ses fonctions sous l'autorité de la Direction de l'établissement scolaire.</p>
  </div>

  <!-- Article 2: Date d'effet -->
  <div class="article">
    <div class="article-title">Article 2 : Date d'effet</div>
    <p>Le présent contrat prend effet à compter du :</p>
    <p style="text-align:center; margin:8px 0;"><strong>{{startDate}}</strong></p>
  </div>

  <!-- Article 3: Type de contrat -->
  <div class="article">
    <div class="article-title">Article 3 : Type de contrat</div>
    <div class="checkbox">
      {{#if isCDI}}<span>☑</span>{{else}}<span>☐</span>{{/if}} Contrat à Durée Indéterminée (CDI)
    </div>
    <div class="checkbox">
      {{#if isCDI}}<span>☐</span>{{else}}<span>☑</span>{{/if}} Contrat à Durée Déterminée (CDD)
    </div>
    {{#unless isCDI}}
    <p style="margin-top:8px; margin-left:20px;">Dans le cas d'un CDD :</p>
    <div class="field" style="margin-left:20px;"><span class="label">Date de début :</span><span class="value">{{startDate}}</span></div>
    <div class="field" style="margin-left:20px;"><span class="label">Date de fin :</span><span class="value">{{endDate}}</span></div>
    {{/unless}}
  </div>

  <!-- Article 4: Période d'essai -->
  <div class="article">
    <div class="article-title">Article 4 : Période d'essai</div>
    <p>Le présent contrat est assorti d'une période d'essai de :</p>
    <p style="text-align:center; margin:8px 0;"><strong>{{probationDuration}}</strong></p>
    <p>Durant cette période, chacune des parties pourra mettre fin au contrat conformément aux dispositions légales en vigueur.</p>
  </div>

  <!-- Article 5: Missions -->
  <div class="article">
    <div class="article-title">Article 5 : Missions et responsabilités</div>
    <p>Le Salarié s'engage à accomplir notamment les missions suivantes :</p>
    <p style="margin-top:6px; margin-left:16px;">{{jobResponsibilities}}</p>
    <p style="margin-top:6px;">Cette liste n'est pas exhaustive et peut être adaptée en fonction des besoins de l'établissement.</p>
  </div>

  <!-- Article 6: Lieu de travail -->
  <div class="article">
    <div class="article-title">Article 6 : Lieu de travail</div>
    <p>Le Salarié exercera principalement ses fonctions à :</p>
    <p style="text-align:center; margin:8px 0;"><strong>{{workLocation}}</strong></p>
    <p>Toutefois, il pourra être amené à intervenir dans tout autre site relevant de l'établissement scolaire.</p>
  </div>

  <!-- Article 7: Durée du travail -->
  <div class="article">
    <div class="article-title">Article 7 : Durée du travail</div>
    <p>La durée hebdomadaire de travail est fixée à :</p>
    <p style="text-align:center; margin:8px 0;"><strong>{{weeklyHours}} heures</strong></p>
    <p>Horaires habituels :</p>
    <p style="margin:6px 0 6px 16px;">{{workSchedule}}</p>
    <p>Toute modification des horaires sera communiquée au Salarié dans un délai raisonnable.</p>
  </div>

  <!-- Article 8: Rémunération -->
  <div class="article">
    <div class="article-title">Article 8 : Rémunération</div>
    <p>En contrepartie de son travail, le Salarié percevra :</p>
    <div class="salary-box">
      <div class="salary-row"><span class="salary-label">Salaire de base mensuel :</span><span class="salary-value">{{baseSalary}} {{currency}}</span></div>
      <div class="salary-row"><span class="salary-label">Prime de fonction :</span><span class="salary-value">{{functionBonus}} {{currency}}</span></div>
      <div class="salary-row"><span class="salary-label">Prime de transport :</span><span class="salary-value">{{transportBonus}} {{currency}}</span></div>
      <div class="salary-row"><span class="salary-label">Autres avantages :</span><span class="salary-value">{{otherBenefits}}</span></div>
      <div class="salary-row total"><span class="salary-label">Salaire brut total :</span><span class="salary-value">{{grossSalary}} {{currency}}</span></div>
    </div>
    <p>Le salaire est payable selon les modalités définies par l'établissement.</p>
  </div>

  <!-- Article 9: Congés -->
  <div class="article">
    <div class="article-title">Article 9 : Congés</div>
    <p>Le Salarié bénéficie des congés prévus par la législation du travail applicable ainsi que du règlement intérieur de l'établissement.</p>
  </div>

  <!-- Article 10: Confidentialité -->
  <div class="article">
    <div class="article-title">Article 10 : Obligation de confidentialité</div>
    <p>Le Salarié s'engage à préserver la confidentialité de toutes les informations pédagogiques, administratives, financières et stratégiques auxquelles il pourrait avoir accès dans le cadre de ses fonctions.</p>
    <p style="margin-top:4px;">Cette obligation demeure applicable même après la cessation du contrat.</p>
  </div>

  <!-- Article 11: Protection des données -->
  <div class="article">
    <div class="article-title">Article 11 : Protection des données</div>
    <p>Le Salarié s'engage à respecter les règles de protection des données personnelles des élèves, parents, enseignants et partenaires de l'établissement.</p>
  </div>

  <!-- Article 12: Discipline -->
  <div class="article">
    <div class="article-title">Article 12 : Discipline et règlement intérieur</div>
    <p>Le Salarié déclare avoir pris connaissance du règlement intérieur de l'établissement et s'engage à le respecter.</p>
    <p style="margin-top:4px;">Toute violation pourra faire l'objet de sanctions disciplinaires conformément à la réglementation en vigueur.</p>
  </div>

  <!-- Article 13: Absences -->
  <div class="article">
    <div class="article-title">Article 13 : Absences</div>
    <p>Toute absence devra être justifiée dans les délais prévus par la réglementation interne de l'établissement.</p>
  </div>

  <!-- Article 14: Résiliation -->
  <div class="article">
    <div class="article-title">Article 14 : Résiliation du contrat</div>
    <p>Le présent contrat peut être résilié :</p>
    <ul style="margin:6px 0 6px 24px; font-size:10pt;">
      <li>Par accord mutuel des parties ;</li>
      <li>À l'initiative de l'Employeur ;</li>
      <li>À l'initiative du Salarié ;</li>
      <li>Pour faute grave ;</li>
      <li>Pour toute autre cause prévue par la législation du travail applicable.</li>
    </ul>
    <p>Les délais de préavis seront ceux prévus par la réglementation en vigueur.</p>
  </div>

  <!-- Article 15: Droit applicable -->
  <div class="article">
    <div class="article-title">Article 15 : Droit applicable</div>
    <p>Le présent contrat est régi par les dispositions du Code du Travail applicable dans :</p>
    <p style="text-align:center; margin:8px 0;"><strong>{{country}}</strong></p>
    <p>et par les textes réglementaires en vigueur.</p>
  </div>

  <!-- Article 16: Dispositions finales -->
  <div class="article">
    <div class="article-title">Article 16 : Dispositions finales</div>
    <p>Le présent contrat est établi en deux exemplaires originaux dont un est remis à chacune des parties.</p>
    <div class="field" style="margin-top:8px;"><span class="label">Fait à :</span><span class="value"><strong>{{city}}</strong></span></div>
    <div class="field"><span class="label">Le :</span><span class="value"><strong>{{signatureDate}}</strong></span></div>
  </div>

  <!-- Signature Section -->
  <div class="signature-section">
    <div class="article-title">Signatures</div>

    <div class="sig-grid">
      <!-- Employeur -->
      <div class="sig-box">
        <p class="sig-title">L'Employeur</p>
        <p class="sig-name">{{employerSignerName}}</p>
        <p class="sig-role">{{directorPosition}}</p>
        {{#if isEmployerSigned}}
          <p class="sig-date">Signé le : {{employerSignedAt}}</p>
          {{#if employerSignatureData}}
            <img class="sig-image" src="{{employerSignatureData}}" alt="Signature employeur" />
          {{/if}}
        {{else}}
          <div class="sig-placeholder">Signature et cachet de l'employeur</div>
        {{/if}}
      </div>
      <!-- Salarié -->
      <div class="sig-box">
        <p class="sig-title">Le Salarié</p>
        <p class="sig-name">{{staffFullName}}</p>
        {{#if isSigned}}
          <p class="sig-date">Signé le : {{signedAt}}</p>
          {{#if signatureData}}
            <img class="sig-image" src="{{signatureData}}" alt="Signature électronique" />
          {{/if}}
        {{else}}
          <div class="sig-placeholder">Signature du salarié</div>
        {{/if}}
      </div>
    </div>
  </div>

  <!-- Footer -->
  <div class="footer">
    <div class="footer-left">
      <p><strong>Academia Helm</strong> — Système de Gestion Scolaire</p>
      <p>Document généré automatiquement. Réf. : {{contractReference}}</p>
      <p>Vérification : {{verificationUrl}}</p>
    </div>
    {{#if qrCodeDataUrl}}
    <div class="footer-qr">
      <img src="{{qrCodeDataUrl}}" alt="QR Code de vérification" />
      <p>Scanner pour vérifier</p>
    </div>
    {{/if}}
  </div>

  <!-- ⭐ Pied de page officiel centré — pattern aligné avec module élèves -->
  <div class="footer-official">
    Document généré par Academia Helm — {{generatedAt}}
  </div>

</div>
</body>
</html>`;
  }

  getDefaultArticles(type: string): any[] {
    const isCDI = type === 'CDI';
    const isCDD = type === 'CDD';
    const isStage = type === 'STAGE';
    const isVacataire = type === 'VACATAIRE';
    const isConsultant = type === 'CONSULTANT';

    return [
      {
        title: "Article 1 — Objet du contrat",
        content: `Le présent contrat a pour objet l'engagement du Salarié en qualité de <strong>{{staffPosition}}</strong> au sein de l'établissement <strong>{{schoolName}}</strong>. Le Salarié exercera ses fonctions sous l'autorité de la Direction de l'établissement scolaire.`
      },
      {
        title: "Article 2 — Date d'effet",
        content: `Le présent contrat prend effet à compter du <strong>{{startDate}}</strong>.`
      },
      {
        title: "Article 3 — Type de contrat",
        content: isCDI
          ? `Le présent contrat est un <strong>Contrat à Durée Indéterminée (CDI)</strong>.`
          : isCDD
          ? `Le présent contrat est un <strong>Contrat à Durée Déterminée (CDD)</strong> pour la période du <strong>{{startDate}}</strong> au <strong>{{endDate}}</strong>.`
          : isVacataire
          ? `Le présent contrat est un <strong>Contrat de Vacation</strong>.`
          : isConsultant
          ? `Le présent contrat est un <strong>Contrat de Consultation</strong> pour la période du <strong>{{startDate}}</strong> au <strong>{{endDate}}</strong>.`
          : `Le présent document est une <strong>Convention de Stage</strong> pour la période du <strong>{{startDate}}</strong> au <strong>{{endDate}}</strong>.`
      },
      {
        title: "Article 4 — Période d'essai",
        content: `Le présent contrat est assorti d'une période d'essai de <strong>{{probationDuration}}</strong>. Durant cette période, chacune des parties pourra mettre fin au contrat conformément aux dispositions légales en vigueur.`
      },
      {
        title: "Article 5 — Missions et responsabilités",
        content: `Le Salarié s'engage à accomplir notamment les missions suivantes : <strong>{{jobResponsibilities}}</strong>. Cette liste n'est pas exhaustive et peut être adaptée en fonction des besoins de l'établissement.`
      },
      {
        title: "Article 6 — Lieu de travail",
        content: `Le Salarié exercera principalement ses fonctions à : <strong>{{workLocation}}</strong>. Toute affectation dans un autre lieu de travail pourra être décidée par l'Employeur, après consultation du Salarié, dans l'intérêt du service.`
      },
      {
        title: "Article 7 — Durée du travail",
        content: `La durée hebdomadaire de travail est fixée à <strong>{{weeklyHours}} heures</strong>. Les horaires de travail sont : {{workSchedule}}. Toute modification des horaires sera portée à la connaissance du Salarié dans un délai raisonnable.`
      },
      {
        title: "Article 8 — Rémunération",
        content: isStage
          ? `Le stagiaire percevra une gratification mensuelle nette de <strong>{{baseSalary}} {{currency}}</strong>, payée par <strong>{{paymentMode}}</strong>.`
          : `En contrepartie de son travail, le Salarié percevra une rémunération composée comme suit :<br>- Salaire de base : <strong>{{baseSalary}} {{currency}}</strong><br>- Prime de fonction : <strong>{{functionBonus}} {{currency}}</strong><br>- Indemnité de transport : <strong>{{transportBonus}} {{currency}}</strong><br>- Autres avantages : <strong>{{otherBenefits}}</strong><br><br>Soit un salaire brut mensuel de <strong>{{grossSalary}} {{currency}}</strong>, versé mensuellement par <strong>{{paymentMode}}</strong>.`
      },
      {
        title: "Article 9 — Congés",
        content: `Le Salarié bénéficiera des congés conformément à la législation du travail en vigueur dans le pays ({{country}}). Les périodes de congé seront fixées d'un commun accord entre l'Employeur et le Salarié, dans le respect du fonctionnement de l'établissement scolaire et du calendrier académique.`
      },
      {
        title: "Article 10 — Obligation de confidentialité",
        content: `Le Salarié s'engage à préserver la confidentialité de toutes les informations dont il aurait connaissance dans l'exercice de ses fonctions, notamment les données relatives aux élèves, aux familles, à la gestion financière et administrative de l'établissement. Cette obligation perdure après la fin du contrat.`
      },
      {
        title: "Article 11 — Protection des données",
        content: `Conformément à la législation en matière de protection des données personnelles, le Salarié est informé que ses données personnelles sont traitées dans le cadre de la gestion de la relation de travail. Il dispose d'un droit d'accès, de rectification et de suppression de ses données.`
      },
      {
        title: "Article 12 — Discipline et règlement intérieur",
        content: `Le Salarié s'engage à respecter le règlement intérieur de l'établissement, qui lui a été communiqué et dont il accuse réception. Toute infraction pourra faire l'objet de sanctions disciplinaires conformément aux dispositions légales en vigueur.`
      },
      {
        title: "Article 13 — Absences",
        content: `Toute absence doit être justifiée et préalablement autorisée par l'Employeur, sauf en cas de force majeure. Les absences injustifiées pourront entraîner une retenue sur salaire et, le cas échéant, des sanctions disciplinaires.`
      },
      {
        title: "Article 14 — Résiliation du contrat",
        content: isCDI
          ? `Le présent contrat pourra être résilié par chacune des parties, moyennant un préavis de un (1) mois. En cas de faute grave, le contrat pourra être rompu sans préavis ni indemnités. La démission devra être notifiée par écrit.`
          : `Le présent contrat prend fin à l'échéance du terme fixé, sans qu'il soit besoin de notification. Il pourra toutefois être résilié avant terme en cas de faute grave ou de force majeure.`
      },
      {
        title: "Article 15 — Droit applicable",
        content: `Le présent contrat est soumis au droit du travail applicable en <strong>{{country}}</strong>. Toute clause non prévue expressément sera régie par les dispositions légales et conventionnelles en vigueur.`
      },
      {
        title: "Article 16 — Dispositions finales",
        content: `Le présent contrat est établi en deux (2) exemplaires originaux, dont un remis à chaque partie. Les modifications apportées au présent contrat feront l'objet d'un avenant écrit. Fait à <strong>{{city}}</strong>, le <strong>{{signatureDate}}</strong>.`
      }
    ];
  }

  /**
   * Sanitize user-provided text to prevent XSS in HTML templates.
   * Escapes HTML special characters but preserves intentional HTML
   * tags used in default templates (like <strong>).
   */
  private sanitizeTemplateInput(text: string): string {
    if (!text || typeof text !== 'string') return '';
    // Remove dangerous tags but allow safe formatting tags
    return text
      .replace(/<script\b[^<]*(?:(?!<\/script>)<[^<]*)*<\/script>/gi, '')
      .replace(/<iframe\b[^<]*(?:(?!<\/iframe>)<[^<]*)*<\/iframe>/gi, '')
      .replace(/<object\b[^<]*(?:(?!<\/object>)<[^<]*)*<\/object>/gi, '')
      .replace(/<embed\b[^>]*>/gi, '')
      .replace(/on\w+\s*=\s*["'][^"']*["']/gi, '') // Remove event handlers
      .replace(/javascript\s*:/gi, ''); // Remove javascript: URLs
  }

  buildHtmlFromArticles(articles: any[], contractType: string, docConfig?: any, fallbackWatermark?: string): string {
    // Valeurs par défaut si pas de config (backward compatible)
    const cfg = docConfig || {};
    const headerBg = cfg.header_background_color || '#0D1F6E';
    const accentColor = cfg.header_decorative_line_color || '#F5A623';
    const primaryColor = cfg.style_primary_color || '#1A2BA6';
    // Filigrane : acronyme de l'école transmis par l'appelant (CDC — jamais « Academia Helm »)
    const watermarkText = cfg.watermark_text || fallbackWatermark || 'ÉCOLE';
    const watermarkType = cfg.watermark_type || 'text';
    const watermarkImageUrl = cfg.watermark_image_url || '';
    const watermarkOpacity = cfg.watermark_opacity != null ? Number(cfg.watermark_opacity) : 0.04;
    const watermarkFontSize = cfg.watermark_font_size || 72;
    const watermarkRotation = cfg.watermark_rotation != null ? Number(cfg.watermark_rotation) : -45;
    const watermarkColor = cfg.watermark_color || '#1A2BA6';
    const fontFamily = cfg.style_font_family || "'Times New Roman', serif";
    const titleFontSize = cfg.style_title_font_size || 11;
    const bodyFontSize = cfg.style_body_font_size || 10.5;
    const lineHeight = cfg.style_line_height != null ? Number(cfg.style_line_height) : 1.7;
    const showSchoolName = cfg.header_show_school_name !== false;
    const showAddress = cfg.header_show_address !== false;
    const showContact = cfg.header_show_contact !== false;
    const showAuthNumber = cfg.header_show_authorization_number !== false;
    const showDecoLine = cfg.header_show_decorative_line !== false;
    const showAcademiaSig = cfg.footer_show_academia_signature !== false;
    const showPageNum = cfg.footer_show_page_number !== false;
    const showContractRef = cfg.footer_show_contract_ref !== false;
    const showQrCode = cfg.footer_show_qr_code !== false;
    const footerBg = cfg.footer_background_color || '#0D1F6E';
    const footerAccent = cfg.footer_accent_color || '#F5A623';

    let articlesHtml = '';
    for (const art of articles) {
      if (!art || typeof art !== 'object') continue;
      const safeTitle = this.sanitizeTemplateInput(art.title || '');
      // Content is intentionally allowed to contain <strong> and similar
      // formatting tags used in default templates, but dangerous tags are stripped
      const safeContent = this.sanitizeTemplateInput(art.content || '');
      articlesHtml += `
  <!-- ${safeTitle || 'Article'} -->
  <div class="section">
    <div class="section-title">${safeTitle}</div>
    <div class="article">
      <p>${safeContent}</p>
    </div>
  </div>`;
    }

    return `<!DOCTYPE html>
<html lang="fr">
<head>
  <meta charset="UTF-8">
  <style>
    * { margin: 0; padding: 0; box-sizing: border-box; }
    body {
      font-family: ${fontFamily};
      color: #1a1a1a;
      font-size: ${bodyFontSize + 1.5}pt;
      line-height: ${lineHeight};
      background: white;
    }
    .watermark {
      position: fixed;
      top: 50%;
      left: 50%;
      transform: translate(-50%, -50%) rotate(${watermarkRotation}deg);
      font-size: ${watermarkFontSize}pt;
      color: ${watermarkColor};
      opacity: ${watermarkOpacity};
      font-weight: bold;
      z-index: 0;
      white-space: nowrap;
      pointer-events: none;
    }
    .watermark-image {
      position: fixed;
      top: 50%;
      left: 50%;
      transform: translate(-50%, -50%) rotate(${watermarkRotation}deg);
      max-width: 400px;
      max-height: 400px;
      opacity: ${watermarkOpacity};
      z-index: 0;
      pointer-events: none;
    }
    .page { position: relative; z-index: 1; }
    /* Header — pattern officiel aligné avec le module élèves (class-list-pdf.service.ts) */
    .header { margin-bottom: 24px; padding-bottom: 12px; border-bottom: 3px double ${primaryColor}; }
    .header-table { width: 100%; border-collapse: collapse; }
    .header-table td { vertical-align: middle; padding: 4px 8px; }
    .header-left { text-align: center; width: 18%; }
    .header-center { text-align: center; width: 64%; }
    .header-right { text-align: center; width: 18%; }
    .republique {
      font-size: 14pt; font-weight: bold; text-transform: uppercase; letter-spacing: 0.5px; color: #0D1F6E;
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
      font-size: 11pt; font-weight: bold; text-transform: uppercase; letter-spacing: 0.3px;
      line-height: 1.4; color: #0D1F6E;
    }
    .school-name {
      font-size: 15pt; font-weight: bold; text-transform: uppercase;
      margin-top: 6px; line-height: 1.3; color: ${primaryColor};
    }
    .school-info {
      font-size: 9pt; color: #555; margin-top: 4px; line-height: 1.4;
    }
    /* Contract meta (référence + statut) — sous le header, à droite */
    .contract-meta { text-align: right; margin-bottom: 16px; }
    .contract-meta .ref {
      font-size: 8pt;
      color: #888;
      border: 1px solid #ddd;
      padding: 4px 8px;
      border-radius: 4px;
      display: inline-block;
      margin-bottom: 4px;
    }
    /* Title */
    .contract-title {
      text-align: center;
      margin: 28px 0 24px;
    }
    .contract-title h2 {
      font-size: 15pt;
      font-weight: bold;
      text-transform: uppercase;
      letter-spacing: 2px;
      border: 2px solid ${primaryColor};
      display: inline-block;
      padding: 8px 32px;
      color: ${primaryColor};
    }
    /* Sections */
    .section {
      margin-bottom: 22px;
      page-break-inside: avoid;
    }
    .section-title {
      font-size: ${titleFontSize}pt;
      font-weight: bold;
      color: ${primaryColor};
      border-bottom: 1px solid #e2e8f0;
      padding-bottom: 4px;
      margin-bottom: 12px;
      text-transform: uppercase;
      letter-spacing: 1px;
    }
    /* Info grid */
    .info-grid {
      display: grid;
      grid-template-columns: 1fr 1fr;
      gap: 8px 24px;
    }
    .info-row {
      display: flex;
      gap: 6px;
    }
    .info-label { font-weight: bold; color: #444; min-width: 130px; font-size: 10pt; }
    .info-value { color: #1a1a1a; font-size: 10pt; }
    /* Article */
    .article { margin-bottom: 16px; }
    .article p { font-size: ${bodyFontSize}pt; text-align: justify; margin-top: 4px; }
    
    /* Signature area */
    .signature-section {
      margin-top: 40px;
      page-break-inside: avoid;
    }
    .sig-grid {
      display: grid;
      grid-template-columns: 1fr 1fr;
      gap: 30px;
      margin-top: 20px;
    }
    .sig-box {
      border: 1px dashed #cbd5e1;
      border-radius: 8px;
      padding: 16px;
      min-height: 130px;
      display: flex;
      flex-direction: column;
    }
    .sig-title {
      font-size: 9pt;
      font-weight: bold;
      text-transform: uppercase;
      color: #64748b;
      letter-spacing: 1px;
      margin-bottom: 8px;
    }
    .sig-name { font-size: 10pt; font-weight: bold; color: #1a1a1a; }
    .sig-date { font-size: 8.5pt; color: #888; margin-top: 4px; }
    .sig-image { max-height: 70px; max-width: 180px; margin-top: 6px; }
    .sig-placeholder {
      flex: 1;
      display: flex;
      align-items: flex-end;
      font-size: 8.5pt;
      color: #94a3b8;
      font-style: italic;
    }
    /* Footer — pattern aligné avec module élèves (pied de page officiel) */
    .footer {
      margin-top: 36px;
      padding-top: 12px;
      border-top: 1px solid ${primaryColor};
      display: flex;
      justify-content: space-between;
      align-items: flex-end;
    }
    .footer-left { font-size: 8pt; color: #94a3b8; }
    .footer-qr { text-align: right; }
    .footer-qr img { width: 64px; height: 64px; }
    .footer-qr p { font-size: 7pt; color: #94a3b8; margin-top: 2px; }
    .footer-official {
      text-align: center; font-size: 9pt; color: #94a3b8;
      margin-top: 12px; padding-top: 8px; border-top: 1px dashed #e2e8f0;
    }
    /* Status badge */
    .status-badge {
      display: inline-block;
      padding: 3px 10px;
      border-radius: 20px;
      font-size: 8pt;
      font-weight: bold;
      background: #dcfce7;
      color: #166534;
      border: 1px solid #bbf7d0;
    }
    .status-badge.unsigned {
      background: #fef9c3;
      color: #854d0e;
      border-color: #fef08a;
    }
  </style>
</head>
<body>
<div class="${watermarkType === 'image' && watermarkImageUrl ? 'watermark-image' : 'watermark'}">${watermarkType === 'image' && watermarkImageUrl ? `<img src="${watermarkImageUrl}" alt="Watermark" style="max-width:400px;max-height:400px;" />` : watermarkText}</div>
<div class="page">

  <!-- ⭐ EN-TÊTE OFFICIEL — Pattern aligné avec le module élèves (class-list-pdf.service.ts)
       République du pays de l'école + drapeau + ministère + école + logo + contact
       (⭐ Batch 212 — variables republique/flagDataUrl résolues par le
       DocumentHeaderService selon le pays de l'école tenante) -->
  <div class="header">
    <table class="header-table">
      <tr>
        <td class="header-left">
          <!-- Drapeau du pays de l'école (data-URL — DocumentHeaderService) -->
          <img src="{{flagDataUrl}}" alt="Drapeau" style="width:50px;height:34px;" />
        </td>
        <td class="header-center">
          <div class="republique">{{republique}}</div>
          <div class="divider"><div class="divider-line"></div><div class="divider-diamond"></div><div class="divider-line"></div></div>
          <div class="ministere">{{ministry}}</div>
          <div class="divider"><div class="divider-line"></div><div class="divider-diamond"></div><div class="divider-line"></div></div>
          <div class="school-name">{{schoolName}}</div>
          <div class="school-info">
            {{#if schoolSlogan}}« {{schoolSlogan}} » · {{/if}}{{schoolAddress}}{{#if schoolPhone}} · Tél : {{schoolPhone}}{{/if}}{{#if schoolEmail}} · Email : {{schoolEmail}}{{/if}}
          </div>
          {{#if schoolAuthorizationNumber}}
            <div class="school-info" style="margin-top:2px;">N° d'autorisation : {{schoolAuthorizationNumber}}</div>
          {{/if}}
        </td>
        <td class="header-right">
          {{#if schoolLogoUrl}}
            <img src="{{schoolLogoUrl}}" alt="Logo" style="max-width:60px;max-height:60px;object-fit:contain;" />
          {{else}}
            <div style="width:55px;height:55px;border:2px solid #0D1F6E;border-radius:50%;display:flex;align-items:center;justify-content:center;font-size:16px;font-weight:bold;color:#0D1F6E;margin:0 auto;">{{schoolAbbreviation}}</div>
          {{/if}}
        </td>
      </tr>
    </table>
  </div>

  <!-- Contract meta (référence + statut) — sous le header, à droite -->
  <div class="contract-meta">
    <div class="ref">Réf. {{contractReference}}</div>
    <p style="font-size:8pt;color:#888;">Émis le {{generatedAt}} à {{generatedTime}}</p>
    {{#if isSigned}}
      <span class="status-badge">✓ SIGNÉ</span>
    {{else}}
      <span class="status-badge unsigned">EN ATTENTE DE SIGNATURE</span>
    {{/if}}
  </div>

  <!-- Title -->
  <div class="contract-title">
    <h2>{{contractTypeLabel}}</h2>
  </div>

  <!-- Preamble -->
  <div class="section">
    <p style="font-size:10.5pt; text-align:justify;">
      Entre les soussignés, <strong>{{schoolName}}</strong>, établissement scolaire sis à
      {{schoolAddress}}, ci-après dénommé <em>« L\'Employeur »</em>,
    </p>
    <p style="font-size:10.5pt; text-align:justify; margin-top:8px;">
      Et <strong>{{civilite}} {{staffFullName}}</strong>, né(e) le {{staffBirthDate}},
      ci-après dénommé(e) <em>« L\'Employé(e) »</em>,
    </p>
    <p style="font-size:10.5pt; margin-top:8px;">
      Il a été convenu et arrêté ce qui suit :
    </p>
  </div>

  <!-- Articles du contrat générés dynamiquement -->
  ${articlesHtml}

  <!-- Signature Section -->
  <div class="signature-section">
    <div class="section-title">Signatures</div>
    <p style="font-size:10pt; color:#555; margin-bottom:16px;">
      Fait en deux (2) exemplaires originaux, dont un remis à chaque partie.
      Chaque partie reconnaît avoir lu et accepté les termes du présent contrat.
    </p>
    <div class="sig-grid">
      <!-- Employeur -->
      <div class="sig-box">
        <p class="sig-title">Pour l'Établissement (Employeur)</p>
        <p class="sig-name">{{employerSignerName}} — {{schoolName}}</p>
        {{#if isEmployerSigned}}
          <p class="sig-date">Signé le : {{employerSignedAt}}</p>
          {{#if employerSignatureData}}
            <img class="sig-image" src="{{employerSignatureData}}" alt="Signature employeur" />
          {{/if}}
        {{else}}
          <div class="sig-placeholder">Signature & cachet de l'établissement</div>
        {{/if}}
      </div>
      <!-- Employé -->
      <div class="sig-box">
        <p class="sig-title">L'Employé(e) — Lu et approuvé</p>
        <p class="sig-name">{{civilite}} {{staffFullName}}</p>
        {{#if isSigned}}
          <p class="sig-date">Signé le : {{signedAt}}</p>
          {{#if signatureData}}
            <img class="sig-image" src="{{signatureData}}" alt="Signature électronique" />
          {{/if}}
        {{else}}
          <div class="sig-placeholder">Signature de l'employé(e)</div>
        {{/if}}
      </div>
    </div>
  </div>

  <!-- Footer -->
  <div class="footer">
    <div class="footer-left">
      <p><strong>Academia Helm</strong> — Système de Gestion Scolaire</p>
      <p>Document généré automatiquement. Réf. : {{contractReference}}</p>
      <p>Vérification : {{verificationUrl}}</p>
    </div>
    {{#if qrCodeDataUrl}}
    <div class="footer-qr">
      <img src="{{qrCodeDataUrl}}" alt="QR Code de vérification" />
      <p>Scanner pour vérifier</p>
    </div>
    {{/if}}
  </div>

  <!-- ⭐ Pied de page officiel centré — pattern aligné avec module élèves -->
  <div class="footer-official">
    Document généré par Academia Helm — {{generatedAt}}
  </div>

</div>
</body>
</html>`;
  }
}
