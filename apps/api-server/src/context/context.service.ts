/**
 * ============================================================================
 * CONTEXT SERVICE - SERVICE DE CONTEXTE TENANT
 * ============================================================================
 * 
 * Service pour récupérer et structurer le contexte complet d'un tenant
 * pour l'initialisation du dashboard.
 * 
 * ============================================================================
 */

import { Injectable, Logger, NotFoundException } from '@nestjs/common';
import { PrismaService } from '../database/prisma.service';
import { ConfigService } from '@nestjs/config';
import { AccessScopeService } from '../common/context/access-scope.service';
import { CacheService } from '../common/services/cache.service';
import { resolveLevelIdentityOverlay } from '../common/context/resolve-level-identity';

@Injectable()
export class ContextService {
  private readonly logger = new Logger(ContextService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly configService: ConfigService,
    private readonly accessScopeService: AccessScopeService,
    private readonly cacheService: CacheService,
  ) {}

  /**
   * Vérifie si l'utilisateur est PLATFORM_OWNER
   */
  private isPlatformOwner(user: any): boolean {
    if (!user) return false;
    const platformOwnerEmail = this.configService.get<string>('PLATFORM_OWNER_EMAIL');
    if (platformOwnerEmail && user.email === platformOwnerEmail) return true;
    if (user.role === 'PLATFORM_OWNER' || user.role === 'SUPER_ADMIN') return true;
    return false;
  }

