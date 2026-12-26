/**
 * ============================================================================
 * STAFF PRISMA SERVICE - MODULE 5 (SCHEMA-ALIGNED v3)
 * ============================================================================
 *
 * Service aligné sur le schéma Prisma réel :
 * - Dual matricule: globalMatricule (Academia Helm) + tenantMatricule (école)
 * - employeeNumber kept as legacy internal reference
 * - roleType (ex category: PEDAGOGICAL→TEACHER, ADMIN→ADMIN, SUPPORT→SUPPORT)
 * - StaffDocument : { documentType, category, fileName, filePath, mimeType, validationStatus, ... }
 * - StaffPhoto : { originalUrl, hdUrl, thumbnailUrl }
 *
 * ============================================================================
 */

import { Injectable, NotFoundException, BadRequestException, Logger } from '@nestjs/common';
import * as bcrypt from 'bcryptjs';
import { PrismaService } from '../database/prisma.service';
import { StaffMatriculeService } from './staff-matricule.service';
import { StorageService } from '../common/services/storage.service';
import { StaffCredentialService } from './services/staff-credential.service';
import { prismaCreateDefaults, prismaUpdateDefaults, prismaCreateNoUpdatedAt } from '../common/utils/prisma-helpers';
import { BatchAssignLevelDto } from './dto/index';
import { AccessScope } from '../common/context/access-scope.service';
import { resolveSchoolLevelFilter } from '../common/context/resolve-school-level';
// ⭐ PERF 2026-12 — compression serveur des photos du personnel (plainte
//    « chargement > minutes ») : StaffPhoto original/hd/thumbnail valaient la
//    photo PLEINE TAILLE (382 Ko pour 13 lignes en prod) → liste RH lourde.
import { ImageOptimizationService } from '../media/image-optimization.service';
import { deriveDocumentPaieType, isValidStatutContractuel, STATUT_CONTRACTUEL_LABELS } from './services/employment-contract-templates';

// Mapping catégorie UI → roleType Prisma
const CATEGORY_TO_ROLE: Record<string, string> = {
  PEDAGOGICAL: 'TEACHER',
  ADMIN:       'ADMIN',
  SUPPORT:     'SUPPORT',
  TEACHER:     'TEACHER',
};

// Document type → category mapping (structured organization)
const DOC_TYPE_TO_CATEGORY: Record<string, string> = {
  CV:                 'EXPERIENCE',
  CNI:                'IDENTITE',
  PASSPORT:           'IDENTITE',
  BIRTH_CERTIFICATE:  'IDENTITE',
  DIPLOMA:            'DIPLOMES',
  CERTIFICATE:        'DIPLOMES',
  TRANSCRIPT:         'DIPLOMES',
  CONTRACT:           'ADMINISTRATIF',
  CNSS_CERTIFICATE:   'ADMINISTRATIF',
  MEDICAL_CERTIFICATE:'MEDICAL',
  WORK_PERMIT:        'ADMINISTRATIF',
  OTHER:              'GENERAL',
};

// Document categories for display
export const DOC_CATEGORIES = {
  IDENTITE:      { label: 'Pièces d\'identité',     icon: 'shield',    order: 1 },
  DIPLOMES:      { label: 'Diplômes & Certificats', icon: 'graduation',order: 2 },
  EXPERIENCE:    { label: 'Expérience professionnelle', icon: 'briefcase', order: 3 },
  ADMINISTRATIF: { label: 'Documents administratifs', icon: 'file',     order: 4 },
  MEDICAL:       { label: 'Documents médicaux',      icon: 'heart',     order: 5 },
  GENERAL:       { label: 'Autres documents',        icon: 'folder',    order: 6 },
} as const;

function generateEmployeeNumber(): string {
  const year = new Date().getFullYear().toString().slice(-2);
  const rand = Math.floor(Math.random() * 90000) + 10000;
  return `STF-${year}-${rand}`;
}

@Injectable()
export class StaffPrismaService {
  private readonly logger = new Logger(StaffPrismaService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly matriculeService: StaffMatriculeService,
    private readonly storageService: StorageService,
    private readonly credentialService: StaffCredentialService,
    private readonly imageOptimization: ImageOptimizationService,
  ) {}

  /**
   * Crée un membre du personnel avec matricules dual.
   */
  async createStaff(data: {
    tenantId: string;
    academicYearId?: string;
    // Champs wizard
    firstName: string;
    lastName: string;
    gender?: string;
    birthDate?: string | Date;
    phone?: string;
    email?: string;
    address?: string;
    position?: string;
    category?: string;     // PEDAGOGICAL / ADMIN / SUPPORT → mappé en roleType
    roleType?: string;     // Accepté directement si fourni
    status?: string;
    // Champs optionnels avancés
    staffCode?: string;    // Utilisé comme préfixe employeeNumber si fourni
    employeeNumber?: string;
    hireDate?: string | Date;
    qualifications?: string;
    notes?: string;
    department?: string;
  }) {
    // Générer un numéro d'employé si non fourni
    const employeeNumber = data.employeeNumber
      || data.staffCode
      || generateEmployeeNumber();

    // Vérifier l'unicité du numéro d'employé
    const existing = await this.prisma.staff.findUnique({
      where: { employeeNumber },
    });
    if (existing) {
      const newNumber = `${employeeNumber}-${Date.now().toString().slice(-4)}`;
      return this.doCreateStaff(data, newNumber);
    }

    return this.doCreateStaff(data, employeeNumber);
  }

  private async doCreateStaff(data: any, employeeNumber: string) {
    const roleType = data.roleType
      || CATEGORY_TO_ROLE[data.category || '']
      || 'TEACHER';

    // ⭐ Pré-validation : vérifier qu'aucun User n'existe déjà avec cet email.
    //    Sans cela, la création du staff réussit mais createCredentialsForStaff
    //    échoue silencieusement plus tard (l'utilisateur ne peut pas se
    //    connecter alors que tout semble OK). On remonte une erreur claire
    //    le plus tôt possible.
    if (data.email) {
      const existingUser = await this.prisma.user.findUnique({
        where: { email: data.email },
        select: { id: true, email: true },
      });
      if (existingUser) {
        throw new BadRequestException(
          `Un compte utilisateur existe déjà avec l'email "${data.email}". ` +
          'Impossible de créer une nouvelle fiche personnel avec cet email. ' +
          'Veuillez utiliser un email différent ou archiver le compte existant.',
        );
      }
    }

    // Generate dual matricules
    let globalMatricule: string | null = null;
    let tenantMatricule: string | null = null;
    try {
      const matricules = await this.matriculeService.generate(data.tenantId);
      globalMatricule = matricules.globalMatricule;
      tenantMatricule = matricules.tenantMatricule;
    } catch (error) {
      // If matricule generation fails, continue without it (will be generated later)
      console.error('Matricule generation failed:', error.message);
    }

    // Use tenantMatricule as employeeNumber (school-code based, e.g. AHACAD-26-00001)
    // Falls back to the provided employeeNumber if tenantMatricule generation failed
    const finalEmployeeNumber = tenantMatricule || employeeNumber;

    // ⭐ Statut contractuel (RH Bénin) — validation à la création : un salarié
    //    déclaré ne peut pas être enregistré sans numéro CNSS (spec backend).
    if (data.statutContractuel) {
      if (!isValidStatutContractuel(data.statutContractuel)) {
        throw new BadRequestException(`Statut contractuel invalide : ${data.statutContractuel}`);
      }
      if (data.statutContractuel === 'SALARIE_DECLARE' && !data.cnssNumber) {
        throw new BadRequestException(
          'Un salarié déclaré à la CNSS ne peut pas être enregistré sans numéro CNSS. ' +
          'Renseignez le numéro CNSS (ou utilisez le statut « salarié non déclaré » puis régularisez).',
        );
      }
    }

    const created = await this.prisma.staff.create({
      data: {
        ...prismaCreateDefaults(),
        tenantId:       data.tenantId,
        academicYearId: data.academicYearId || null,
        schoolLevelId:  data.schoolLevelId || null,
        employeeNumber: finalEmployeeNumber,
        globalMatricule,
        tenantMatricule,
        firstName:      data.firstName,
        lastName:       data.lastName,
        gender:         data.gender || null,
        birthDate:      data.birthDate ? new Date(data.birthDate) : null,
        phone:          data.phone || null,
        email:          data.email || null,
        address:        data.address || null,
        position:       data.position || null,
        department:     data.department || null,
        roleType,
        hireDate:       data.hireDate ? new Date(data.hireDate) : new Date(),
        status:         data.status || 'PENDING_HIRE',
        qualifications: data.qualifications || null,
        notes:          data.notes || null,
        // ⭐ Statut contractuel + champs conditionnels (RH Bénin)
        statutContractuel: data.statutContractuel || null,
        documentPaieType: deriveDocumentPaieType(data.statutContractuel) || null,
        cnssNumber: data.cnssNumber || null,
        ifuNumber: data.ifuNumber || null,
        cnssDeclarationDate: data.statutContractuel === 'SALARIE_DECLARE' && data.cnssNumber ? new Date() : null,
        prestationPaymentMode: data.statutContractuel === 'PRESTATAIRE_SERVICE' ? (data.prestationPaymentMode || null) : null,
        prestationAmount: data.statutContractuel === 'PRESTATAIRE_SERVICE' ? (data.prestationAmount ?? null) : null,
        statutContractuelLockedAt: data.statutContractuel ? new Date() : null,
        // ⭐ FIX 2026-12-26 — Langues enseignées (null = pistes par défaut)
        assignedLanguages: this.normalizeAssignedLanguages(data.assignedLanguages),
      },
    });

    // ─── Pont HR → Pédagogie ──
    // Si le staff créé est un enseignant (roleType=TEACHER),
    // créer automatiquement un enregistrement Teacher dans le module Pédagogie
    // pour qu'il apparaisse dans les affectations de classes.
    // Si aucun schoolLevelId n'est fourni, on cherche un niveau par défaut.
    if (roleType === 'TEACHER') {
      try {
        const existingTeacher = await this.prisma.teacher.findFirst({
          where: {
            tenantId: data.tenantId,
            OR: [
              ...(data.email ? [{ email: data.email }] : []),
              { matricule: finalEmployeeNumber },
            ],
          },
        });

        if (!existingTeacher) {
          // Resolve schoolLevelId — if staff doesn't have one, find a default
          let schoolLevelId = data.schoolLevelId || created.schoolLevelId;
          if (!schoolLevelId) {
            const anyLevel = await this.prisma.schoolLevel.findFirst({
              where: { tenantId: data.tenantId },
              select: { id: true },
            });
            schoolLevelId = anyLevel?.id || null;
          }

          if (schoolLevelId) {
            await this.prisma.teacher.create({
              data: {
                tenantId: data.tenantId,
                schoolLevelId,
                matricule: finalEmployeeNumber,
                firstName: data.firstName,
                lastName: data.lastName,
                gender: data.gender || null,
                dateOfBirth: data.birthDate ? new Date(data.birthDate) : null,
                phone: data.phone || null,
                email: data.email || null,
                address: data.address || null,
                position: data.position || 'Enseignant',
                qualifications: data.qualifications || null,
                hireDate: data.hireDate ? new Date(data.hireDate) : new Date(),
                contractType: data.contractType || null,
                status: 'active',
                academicYearId: data.academicYearId || null,
                assignedLanguages: this.normalizeAssignedLanguages(data.assignedLanguages),
              },
            });
            this.logger.log(`Teacher auto-created in pedagogy for staff ${created.id} (${data.firstName} ${data.lastName})`);
          } else {
            this.logger.warn(`Could not auto-create Teacher for staff ${created.id}: no schoolLevelId and no default level found for tenant`);
          }
        }
      } catch (err: any) {
        this.logger.warn(`Failed to auto-create Teacher in pedagogy: ${err.message}`);
      }
    }

    // Retourner avec staffCode alias pour compatibilité frontend
    return {
      ...created,
      staffCode: created.employeeNumber,
      category: data.category || 'PEDAGOGICAL',
    };
  }

