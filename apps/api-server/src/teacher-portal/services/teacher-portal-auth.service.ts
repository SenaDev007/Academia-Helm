/**
 * ============================================================================
 * HELM ENSEIGNANT — AUTHENTIFICATION DU PORTAIL ENSEIGNANT AUTONOME
 * ============================================================================
 *
 * Pattern répliqué de PortalAuthService.loginTeacher, mais :
 *   - Login par EMAIL + mot de passe (pas de matricule, pas de tenant en entrée)
 *   - Le tenant est le tenant personnel de l'enseignant (type: 'TEACHER')
 *   - L'inscription (register) provisionne tout l'univers puis renvoie
 *     directement une session connectée.
 */

import {
  Injectable,
  Logger,
  UnauthorizedException,
  BadRequestException,
} from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { ConfigService } from '@nestjs/config';
import * as bcrypt from 'bcryptjs';
import { PrismaService } from '../../database/prisma.service';
import { PortalSessionService } from '../../portal/services/portal-session.service';
import { AccessScopeService } from '../../common/context/access-scope.service';
import { TeacherProvisioningService } from './teacher-provisioning.service';
import {
  RegisterTeacherDto,
  TeacherStandaloneLoginDto,
  TeacherLevelCode,
} from '../dto/teacher-portal.dto';

const PORTAL_TEACHER = 'TEACHER' as const;

@Injectable()
export class TeacherPortalAuthService {
  private readonly logger = new Logger(TeacherPortalAuthService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly jwtService: JwtService,
    private readonly configService: ConfigService,
    private readonly portalSessionService: PortalSessionService,
    private readonly accessScopeService: AccessScopeService,
    private readonly provisioningService: TeacherProvisioningService,
  ) {}

  // ─────────────────────────────────────────────────────────────────────────
  //  INSCRIPTION
  // ─────────────────────────────────────────────────────────────────────────

  async register(
    dto: RegisterTeacherDto,
    ipAddress?: string,
    userAgent?: string,
  ) {
    const email = dto.email.trim().toLowerCase();

    const provisioned = await this.provisioningService.provisionStandaloneTeacher({
      email,
      password: dto.password,
      firstName: dto.firstName,
      lastName: dto.lastName,
      phone: dto.phone,
      levels: dto.levels,
    });

    // Connexion immédiate après inscription
    const loginResponse = await this.buildLoginResponse(
      provisioned.userId,
      provisioned.tenantId,
      provisioned.teacherId,
      ipAddress,
      userAgent,
      { justRegistered: true, levels: provisioned.levels },
    );

    // ⭐ Abonnement non encore activé (compte tout juste créé) : le front
    //    oriente l'enseignant vers le paiement d'activation du compteur.
    return {
      ...loginResponse,
      subscription: { status: 'TRIAL', currentPeriodEnd: null, daysRemaining: null },
    };
  }

  // ─────────────────────────────────────────────────────────────────────────
  //  CONNEXION (email + mot de passe, sans tenant)
  // ─────────────────────────────────────────────────────────────────────────