  /**
   * Bootstrap du contexte tenant
   * 
   * Retourne toutes les informations nécessaires pour initialiser le dashboard
   */
  async bootstrap(userId: string, tenantId: string, role: string) {
    // ⭐ FIX CAPACITÉ (estimation 20/50/100 écoles) — cache 45 s par utilisateur :
    // /context/bootstrap = ~6-8 requêtes DB (user + tenant + école + année +
    // scope + ORION counts) + gros payload JSON. Lorsqu'une école entière se
    // connecte le matin, CHAQUE enseignant paie ce coût → file d'attente
    // observée (p95 9 s à 100 utilisateurs simultanés en test). Le cache
    // absorbe les rechargements/navigations dans la fenêtre de 45 s ; les
    // données (tenant, école, année, rôle, scope) ne changent pas à la seconde.
    const cacheKey = `ctx:boot:${userId}:${tenantId}`;
    try {
      const cached = await this.cacheService.get<any>(cacheKey);
      if (cached) {
        return cached;
      }
    } catch {
      // Cache indisponible → comportement précédent (pas de blocage)
    }

    // Récupérer l'utilisateur
    const user = await this.prisma.user.findUnique({
      where: { id: userId },
      select: {
        id: true,
        email: true,
        firstName: true,
        lastName: true,
        role: true,
        tenantId: true,
        createdAt: true,
        lastLogin: true,
      },
    });

    if (!user) {
      throw new NotFoundException('User not found');
    }

    // Récupérer le tenant
    const tenant = await this.prisma.tenant.findUnique({
      where: { id: tenantId },
      include: {
        country: {
          select: {
            name: true,
            code: true,
          },
        },
        schools: {
          select: {
            id: true,
            name: true,
            logo: true,
            address: true,
            primaryPhone: true,
            primaryEmail: true,
            educationLevels: true,
          },
        },
      },
    });

    if (!tenant) {
      throw new NotFoundException('Tenant not found');
    }

    if (tenant.status !== 'active') {
      throw new NotFoundException(`Tenant is not active. Status: ${tenant.status}`);
    }

    // Récupérer l'année académique active
    const academicYear = await this.prisma.academicYear.findFirst({
      where: {
        tenantId: tenantId,
        isActive: true,
      },
      orderBy: {
        startDate: 'desc',
      },
    });

    if (!academicYear) {
      this.logger.warn(`No active academic year found for tenant ${tenantId}`);
    }

    // Récupérer les permissions selon le rôle
    const permissions = await this.getPermissions(role, tenantId);

    // Récupérer le résumé ORION (si applicable)
    const orionSummary = await this.getOrionSummary(role, tenantId, academicYear?.id);

    // ⭐ Filtre Rôles × Pistes × Niveaux — périmètre serveur résolu depuis les
    //    profils métier (Teacher/Staff/affectations). Le frontend pilote sa
    //    langue UI et ses sélecteurs (niveau, piste) depuis ces données.
    let scope: any = null;
    try {
      const resolved = await this.accessScopeService.resolveUserScope({
        id: user.id,
        email: user.email,
        tenantId,
        role: user.role,
      });
      scope = {
        levelCodes: resolved.levelCodes,
        levelIds: resolved.levelIds,
        allLevels: resolved.allLevels,
        trackCodes: resolved.trackCodes,
        allTracks: resolved.allTracks,
        locale: resolved.locale,
        teacherId: resolved.teacherId,
        staffId: resolved.staffId,
        isTeacher: resolved.isTeacher,
        classIds: resolved.classIds,
      };
    } catch (e: any) {
      this.logger.warn(`Scope resolution failed for user ${user.id}: ${e.message}`);
    }

    // ⭐ 2026-12-13 — IDENTITÉ DE L'ÉCOLE RÉSOLUE PAR NIVEAU (exigence
    //    promoteur) : le nom/logo affiché par les shells (web + mobile) doit
    //    refléter le module Paramètres > Identité. Maternelle/primaire →
    //    identité GLOBALE de l'établissement ; secondaire → identité propre
    //    du secondaire (tenant_level_identity_profiles) quand le périmètre de
    //    l'utilisateur est restreint au secondaire. Résolution MÊME règle que
    //    le web (useSecondaryOnlyUser) : périmètre serveur pour les comptes
    //    scopés, CLASSES ASSIGNÉES pour les enseignants (scope.allLevels=true
    //    pour eux — leurs classes font foi).
    let identity: any = null;
    try {
      const school = (tenant as any).schools ?? null;
      const globalName: string = school?.name || tenant.name;
      const globalLogo: string | null = school?.logo ?? null;
      const SECONDARY_RE = /SECOND/i;
      let secondaryOnly = false;
      if (scope) {
        if (
          scope.allLevels &&
          scope.isTeacher &&
          Array.isArray(scope.classIds) &&
          scope.classIds.length > 0
        ) {
          // Enseignant : périmètre réel = SES classes assignées.
          const classes = await this.prisma.class.findMany({
            where: { id: { in: scope.classIds } },
            select: { schoolLevel: { select: { code: true } } },
          });
          secondaryOnly =
            classes.length > 0 &&
            classes.every((c: any) =>
              SECONDARY_RE.test(String(c?.schoolLevel?.code || '')),
            );
        } else if (
          !scope.allLevels &&
          Array.isArray(scope.levelCodes) &&
          scope.levelCodes.length > 0
        ) {
          secondaryOnly = scope.levelCodes.every((c: string) =>
            SECONDARY_RE.test(String(c)),
          );
        }
      }
      const overlay = secondaryOnly
        ? await resolveLevelIdentityOverlay(this.prisma, tenantId, {
            isSecondary: true,
          })
        : null;
      // ⭐ FIX 2026-12-15 (retour promoteur : « le mobile récupère l'ANCIENNE
      //    version du logo, le web a toujours la dernière ») — l'identité
      //    GLOBALE doit venir du profil d'identité ACTIF
      //    (tenant_identity_profiles — Paramètres → Identité, VERSIONNÉ :
      //    la dernière version enregistrée gagne) et NON du champ logo
      //    historique de la ligne schools (première version, jamais mise à
      //    jour). MÊME SOURCE que le web (GET /settings/identity →
      //    getActiveProfile) : le mobile affiche désormais la dernière
      //    version, avec repli legacy sur schools.logo.
      let globalIdentityProfile: any = null;
      try {
        globalIdentityProfile = await this.prisma.tenantIdentityProfile.findFirst({
          where: { tenantId, isActive: true },
          select: { schoolName: true, logoUrl: true, version: true },
        });
      } catch {
        globalIdentityProfile = null;
      }
      const effectiveGlobalName: string =
        globalIdentityProfile?.schoolName || globalName || '';
      const effectiveGlobalLogo: string | null =
        globalIdentityProfile?.logoUrl || globalLogo || null;
      identity = {
        schoolName: overlay?.schoolName || effectiveGlobalName || '',
        logoUrl: overlay?.logoUrl || effectiveGlobalLogo || null,
        source: overlay ? 'secondary' : 'global',
      };
    } catch (e: any) {
      this.logger.warn(
        `Level identity resolution failed for tenant ${tenantId}: ${e.message}`,
      );
    }

    const result: any = {
      tenant: {
        id: tenant.id,
        name: tenant.name,
        slug: tenant.slug,
        subdomain: tenant.subdomain,
        type: tenant.type,
        status: tenant.status,
        country: tenant.country,
        school: tenant.schools
          ? {
              id: tenant.schools.id,
              name: tenant.schools.name,
              logo: tenant.schools.logo,
              address: tenant.schools.address,
              phone: tenant.schools.primaryPhone,
              email: tenant.schools.primaryEmail,
              educationLevels: tenant.schools.educationLevels,
            }
          : null,
      },
      user: {
        id: user.id,
        email: user.email,
        firstName: user.firstName,
        lastName: user.lastName,
        role: user.role,
        isPlatformOwner: this.isPlatformOwner(user),
        createdAt: user.createdAt,
        lastLogin: user.lastLogin,
      },
      role: role,
      academicYear: academicYear ? {
        id: academicYear.id,
        name: academicYear.name,
        startDate: academicYear.startDate,
        endDate: academicYear.endDate,
        isActive: academicYear.isActive,
      } : null,
      permissions: permissions,
      orionSummary: orionSummary,
      scope,
      identity,
      timestamp: new Date().toISOString(),
    };

    try {
      await this.cacheService.set(cacheKey, result, 45 * 1000);
    } catch {
      // non critique
    }
    return result;
  }