  /**
   * Récupère tous les membres du personnel
   */
  async findAllStaff(tenantId: string, filters?: {
    academicYearId?: string;
    category?: string;
    status?: string;
    levelAssigned?: string;
    includePromoter?: boolean;
  }, scope?: AccessScope | null) {
    // ⭐ LOT 225 (exigence promoteur) — « il faut que son nom figure parmi les
    //    membres du personnel pour qu'on puisse le donner dans l'application
    //    comme étant le directeur » : quand includePromoter=true (RH >
    //    Administration, modal « Affecter un poste administratif »), la fiche
    //    Staff du PROMOTEUR est CRÉÉE AUTOMATIQUEMENT si elle n'existe pas
    //    encore, à partir du compte User promoteur de l'école. Aucune école
    //    n'a donc de manipulation à faire : le promoteur apparaît aussitôt
    //    dans la liste du personnel et peut être affecté directeur d'un
    //    niveau. Best-effort : un échec de création ne bloque pas la liste.
    if (filters?.includePromoter) {
      try {
        const existingPromoter = await this.prisma.staff.findFirst({
          where: { tenantId, roleType: 'PROMOTEUR' },
          select: { id: true },
        });
        if (!existingPromoter) {
          const promoterUser = await this.prisma.user.findFirst({
            where: {
              tenantId,
              role: { in: ['PROMOTER', 'PROMOTEUR', 'SCHOOL_OWNER'] },
            },
            // ⚠️ le modèle User n'a PAS de champ phone — ne pas le sélectionner
            select: { firstName: true, lastName: true, email: true },
            orderBy: { createdAt: 'asc' },
          });
          if (promoterUser) {
            // employeeNumber est REQUIS et UNIQUE : code déterministe + repli
            // aléatoire en cas de collision (jamais bloquant).
            const base = `PROM-${String(tenantId).slice(0, 8).toUpperCase()}`;
            let promoted: { id: string } | null = null;
            for (const suffix of ['-0001', `-${Date.now().toString(36).toUpperCase()}`, `-${Math.random().toString(36).slice(2, 8).toUpperCase()}`]) {
              try {
                promoted = await this.prisma.staff.create({
                  data: {
                    tenantId,
                    employeeNumber: `${base}${suffix}`,
                    firstName: promoterUser.firstName || 'Promoteur',
                    lastName: promoterUser.lastName || '',
                    email: promoterUser.email,
                    roleType: 'PROMOTEUR',
                    position: 'Promoteur / Fondateur',
                    status: 'ACTIVE',
                  },
                  select: { id: true },
                });
                break;
              } catch (e: any) {
                if (!String(e?.message || '').includes('Unique constraint')) throw e;
              }
            }
            if (promoted) {
              this.logger.log(`Fiche Staff PROMOTEUR créée automatiquement (${promoted.id}) pour le tenant ${tenantId}`);
            }
          }
        }
      } catch (err) {
        this.logger.warn(`Auto-création fiche promoteur impossible (non bloquant): ${err?.message || err}`);
      }
    }

    const where: any = { tenantId };
    // Exclure le PROMOTEUR par défaut du comptage et de la liste du personnel
    // (il est le responsable, pas un employé compté dans l'effectif).
    // Si includePromoter=true ET que le promoteur est ACTIVE (non ARCHIVED),
    // on l'inclut. S'il est ARCHIVED, il reste exclu même avec includePromoter=true.
    if (filters?.includePromoter) {
      // Inclure le promoteur seulement s'il n'est pas ARCHIVED
      where.OR = [
        { roleType: { not: 'PROMOTEUR' } },
        { roleType: 'PROMOTEUR', status: { not: 'ARCHIVED' } },
      ];
    } else {
      where.roleType = { not: 'PROMOTEUR' };
    }

    // ─── Exclure également par email : si un User avec role PROMOTER a le même email ──
    // (sécurité : au cas où le promoteur a un roleType différent de 'PROMOTEUR')
    if (!filters?.includePromoter) {
      try {
        const promoterUsers = await this.prisma.user.findMany({
          where: {
            tenantId,
            role: { in: ['PROMOTER', 'PROMOTEUR', 'SCHOOL_OWNER', 'SUPER_DIRECTOR'] },
            email: { not: null },
          },
          select: { email: true },
        });
        const promoterEmails = promoterUsers
          .map((u) => u.email)
          .filter((e): e is string => !!e);

        if (promoterEmails.length > 0) {
          where.email = { notIn: promoterEmails };
        }
      } catch {
        // Si la requête échoue, on continue sans l'exclusion par email
      }
    }

    if (filters?.academicYearId) where.academicYearId = filters.academicYearId;

    // ⭐ 2026-12-18 (retour promoteur) — PÉRIMÈTRE NIVEAU SCOLAIRE : un
    //    directeur maternelle+primaire (ou secrétaire de sa tranche) ne doit
    //    voir que le personnel de SA tranche — fini le personnel du secondaire
    //    affiché dans son module RH. Le promoteur reste transverse.
    //    L'intersection filtre client ∩ scope suit le même pattern que
    //    StudentsPrismaService.getStudentStatistics.
    let scopeLevelIds: string[] | null = null;
    if (scope?.resolved && !scope.allLevels && Array.isArray(scope.levelIds) && scope.levelIds.length > 0) {
      scopeLevelIds = scope.levelIds;
    }
    if (filters?.levelAssigned) {
      const resolvedIds = await resolveSchoolLevelFilter(this.prisma, tenantId, filters.levelAssigned);
      if (resolvedIds?.length) {
        if (scopeLevelIds) {
          const allowed = new Set(scopeLevelIds);
          const inter = resolvedIds.filter((id) => allowed.has(id));
          scopeLevelIds = inter.length > 0 ? inter : scopeLevelIds;
        } else {
          scopeLevelIds = resolvedIds;
        }
      }
    }
    if (scopeLevelIds?.length) {
      where.schoolLevelId = { in: scopeLevelIds };
    }
    // (l'ancien filtre direct levelAssigned est absorbé par l'intersection ci-dessus)
    // ⭐ 22/11/2026 — BROUILLONS D'EMBAUCHE (retour promoteur) : les staff créés
    //    par le wizard interrompu (ONBOARDING_DRAFT) ne sont PAS des
    //    collaborateurs « en attente » — ils n'apparaissent JAMAIS dans la
    //    liste/grille par défaut ni dans les KPIs. Ils sont visibles
    //    uniquement via le filtre explicite status=ONBOARDING_DRAFT (section
    //    « Embauches en cours » de l'onglet Collaborateurs), où ils peuvent
    //    être repris ou abandonnés.
    if (filters?.status && filters.status !== 'ALL') {
      where.status = filters.status;
    } else {
      where.status = { not: 'ONBOARDING_DRAFT' };
    }
    if (filters?.category) {
      // Mapper category UI → roleType
      const role = CATEGORY_TO_ROLE[filters.category];
      if (role) {
        // Si on inclut le promoteur, on filtre par catégorie spécifique
        // Sinon, on filtre par catégorie ET on exclut PROMOTEUR
        if (filters.includePromoter) {
          where.roleType = { in: [role] };
        } else {
          where.roleType = { in: [role], not: 'PROMOTEUR' };
        }
      }
    }
    // (l'ancien filtre direct `where.schoolLevelId = filters.levelAssigned` est
    //  absorbé par l'intersection filtre ∩ scope ci-dessus — un UUID brut reste
    //  résolu via resolveSchoolLevelFilter avant application)

    const staff = await this.prisma.staff.findMany({
      where,
      include: {
        contracts: {
          where: { status: { in: ['ACTIVE', 'PENDING'] } },
          orderBy: { startDate: 'desc' },
          take: 1,
          // ⭐ PERF 2026-12 — `terms` exclu de la LISTE : blob JSON du contrat
          //    complet (28 Ko/contrat constaté — 173 Ko pour 13 lignes). La
          //    liste n'expose que les métadonnées (type, statuts, dates,
          //    signature) ; le détail du contrat reste sur les endpoints
          //    contrats (fiche + PDF).
          select: {
            id: true,
            tenantId: true,
            academicYearId: true,
            schoolLevelId: true,
            staffId: true,
            templateId: true,
            contractType: true,
            statutContractuel: true,
            documentPaieType: true,
            prestationPaymentMode: true,
            prestationAmount: true,
            cddMotif: true,
            cddRenouvellements: true,
            cddChainId: true,
            periodeEssaiMois: true,
            justificationStatut: true,
            needsRequalification: true,
            requalifieDepuis: true,
            startDate: true,
            endDate: true,
            baseSalary: true,
            paymentMode: true,
            status: true,
            signedAt: true,
            signedBy: true,
            terminatedAt: true,
            terminationReason: true,
            createdAt: true,
            updatedAt: true,
          },
        },
        // ⭐ PERF 2026-12 — la LISTE ne lit que documentType (badges UI) :
        //    filePath transportait le PDF ENTIER en base64 (117 Ko constaté
        //    pour une CNI) dans chaque ligne de liste → des centaines de Ko
        //    par réponse. La fiche détaillée + l'endpoint dédié
        //    /hr/staff/:id/documents continuent de servir le contenu.
        documents: {
          orderBy: { createdAt: 'desc' },
          select: {
            id: true,
            staffId: true,
            tenantId: true,
            academicYearId: true,
            schoolLevelId: true,
            documentType: true,
            fileName: true,
            fileSize: true,
            mimeType: true,
            validated: true,
            uploadedBy: true,
            createdAt: true,
            updatedAt: true,
          },
        },
        // ⭐ FIX PERF 2026-09-21 : ne sélectionner QUE la vignette — la liste
        //    renvoyait originalUrl + hdUrl + thumbnailUrl (3 copies base64 de
        //    ~70 Ko chacune quand la photo est une data-URL) alors qu'aucun
        //    composant ne lit autre chose que `photoUrl` (mappé depuis
        //    thumbnailUrl). La fiche détaillée (findStaffById) garde photo: true.
        photo: { select: { thumbnailUrl: true } },
        schoolLevel: { select: { id: true, name: true, code: true } },
      },
      orderBy: { lastName: 'asc' },
    });

    // ⭐ 2026-11-23 — PRESENCE DE COMPTE UTILISATEUR (envoi d'identifiants en
    //    masse — RH > Administration) : un staff « a déjà ses identifiants »
    //    dès qu'un User existe avec son email (la liaison Staff↔User se fait
    //    par email — même règle que StaffCredentialService). Une seule requête
    //    batch pour toute la liste, exposée via `hasUserAccount`.
    const staffEmails = staff
      .map((s: any) => (typeof s.email === 'string' ? s.email.trim().toLowerCase() : null))
      .filter((e: string | null): e is string => !!e);
    const accountEmails = new Set<string>();
    if (staffEmails.length > 0) {
      try {
        const accountUsers = await this.prisma.user.findMany({
          where: { email: { in: staffEmails } },
          select: { email: true },
        });
        accountUsers.forEach((u) => {
          if (u.email) accountEmails.add(u.email.toLowerCase());
        });
      } catch {
        // Non bloquant — la liste reste servie sans l'indicateur
      }
    }

    // Ajouter staffCode et category aliases pour compatibilité frontend
    // Resolve photo URLs for R2/S3 storage (thumbnailUrl is a storage key, not a full URL)
    // ⭐ FIX PERF 2026-09-21 (suite) : l'objet `photo` brut est retiré de la
    //    réponse — la vignette base64 était servie EN DOUBLE (photo.thumbnailUrl
    //    + photoUrl mappé) alors qu'aucun composant ne lit `s.photo` depuis la
    //    liste (tous utilisent photoUrl ; la fiche détaillée garde photo: true).
    return Promise.all(staff.map(async (s) => {
      const { photo, ...rest } = s as any;
      return {
        ...rest,
        staffCode: s.employeeNumber,
        category: Object.entries(CATEGORY_TO_ROLE).find(([, v]) => v === s.roleType)?.[0] || s.roleType,
        photoUrl: photo?.thumbnailUrl
          ? await this.storageService.resolveFileUrl(photo.thumbnailUrl)
          : null,
        // ⭐ 2026-11-23 — « a déjà un compte utilisateur » (badge « Sans
        //    identifiants » + cible de l'envoi en masse côté RH > Administration)
        hasUserAccount: !!(typeof s.email === 'string' && accountEmails.has(s.email.trim().toLowerCase())),
      };
    }));
  }

  /**
   * Récupère un membre du personnel par ID
   */
  async findStaffById(id: string, tenantId: string) {
    const staff = await this.prisma.staff.findFirst({
      where: { id, tenantId },
      include: {
        contracts: { orderBy: { startDate: 'desc' } },
        documents: { orderBy: [{ category: 'asc' }, { createdAt: 'desc' }] },
        attendance: { take: 30, orderBy: { date: 'desc' } },
        evaluations: { take: 10, orderBy: { createdAt: 'desc' } },
        trainings: { orderBy: { createdAt: 'desc' } },
        photo: true,
        schoolLevel: { select: { id: true, name: true, code: true } },
      },
    });

    if (!staff) {
      throw new NotFoundException(`Staff with ID ${id} not found`);
    }

    // Resolve photo URLs for R2/S3 storage
    const resolvedPhotoUrl = staff.photo?.thumbnailUrl
      ? await this.storageService.resolveFileUrl(staff.photo.thumbnailUrl)
      : null;

    // ⭐ Charger le compte utilisateur + tous les rôles attribués (multi-rôles)
    // pour affichage dans la fiche RH (section Identifiants de connexion).
    // On cherche l'utilisateur par email (clé de correspondance staff ↔ user).
    let userAccount: any = null;
    if (staff.email) {
      const normalizedEmail = staff.email.trim().toLowerCase();
      const user = await this.prisma.user.findFirst({
        where: { email: normalizedEmail },
        select: {
          id: true,
          email: true,
          role: true,
          status: true,
          firstName: true,
          lastName: true,
          userRoles: {
            include: {
              role: {
                select: { id: true, name: true, description: true, isSystemRole: true },
              },
            },
          },
        },
      });
      if (user) {
        userAccount = {
          id: user.id,
          email: user.email,
          primaryRole: user.role,
          status: user.status,
          roles: user.userRoles.map((ur) => ({
            id: ur.role.id,
            name: ur.role.name,
            description: ur.role.description,
            isSystemRole: ur.role.isSystemRole,
          })),
        };
      }
    }

    return {
      ...staff,
      staffCode: staff.employeeNumber,
      category: Object.entries(CATEGORY_TO_ROLE).find(([, v]) => v === staff.roleType)?.[0] || staff.roleType,
      photoUrl: resolvedPhotoUrl,
      userAccount,
    };
  }