  async login(dto: TeacherStandaloneLoginDto, ipAddress?: string, userAgent?: string) {
    const email = dto.email.trim().toLowerCase();

    const user = await this.prisma.user.findFirst({
      where: { email, status: 'active' },
      include: { userTenants: { include: { tenant: true } } },
    });
    if (!user) {
      throw new UnauthorizedException('Identifiants invalides');
    }

    // ⭐ REALM ENSEIGNANT (isolation des identifiants — 2026-10-16) :
    //    l'espace enseignant se résout via users.tenantId OU via UserTenant.
    //    Le MÊME email peut exister côté Academia Helm (écoles/patronat)
    //    avec ses propres identifiants : un compte école/patronat sans
    //    espace enseignant est refusé AVANT toute comparaison de mot de
    //    passe — aucun mélange entre les deux plateformes.
    const teacherTenant =
      this.pickTeacherTenant(user) ?? (await this.fetchTeacherTenantByDirectId(user));
    if (!teacherTenant) {
      throw new UnauthorizedException(
        'Aucun espace enseignant pour cette adresse. Inscrivez-vous depuis la page d’inscription du portail enseignant.',
      );
    }

    // ⭐ Mot de passe du REALM ENSEIGNANT UNIQUEMENT (TeacherPortalCredential).
    //    users.passwordHash (realm écoles/patronat) n'est JAMAIS comparé ici,
    //    sauf rétro-compatibilité pour les comptes enseignants créés AVANT
    //    l'isolation (bascule douce vers le credential isolé).
    // ⭐ LOT 223 — AUTO-GUÉRISON DE DIVERGENCE : si la ligne credential existe
    //    mais refuse le mot de passe alors que users.passwordHash (realm
    //    école/RH) l'ACCEPTE, le realm enseignant est obsolète (mots de passe
    //    écrits par la RH/la réinitialisation avant la convergence LOT 223).
    //    On aligne le realm sur le hash actif ET on laisse la connexion
    //    réussir : un enseignant qui connaît le mot de passe ACTIF de son
    //    compte doit pouvoir se connecter — le système ne peut plus se
    //    contredire lui-même (« mot de passe incorrect » alors que la
    //    régénération vient de l'envoyer). Journalisé pour traçabilité.
    const credential = await this.prisma.teacherPortalCredential.findUnique({
      where: { userId: user.id },
    });
    let isPasswordValid = false;
    if (credential) {
      isPasswordValid = await bcrypt.compare(dto.password, credential.passwordHash);
      if (!isPasswordValid && user.passwordHash) {
        const matchesActiveUserHash = await bcrypt.compare(dto.password, user.passwordHash);
        if (matchesActiveUserHash) {
          await this.prisma.teacherPortalCredential
            .update({
              where: { userId: user.id },
              data: { passwordHash: user.passwordHash, email: user.email },
            })
            .catch(() => undefined);
          isPasswordValid = true;
          this.logger.warn(
            `🔧 Realm enseignant resynchronisé au login pour ${user.email} ` +
            `(hash credential obsolète ≠ hash actif users — convergence LOT 223)`,
          );
        }
      }
    } else if (user.passwordHash) {
      isPasswordValid = await bcrypt.compare(dto.password, user.passwordHash);
      if (isPasswordValid) {
        await this.prisma.teacherPortalCredential
          .create({
            data: { userId: user.id, email: user.email, passwordHash: user.passwordHash },
          })
          .catch(() => undefined);
      }
    }
    if (!isPasswordValid) {
      throw new UnauthorizedException('Identifiants invalides');
    }

    // Teacher du tenant personnel (liaison par email)
    const teacher = await this.prisma.teacher.findFirst({
      where: {
        tenantId: teacherTenant.id,
        email: { equals: user.email, mode: 'insensitive' },
      },
    });
    if (!teacher) {
      throw new UnauthorizedException(
        'Profil enseignant introuvable pour ce compte. Contactez le support.',
      );
    }

    // ⭐ État de l'abonnement : compte INACTIF (fin de grâce) → la page de
    //    paiement est proposée à la connexion (spécification Helm Enseignant).
    const subscriptionState = await this.resolveSubscriptionState(teacherTenant.id);

    return {
      ...await this.buildLoginResponse(
        user.id,
        teacherTenant.id,
        teacher.id,
        ipAddress,
        userAgent,
      ),
      subscription: subscriptionState,
    };
  }

  /**
   * ⭐ État d'abonnement embarqué dans la réponse login/register :
   *    - SUSPENDED/BLOCKED → le front redirige vers /prof/checkout
   *      (page de paiement pour réactiver le compte) ;
   *    - TRIAL/absent → l'inscription vient d'avoir lieu, le front oriente
   *      vers le paiement d'activation (onboarding) ;
   *    - ACTIVE/GRACE_PERIOD → accès normal au tableau de bord.
   */
  private async resolveSubscriptionState(tenantId: string) {
    const subscription = await this.prisma.helmSubscription.findUnique({
      where: { tenantId },
    });
    if (!subscription) {
      return { status: 'TRIAL', currentPeriodEnd: null as string | null, daysRemaining: null as number | null };
    }
    const now = new Date();
    const daysRemaining = subscription.currentPeriodEnd
      ? Math.max(
          0,
          Math.ceil(
            (subscription.currentPeriodEnd.getTime() - now.getTime()) / (1000 * 60 * 60 * 24),
          ),
        )
      : null;
    return {
      status: String(subscription.status),
      currentPeriodEnd: subscription.currentPeriodEnd?.toISOString() ?? null,
      daysRemaining,
    };
  }