  /**
   * Récupère les permissions selon le rôle
   */
  private async getPermissions(role: string, tenantId: string): Promise<any> {
    // TODO: Implémenter la récupération des permissions depuis la table Permissions
    // Pour l'instant, retourner des permissions basiques selon le rôle

    const rolePermissions: Record<string, any> = {
      PLATFORM_OWNER: {
        // Accès total
        canViewAllTenants: true,
        canManageTenants: true,
        canViewOrion: true,
        canManageOrion: true,
      },
      PROMOTER: {
        // Accès complet à l'école
        canViewFinance: true,
        canManageFinance: true,
        canViewStudents: true,
        canManageStudents: true,
        canViewTeachers: true,
        canManageTeachers: true,
        canViewExams: true,
        canManageExams: true,
        canViewSettings: true,
        canManageSettings: true,
        canViewOrion: true,
      },
      DIRECTOR: {
        // Pilotage pédagogique + administratif
        canViewStudents: true,
        canManageStudents: true,
        canViewTeachers: true,
        canManageTeachers: true,
        canViewExams: true,
        canManageExams: true,
        canViewFinance: true,
        canViewOrion: true,
        canManageSettings: false, // Pas de paramétrage avancé
      },
      ACCOUNTANT: {
        // Pilotage financier uniquement
        canViewFinance: true,
        canManageFinance: true,
        canViewStudents: false,
        canViewTeachers: false,
        canViewExams: false,
        canViewOrion: false,
      },
      SECRETARY: {
        // Secrétaire-comptable
        canViewFinance: true,
        canManageFinance: true,
        canViewStudents: true,
        canManageStudents: true,
        canViewTeachers: false,
        canViewExams: false,
        canViewOrion: false,
      },
      TEACHER: {
        // Espace pédagogique personnel
        canViewStudents: true,
        canViewTeachers: false,
        canViewExams: true,
        canManageExams: true,
        canViewFinance: false,
        canViewOrion: false,
      },
      PARENT: {
        // Suivi enfant(s)
        canViewStudents: true,
        canViewFinance: true, // Pour voir la situation financière
        canViewTeachers: false,
        canViewExams: false,
        canViewOrion: false,
      },
      STUDENT: {
        // Consultation uniquement
        canViewStudents: true,
        canViewTeachers: false,
        canViewExams: true,
        canViewFinance: false,
        canViewOrion: false,
      },
    };

    return rolePermissions[role] || {};
  }

  /**
   * Récupère le résumé ORION selon le rôle
   * 
   * ORION n'apparaît que pour :
   * - PLATFORM_OWNER
   * - PROMOTER
   * - DIRECTOR
   */
  private async getOrionSummary(role: string, tenantId: string, academicYearId?: string | null): Promise<any | null> {
    // ORION visible uniquement pour ces rôles
    const orionVisibleRoles = ['PLATFORM_OWNER', 'PROMOTER', 'DIRECTOR'];
    
    if (!orionVisibleRoles.includes(role)) {
      return null;
    }

    // TODO: Implémenter la récupération des données ORION
    // Pour l'instant, retourner un résumé basique

    try {
      const since = new Date(Date.now() - 7 * 24 * 60 * 60 * 1000);
      const yearFilter = academicYearId ? { academicYearId } : {};

      // Drapeaux de risque ORION (le modèle AuditLog n'a pas de champ level)
      const criticalAlerts = await this.prisma.orionRiskFlag.count({
        where: {
          tenantId,
          ...yearFilter,
          level: 'RED',
          createdAt: { gte: since },
        },
      });

      const dataInconsistencies = await this.prisma.auditLog.count({
        where: {
          tenantId,
          resource: 'DATA_INTEGRITY',
          createdAt: { gte: since },
        },
      });

      return {
        criticalAlerts: criticalAlerts,
        dataInconsistencies: dataInconsistencies,
        lastCheck: new Date().toISOString(),
        status: criticalAlerts > 0 ? 'warning' : 'ok',
      };
    } catch (error) {
      this.logger.error(`Error fetching ORION summary: ${error.message}`);
      return null;
    }
  }
}