  /**
   * ⭐ FIX 2026-12-26 — Normalise les langues enseignées (Staff.assignedLanguages
   * / Teacher.assignedLanguages — Json) : filtre sur les codes valides FR/EN et
   * déduplique ; tableau vide ou invalide → null (convention : null = pistes
   * par défaut selon l'option bilingue — cf. schéma Prisma L5728-5730).
   * Même règle que batchAssignLevel (L1779-1783) pour rester cohérent entre
   * le modal unitaire et l'affectation en masse.
   */
  private normalizeAssignedLanguages(value: unknown): string[] | null {
    if (!Array.isArray(value)) return null;
    const valid = Array.from(
      new Set(value.filter((l): l is string => l === 'FR' || l === 'EN')),
    );
    return valid.length > 0 ? valid : null;
  }

  /**
   * Met à jour un membre du personnel
   */
  async updateStaff(id: string, tenantId: string, data: any) {
    const staff: any = await this.findStaffById(id, tenantId);

    // Mapper les champs UI vers Prisma
    const updateData: any = {};

    // Only include fields that are explicitly provided
    const allowedFields = [
      'firstName', 'lastName', 'gender', 'dateOfBirth', 'birthDate',
      'phone', 'email', 'address', 'position', 'department',
      'hireDate', 'contractType', 'status', 'qualifications', 'notes',
      'academicYearId', 'schoolLevelId',
      'nationality', 'maritalStatus', 'numberOfChildren',
      'nationalId', 'cnssNumber', 'ifuNumber',
      'prestationPaymentMode', 'prestationAmount', 'cnssDeclarationDate',
      'terminationType', 'noticePeriodDays',
    ];

    // ⭐ Statut contractuel — VERROUILLÉ après définition : un changement en cours
    //    d'année a des implications légales (CNSS, ITS, AIB) et passe uniquement
    //    par la procédure tracée POST :id/statut-contractuel/change.
    if (data.statutContractuel !== undefined && data.statutContractuel !== null && data.statutContractuel !== '') {
      if (staff.statutContractuel && staff.statutContractuel !== data.statutContractuel) {
        // ⭐ 22/11/2026 — EXCEPTION BROUILLON D'EMBAUCHE (retour promoteur) :
        //    pendant le wizard d'embauche, le personnel est PENDING_HIRE et son
        //    contrat (s'il existe) n'est pas encore signé — l'RH doit pouvoir
        //    revenir sur l'étape 2 et CORRIGER librement le statut choisi par
        //    erreur (« le système refuse » était bloquant). Le verrou légal reste
        //    intégral dès que le profil est finalisé (contrat signé/actif ou
        //    personnel ACTIF) — la procédure tracée reprend alors le relais.
        const isOnboardingDraft =
          staff.status === 'PENDING_HIRE' &&
          !(await this.prisma.contract.findFirst({
            where: {
              staffId: id,
              tenantId,
              OR: [{ signedAt: { not: null } }, { status: 'ACTIVE' }],
            },
            select: { id: true },
          }));
        if (!isOnboardingDraft) {
          throw new BadRequestException(
            `Le statut contractuel de ce personnel est déjà « ${STATUT_CONTRACTUEL_LABELS[staff.statutContractuel] || staff.statutContractuel} » et ne peut pas être modifié par édition directe. ` +
            'Utilisez la procédure tracée de changement de statut (date d\u2019effet + justification).',
          );
        }
        // Correction de brouillon autorisée : on repart d'un état cohérent —
        // les champs propres au statut quitté sont purgés (ex. quitter
        // PRESTATAIRE_SERVICE → prestationPaymentMode/prestationAmount null).
        if (staff.statutContractuel === 'PRESTATAIRE_SERVICE' && data.statutContractuel !== 'PRESTATAIRE_SERVICE') {
          updateData.prestationPaymentMode = null;
          updateData.prestationAmount = null;
        }
      }
      if (!isValidStatutContractuel(data.statutContractuel)) {
        throw new BadRequestException(`Statut contractuel invalide : ${data.statutContractuel}`);
      }
      // Définition initiale (wizard étape 2) : le document de paie est DÉRIVÉ,
      // jamais saisi manuellement.
      updateData.statutContractuel = data.statutContractuel;
      updateData.documentPaieType = deriveDocumentPaieType(data.statutContractuel) || null;
      updateData.statutContractuelLockedAt = new Date();
    }

    for (const field of allowedFields) {
      if (data[field] !== undefined) {
        updateData[field] = data[field];
      }
    }

    // ⭐ FIX 2026-12-26 — Langues enseignées : le modal RH → Administration
    //    « Affecter / Modifier l'affectation » envoie assignedLanguages en
    //    PUT /hr/staff/:id. Hors liste allowedFields (Json validé par le DTO
    //    + normalisation dédiée ici, identique à batchAssignLevel).
    if (data.assignedLanguages !== undefined) {
      updateData.assignedLanguages = this.normalizeAssignedLanguages(data.assignedLanguages);
    }

    // Special field mappings
    if (data.category) {
      updateData.roleType = CATEGORY_TO_ROLE[data.category] || data.category;
      delete updateData.category; // Not a Prisma field
    }
    if (data.roleType) {
      updateData.roleType = data.roleType;
    }

    // Handle date fields — convert empty strings to null, valid strings to Date
    const dateFields = ['birthDate', 'dateOfBirth', 'hireDate', 'terminatedAt', 'lastWorkingDate', 'cnssDeclarationDate'];
    for (const df of dateFields) {
      if (df in updateData) {
        if (updateData[df] === '' || updateData[df] === null || updateData[df] === undefined) {
          updateData[df] = null;
        } else {
          updateData[df] = new Date(updateData[df]);
        }
      }
    }

    // ⭐ Date de déclaration CNSS automatique : dès qu'un numéro CNSS est
    //    renseigné pour un salarié déclaré sans date de déclaration
    if (updateData.cnssNumber && staff.statutContractuel === 'SALARIE_DECLARE' && !staff.cnssDeclarationDate && !updateData.cnssDeclarationDate) {
      updateData.cnssDeclarationDate = new Date();
    }

    // prestationAmount : nombre ou null
    if ('prestationAmount' in updateData) {
      const amt = Number(updateData.prestationAmount);
      updateData.prestationAmount = (!isNaN(amt) && amt > 0) ? amt : null;
    }

    // Handle integer fields — convert empty strings to null
    if ('numberOfChildren' in updateData) {
      if (updateData.numberOfChildren === '' || updateData.numberOfChildren === null || updateData.numberOfChildren === undefined) {
        updateData.numberOfChildren = null;
      } else {
        updateData.numberOfChildren = parseInt(updateData.numberOfChildren, 10) || null;
      }
    }

    // Handle terminationDetails (JSON field)
    if (data.terminationDetails !== undefined) {
      if (typeof data.terminationDetails === 'string' && data.terminationDetails.trim() !== '') {
        try {
          updateData.terminationDetails = JSON.parse(data.terminationDetails);
        } catch {
          updateData.terminationDetails = { note: data.terminationDetails };
        }
      } else if (typeof data.terminationDetails === 'object') {
        updateData.terminationDetails = data.terminationDetails;
      } else {
        updateData.terminationDetails = null;
      }
    }

    if (data.salary !== undefined) {
      updateData.salary = data.salary;
    }
    if (data.bankDetails !== undefined) {
      updateData.bankDetails = data.bankDetails;
    }
    if (data.emergencyContact !== undefined) {
      // Accept both object and string formats
      if (typeof data.emergencyContact === 'string' && data.emergencyContact.trim() !== '') {
        try {
          updateData.emergencyContact = JSON.parse(data.emergencyContact);
        } catch {
          // Store as a structured object with the free-form string
          updateData.emergencyContact = { note: data.emergencyContact };
        }
      } else if (typeof data.emergencyContact === 'object') {
        updateData.emergencyContact = data.emergencyContact;
      } else {
        updateData.emergencyContact = null;
      }
    }

    // Resolve EducationLevel ID → SchoolLevel ID if schoolLevelId is provided (non-null)
    // The frontend may send an EducationLevel ID from /settings/education/structure
    if (updateData.schoolLevelId && typeof updateData.schoolLevelId === 'string') {
      updateData.schoolLevelId = await this.resolveSchoolLevelId(updateData.schoolLevelId);
    }

    // Do NOT allow changing employeeNumber, globalMatricule, or tenantMatricule via update
    delete updateData.employeeNumber;
    delete updateData.globalMatricule;
    delete updateData.tenantMatricule;
    delete updateData.tenantId;

    return this.prisma.staff
      .update({
        where: { id },
        data: { ...prismaUpdateDefaults(), ...updateData },
      })
      .then(async (updated) => {
        // ⭐ 2026-11-23 — MIROIR PÉDAGOGIE : quand le poste (ou le niveau) d'un
        //    enseignant change (module Personnel → Administration → affectation
        //    enseignante, modals « Affecter un enseignant » / « Modifier
        //    l'affectation »), le miroir Teacher utilisé par Pédagogie (titre
        //    « Professeur de X » affiché devant le nom dans les modals
        //    d'affectation par classe) doit suivre immédiatement — sinon il
        //    garderait l'ancienne valeur jusqu'à la prochaine synchronisation
        //    manuelle. Best-effort : JAMAIS bloquant pour la mise à jour RH.
        if (
          updated.roleType === 'TEACHER' &&
          (updateData.position !== undefined ||
            updateData.schoolLevelId !== undefined ||
            updateData.roleType !== undefined ||
            updateData.assignedLanguages !== undefined ||
            // ⭐ LOT 222 — l'EMAIL fait partie des champs miroités : c'est LA
            //    clé de résolution du portail enseignant (matricule →
            //    teachers.email → compte User). Une dérive staff.email ≠
            //    teachers.email rendait le mot de passe régénéré inutilisable
            //    (connexion résolue sur l'ancien compte — cas réel Joseph
            //    CHALLA, CSP Mon Avenir Plus N'Dali, 2026-12-06).
            updateData.email !== undefined)
        ) {
          try {
            await this.syncTeacherMirrorOnUpdate(updated, tenantId, updateData);
          } catch (err: any) {
            this.logger.warn(
              `syncTeacherMirrorOnUpdate(${id}) non bloquant : ${err?.message}`,
            );
          }
        }
        return updated;
      });
  }

  /**
   * ⭐ 2026-11-23 — Met à jour le MIROIR Teacher (module Pédagogie) d'un staff
   * enseignant après updateStaff (best-effort, jamais bloquant).
   * Même logique d'appariement que syncTeachersToPedagogy : par email, sinon
   * par matricule (tenantMatricule/employeeNumber).
   */
  private async syncTeacherMirrorOnUpdate(
    staff: any,
    tenantId: string,
    updateData: any,
  ) {
    const matricule = staff.tenantMatricule || staff.employeeNumber;
    // ⭐ LOT 222 — priorité au MATRICULE (identité stable) : après un
    //    changement d'email, la recherche par l'ancienne adresse ne matche
    //    plus, et matcher par la NOUVELLE adresse pourrait tomber sur un
    //    autre teacher utilisant déjà cette adresse → on n'écraserait pas
    //    le bon miroir. Matricule d'abord, email en repli.
    let mirror: { id: string } | null = null;
    if (matricule) {
      mirror = await this.prisma.teacher.findFirst({
        where: { tenantId, matricule },
        select: { id: true },
      });
    }
    if (!mirror && staff.email) {
      mirror = await this.prisma.teacher.findFirst({
        where: { tenantId, email: staff.email },
        select: { id: true },
      });
    }
    if (!mirror) return;

    const mirrorData: any = {};
    // ⭐ LOT 222 — EMAIL : suit le staff (chaîne vide → null). Le miroir
    //    est retrouvé par matricule même après le changement d'adresse,
    //    donc la nouvelle valeur est bien propagée.
    if (updateData.email !== undefined) {
      const em =
        typeof updateData.email === 'string' ? updateData.email.trim().toLowerCase() : null;
      mirrorData.email = em || null;
    }
    // Poste (« Professeur de Français », « Instituteur(trice) du Primaire »…) :
    // suit le staff, y compris l'effacement (chaîne vide → null → pas de titre).
    if (updateData.position !== undefined) {
      const pos =
        typeof updateData.position === 'string' ? updateData.position.trim() : updateData.position;
      mirrorData.position = pos || null;
    }
    // Niveau : Teacher.schoolLevelId est NOT NULL — on ne recopie qu'une
    // valeur NON NULLE (désaffectation niveau → le miroir garde son niveau).
    if (updateData.schoolLevelId) {
      mirrorData.schoolLevelId = updateData.schoolLevelId;
    }
    // ⭐ FIX 2026-12-26 — Langues enseignées (piste FR/EN en Pédagogie) : suit
    //    le staff, y compris l'effacement (null → le consommateur Pédagogie
    //    applique sa convention par défaut). Sans cette synchro, le modal
    //    « Modifier l'affectation » mettrait à jour Staff mais le filtre FR/EN
    //    de Pédagogie garderait l'ancienne piste jusqu'à la prochaine sync.
    if (updateData.assignedLanguages !== undefined) {
      mirrorData.assignedLanguages = updateData.assignedLanguages;
    }
    // Nouvel enseignant (roleType passé à TEACHER) : le miroir reste actif.
    if (updateData.roleType === 'TEACHER') {
      mirrorData.status = 'active';
    }
    if (Object.keys(mirrorData).length === 0) return;

    await this.prisma.teacher.update({
      where: { id: mirror.id },
      data: mirrorData,
    });
    this.logger.log(
      `Miroir Teacher ${mirror.id} synchronisé (poste: ${mirrorData.position ?? 'inchangé'}${mirrorData.email !== undefined ? `, email: ${mirrorData.email ?? 'null'}` : ''})`,
    );
  }