  // ─────────────────────────────────────────────────────────────────────────
  //  PROFIL — état de l'espace (niveaux, abonnement, identité documentaire)
  // ─────────────────────────────────────────────────────────────────────────

  async getProfile(userId: string) {
    const user = await this.prisma.user.findUnique({
      where: { id: userId },
      include: { userTenants: { include: { tenant: true } } },
    });
    if (!user) throw new UnauthorizedException('Session invalide');

    // ⭐ Realm enseignant : résolution via UserTenant (email partagé entre
    //    plateformes) avec fallback users.tenantId (comptes 100% enseignant).
    const teacherTenant =
      this.pickTeacherTenant(user) ?? (await this.fetchTeacherTenantByDirectId(user));
    if (!teacherTenant) {
      throw new UnauthorizedException('Ce portail est réservé aux enseignants autonomes');
    }
    const tenant = teacherTenant;

    const teacher = await this.prisma.teacher.findFirst({
      where: { tenantId: tenant.id, email: { equals: user.email, mode: 'insensitive' } },
    });

    const schoolLevels = await this.prisma.schoolLevel.findMany({
      where: { tenantId: tenant.id },
      orderBy: { order: 'asc' },
      select: { id: true, code: true, name: true, label: true, isActive: true },
    });

    const academicYear = await this.prisma.academicYear.findFirst({
      where: { tenantId: tenant.id, isActive: true },
      orderBy: { createdAt: 'desc' },
    });

    // Identité documentaire (en-têtes / pieds de page des documents)
    // ⭐ FIX 2026-10-16 : `findUnique({ where: { tenantId } })` était INVALIDE —
    //    TenantIdentityProfile n'a que @@unique([tenantId, version]) (tenantId
    //    seul n'est PAS unique) → PrismaClientValidationError → 400 « Données
    //    invalides » → TOUT le profil tombait (Paramètres « Impossible de
    //    charger vos paramètres », dashboard, onglet Abonnement « Compte non
    //    activé » alors que l'abonnement est ACTIF en base). Pattern correct
    //    utilisé partout ailleurs : findFirst version active.
    const identityProfile = await this.prisma.tenantIdentityProfile.findFirst({
      where: { tenantId: tenant.id, isActive: true },
      orderBy: { version: 'desc' },
    });

    // Abonnement Helm Enseignant
    const helmSubscription = await this.prisma.helmSubscription.findFirst({
      where: { tenantId: tenant.id },
      orderBy: { createdAt: 'desc' },
    });

    // Comptes de contenu
    // ⭐ Matières : uniquement celles des niveaux ACTIVÉS (les matières du
    //    référentiel des niveaux inactifs — ex. SECONDAIRE — existent en base
    //    mais ne sont pas installées pour l'espace de travail de l'enseignant).
    const activeLevelIds = schoolLevels.filter((l) => l.isActive).map((l) => l.id);
    const [classesCount, subjectsCount, studentsCount] = await Promise.all([
      this.prisma.academicClass.count({
        where: { tenantId: tenant.id, academicYearId: academicYear?.id ?? undefined, isActive: true },
      }),
      this.prisma.subject.count({
        where: {
          tenantId: tenant.id,
          academicYearId: academicYear?.id ?? undefined,
          ...(activeLevelIds.length > 0 ? { schoolLevelId: { in: activeLevelIds } } : {}),
        },
      }),
      this.prisma.student.count({ where: { tenantId: tenant.id } }),
    ]);

    return {
      user: {
        id: user.id,
        email: user.email,
        firstName: user.firstName,
        lastName: user.lastName,
        avatarUrl: (user as any).avatarUrl ?? null,
        role: user.role,
      },
      teacher: teacher
        ? { id: teacher.id, matricule: teacher.matricule, phone: teacher.phone }
        : null,
      tenant: { id: tenant.id, name: tenant.name, slug: tenant.slug },
      levels: schoolLevels.map((l) => ({
        code: l.code,
        name: l.name,
        label: l.label,
        isActive: l.isActive,
      })),
      academicYear: academicYear
        ? { id: academicYear.id, name: academicYear.name, label: academicYear.label }
        : null,
      identity: identityProfile
        ? {
            schoolName: identityProfile.schoolName,
            logoUrl: identityProfile.logoUrl,
            address: identityProfile.address,
            phonePrimary: identityProfile.phonePrimary,
            email: identityProfile.email,
            slogan: identityProfile.slogan,
          }
        : null,
      subscription: helmSubscription
        ? {
            plan: 'Helm Enseignant',
            planCode: (helmSubscription as any).plan,
            status: (helmSubscription as any).status,
            billingCycle: (helmSubscription as any).billingCycle,
            monthlyAmount: (helmSubscription as any).monthlyAmount,
            currentPeriodStart: (helmSubscription as any).currentPeriodStart,
            currentPeriodEnd: (helmSubscription as any).currentPeriodEnd,
            gracePeriodEnd: (helmSubscription as any).gracePeriodEnd,
            lastPaymentDate: (helmSubscription as any).lastPaymentDate,
            trialEnd: (helmSubscription as any).trialEnd,
            daysRemaining: (helmSubscription as any).currentPeriodEnd
              ? Math.max(
                  0,
                  Math.ceil(
                    ((helmSubscription as any).currentPeriodEnd.getTime() - Date.now()) /
                      (1000 * 60 * 60 * 24),
                  ),
                )
              : null,
          }
        : null,
      stats: { classes: classesCount, subjects: subjectsCount, students: studentsCount },
    };
  }