  /**
   * Archive un membre du personnel (soft delete)
   */
  async archiveStaff(id: string, tenantId: string) {
    await this.findStaffById(id, tenantId);
    return this.prisma.staff.update({
      where: { id },
      data: { ...prismaUpdateDefaults(), status: 'INACTIVE' },
    });
  }

  /**
   * ⭐ Procédure tracée de changement de statut contractuel (RH Bénin).
   * Le statut est verrouillé après la création du profil : un changement a des
   * implications légales réelles (CNSS, ITS, AIB) et exige une action explicite
   * avec date d'effet et justification — jamais une simple édition de champ.
   * Trace : staff_statut_changes + avenant STATUS_CHANGE sur le contrat actif.
   */
  async changeStatutContractuel(
    id: string,
    tenantId: string,
    data: {
      newStatut: string;
      effectiveDate: string | Date;
      justification: string;
      performedBy?: string;
      performedByEmail?: string;
    },
  ) {
    const staff: any = await this.findStaffById(id, tenantId);

    if (!isValidStatutContractuel(data.newStatut)) {
      throw new BadRequestException(`Statut contractuel invalide : ${data.newStatut}`);
    }
    if (staff.statutContractuel === data.newStatut) {
      throw new BadRequestException(
        `Le statut contractuel de ce personnel est déjà « ${STATUT_CONTRACTUEL_LABELS[data.newStatut] || data.newStatut} ».`,
      );
    }
    // Cohérence : on ne peut pas déclarer un salarié à la CNSS sans numéro CNSS
    if (data.newStatut === 'SALARIE_DECLARE' && !staff.cnssNumber) {
      throw new BadRequestException(
        'Renseignez d\u2019abord le numéro CNSS sur la fiche de ce personnel avant de le déclarer comme salarié déclaré.',
      );
    }

    const effective = new Date(data.effectiveDate);
    const documentPaieType = deriveDocumentPaieType(data.newStatut);

    const change = await this.prisma.$transaction(async (tx) => {
      // 1. Trace du changement (staff_statut_changes)
      const record = await tx.staffStatutChange.create({
        data: {
          tenantId,
          staffId: id,
          previousStatut: staff.statutContractuel || null,
          newStatut: data.newStatut,
          effectiveDate: effective,
          justification: data.justification,
          performedBy: data.performedBy || null,
          performedByEmail: data.performedByEmail || null,
        },
      });

      // 2. Mise à jour de la fiche personnel (statut + document dérivé + verrou)
      const staffPatch: any = {
        ...prismaUpdateDefaults(),
        statutContractuel: data.newStatut,
        documentPaieType: documentPaieType || null,
        statutContractuelLockedAt: new Date(),
      };
      if (data.newStatut === 'SALARIE_DECLARE' && !staff.cnssDeclarationDate) {
        staffPatch.cnssDeclarationDate = new Date();
      }
      if (data.newStatut !== 'PRESTATAIRE_SERVICE') {
        staffPatch.prestationPaymentMode = null;
        staffPatch.prestationAmount = null;
      }
      await tx.staff.update({ where: { id }, data: staffPatch });

      // 3. Avenant STATUS_CHANGE sur le contrat le plus récent (traçabilité
      //    contractuelle) + miroir du statut si le contrat n'est pas encore signé
      const activeContract = await tx.contract.findFirst({
        where: { staffId: id, tenantId, status: { in: ['ACTIVE', 'PENDING', 'DRAFT'] } },
        orderBy: { createdAt: 'desc' },
      });
      if (activeContract) {
        await tx.contractAmendment.create({
          data: {
            ...prismaCreateDefaults(),
            tenantId,
            contractId: activeContract.id,
            amendmentType: 'STATUS_CHANGE',
            description:
              `Changement de statut contractuel : ${staff.statutContractuel || '(non défini)'} → ${data.newStatut}. ` +
              `Justification : ${data.justification}`,
            previousValue: staff.statutContractuel || null,
            newValue: data.newStatut,
            effectiveDate: effective,
            status: 'ACTIVE',
          },
        }).catch(() => null);

        if (!activeContract.signedAt) {
          await tx.contract.update({
            where: { id: activeContract.id },
            data: {
              ...prismaUpdateDefaults(),
              statutContractuel: data.newStatut,
              documentPaieType: documentPaieType || null,
            },
          }).catch(() => null);
        }
      }

      return record;
    });

    return {
      change,
      staffId: id,
      previousStatut: staff.statutContractuel || null,
      newStatut: data.newStatut,
      documentPaieType,
    };
  }

  /**
   * Termine un membre du personnel (débauche)
   */
  async terminateStaff(id: string, tenantId: string, data: {
    terminationType: string;
    terminationDetails?: any;
    noticePeriodDays?: number;
    lastWorkingDate?: string;
  }) {
    const staff = await this.findStaffById(id, tenantId);

    // Update staff status and termination info
    const updated = await this.prisma.staff.update({
      where: { id },
      data: {
        status: 'INACTIVE',
        terminationType: data.terminationType,
        terminationDetails: data.terminationDetails || null,
        terminatedAt: new Date(),
        noticePeriodDays: data.noticePeriodDays || null,
        lastWorkingDate: data.lastWorkingDate ? new Date(data.lastWorkingDate) : null,
      },
    });

    // Terminate all active/pending contracts for this staff member (batch update — no N+1)
    try {
      await this.prisma.contract.updateMany({
        where: { staffId: id, tenantId, status: { in: ['ACTIVE', 'PENDING'] } },
        data: {
          status: 'TERMINATED',
          terminatedAt: new Date(),
          terminationReason: `Débauche: ${data.terminationType}`,
        },
      });
    } catch (err: any) {
      console.error(`Failed to terminate contracts for staff ${id}: ${err.message}`);
    }

    return {
      ...updated,
      staffCode: updated.employeeNumber,
      category: Object.entries(CATEGORY_TO_ROLE).find(([, v]) => v === updated.roleType)?.[0] || updated.roleType,
    };
  }

  /**
   * Met à jour uniquement le champ terminationDetails d'un staff.
   * Utilisé pour stocker les signatures et URLs de documents de débauche.
   */
  async updateStaffTerminationDetails(id: string, tenantId: string, terminationDetails: any) {
    return this.prisma.staff.update({
      where: { id },
      data: { terminationDetails },
    });
  }

  /**
   * Réactive un membre du personnel (réintégration)
   */
  async reactivateStaff(id: string, tenantId: string) {
    const staff = await this.findStaffById(id, tenantId);

    if (staff.status !== 'INACTIVE') {
      throw new BadRequestException('Seul un membre inactif peut être réactivé');
    }

    // Vérifier si le personnel a un contrat signé pour déterminer le statut
    const hasSignedContract = await this.prisma.contract.findFirst({
      where: { staffId: id, tenantId, status: 'ACTIVE', signedAt: { not: null } },
    });
    const newStatus = hasSignedContract ? 'ACTIVE' : 'PENDING_SIGNATURE';

    const updated = await this.prisma.staff.update({
      where: { id },
      data: {
        status: newStatus,
        terminationType: null,
        terminationDetails: null,
        terminatedAt: null,
        noticePeriodDays: null,
        lastWorkingDate: null,
      },
    });

    return {
      ...updated,
      staffCode: updated.employeeNumber,
      category: Object.entries(CATEGORY_TO_ROLE).find(([, v]) => v === updated.roleType)?.[0] || updated.roleType,
    };
  }

  /**
   * Supprime définitivement un membre du personnel et toutes ses données associées
   * (hard delete — photos, documents, contrats, évaluations, etc.)
   */
  async hardDeleteStaff(id: string, tenantId: string) {
    // Verify staff exists in this tenant
    await this.findStaffById(id, tenantId);

    // ⭐ 169 — Capturer le matricule AVANT la suppression : le miroir
    // pédagogique (teachers) est rattaché par matricule (employeeNumber).
    // Sans capture préalable, la fiche disparaît et le fantôme devient
    // intraçable depuis la fiche (il reste listé dans Pédagogie).
    const staffForMirror = await this.prisma.staff.findFirst({
      where: { id, tenantId },
      select: { employeeNumber: true },
    });

    // Delete related records in order (respecting FK constraints)
    // 1. Staff photo
    try {
      const photos = await this.prisma.staffPhoto.findMany({ where: { staffId: id, tenantId } });
      await this.prisma.staffPhoto.deleteMany({ where: { staffId: id, tenantId } });
      for (const photo of photos) {
        for (const url of [photo.originalUrl, photo.hdUrl, photo.thumbnailUrl]) {
          if (!url) continue;
          try { await this.storageService.deleteFile(url); } catch {}
        }
      }
    } catch {}

    // 2. Staff documents
    try {
      const docs = await this.prisma.staffDocument.findMany({ where: { staffId: id, tenantId } });
      await this.prisma.staffDocument.deleteMany({ where: { staffId: id, tenantId } });
      for (const doc of docs) {
        try { await this.storageService.deleteFile(doc.filePath); } catch {}
      }
    } catch {}

    // 3. Staff evaluations
    try { await this.prisma.staffEvaluation.deleteMany({ where: { staffId: id, tenantId } }); } catch {}

    // 4. Staff attendance
    try { await this.prisma.staffAttendance.deleteMany({ where: { staffId: id, tenantId } }); } catch {}

    // 5. Staff schedules
    try { await this.prisma.staffSchedule.deleteMany({ where: { staffId: id, tenantId } }); } catch {}

    // 6. Staff allowances
    try { await this.prisma.staffAllowance.deleteMany({ where: { staffId: id, tenantId } }); } catch {}

    // 7. Staff trainings
    try { await this.prisma.staffTraining.deleteMany({ where: { staffId: id, tenantId } }); } catch {}

    // 8. Staff assignments
    try { await this.prisma.staffAssignment.deleteMany({ where: { staffId: id, tenantId } }); } catch {}

    // 9. Contract amendments (via contracts)
    try {
      const contracts = await this.prisma.contract.findMany({ where: { staffId: id, tenantId }, select: { id: true } });
      for (const c of contracts) {
        try { await this.prisma.contractAmendment.deleteMany({ where: { contractId: c.id } }); } catch {}
      }
    } catch {}

    // 10. Contracts
    try { await this.prisma.contract.deleteMany({ where: { staffId: id, tenantId } }); } catch {}

    // 11. Unlink from HR applications
    try {
      await this.prisma.hrApplication.updateMany({
        where: { staffId: id, tenantId },
        data: { staffId: null },
      });
    } catch {}

    // 12. Finally, delete the staff record
    await this.prisma.staff.delete({ where: { id } });

    // 13. ⭐ 169 — Miroir pédagogique (teachers) : le pont RH→Pédagogie crée un
    //     Teacher par matricule (employeeNumber) dès la création de la fiche
    //     (brouillon du wizard d'embauche inclus). Sans cette purge, un
    //     personnel supprimé reste listé comme enseignant dans Pédagogie >
    //     Enseignants / Affectations — cas réel CSPMON-P-26-00021 (dictée du
    //     promoteur collée dans les champs nom, fiche RH supprimée mais le
    //     miroir « active » survivait dans le module Pédagogie).
    let purgedPedagogyTeachers = 0;
    try {
      purgedPedagogyTeachers = await this.purgePedagogyTeacherMirror(
        tenantId,
        staffForMirror?.employeeNumber,
      );
    } catch (err: any) {
      this.logger.warn(`[hardDeleteStaff] purge miroir pédagogie ignorée : ${err?.message}`);
    }

    return { success: true, deletedId: id, purgedPedagogyTeachers };
  }

  /**
   * ⭐ 169 — Purge du miroir pédagogique (teachers) d'un staff.
   *
   * Le pont RH→Pédagogie (doCreateStaff) crée un Teacher par matricule
   * (employeeNumber) dès la création de la fiche — brouillon du wizard
   * d'embauche inclus. Toute suppression/abandon du staff DOIT donc purger
   * ce miroir, sinon le personnel reste listé comme enseignant dans
   * Pédagogie > Enseignants / Affectations (fantôme CSPMON-P-26-00021).
   *
   * Les FK Restrict (multigrade_assignments, prêts de matériel pédagogique,
   * fournitures annuelles) sont purgées AVANT le Teacher ; le reste
   * (profils académiques, affectations de classe) cascade avec lui.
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
   * Purge tous les staff d'un tenant (hard delete massif)
   */
  async purgeAllStaff(tenantId: string) {
    const staff = await this.prisma.staff.findMany({
      where: { tenantId },
      select: { id: true },
    });

    let deleted = 0;
    let errors = 0;
    for (const s of staff) {
      try {
        await this.hardDeleteStaff(s.id, tenantId);
        deleted++;
      } catch (err: any) {
        errors++;
        console.error(`Failed to hard-delete staff ${s.id}: ${err.message}`);
      }
    }

    // Reset the staff number sequence so next created staff starts from 1
    if (deleted > 0) {
      try {
        await this.prisma.staffNumberSequence.updateMany({
          where: { tenantId },
          data: { current: 0 },
        });
      } catch (seqErr: any) {
        console.error(`Failed to reset StaffNumberSequence for tenant ${tenantId}: ${seqErr.message}`);
      }
    }

    return { deleted, errors, total: staff.length };
  }

  // ─── STAFF PHOTO ────────────────────────────────────────────────────────

  /**
   * Upload photo depuis un data URL (base64) — pattern identique au logo école.
   *
   * Le frontend compresse l'image côté navigateur (compressImageFileToDataUrl)
   * et envoie le résultat comme JSON string. On stocke directement le data URL
   * dans la colonne originalUrl (pas de stockage S3/R2 requis).
   */
  async uploadStaffPhotoDataUrl(
    staffId: string,
    tenantId: string,
    photoDataUrl: string,
  ): Promise<any> {
    // Verify staff exists
    await this.findStaffById(staffId, tenantId);

    // Valider le format data URL
    const trimmed = (photoDataUrl ?? '').trim();
    const m = /^data:([^;]+);base64,(.+)$/i.exec(trimmed);
    if (!m) {
      throw new BadRequestException('Format attendu : data URL base64 (data:image/...;base64,...).');
    }
    const mimeType = m[1].trim().toLowerCase();
    if (!mimeType.startsWith('image/')) {
      throw new BadRequestException('Le fichier doit être une image.');
    }

    // Vérifier la taille (max 5 Mo décodés)
    let buffer: Buffer;
    try {
      buffer = Buffer.from(m[2], 'base64');
    } catch {
      throw new BadRequestException('Base64 invalide.');
    }
    if (buffer.length > 5 * 1024 * 1024) {
      throw new BadRequestException('Image trop volumineuse (max 5 Mo décodés).');
    }

    // ⭐ PERF 2026-12 — compression serveur : hd ≤ 1024px / vignette ≤ 256px
    //    (avant : les 3 colonnes contenaient la MÊME photo pleine taille — la
    //    liste RH servait ~70-400 Ko par ligne). La liste ne lit que
    //    thumbnailUrl → ~10-20 Ko par ligne après compression.
    const originalUrl = await this.imageOptimization.resizeDataUrl(trimmed, {
      maxEdge: 1024,
      quality: 80,
      maxBytes: 150 * 1024,
    });
    const hdUrl = originalUrl;
    const thumbnailUrl = await this.imageOptimization.resizeDataUrl(trimmed, {
      maxEdge: 256,
      quality: 72,
      maxBytes: 40 * 1024,
    });

    // Upsert photo (one per staff) — StaffPhoto n'a pas de champ updatedAt
    const photo = await this.prisma.staffPhoto.upsert({
      where: { staffId },
      create: {
        ...prismaCreateNoUpdatedAt(),
        tenantId,
        staffId,
        originalUrl,
        hdUrl,
        thumbnailUrl,
      },
      update: {
        originalUrl,
        hdUrl,
        thumbnailUrl,
      },
    });

    return {
      ...photo,
      // Les data URLs sont directement utilisables dans <img src>
      originalUrl,
      hdUrl,
      thumbnailUrl,
    };
  }

  /**
   * Récupère la photo d'un membre du personnel
   */
  async getStaffPhoto(staffId: string, tenantId: string): Promise<any> {
    await this.findStaffById(staffId, tenantId);
    const photo = await this.prisma.staffPhoto.findUnique({
      where: { staffId },
    });
    if (!photo) return null;

    // Helper: les data URLs sont utilisables directement, ne pas passer par resolveFileUrl
    const resolveUrl = async (url: string | null): Promise<string | null> => {
      if (!url) return null;
      if (url.startsWith('data:')) return url;
      try { return await this.storageService.resolveFileUrl(url); } catch { return url; }
    };

    return {
      ...photo,
      originalUrl: await resolveUrl(photo.originalUrl),
      hdUrl: await resolveUrl(photo.hdUrl),
      thumbnailUrl: await resolveUrl(photo.thumbnailUrl),
    };
  }

  /**
   * Supprime la photo d'un membre du personnel
   */
  async deleteStaffPhoto(staffId: string, tenantId: string): Promise<any> {
    await this.findStaffById(staffId, tenantId);

    // Fetch photo records for R2 cleanup before deleting
    const photos = await this.prisma.staffPhoto.findMany({
      where: { staffId, tenantId },
    });

    await this.prisma.staffPhoto.deleteMany({
      where: { staffId, tenantId },
    });

    // Clean up photo files from storage (best-effort)
    for (const photo of photos) {
      for (const url of [photo.originalUrl, photo.hdUrl, photo.thumbnailUrl]) {
        if (!url) continue;
        // For R2/S3: filePath is the key, not a full URL
        // For Vercel Blob: filePath is a full URL
        try {
          await this.storageService.deleteFile(url);
        } catch (err: any) {
          console.warn(`Failed to delete staff photo file from storage: ${url} — ${err.message}`);
        }
      }
    }

    return { success: true };
  }

  // ─── STAFF DOCUMENTS ──────────────────────────────────────────────────────

  /**
   * Upload document depuis un data URL (base64) — pattern identique au logo école.
   *
   * Le frontend compresse/convertit le fichier côté navigateur et envoie le data URL
   * en JSON. Supporte les images ET les PDF (data:application/pdf;base64,...).
   * Stocke le data URL directement dans filePath (pas de stockage S3/R2 requis).
   */
  async uploadStaffDocumentDataUrl(
    staffId: string,
    tenantId: string,
    body: {
      documentType: string;
      fileName: string;
      fileDataUrl: string;
      mimeType: string;
      fileSize: number;
      description?: string;
      expiresAt?: string;
    },
  ): Promise<any> {
    // Verify staff exists
    await this.findStaffById(staffId, tenantId);

    // Valider le format data URL
    const trimmed = (body.fileDataUrl ?? '').trim();
    const m = /^data:([^;]+);base64,(.+)$/i.exec(trimmed);
    if (!m) {
      throw new BadRequestException('Format attendu : data URL base64 (data:...;base64,...).');
    }
    const mimeType = m[1].trim().toLowerCase();

    // Vérifier la taille (max 20 Mo décodés)
    let buffer: Buffer;
    try {
      buffer = Buffer.from(m[2], 'base64');
    } catch {
      throw new BadRequestException('Base64 invalide.');
    }
    if (buffer.length > 20 * 1024 * 1024) {
      throw new BadRequestException('Fichier trop volumineux (max 20 Mo décodés).');
    }

    // Determine category from document type
    const category = DOC_TYPE_TO_CATEGORY[body.documentType] || 'GENERAL';

    // Check if a document of this type already exists (for versioning)
    const existingDoc = await this.prisma.staffDocument.findFirst({
      where: { staffId, tenantId, documentType: body.documentType },
      orderBy: { version: 'desc' },
    });

    const version = existingDoc ? existingDoc.version + 1 : 1;

    // Stocker le data URL directement dans filePath (même pattern que logoUrl)
    const filePath = trimmed;

    return this.prisma.staffDocument.create({
      data: {
        ...prismaCreateDefaults(),
        tenantId,
        staffId,
        documentType: body.documentType,
        fileName: body.fileName,
        filePath,
        fileSize: body.fileSize || buffer.length,
        mimeType: body.mimeType || mimeType,
        category,
        description: body.description || null,
        validationStatus: 'PENDING',
        expiresAt: body.expiresAt ? new Date(body.expiresAt) : null,
        version,
      },
    });
  }

  /**
   * Ajoute un document à un membre du personnel (legacy JSON method).
   * Champs alignés sur le schéma Prisma : documentType, fileName, filePath, mimeType
   */
  async addStaffDocument(data: {
    tenantId: string;
    staffId: string;
    documentType: string;
    fileName: string;
    filePath: string;
    fileSize?: number;
    mimeType?: string;
    uploadedBy?: string;
    description?: string;
    category?: string;
    expiresAt?: string;
  }) {
    // Verify staff exists
    await this.findStaffById(data.staffId, data.tenantId);

    const category = data.category || DOC_TYPE_TO_CATEGORY[data.documentType] || 'GENERAL';

    // Check for existing doc of same type for versioning
    const existingDoc = await this.prisma.staffDocument.findFirst({
      where: { staffId: data.staffId, tenantId: data.tenantId, documentType: data.documentType },
      orderBy: { version: 'desc' },
    });
    const version = existingDoc ? existingDoc.version + 1 : 1;

    return this.prisma.staffDocument.create({
      data: {
        ...prismaCreateDefaults(),
        tenantId:     data.tenantId,
        staffId:      data.staffId,
        documentType: data.documentType,
        fileName:     data.fileName,
        filePath:     data.filePath,
        fileSize:     data.fileSize || null,
        mimeType:     data.mimeType || 'application/pdf',
        category,
        description:  data.description || null,
        validationStatus: 'PENDING',
        expiresAt:    data.expiresAt ? new Date(data.expiresAt) : null,
        uploadedBy:   data.uploadedBy || null,
        version,
      },
    });
  }

  /**
   * Récupère tous les documents d'un membre du personnel, organisés par catégorie
   */
  async findStaffDocuments(staffId: string, tenantId: string) {
    const documents = await this.prisma.staffDocument.findMany({
      where: { staffId, tenantId },
      orderBy: [{ category: 'asc' }, { createdAt: 'desc' }],
    });

    // Group by category
    const grouped: Record<string, any[]> = {};
    for (const doc of documents) {
      const cat = doc.category || 'GENERAL';
      if (!grouped[cat]) grouped[cat] = [];
      grouped[cat].push(doc);
    }

    return { documents, grouped };
  }

  /**
   * Supprime un document d'un membre du personnel
   */
  async deleteStaffDocument(documentId: string, staffId: string, tenantId: string) {
    // Verify the document belongs to this staff and tenant
    const doc = await this.prisma.staffDocument.findFirst({
      where: { id: documentId, staffId, tenantId },
    });
    if (!doc) {
      throw new NotFoundException(`Document non trouvé`);
    }

    // 1. Delete DB record
    await this.prisma.staffDocument.delete({ where: { id: documentId } });

    // 2. Delete file from storage (best-effort)
    try {
      await this.storageService.deleteFile(doc.filePath);
    } catch (err: any) {
      // Log but don't fail — the DB record is already deleted
      console.warn(`Failed to delete staff document file from storage: ${doc.filePath} — ${err.message}`);
    }

    return { success: true, deletedFile: doc.fileName };
  }

  /**
   * Télécharge le fichier d'un document d'un membre du personnel
   */
  async downloadStaffDocument(documentId: string, staffId: string, tenantId: string): Promise<{ buffer: Buffer; fileName: string; mimeType: string }> {
    const doc = await this.prisma.staffDocument.findFirst({
      where: { id: documentId, staffId, tenantId },
    });
    if (!doc) {
      throw new NotFoundException(`Document non trouvé`);
    }

    // Try to download from storage
    const filePath = doc.filePath;

    // ─── Data URL : décoder directement le base64 ─────────────────────────
    if (filePath && filePath.startsWith('data:')) {
      const m = /^data:([^;]+);base64,(.+)$/i.exec(filePath);
      if (m) {
        const buffer = Buffer.from(m[2], 'base64');
        return { buffer, fileName: doc.fileName, mimeType: doc.mimeType || m[1] };
      }
    }

    // Try cloud storage first
    try {
      const buffer = await this.storageService.downloadFile(filePath);
      return { buffer, fileName: doc.fileName, mimeType: doc.mimeType || 'application/octet-stream' };
    } catch {
      // Cloud download failed, try HTTPS URL
    }

    // Try fetching from URL (Vercel Blob or any HTTPS URL)
    if (filePath.startsWith('https://')) {
      try {
        const response = await fetch(filePath);
        if (response.ok) {
          const arrayBuf = await response.arrayBuffer();
          const buffer = Buffer.from(arrayBuf);
          return { buffer, fileName: doc.fileName, mimeType: doc.mimeType || 'application/octet-stream' };
        }
      } catch {
        // URL fetch failed
      }
    }

    // Try resolving via storageService.resolveFileUrl and fetching
    try {
      const resolvedUrl = await this.storageService.resolveFileUrl(filePath);
      if (resolvedUrl && resolvedUrl.startsWith('http')) {
        const response = await fetch(resolvedUrl);
        if (response.ok) {
          const arrayBuf = await response.arrayBuffer();
          const buffer = Buffer.from(arrayBuf);
          return { buffer, fileName: doc.fileName, mimeType: doc.mimeType || 'application/octet-stream' };
        }
      }
    } catch {
      // Resolved URL fetch failed
    }

    // Local filesystem fallback
    const fs = await import('fs');
    const path = await import('path');
    const absolutePath = path.join(process.cwd(), filePath);
    if (fs.existsSync(absolutePath)) {
      const buffer = fs.readFileSync(absolutePath);
      return { buffer, fileName: doc.fileName, mimeType: doc.mimeType || 'application/octet-stream' };
    }

    throw new NotFoundException(`Fichier du document introuvable: ${doc.fileName}`);
  }