  // ─────────────────────────────────────────────────────────────────────────
  //  INVITATION DU PROMOTEUR — boucle de croissance B2B
  // ─────────────────────────────────────────────────────────────────────────

  async invitePromoter(userId: string, dto: InviteInput) {
    const user = await this.prisma.user.findUnique({
      where: { id: userId },
      include: { userTenants: { include: { tenant: true } } },
    });
    if (!user) throw new UnauthorizedException('Session invalide');

    // ⭐ Realm enseignant : le tenant d'appartenance est l'espace enseignant
    //    (l'email peut être partagé avec les portails plateforme).
    const teacherTenant =
      this.pickTeacherTenant(user) ?? (await this.fetchTeacherTenantByDirectId(user));
    if (!teacherTenant) throw new UnauthorizedException('Session invalide');

    // Trace l'invitation (analytics produit — non bloquant)
    try {
      await this.prisma.inAppNotification.create({
        data: {
          tenantId: teacherTenant.id,
          recipientId: user.id,
          type: 'PROMOTER_INVITE',
          title: 'Invitation promoteur envoyée',
          body: `Invitation envoyée à ${dto.promoterEmail}${dto.schoolName ? ` (${dto.schoolName})` : ''}`,
          priority: 'MEDIUM',
          data: { promoterEmail: dto.promoterEmail, schoolName: dto.schoolName ?? null },
        },
      });
    } catch (e: any) {
      this.logger.warn(`⚠️ Invite notification: ${e.message}`);
    }

    // ⭐ 2026-10-16 — LE LIEN DOIT PRÉSENTER ACADEMIA HELM, pas un mur de
    //    connexion. Avant : /promoteur?ref=… (page protégée → redirection
    //    login). Maintenant : la landing publique du site principal, qui
    //    présente la plateforme (modules, fonctionnalités, tarification) et
    //    propose l'inscription — c'est ce que voit le promoteur quand il
    //    clique depuis Facebook / WhatsApp / un email.
    //    `?ref=` conserve le traçage du parrainage (code = 8 premiers chars du
    //    tenant enseignant) sans exposer l'UUID complet.
    const frontend = (
      this.configService.get<string>('FRONTEND_URL') || 'https://academiahelm.com'
    ).trim().replace(/\/$/, '');
    const inviteLink = `${frontend}/?ref=${teacherTenant.id.slice(0, 8)}`;

    return {
      success: true,
      promoterEmail: dto.promoterEmail,
      inviteLink,
      message:
        'Votre promoteur recevra une présentation d’Academia Helm. Vous pouvez aussi lui partager le lien directement.',
    };
  }