  /**
   * Valide ou rejette un document
   */
  async validateStaffDocument(documentId: string, staffId: string, tenantId: string, status: 'VALIDATED' | 'REJECTED') {
    const doc = await this.prisma.staffDocument.findFirst({
      where: { id: documentId, staffId, tenantId },
    });
    if (!doc) {
      throw new NotFoundException(`Document non trouvé`);
    }

    return this.prisma.staffDocument.update({
      where: { id: documentId },
      data: { validationStatus: status },
    });
  }

  /**
   * Génère les matricules manquants pour un staff existant (migration helper)
   */
  async generateMissingMatricules(staffId: string, tenantId: string) {
    const staff = await this.findStaffById(staffId, tenantId);

    if (staff.globalMatricule && staff.tenantMatricule) {
      return staff; // Already has both matricules
    }

    const matricules = await this.matriculeService.generate(tenantId);

    return this.prisma.staff.update({
      where: { id: staffId },
      data: {
        globalMatricule: matricules.globalMatricule,
        tenantMatricule: matricules.tenantMatricule,
      },
    });
  }

  /**
   * Affecte un niveau scolaire à plusieurs membres du personnel en une seule opération
   *
   * Accepte soit un SchoolLevel.id, soit un EducationLevel.id.
   * Le frontend utilise EducationLevel (via /settings/education/structure),
   * mais Staff.schoolLevelId FK référence SchoolLevel.
   * On résout automatiquement EducationLevel → SchoolLevel si nécessaire.
   */
  async batchAssignLevel(dto: BatchAssignLevelDto) {
    const { staffIds, schoolLevelId, academicYearId } = dto;

    if (!staffIds || staffIds.length === 0) {
      throw new BadRequestException('Aucun personnel sélectionné.');
    }

    // Resolve the actual SchoolLevel — may receive an EducationLevel ID from the frontend
    const resolvedSchoolLevelId = await this.resolveSchoolLevelId(schoolLevelId);

    // ─── Résoudre le tenantId à partir du premier personnel sélectionné ──
    // On récupère le tenantId depuis un des staff sélectionnés, car le DTO
    // ne contient pas tenantId mais tous les staff appartiennent au même tenant.
    const firstStaff = await this.prisma.staff.findFirst({
      where: { id: staffIds[0] },
      select: { id: true, tenantId: true },
    });
    if (!firstStaff) {
      throw new BadRequestException('Personnel introuvable pour l\'affectation.');
    }
    const tenantId = firstStaff.tenantId;

    // ─── Résoudre l'année académique active (requise par StaffAssignment) ──
    // academicYearId est requis dans le schéma (non-nullable). Si non fourni,
    // on récupère l'année académique active du tenant.
    let resolvedAcademicYearId = academicYearId;
    if (!resolvedAcademicYearId) {
      const activeYear = await this.prisma.academicYear.findFirst({
        where: { isActive: true, tenantId },
        select: { id: true },
      });
      if (!activeYear) {
        throw new BadRequestException(
          'Aucune année académique active trouvée. Veuillez activer une année académique dans les paramètres avant d\'affecter des enseignants.',
        );
      }
      resolvedAcademicYearId = activeYear.id;
    }

    // Update all staff members — inclut assignedLanguages si fourni (bilingue)
    const updateData: any = { schoolLevelId: resolvedSchoolLevelId };
    if (dto.languages !== undefined) {
      // Validation : languages doit être un tableau de strings parmi ['FR','EN']
      const validLanguages = (dto.languages || []).filter((l) => l === 'FR' || l === 'EN');
      updateData.assignedLanguages = validLanguages.length > 0 ? validLanguages : ['FR'];
    }
    const result = await this.prisma.staff.updateMany({
      where: { id: { in: staffIds }, tenantId },
      data: updateData,
    });

    // ─── Sync schoolLevelId to Pedagogy Teacher records ──
    // When a teacher is assigned to a school level in HR, update their
    // Teacher record in pedagogy so they appear in the correct level's assignments.
    // IMPORTANT : si aucun Teacher n'existe encore pour ce Staff (ex: membre admin
    // qui se voit affecter un niveau pour enseigner), on le CRÉE automatiquement.
    // Sinon, le staff n'apparaîtra jamais dans Pédagogie > Enseignants.
    try {
      const staffRecords = await this.prisma.staff.findMany({
        where: { id: { in: staffIds }, tenantId },
        select: {
          id: true, email: true, employeeNumber: true,
          firstName: true, lastName: true, phone: true,
          gender: true, position: true, department: true,
          hireDate: true, contractType: true,
        },
      });
      for (const s of staffRecords) {
        // Match by email or matricule (employeeNumber)
        const teacher = await this.prisma.teacher.findFirst({
          where: {
            tenantId,
            OR: [
              ...(s.email ? [{ email: s.email }] : []),
              { matricule: s.employeeNumber },
            ],
          },
          select: { id: true },
        });
        if (teacher) {
          // Le Teacher existe déjà — on met à jour son schoolLevelId
          await this.prisma.teacher.update({
            where: { id: teacher.id },
            data: {
              schoolLevelId: resolvedSchoolLevelId,
              ...(dto.languages !== undefined ? { assignedLanguages: updateData.assignedLanguages } : {}),
            },
          });
        } else {
          // Aucun Teacher n'existe pour ce Staff — on le crée
          // (cas typique : membre de l'administration affecté pour enseigner)
          try {
            const newTeacher = await this.prisma.teacher.create({
              data: {
                tenantId,
                schoolLevelId: resolvedSchoolLevelId,
                matricule: s.employeeNumber || `STF-${s.id.slice(-8)}`,
                firstName: s.firstName,
                lastName: s.lastName,
                gender: s.gender,
                phone: s.phone,
                email: s.email,
                position: s.position,
                departmentId: undefined, // Staff.department est un String, Teacher.departmentId est un FK — on ne sync pas ici
                hireDate: s.hireDate,
                contractType: s.contractType,
                status: 'active',
                academicYearId: resolvedAcademicYearId,
                // Sync assignedLanguages si fourni (bilingue), sinon FR+EN par défaut
                assignedLanguages: dto.languages !== undefined
                  ? updateData.assignedLanguages
                  : ['FR', 'EN'],
              },
            });
            this.logger.log(`Auto-created Teacher ${newTeacher.id} for Staff ${s.id} (${s.firstName} ${s.lastName})`);
          } catch (createErr: any) {
            // Si la création échoue (ex: matricule déjà pris), on log et on continue
            this.logger.warn(`Failed to auto-create Teacher for Staff ${s.id}: ${createErr.message}`);
          }
        }
      }
    } catch (err: any) {
      this.logger.warn(`Failed to sync teacher schoolLevelId in pedagogy: ${err.message}`);
    }

    // Also create/update StaffAssignment records for each teacher
    const assignments = [];
    for (const staffId of staffIds) {
      // Check if an active assignment already exists
      const existing = await this.prisma.staffAssignment.findFirst({
        where: {
          staffId,
          academicYearId: resolvedAcademicYearId,
          status: 'ACTIVE',
        },
      });

      if (existing) {
        // Update existing assignment
        const updated = await this.prisma.staffAssignment.update({
          where: { id: existing.id },
          data: { schoolLevelId: resolvedSchoolLevelId, role: 'TEACHER' },
        });
        assignments.push(updated);
      } else {
        // Create new assignment
        const created = await this.prisma.staffAssignment.create({
          data: {
            staffId,
            schoolLevelId: resolvedSchoolLevelId,
            tenantId,
            academicYearId: resolvedAcademicYearId,
            role: 'TEACHER',
            startDate: new Date(),
            status: 'ACTIVE',
          },
        });
        assignments.push(created);
      }
    }

    const schoolLevel = await this.prisma.schoolLevel.findUnique({
      where: { id: resolvedSchoolLevelId },
    });

    // Re-fetch updated staff to confirm the assignment worked
    const updatedStaff = await this.prisma.staff.findMany({
      where: { id: { in: staffIds }, tenantId },
      select: { id: true, schoolLevelId: true },
    });
    const confirmedCount = updatedStaff.filter(s => s.schoolLevelId === resolvedSchoolLevelId).length;

    return {
      updated: result.count,
      confirmed: confirmedCount,
      assignments: assignments.length,
      message: `${confirmedCount} personnel(s) affecté(s) au niveau ${schoolLevel?.name || resolvedSchoolLevelId}`,
      schoolLevelId: resolvedSchoolLevelId,
      schoolLevelName: schoolLevel?.name,
    };
  }

  /**
   * Résout un ID de niveau scolaire vers un SchoolLevel.id valide.
   *
   * Le frontend peut envoyer soit :
   * - un SchoolLevel.id (table school_levels) — utilisé directement
   * - un EducationLevel.id (table education_levels) — résolu en SchoolLevel via (tenantId + code)
   *
   * EducationLevel.name (MATERNELLE, PRIMAIRE, SECONDAIRE) correspond à SchoolLevel.code.
   */
  /**
   * Synchronise les départements du personnel avec les départements des postes (HrJob).
   * Pour chaque staff, met à jour staff.department avec le département de son poste (HrJob).
   * Si le staff n'a pas de poste lié, garde son département actuel.
   */
  async syncDepartments(tenantId: string): Promise<{ updated: number; total: number; details: any[] }> {
    // 1. Récupérer tous les postes (HrJob) avec leurs départements
    // ⚠️ HrJob utilise le champ `dept` (pas `department`) dans le schéma Prisma
    const jobs = await this.prisma.hrJob.findMany({
      where: { tenantId },
      select: { id: true, title: true, dept: true },
    });

    // 2. Construire un mapping jobId → dept
    const jobDeptMap = new Map<string, string>();
    jobs.forEach(j => {
      if (j.dept) jobDeptMap.set(j.id, j.dept);
    });

    // 3. Récupérer tous les staff
    const staff = await this.prisma.staff.findMany({
      where: { tenantId, status: { not: 'ARCHIVED' } },
      select: { id: true, firstName: true, lastName: true, department: true, position: true },
    });

    // 4. Pour chaque staff, vérifier si son département correspond à un département de poste
    const validDepartments = new Set(jobDeptMap.values());
    let updated = 0;
    const details: any[] = [];

    for (const s of staff) {
      const currentDept = s.department || '';
      // Si le département actuel n'est pas dans la liste des départements valides
      // ET qu'il y a des départements disponibles, essayer de le mettre à jour
      if (currentDept && !validDepartments.has(currentDept) && validDepartments.size > 0) {
        // Chercher un poste correspondant au position du staff
        const matchingJob = jobs.find(j => j.title === s.position);
        const newDept = matchingJob?.dept || Array.from(validDepartments)[0] || currentDept;

        if (newDept !== currentDept) {
          await this.prisma.staff.update({
            where: { id: s.id },
            data: { department: newDept },
          });
          updated++;
          details.push({
            staffId: s.id,
            name: `${s.firstName} ${s.lastName}`,
            oldDepartment: currentDept,
            newDepartment: newDept,
          });
        }
      }
    }

    this.logger.log(`syncDepartments: ${updated}/${staff.length} staff updated. Valid departments: ${Array.from(validDepartments).join(', ')}`);

    return {
      updated,
      total: staff.length,
      details,
    };
  }

  /**
   * Active ou désactive le PROMOTEUR.
   * - active=true  → status='ACTIVE'  (visible dans toutes les listes RH via includePromoter=true)
   * - active=false → status='ARCHIVED' (invisible dans toutes les listes RH)
   *
   * Note: Le promoteur est toujours exclu par défaut (roleType=PROMOTEUR).
   * Quand il est ACTIVE, le frontend peut passer includePromoter=true pour l'afficher.
   * Quand il est ARCHIVED, il ne doit pas apparaître même avec includePromoter=true.
   */
  async togglePromoter(tenantId: string, active: boolean) {
    const promoter = await this.prisma.staff.findFirst({
      where: { tenantId, roleType: 'PROMOTEUR' },
    });

    if (!promoter) {
      throw new NotFoundException('Aucun promoteur trouvé pour ce tenant');
    }

    const newStatus = active ? 'ACTIVE' : 'ARCHIVED';
    await this.prisma.staff.update({
      where: { id: promoter.id },
      data: {
        ...prismaUpdateDefaults(),
        status: newStatus,
        ...(active ? {
          terminationType: null,
          terminationDetails: null,
          terminatedAt: null,
        } : {
          terminationType: 'OTHER',
          terminationDetails: { reason: 'Promoteur désactivé du module RH' },
          terminatedAt: new Date(),
        }),
      },
    });

    this.logger.log(`Promoteur ${active ? 'activé' : 'désactivé'} pour tenant ${tenantId}`);

    return {
      success: true,
      active,
      status: newStatus,
      message: active
        ? 'Le promoteur est maintenant visible dans les listes du module RH'
        : 'Le promoteur est maintenant masqué de toutes les listes du module RH',
    };
  }

  /**
   * Récupère l'état du PROMOTEUR (actif/inactif).
   */
  async getPromoterStatus(tenantId: string) {
    const promoter = await this.prisma.staff.findFirst({
      where: { tenantId, roleType: 'PROMOTEUR' },
      select: { id: true, firstName: true, lastName: true, status: true, position: true },
    });

    if (!promoter) {
      return { exists: false, active: false, promoter: null };
    }

    return {
      exists: true,
      active: promoter.status === 'ACTIVE',
      promoter: {
        id: promoter.id,
        firstName: promoter.firstName,
        lastName: promoter.lastName,
        position: promoter.position,
        status: promoter.status,
      },
    };
  }

  /**
   * Synchronise tous les enseignants RH existants avec le module Pédagogie.
   *
   * Pour chaque Staff avec roleType=TEACHER (non ARCHIVED) :
   * 1. Cherche un Teacher correspondant (par email ou matricule/employeeNumber)
   * 2. Si trouvé → met à jour schoolLevelId, position, qualifications
   * 3. Si non trouvé → crée un nouveau Teacher
   *
   * @returns { synced, created, updated, skipped, errors }
   */
  async syncTeachersToPedagogy(tenantId: string) {
    // Récupérer tous les enseignants actifs du tenant
    const teachers = await this.prisma.staff.findMany({
      where: {
        tenantId,
        roleType: 'TEACHER',
        status: { not: 'ARCHIVED' },
      },
      select: {
        id: true,
        firstName: true,
        lastName: true,
        email: true,
        phone: true,
        gender: true,
        birthDate: true,
        address: true,
        position: true,
        department: true,
        employeeNumber: true,
        tenantMatricule: true,
        globalMatricule: true,
        schoolLevelId: true,
        hireDate: true,
        qualifications: true,
        contractType: true,
        academicYearId: true,
      },
    });

    let created = 0;
    let updated = 0;
    let skipped = 0;
    const errors: string[] = [];

    for (const t of teachers) {
      try {
        // Chercher un Teacher existant par email ou matricule
        const matricule = t.tenantMatricule || t.employeeNumber;
        const orConditions: any[] = [];
        if (t.email) orConditions.push({ email: t.email });
        if (matricule) orConditions.push({ matricule: matricule });

        const existingTeacher = orConditions.length > 0
          ? await this.prisma.teacher.findFirst({
              where: { tenantId, OR: orConditions },
            })
          : null;

        if (existingTeacher) {
          // Mettre à jour le Teacher existant
          await this.prisma.teacher.update({
            where: { id: existingTeacher.id },
            data: {
              ...(t.schoolLevelId ? { schoolLevelId: t.schoolLevelId } : {}),
              ...(t.position ? { position: t.position } : {}),
              ...(t.qualifications ? { qualifications: t.qualifications } : {}),
              ...(t.phone ? { phone: t.phone } : {}),
              ...(t.email ? { email: t.email } : {}),
              ...(t.contractType ? { contractType: t.contractType } : {}),
              ...(t.hireDate ? { hireDate: t.hireDate } : {}),
              status: 'active',
            },
          });
          updated++;
        } else {
          // Créer un nouveau Teacher
          // Resolve schoolLevelId — if staff doesn't have one, try to find a default
          let schoolLevelId = t.schoolLevelId;
          if (!schoolLevelId) {
            // Try to find any SchoolLevel for this tenant
            const anyLevel = await this.prisma.schoolLevel.findFirst({
              where: { tenantId },
              select: { id: true },
            });
            if (anyLevel) {
              schoolLevelId = anyLevel.id;
            } else {
              // Skip if no school level exists at all
              skipped++;
              errors.push(`${t.firstName} ${t.lastName}: aucun niveau scolaire trouvé`);
              continue;
            }
          }

          await this.prisma.teacher.create({
            data: {
              tenantId,
              schoolLevelId,
              matricule: matricule || `TMP-${Date.now()}`,
              firstName: t.firstName,
              lastName: t.lastName,
              gender: t.gender || null,
              dateOfBirth: t.birthDate || null,
              phone: t.phone || null,
              email: t.email || null,
              address: t.address || null,
              position: t.position || 'Enseignant',
              qualifications: t.qualifications || null,
              hireDate: t.hireDate || new Date(),
              contractType: t.contractType || null,
              status: 'active',
              academicYearId: t.academicYearId || null,
            },
          });
          created++;
        }
      } catch (err: any) {
        errors.push(`${t.firstName} ${t.lastName}: ${err.message}`);
        skipped++;
      }
    }

    this.logger.log(
      `syncTeachersToPedagogy: ${created} created, ${updated} updated, ${skipped} skipped, ${errors.length} errors out of ${teachers.length} teachers`,
    );

    return {
      total: teachers.length,
      created,
      updated,
      skipped,
      errors,
      message: `Synchronisation terminée : ${created} enseignant(s) créé(s), ${updated} mis à jour, ${skipped} ignoré(s)`,
    };
  }

  private async resolveSchoolLevelId(levelId: string): Promise<string> {
    // 1) Try direct SchoolLevel lookup
    const schoolLevel = await this.prisma.schoolLevel.findUnique({
      where: { id: levelId },
    });
    if (schoolLevel) {
      return schoolLevel.id;
    }

    // 2) Try EducationLevel lookup and map to SchoolLevel
    const educationLevel = await this.prisma.educationLevel.findUnique({
      where: { id: levelId },
    });
    if (educationLevel) {
      // EducationLevel.name (e.g. "MATERNELLE") matches SchoolLevel.code
      const mappedSchoolLevel = await this.prisma.schoolLevel.findFirst({
        where: {
          tenantId: educationLevel.tenantId,
          code: educationLevel.name,
        },
      });
      if (mappedSchoolLevel) {
        return mappedSchoolLevel.id;
      }

      // SchoolLevel not found for this tenant+code — create it on the fly
      const created = await this.prisma.schoolLevel.create({
        data: {
          tenantId: educationLevel.tenantId,
          code: educationLevel.name,
          name: educationLevel.name.charAt(0) + educationLevel.name.slice(1).toLowerCase(),
          label: educationLevel.name.charAt(0) + educationLevel.name.slice(1).toLowerCase(),
          order: educationLevel.order,
        },
      });
      return created.id;
    }

    throw new NotFoundException(`Niveau scolaire introuvable`);
  }

  /**
   * Récupère les enseignants filtrés par niveau scolaire
   */
  async findTeachersByLevel(schoolLevelId?: string, academicYearId?: string) {
    const where: any = {
      roleType: 'TEACHER',
    };

    if (schoolLevelId) {
      where.schoolLevelId = schoolLevelId;
    }

    const teachers = await this.prisma.staff.findMany({
      where,
      include: {
        schoolLevel: { select: { id: true, name: true, code: true } },
        photo: true,
      },
      orderBy: [{ lastName: 'asc' }, { firstName: 'asc' }],
    });

    return teachers.map(t => ({
      ...t,
      category: 'PEDAGOGICAL',
      staffCode: t.employeeNumber || t.globalMatricule,
    }));
  }

  /**
   * Génère (ou régénère) les identifiants de connexion pour un staff.
   *
   * Délégué à StaffCredentialService.generateOrRegenerateCredentials().
   * Appelé par l'admin via le bouton "Générer Identifiant" du module RH > Contrats.
   *
   * Étapes (côté StaffCredentialService) :
   *   1. Récupère le staff (email, matricule, firstName, lastName)
   *   2. Vérifie le statut actif (ACTIVE ou PENDING_SIGNATURE)
   *   3. Génère un mot de passe aléatoire sécurisé
   *   4. Hash le mot de passe avec bcrypt (10 rounds)
   *   5. Cherche un user existant avec cet email :
   *        - Si oui → met à jour son passwordHash
   *        - Si non → crée un nouvel user (email, passwordHash, firstName, lastName, role, tenantId, status)
   *   6. Envoie un email au staff avec ses identifiants (logo école, nom du tenant, identifiant + mot de passe)
   *   7. Le mot de passe en clair n'est JAMAIS retourné au frontend — seul l'email le contient
   *
   * @returns { success, message, email?, userId?, emailSent? }
   */
  async generateCredentials(
    tenantId: string,
    staffId: string,
    triggeredByUserId?: string,
  ): Promise<{
    success: boolean;
    message: string;
    email?: string;
    userId?: string;
    emailSent?: boolean;
  }> {
    return this.credentialService.generateOrRegenerateCredentials(staffId, tenantId, triggeredByUserId);
  }

  /**
   * ⭐ 2026-12-24 (demande promoteur) — IDENTIFIANTS DU PERSONNEL PAR WHATSAPP
   * API (délégué à StaffCredentialService.sendCredentialsByWhatsApp) :
   * génération + email complet + annonce WhatsApp (modèle Meta approuvé
   * compte_personnel_bienvenue_v2). Bouton unitaire + envoi groupé du module
   * RH > Administration — miroir du flux parents du module Élèves.
   */
  async sendCredentialsByWhatsApp(
    tenantId: string,
    staffId: string,
    triggeredByUserId?: string,
  ): Promise<{
    success: boolean;
    message: string;
    userId?: string;
    username?: string;
    email?: string;
    emailSent?: boolean;
    emailError?: string;
    whatsappSent?: boolean;
    whatsappStatus?: string;
    whatsappError?: string;
    error?: string;
  }> {
    return this.credentialService.sendCredentialsByWhatsApp(staffId, tenantId, triggeredByUserId);
  }