  // ─────────────────────────────────────────────────────────────────────────
  //  PRIVÉ
  // ─────────────────────────────────────────────────────────────────────────

  /** Tenant TEACHER lié via UserTenant (include userTenants + tenant requis). */
  private pickTeacherTenant(
    user: { userTenants?: { tenant: { type?: string } | null }[] },
  ): { id: string; name: string; slug: string; type?: string } | null {
    const linked = (user.userTenants ?? []).find((ut) => (ut.tenant as any)?.type === 'TEACHER');
    return linked ? (linked.tenant as any) : null;
  }

  /** Fallback : users.tenantId direct (comptes 100% enseignant). */
  private async fetchTeacherTenantByDirectId(user: { tenantId: string | null }) {
    if (!user.tenantId) return null;
    const direct = await this.prisma.tenant.findUnique({ where: { id: user.tenantId } });
    return direct && (direct as any).type === 'TEACHER' ? (direct as any) : null;
  }

  private async buildLoginResponse(
    userId: string,
    tenantId: string,
    teacherId: string,
    ipAddress?: string,
    userAgent?: string,
    extra?: { justRegistered?: boolean; levels?: TeacherLevelCode[] },
  ) {
    const user = await this.prisma.user.findUnique({ where: { id: userId } });
    if (!user) throw new UnauthorizedException('Utilisateur introuvable');
    const teacher = await this.prisma.teacher.findUnique({ where: { id: teacherId } });

    // ⭐ Rôle du REALM enseignant — indépendant du rôle plateforme de la
    //    ligne users (un PATRONAT_ADMIN côté Academia Helm reste ENSEIGNANT
    //    dans ce portail) : aucune fuite de contexte entre les plateformes.
    const realmRole = 'ENSEIGNANT';

    const session = await this.portalSessionService.createSession(
      tenantId,
      PORTAL_TEACHER,
      user.id,
      ipAddress,
      userAgent,
    );

    const token = this.jwtService.sign(
      {
        sub: user.id,
        email: user.email,
        tenantId,
        role: realmRole,
        portalType: PORTAL_TEACHER,
      },
      { expiresIn: '24h' },
    );

    await this.prisma.user.update({
      where: { id: user.id },
      data: {
        lastLogin: new Date(),
        // ⭐ LOT 223 — purge du mot de passe temporaire RH après une connexion
        //    réussie (même sémantique que les portails école/plateforme via
        //    usersRepository.updateLastLogin) : le compte est « utilisé », un
        //    futur renvoi d'identifiants RH regénérera un nouveau mot de passe.
        tempPassword: null,
      },
    });

    // Périmètre serveur (Rôles × Pistes × Niveaux) — même contrat que loginTeacher
    let scopeSummary: any = null;
    try {
      const scope = await this.accessScopeService.resolveUserScope({
        id: user.id,
        email: user.email,
        tenantId,
        role: realmRole,
        isSuperAdmin: false,
      });
      scopeSummary = {
        levelCodes: scope.levelCodes,
        allLevels: scope.allLevels,
        trackCodes: scope.trackCodes,
        allTracks: scope.allTracks,
        locale: scope.locale,
        teacherId: scope.teacherId,
        isTeacher: scope.isTeacher,
        classIds: scope.classIds,
      };
    } catch {
      scopeSummary = null;
    }

    return {
      user: {
        id: user.id,
        email: user.email,
        firstName: user.firstName,
        lastName: user.lastName,
        avatarUrl: (user as any).avatarUrl ?? null,
        role: realmRole,
        tenantId,
      },
      teacher: teacher ? { id: teacher.id, matricule: teacher.matricule } : null,
      scope: scopeSummary,
      token,
      sessionId: session.id,
      portalType: PORTAL_TEACHER,
      ...(extra?.justRegistered ? { justRegistered: true } : {}),
      ...(extra?.levels ? { levels: extra.levels } : {}),
    };
  }
}

interface InviteInput {
  promoterEmail: string;
  schoolName?: string;
  message?: string;
}