  /**
   * ⭐ LOT 223 — DIAGNOSTIC DE CONNEXION D'UN PERSONNEL (LECTURE SEULE).
   *
   * Répond en un appel à la question de la direction :
   * « Pourquoi M. X n'arrive-t-il pas à se connecter ? » — sans deviner.
   *
   * Pour chaque chemin de connexion RÉEL de l'application, le diagnostic
   * reporte l'état des données qui décident du succès/échec :
   *   - Portail École (email) : compte actif rattaché à l'établissement ?
   *   - Portail Enseignant (matricule) : profil Teacher actif ? compte(s)
   *     candidat(s) (teacher.email / staff.email) présents et actifs ?
   *   - Espace enseignant autonome (email) : realm teacher_portal_credentials
   *     présent et aligné (hash vérifié avec tempPassword quand la ligne est
   *     encore « jamais connectée » — sinon heuristique updatedAt) ?
   *   - Dérive d'email RH ↔ Pédagogie (cause n°1 des échecs post-régénération,
   *     lot 222) — signalée explicitement.
   *   - Dernier email d'identifiants réellement envoyé (EmailLog) — l'admin
   *     sait si le mot de passe « le plus récent » existe et quand.
   *
   * Le service ne connaît PAS les mots de passe (jamais stockés en clair) :
   * quand la ligne tempPassword est encore valable (compte jamais connecté),
   * elle sert de preuve que le DERNIER email envoyé fonctionne ; une fois la
   * première connexion faite, le statut « déjà connecté » prouve le succès.
   */
  async getCredentialsStatus(
    tenantId: string,
    staffId: string,
  ) {
    const staff = await this.prisma.staff.findFirst({
      where: { id: staffId, tenantId },
      select: {
        id: true,
        firstName: true,
        lastName: true,
        email: true,
        status: true,
        roleType: true,
        position: true,
        tenantMatricule: true,
        globalMatricule: true,
        employeeNumber: true,
      },
    });
    if (!staff) {
      throw new NotFoundException('Personnel introuvable dans cet établissement');
    }

    const staffEmail = (staff.email || '').trim().toLowerCase();
    const matricule =
      staff.tenantMatricule || staff.globalMatricule || staff.employeeNumber || null;

    // ── Profil Teacher pédagogique (résolution par matricule — loginTeacher) ──
    const teacherRow = matricule
      ? await this.prisma.teacher.findFirst({
          where: {
            tenantId,
            matricule: { equals: matricule, mode: 'insensitive' },
          },
          select: { id: true, email: true, status: true, matricule: true },
        })
      : null;
    const teacherEmail = ((teacherRow?.email || '') as string).trim().toLowerCase();

    // ── Dérive d'email RH ↔ Pédagogie ──
    const emailDrift = !!matricule && !!teacherRow && !!staffEmail && teacherEmail !== staffEmail;

    // ── Comptes candidats (même mécanique que loginTeacher / auth.login) ──
    const candidateEmails = [...new Set([staffEmail, teacherEmail].filter(Boolean))];

    const accounts = [] as any[];
    for (const email of candidateEmails) {
      const user = await this.prisma.user.findFirst({
        where: { email: { equals: email, mode: 'insensitive' } },
        select: {
          id: true,
          email: true,
          role: true,
          status: true,
          tenantId: true,
          lastLogin: true,
          updatedAt: true,
          passwordHash: true,
          tempPassword: true,
        },
      });
      if (!user) {
        accounts.push({
          email,
          exists: false,
          detail: 'aucun compte utilisateur avec cette adresse',
        });
        continue;
      }

      // Realm enseignant autonome (si une ligne credential existe)
      const realm = await this.prisma.teacherPortalCredential.findUnique({
        where: { userId: user.id },
        select: { updatedAt: true, passwordHash: true },
      });

      // Preuve « le dernier email envoyé fonctionne » : tempPassword encore
      // valable (compte jamais connecté — purge au 1er login).
      let lastEmailPasswordUsable: boolean | null = null;
      if (!user.lastLogin && user.tempPassword && user.passwordHash) {
        lastEmailPasswordUsable = await bcrypt
          .compare(user.tempPassword, user.passwordHash)
          .catch(() => false);
      }

      // Alignement du realm : prouvé via tempPassword quand disponible ;
      // sinon heuristique updatedAt (le realm a été écrit à/après le compte).
      let realmAligned: boolean | null = null;
      if (realm && user.tempPassword && user.passwordHash) {
        realmAligned = await bcrypt
          .compare(user.tempPassword, realm.passwordHash)
          .catch(() => false);
      } else if (realm) {
        realmAligned = realm.updatedAt >= user.updatedAt ? true : false;
      }

      // Dernier email d'identifiants réellement envoyé à cette adresse
      const lastEmail = await this.prisma.emailLog.findFirst({
        where: {
          recipient: { equals: email, mode: 'insensitive' },
          subCategory: {
            in: ['reinitialisation_identifiants_staff', 'creation_identifiants_staff'],
          },
        },
        orderBy: { createdAt: 'desc' },
        select: { createdAt: true },
      });

      accounts.push({
        email,
        exists: true,
        status: user.status,
        role: user.role,
        tenantMatched: user.tenantId === tenantId,
        accountTenantId: user.tenantId,
        lastLogin: user.lastLogin,
        lastCredentialEmailAt: lastEmail?.createdAt || null,
        lastEmailPasswordUsable,
        hasTeacherRealm: !!realm,
        realmAligned,
      });
    }

    // ── Verdict global — même logique que loginTeacher/loginSchool ──
    const activeAccount = accounts.find(
      (a) => a.exists && a.status === 'active' && a.tenantMatched,
    );
    const matriculePathOk = matricule
      ? !!teacherRow && teacherRow.status === 'active' && !!activeAccount
      : null;

    let verdict: 'ready' | 'blocked' | 'incomplete';
    let summary: string;
    if (!activeAccount) {
      verdict = 'blocked';
      summary =
        'Aucun compte actif rattaché à cet établissement. Utilisez « Envoyer les identifiants » pour créer/rattacher le compte.';
    } else if (matricule && matriculePathOk === false) {
      verdict = 'blocked';
      summary =
        teacherRow?.status === 'active'
          ? 'Le profil enseignant existe mais aucun compte actif ne correspond au matricule — vérifiez la dérive d\'email puis ré-envoyez les identifiants (la régénération resynchronise le miroir).'
          : 'Profil enseignant pédagogique introuvable ou inactif pour ce matricule (Pédagogie > Enseignants) — le portail enseignant refusera la connexion.';
    } else if (emailDrift) {
      verdict = 'incomplete';
      summary =
        `Dérive d'email détectée (RH: ${staffEmail || '—'} ≠ Pédagogie: ${teacherEmail || '—'}). ` +
        'Un ré-envoi d\'identifiants resynchronise automatiquement les deux fiches (LOT 222).';
    } else if (activeAccount.realmAligned === false) {
      verdict = 'incomplete';
      summary =
        'Realm enseignant autonome potentiellement obsolète — la première connexion sur le portail enseignant le resynchronisera automatiquement (LOT 223), ou ré-envoyez les identifiants.';
    } else {
      verdict = 'ready';
      summary = activeAccount.lastLogin
        ? 'Le compte a déjà servi à une connexion réussie — tout est en ordre.'
        : activeAccount.lastEmailPasswordUsable === true
          ? 'Le mot de passe du DERNIER email d\'identifiants envoyé est actif — la connexion fonctionnera.'
          : 'Le compte est prêt. Si la personne n\'a jamais reçu d\'email utilisable, utilisez « Envoyer les identifiants ».';
    }

    return {
      staff: {
        id: staff.id,
        name: `${staff.firstName || ''} ${staff.lastName || ''}`.trim(),
        email: staff.email,
        matricule,
        status: staff.status,
        roleType: staff.roleType,
        position: staff.position,
      },
      teacherProfile: teacherRow
        ? { id: teacherRow.id, email: teacherRow.email, status: teacherRow.status, matricule: teacherRow.matricule }
        : null,
      emailDrift,
      candidateEmails,
      accounts,
      verdict,
      summary,
    };
  }

  /**
   * ⭐ 2026-11-23 — ENVOI D'IDENTIFIANTS EN MASSE (RH > Personnel > Administration).
   *
   * Au lieu d'appuyer individuellement sur « Identifiants » fiche par fiche :
   *   - soit on fournit `staffIds` (sélection explicite — ex. « tout le
   *     personnel du niveau sélectionné » côté frontend) ;
   *   - soit `onlyWithoutAccount: true` ne cible que les fiches SANS compte
   *     utilisateur (les « sans identifiants » — résolution par email, même
   *     règle que StaffCredentialService) ; sans `staffIds`, la cible est tout
   *     le personnel actif / en attente de signature du tenant.
   *
   * Chaque fiche passe par generateOrRegenerateCredentials (mêmes règles :
   * statut, email obligatoire, rôle agrégé, politique de mot de passe, email
   * professionnel + traçabilité EmailLog). Pool de concurrence 3 (même
   * convention que bulkProvisionParentAccounts — éviter de saturer la file
   * d'envoi d'emails). Le résumé distingue les emails réellement envoyés des
   * emails échoués (honnêteté UI déjà établie pour l'envoi unitaire).
   *
   * ⭐ 2026-12-24 (demande promoteur) — CANAL WHATSAPP : `channel: 'whatsapp'`
   *    → chaque fiche passe par sendCredentialsByWhatsApp (génération + email
   *    des identifiants complets + ANNONCE WhatsApp par modèle Meta approuvé
   *    compte_personnel_bienvenue_v2 — bouton rapide « Recevoir mes
   *    identifiants » ; miroir exact du flux parents du module Élèves). Les
   *    fiches sans téléphone sont rapportées individuellement (skipped) au
   *    lieu d'échouer en masse.
   */
  async bulkGenerateCredentials(
    tenantId: string,
    body: { staffIds?: string[]; onlyWithoutAccount?: boolean; channel?: 'email' | 'whatsapp' },
    triggeredByUserId?: string,
  ) {
    const MAX_TARGETS = 200;
    const channel = body.channel === 'whatsapp' ? 'whatsapp' : 'email';

    // 1. Résoudre les fiches cibles
    let targets: any[] = [];
    if (Array.isArray(body.staffIds) && body.staffIds.length > 0) {
      if (body.staffIds.length > MAX_TARGETS) {
        throw new BadRequestException(`Trop de fiches (${body.staffIds.length}) — maximum ${MAX_TARGETS} par lot.`);
      }
      targets = await this.prisma.staff.findMany({
        where: {
          tenantId,
          id: { in: body.staffIds },
          status: { not: 'ONBOARDING_DRAFT' },
        },
        select: { id: true, firstName: true, lastName: true, email: true, phone: true, status: true },
      });
    } else {
      targets = await this.prisma.staff.findMany({
        where: {
          tenantId,
          status: { in: ['ACTIVE', 'PENDING_SIGNATURE'] },
          roleType: { not: 'PROMOTEUR' },
        },
        select: { id: true, firstName: true, lastName: true, email: true, phone: true, status: true },
        orderBy: { lastName: 'asc' },
      });
      if (targets.length > MAX_TARGETS) targets = targets.slice(0, MAX_TARGETS);
    }

    // 2. Comptes utilisateurs existants (résolution par email — batch unique)
    const targetEmails = targets
      .map((t) => (typeof t.email === 'string' ? t.email.trim().toLowerCase() : null))
      .filter((e): e is string => !!e);
    const accountEmails = new Set<string>();
    if (targetEmails.length > 0) {
      try {
        const accountUsers = await this.prisma.user.findMany({
          where: { email: { in: targetEmails } },
          select: { email: true },
        });
        accountUsers.forEach((u) => {
          if (u.email) accountEmails.add(u.email.toLowerCase());
        });
      } catch {
        // Non bloquant — le filtre « sans identifiants » devient simplement inopérant
      }
    }

    // 3. Filtrer « sans identifiants » si demandé
    const hasAccount = (t: any) =>
      !!(typeof t.email === 'string' && accountEmails.has(t.email.trim().toLowerCase()));
    const queue = body.onlyWithoutAccount ? targets.filter((t) => !hasAccount(t)) : [...targets];

    // 4. Envoi en pool de concurrence 3
    const results: any[] = [];
    const summary = {
      total: queue.length, sent: 0, failed: 0,
      emailsSent: 0, emailsFailed: 0,
      // ⭐ canal WhatsApp (2026-12-24) — comptes dédiés + skips sans téléphone
      channel: channel as 'email' | 'whatsapp',
      whatsappSent: 0, whatsappFailed: 0, skippedNoPhone: 0,
      skippedAlreadyHavingAccount: body.onlyWithoutAccount ? targets.length - queue.length : 0,
    };
    const workers = Array.from({ length: Math.min(3, queue.length) }, async () => {
      for (;;) {
        const staff = queue.shift();
        if (!staff) return;
        const name = `${staff.firstName || ''} ${staff.lastName || ''}`.trim() || staff.id;
        try {
          // ⭐ 2026-12-24 — CANAL WHATSAPP : génération + email + annonce Meta.
          //    Les fiches sans téléphone sont « skipped » (comptées à part) au
          //    lieu de consommer une génération de mot de passe inutile.
          if (channel === 'whatsapp') {
            const phone = (staff.phone || '').trim();
            if (!phone) {
              summary.skippedNoPhone++;
              results.push({
                staffId: staff.id, name, success: false, skipped: true,
                message: 'Aucun téléphone sur la fiche RH — envoi WhatsApp impossible (l\'envoi email reste disponible fiche par fiche)',
              });
              continue;
            }
            const res = await this.credentialService.sendCredentialsByWhatsApp(
              staff.id, tenantId, triggeredByUserId,
            );
            if (res?.success) {
              summary.sent++;
              if (res.emailSent) summary.emailsSent++; else summary.emailsFailed++;
              if (res.whatsappSent) summary.whatsappSent++; else summary.whatsappFailed++;
              results.push({
                staffId: staff.id, name, success: true,
                message: res.message || null, email: res.email || staff.email || null,
                emailSent: !!res.emailSent, emailError: res.emailError || null,
                whatsappSent: !!res.whatsappSent, whatsappStatus: res.whatsappStatus || null,
                whatsappError: res.whatsappError || null,
              });
            } else {
              summary.failed++;
              results.push({ staffId: staff.id, name, success: false, message: res?.message || 'Envoi WhatsApp impossible' });
            }
            continue;
          }
          // ── Canal EMAIL (comportement historique inchangé) ──
          const res = await this.credentialService.generateOrRegenerateCredentials(
            staff.id, tenantId, triggeredByUserId,
          );
          if (res?.success) {
            summary.sent++;
            if (res.emailSent) summary.emailsSent++; else summary.emailsFailed++;
            results.push({
              staffId: staff.id, name, success: true,
              message: res.message || null, email: res.email || staff.email || null,
              emailSent: !!res.emailSent, emailError: res.emailError || null,
            });
          } else {
            summary.failed++;
            results.push({ staffId: staff.id, name, success: false, message: res?.message || 'Génération impossible' });
          }
        } catch (err: any) {
          summary.failed++;
          results.push({ staffId: staff.id, name, success: false, message: err?.message || 'Erreur inattendue' });
        }
      }
    });
    await Promise.all(workers);

    return {
      success: true,
      message: `${summary.sent} envoi(s) d'identifiants effectué(s) (canal ${channel === 'whatsapp' ? 'WhatsApp + email' : 'email'}), ${summary.failed} échec(s)`,
      results,
      summary,
    };
  }
}
