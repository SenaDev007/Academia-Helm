/**
 * ============================================================================
 * STAFF CREDENTIAL SERVICE - CRÉATION AUTOMATIQUE DE CREDENTIALS
 * ============================================================================
 * 
 * Lorsqu'un employé signe son contrat et devient ACTIF, ce service :
 * 1. Crée automatiquement un compte utilisateur (User) dans le système d'auth
 * 2. Mappe le roleType du Staff vers le rôle plateforme correspondant
 * 3. Génère un mot de passe temporaire sécurisé
 * 4. Envoie un email professionnel avec les credentials, le niveau
 *    d'accréditation et le lien du sous-domaine de l'école
 * 
 * Règles d'identification :
 *   - Enseignants : identifiant = matricule (tenantMatricule)
 *   - Autres personnel : identifiant = adresse email
 * 
 * Design V2 : Palette Academia Helm
 *   - Navy #0A2A5E / Gold #F2C94C
 * ============================================================================
 */

import { Injectable, Logger } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { PrismaService } from '../../database/prisma.service';
// ⭐ 2026-11-26 — double identité : e-mail du NIVEAU du personnel.
import { resolveEmailLevelCategory } from '../../common/utils/level-category.helper';
import { EmailService } from '../../communication/services/email.service';
// ⭐ 2026-12-24 (demande promoteur) — canal WhatsApp API pour les identifiants
// du personnel (module RH > Administration — individuel + groupé) : même
// chaîne CDC que bulletin_disponible / compte_parent_bienvenue_v2.
import { WhatsAppCloudService } from '../../communication/services/whatsapp-cloud.service';
import { UserRole, ROLE_PORTAL_MAP, Portal } from '../../common/enums/user-role.enum';
import { ADMIN_ROLE_TO_USER_ROLE, resolveUserRoleWithLevel, resolveAggregatedUserRole } from '../../common/constants/admin-roles';
import { renderCredentialEmail, TenantBranding } from '../recruitment-email-templates';
import { syncTeacherPortalRealm } from '../../common/utils/credential-realms';
import type { RealmSyncResult } from '../../common/utils/credential-realms';
import * as bcrypt from 'bcryptjs';
import * as crypto from 'crypto';

/** Verdicts de vérification pré-vol (LOT 223) — renvoyés à l'UI RH. */
interface PreflightCheck {
  path: string;
  ok: boolean;
  relevant: boolean;
  detail?: string;
}

interface PreflightResult {
  ok: boolean;
  checks: PreflightCheck[];
}

/**
 * Politique de mot de passe chargée depuis les SecuritySettings du tenant.
 * Si aucun paramètre n'est trouvé, on utilise les valeurs par défaut.
 */
interface PasswordPolicy {
  minLength: number;
  requireUppercase: boolean;
  requireLowercase: boolean;
  requireNumbers: boolean;
  requireSpecial: boolean;
}

const DEFAULT_PASSWORD_POLICY: PasswordPolicy = {
  minLength: 8,
  requireUppercase: true,
  requireLowercase: true,
  requireNumbers: true,
  requireSpecial: false,
};

const SPECIAL_CHARS = '!@#$%^&*?';

// ── Mapping Staff roleType → UserRole ──
//    (ADMIN_ROLE_TO_USER_ROLE est importé depuis common/constants/admin-roles.ts)

const STAFF_ROLE_TO_USER_ROLE: Record<string, UserRole> = {
  TEACHER: UserRole.ENSEIGNANT,
  ADMIN: UserRole.SECRETAIRE,
  SUPPORT: UserRole.SECRETAIRE,
  DIRECTOR: UserRole.DIRECTEUR,
  OTHER: UserRole.SECRETAIRE,
};

// (ADMIN_ROLE_TO_USER_ROLE est importé depuis common/constants/admin-roles.ts)

// ── Labels lisibles pour les rôles ──

const ROLE_LABELS: Record<string, string> = {
  [UserRole.ENSEIGNANT]: 'Enseignant',
  [UserRole.SECRETAIRE]: 'Secrétaire',
  [UserRole.COMPTABLE]: 'Comptable',
  [UserRole.SECRETAIRE_COMPTABLE]: 'Secrétaire Comptable',
  [UserRole.DIRECTEUR]: 'Directeur',
  [UserRole.CENSEUR]: 'Censeur',
  [UserRole.SURVEILLANT]: 'Surveillant',
  [UserRole.PROMOTEUR]: 'Promoteur',
};

const PORTAL_LABELS: Record<string, string> = {
  [Portal.ECOLE]: 'Portail École',
  [Portal.ENSEIGNANT]: 'Portail Enseignant',
  [Portal.PLATEFORME]: 'Portail Plateforme',
  [Portal.PARENT_ELEVE]: 'Portail Parent/Élève',
};

// ── Refinement: position-based role detection ──

function refineUserRole(roleType: string, position?: string): UserRole {
  // Base mapping
  const baseRole = STAFF_ROLE_TO_USER_ROLE[roleType] || UserRole.SECRETAIRE;

  // If ADMIN type, check position for more specific role
  // ⭐ Ordre IMPORTANT : on vérifie d'abord les rôles les plus spécifiques
  //    (SECRETAIRE_COMPTABLE avant COMPTABLE, SURVEILLANT_GENERAL avant SURVEILLANT)
  //    car "Secrétaire-Comptable" contient "comptable" et matcherait COMPTABLE
  //    si on vérifiait COMPTABLE en premier.
  if (roleType === 'ADMIN' || roleType === 'SUPPORT') {
    const posLower = (position || '').toLowerCase();

    // ── Rôles spécifiques (à vérifier EN PREMIER) ──
    if (posLower.includes('secrétaire comptable') || posLower.includes('secretaire comptable') || posLower.includes('secrétaire-comptable') || posLower.includes('secretaire-comptable')) {
      return UserRole.SECRETAIRE_COMPTABLE;
    }
    if (posLower.includes('surveillant général') || posLower.includes('surveillant general') || posLower.includes('surveillant-général') || posLower.includes('surveillant-general')) {
      return UserRole.SURVEILLANT;
    }
    if (posLower.includes('censeur')) {
      return UserRole.CENSEUR;
    }
    // ⭐ Coordinateur / Coordonnateur / Coordinator — poste présent dans
    //    certaines écoles (coordinateur pédagogique, académique, de niveau...).
    //    Variantes couvertes : « coordinateur », « coordinatrice »,
    //    « coordonnateur » (orthographe fréquente au Bénin), « coordinator »
    //    et « coordination » (ex. « Responsable de la coordination »).
    //    → DIRECTEUR, car c'est le seul UserRole existant qui donne au
    //    coordinateur le bon profil de bout en bout :
    //    - role-portal-map (front) classe PEDAGOGIC_COORDINATOR dans
    //      DIRECTION_ROLES → modules direction + pédagogie + examens —
    //      exactement le profil module de DIRECTEUR (SANS finance/RH/paramètres) ;
    //    - CENSEUR serait verrouillé SECONDAIRE par son scope serveur —
    //      faux pour un coordinateur maternelle/primaire ;
    //    - le rôle étendu 'PEDAGOGIC_COORDINATOR' n'est pas admis par la regex
    //      adminRolePattern de portal-auth.service (login portail école) —
    //      inutilisable comme rôle de compte sans refonte de l'auth ;
    //    - le fallback actuel (SECRETAIRE) est manifestement faux.
    if (
      posLower.includes('coordinat') ||
      posLower.includes('coordonnat') ||
      posLower.includes('coordinator')
    ) {
      return UserRole.DIRECTEUR;
    }
    if (posLower.includes('économe') || posLower.includes('econome') || posLower.includes('intendant')) {
      return UserRole.COMPTABLE; // Économe/Intendant → COMPTABLE (gestion financière)
    }
    if (posLower.includes('proviseur') || posLower.includes('directeur des études') || posLower.includes('directeur général') || posLower.includes('directeur adjoint')) {
      return UserRole.DIRECTEUR;
    }

    // ── Rôles génériques (à vérifier EN SECOND) ──
    if (posLower.includes('comptable') || posLower.includes('compta')) {
      return UserRole.COMPTABLE;
    }
    if (posLower.includes('secrétaire') || posLower.includes('secretaire')) {
      return UserRole.SECRETAIRE;
    }
    if (posLower.includes('surveillant') || posLower.includes('surv')) {
      return UserRole.SURVEILLANT;
    }
    if (posLower.includes('directeur') || posLower.includes('director') || posLower.includes('principal')) {
      return UserRole.DIRECTEUR;
    }
  }

  return baseRole;
}

@Injectable()
export class StaffCredentialService {
  private readonly logger = new Logger(StaffCredentialService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly emailService: EmailService,
    private readonly config: ConfigService,
    // ⭐ 2026-12-24 — envoi des identifiants par WhatsApp API Cloud (Meta).
    private readonly whatsappCloudService: WhatsAppCloudService,
  ) {}

  /**
   * Crée les credentials pour un employé dont le contrat vient d'être signé.
   * Appelé automatiquement après la transition Staff: PENDING_SIGNATURE → ACTIVE.
   * 
   * @returns Résultat de la création ou null si déjà existant/impossible
   */
  async createCredentialsForStaff(staffId: string, tenantId: string): Promise<{
    created: boolean;
    userId?: string;
    username?: string;
    password?: string;
    role?: string;
    emailSent?: boolean;
    emailError?: string;
    error?: string;
  } | null> {
    try {
      // 1. Récupérer le staff avec toutes les infos nécessaires
      const staff = await this.prisma.staff.findFirst({
        where: { id: staffId, tenantId },
        include: {
          schoolLevel: { select: { id: true, name: true, code: true } },
        },
      });

      if (!staff) {
        this.logger.warn(`Staff ${staffId} not found — skipping credential creation`);
        return null;
      }

      // Vérifier que le staff est actif
      if (staff.status !== 'ACTIVE') {
        this.logger.warn(`Staff ${staffId} is not ACTIVE (${staff.status}) — skipping credential creation`);
        return null;
      }

      // Vérifier qu'on a un email
      if (!staff.email) {
        this.logger.warn(`Staff ${staffId} has no email — cannot create credentials`);
        return { created: false, error: 'Aucune adresse email renseignée pour ce personnel' };
      }

      // 2. Vérifier si un utilisateur existe déjà avec cet email
      const existingUser = await this.prisma.user.findFirst({
        where: { email: staff.email.trim().toLowerCase() },
      });

      if (existingUser) {
        // ⭐ FIX CROSS-TENANT (bug « Utilisateur associé non trouvé » du portail
        //    enseignant) : un compte existe déjà avec cet email. Ancien
        //    comportement : échec silencieux (« Un compte existe déjà ») → le
        //    personnel ne pouvait JAMAIS se connecter si le compte existait dans
        //    un autre tenant (loginTeacher cherche le User par email + tenantId).
        //    Nouveau comportement : on délègue à generateOrRegenerateCredentials
        //    qui réassigne le compte au tenant du staff, resynchronise son
        //    identité (prénom/nom/rôle) et génère un nouveau mot de passe
        //    envoyé par email.
        this.logger.log(
          `User already exists for ${staff.email} — delegating to credential regeneration (handles cross-tenant reassignment)`,
        );
        const regen = await this.generateOrRegenerateCredentials(staffId, tenantId);
        return {
          created: regen.success,
          userId: regen.userId,
          username: regen.username,
          emailSent: regen.emailSent,
          error: regen.success ? undefined : (regen.error || regen.message),
        };
      }

      // 3. Déterminer le rôle plateforme
      //    ⭐ Priorité : staff_admin_assignments > refineUserRole(roleType, position)
      //    On cherche d'abord les affectations admin ACTIVES du staff pour
      //    déterminer son rôle précis (SECRETAIRE, COMPTABLE, SECRETAIRE_COMPTABLE,
      //    DIRECTEUR, CENSEUR, SURVEILLANT, etc.). Si aucune affectation, on
      //    fallback sur refineUserRole qui parse staff.position.
      //    ⭐⭐ On utilise resolveUserRoleWithLevel qui prend en compte le
      //        schoolLevelCode de l'affectation pour produire un UserRole
      //        niveau-spécifique (ex: SECRETAIRE_COMPTABLE_MAT_PRI).
      let userRole: UserRole;
      // ⭐ FIX CUMULS (2026-09-06) : toutes les affectations actives sont agrégées
      //    (avant : take:1 → un staff « Directeur + Enseignant » ou multi-postes
      //    perdait ses autres casquettes au moment de créer son compte).
      const adminAssignments = await this.prisma.staffAdminAssignment.findMany({
        where: { staffId, tenantId, isActive: true },
        orderBy: { startDate: 'desc' },
      });
      if (adminAssignments.length > 0) {
        const resolvedRole = resolveAggregatedUserRole(
          adminAssignments.map((a) => ({ adminRole: a.adminRole, schoolLevelCode: a.schoolLevelCode })),
        );
        userRole = resolvedRole as UserRole;
        this.logger.log(`Role determined from admin assignments (aggregated): ${adminAssignments.map((a) => `${a.adminRole}@${a.schoolLevelCode}`).join(' + ')} → ${userRole}`);
      } else {
        userRole = refineUserRole(staff.roleType, staff.position);
        this.logger.log(`Role determined from refineUserRole: roleType=${staff.roleType}, position=${staff.position} → ${userRole}`);
      }
      const portal = ROLE_PORTAL_MAP[userRole] || Portal.ECOLE;

      // 4. Déterminer l'identifiant de connexion
      //    Enseignants → matricule | Autres → email
      const isTeacher = staff.roleType === 'TEACHER';
      let username: string;
      
      if (isTeacher) {
        // Utiliser le tenantMatricule (spécifique à l'école) ou le globalMatricule
        username = staff.tenantMatricule || staff.globalMatricule || staff.employeeNumber || staff.email;
        if (!staff.tenantMatricule && !staff.globalMatricule && !staff.employeeNumber) {
          this.logger.warn(`Teacher ${staffId} has no matricule — falling back to email as username`);
        }
      } else {
        username = staff.email.trim().toLowerCase();
      }

      // ⭐ LOT 215 — identifiant affiché dans l'email selon le PORTAIL du rôle
      //    (voir generateOrRegenerateCredentials) : portail ÉCOLE → adresse
      //    email ; portail ENSEIGNANT → matricule.
      const normalizedEmail = staff.email.trim().toLowerCase();
      const isSchoolPortal = portal === Portal.ECOLE;
      const mainIdentifier = isSchoolPortal ? normalizedEmail : username;

      // 5. Générer un mot de passe temporaire sécurisé
      const tempPassword = this.generateSecurePassword(await this.loadPasswordPolicy(tenantId));
      const hashedPassword = await bcrypt.hash(tempPassword, 10);

      // 6. Créer l'utilisateur dans la base
      //    ⭐ tempPassword stockée → un renvoi ultérieur (compte jamais
      //    connecté) ré-enverra CE MÊME mot de passe (ré-envoi convergent).
      const user = await this.prisma.user.create({
        data: {
          email: staff.email.trim().toLowerCase(),
          passwordHash: hashedPassword,
          tempPassword,
          firstName: staff.firstName || '',
          lastName: staff.lastName || '',
          role: userRole,
          tenantId,
          status: 'active',
        },
      });

      this.logger.log(`✅ User created: ${user.id} (${user.email}) with role ${userRole}`);

      // ⭐ LOT 223 — CONVERGENCE DU REALM ENSEIGNANT AUTONOME : le mot de passe
      //    vient d'être écrit dans users.passwordHash ; l'espace enseignant
      //    autonome (teacher_portal_credentials) doit accepter le MÊME mot de
      //    passe — sinon l'enseignant se connecte au portail école mais se fait
      //    rejeter au portail autonome avec le même identifiant reçu par email.
      const realmSync = await syncTeacherPortalRealm(this.prisma, user.id, hashedPassword);
      if (realmSync.skipped) {
        this.logger.log(`[createCredentials] realm enseignant non concerné : ${realmSync.reason}`);
      }

      // 7. Récupérer les infos du tenant pour le sous-domaine
      const tenant = await this.prisma.tenant.findFirst({
        where: { id: tenantId },
        select: { id: true, name: true, slug: true, subdomain: true },
      });

      const schoolSubdomain = tenant?.subdomain || tenant?.slug || '';
      const schoolName = tenant?.name || 'Academia Helm';
      const baseDomain = process.env.APP_PUBLIC_URL || process.env.FRONTEND_URL || 'https://academiahelm.com';
      
      // Construire l'URL de connexion
      let loginUrl: string;
      if (schoolSubdomain) {
        // Sous-domaine : https://ecole.academiahelm.com
        const domain = baseDomain.replace(/^https?:\/\//, '');
        loginUrl = `https://${schoolSubdomain}.${domain}`;
      } else {
        loginUrl = baseDomain;
      }

      // 8. Envoyer l'email avec les credentials
      // ⭐ FIX 2026-12-24 — sendCredentialEmail ne throw JAMAIS (sendCategorized
      //    retourne { success, error }) : on inspecte le RÉSULTAT au lieu des
      //    exceptions — avant ce fix, emailSent était TOUJOURS true même si le
      //    mail n'était jamais parti (faux succès « Identifiants envoyés »).
      let emailSent = false;
      let emailError: string | undefined;
      try {
        const emailResult = await this.sendCredentialEmail({
          to: staff.email.trim().toLowerCase(),
          staffFirstName: staff.firstName || '',
          staffLastName: staff.lastName || '',
          username: mainIdentifier,
          password: tempPassword,
          userRole,
          portal,
          schoolName,
          loginUrl,
          isTeacher,
          schoolLevel: staff.schoolLevel?.name || null,
          tenantId,
          staffId,
          // ⭐ LOT 215 — double casquette (enseignant + affectation admin) :
          //    le portail indiqué est ÉCOLE (identifiant = email) mais la
          //    personne enseigne aussi → section portail enseignant (matricule).
          hasTeacherPortal: isSchoolPortal && isTeacher,
          teacherMatricule: isTeacher
            ? (staff.tenantMatricule || staff.globalMatricule || staff.employeeNumber || '')
            : '',
          teacherPortalUrl: isSchoolPortal && isTeacher
            ? `${loginUrl}/login?portal=teacher`.replace(/\/login\/login\?/, '/login?')
            : '',
        });
        emailSent = emailResult.success;
        emailError = emailResult.error;
        if (emailSent) {
          this.logger.log(`📧 Credential email sent to ${staff.email}`);
        }
      } catch (emailErr: any) {
        emailError = emailErr?.message || 'Erreur inconnue lors de l\'envoi de l\'email';
        this.logger.error(`Failed to send credential email to ${staff.email}: ${emailError}`);
        // Non-blocking — les credentials sont créés même si l'email échoue
      }

      return {
        created: true,
        userId: user.id,
        username,
        password: tempPassword,
        role: userRole,
        emailSent,
        emailError,
      };
    } catch (error: any) {
      this.logger.error(`Error creating credentials for staff ${staffId}: ${error?.message}`);
      return { created: false, error: error?.message };
    }
  }

  /**
   * Génère (ou régénère) les credentials de connexion pour un staff.
   * 
   * Contrairement à `createCredentialsForStaff` qui échoue si un user existe déjà,
   * cette méthode est idempotente :
   *   - Si aucun user n'existe pour l'email du staff → crée un nouvel user
   *   - Si un user existe déjà → met à jour son passwordHash (et son rôle/tenant si nécessaire)
   * 
   * Déclenchée manuellement par l'admin via le bouton "Générer Identifiant"
   * du module RH > Contrats.
   * 
   * @returns { success, message, userId?, username?, email?, emailSent?, error? }
   */
  async generateOrRegenerateCredentials(
    staffId: string,
    tenantId: string,
    triggeredByUserId?: string,
  ): Promise<{
    success: boolean;
    message: string;
    userId?: string;
    username?: string;
    email?: string;
    emailSent?: boolean;
    emailError?: string;
    hasTeacherProfile?: boolean;
    teacherMatricule?: string;
    error?: string;
    /** ⭐ LOT 223 — connexion simulée et VÉRIFIÉE sur tous les portails concernés. */
    loginVerified?: boolean;
    /** ⭐ LOT 223 — verdicts détaillés par chemin de connexion (« ✓ … » / « ✗ … »). */
    verification?: string[];
  }> {
    try {
      // 1. Récupérer le staff avec toutes les infos nécessaires
      const staff = await this.prisma.staff.findFirst({
        where: { id: staffId, tenantId },
        include: {
          schoolLevel: { select: { id: true, name: true, code: true } },
        },
      });

      if (!staff) {
        return {
          success: false,
          message: 'Personnel introuvable',
          error: 'Personnel introuvable',
        };
      }

      // 2. Vérifier que le staff a un statut actif (ACTIVE ou PENDING_SIGNATURE)
      const allowedStatuses = ['ACTIVE', 'PENDING_SIGNATURE'];
      if (!allowedStatuses.includes(staff.status || '')) {
        return {
          success: false,
          message: `Le personnel doit avoir un statut ACTIVE ou PENDING_SIGNATURE (actuel: ${staff.status || 'inconnu'})`,
          error: `Statut invalide: ${staff.status}`,
        };
      }

      // 3. Vérifier qu'on a un email
      if (!staff.email || !staff.email.trim()) {
        return {
          success: false,
          message: 'Aucune adresse email renseignée pour ce personnel. Veuillez d\'abord renseigner son email.',
          error: 'Email manquant',
        };
      }

      const normalizedEmail = staff.email.trim().toLowerCase();

      // 4. Déterminer le rôle plateforme et l'identifiant de connexion
      //    ⭐ Priorité : staff_admin_assignments > refineUserRole(roleType, position)
      //    ⭐⭐ On utilise resolveUserRoleWithLevel pour produire un UserRole
      //        niveau-spécifique (ex: SECRETAIRE_COMPTABLE_MAT_PRI).
      //    ⭐ 2026-12-24 — logique EXTRAITE dans resolveStaffPlatformRole()
      //        (partagée avec l'envoi WhatsApp des identifiants — UNE source
      //        de vérité pour le rôle/identifiant de connexion).
      const { userRole, portal, isTeacher, username, hasTeacherPortalAccess, teacherMatricule } =
        await this.resolveStaffPlatformRole(staffId, tenantId, staff, normalizedEmail, '[generateOrRegenerate]');

      // ⭐ LOT 215 — identifiant principal selon le PORTAIL du rôle plateforme :
      //    - Portail ÉCOLE (rôle administratif, y compris double casquette)
      //        → identifiant = ADRESSE EMAIL (ce que loginSchool/auth login
      //          acceptent nativement ; le matricule est aussi accepté depuis
      //          le fix 215 du portail école, mais l'email reste la référence).
      //    - Portail ENSEIGNANT (enseignant pur)
      //        → identifiant = MATRICULE.
      //    L'ancien comportement affichait « Matricule » dès que roleType=TEACHER
      //    MÊME quand le portail indiqué était « Portail École » → la personne
      //    tapait son matricule sur un formulaire « Email » → 401 systématique.
      const isSchoolPortal = portal === Portal.ECOLE;
      const mainIdentifier = isSchoolPortal ? normalizedEmail : username;
      const loginLabel = isSchoolPortal ? 'Adresse email' : 'Matricule';

      // 6. Chercher si un user existe déjà avec cet email
      //    ⭐ NOTE : l'email est globalement unique (contrainte @unique sur User.email),
      //    donc findFirst par email seul retrouve le user quel que soit son tenant.
      const existingUser = await this.prisma.user.findFirst({
        where: { email: normalizedEmail },
      });

      // 5. Mot de passe temporaire — ⭐ LOT 215 : RÉ-ENVOI CONVERGENT.
      //    Si le compte n'a JAMAIS été utilisé (aucune connexion) et que le
      //    mot de passe temporaire stocké correspond toujours au hash actif,
      //    on RÉ-ENVOIE LE MÊME mot de passe au lieu d'en générer un nouveau.
      //    → Tous les emails déjà reçus restent valides jusqu'à la première
      //      connexion réussie : fin de la boucle « je renvoie les identifiants
      //      → l'email précédent ne marche plus » (5 renvois le 2026-12-05).
      //    tempPassword est vidée au premier login réussi (updateLastLogin) et
      //    à toute réinitialisation de mot de passe → jamais exposée après usage.
      let passwordUnchanged = false;
      let tempPassword: string;
      const storedTemp = (existingUser as any)?.tempPassword as string | null | undefined;
      const neverUsed = !!existingUser && !existingUser.lastLogin;
      if (neverUsed && storedTemp && existingUser.passwordHash) {
        const stillMatches = await bcrypt
          .compare(storedTemp, existingUser.passwordHash)
          .catch(() => false);
        if (stillMatches) {
          tempPassword = storedTemp;
          passwordUnchanged = true;
          this.logger.log(`[generateOrRegenerate] ${normalizedEmail} : compte jamais utilisé → RÉ-ENVOI du même mot de passe (pas de rotation)`);
        }
      }
      if (!passwordUnchanged) {
        tempPassword = this.generateSecurePassword(await this.loadPasswordPolicy(tenantId));
      }
      const hashedPassword = await bcrypt.hash(tempPassword, 10);

      let userId: string;
      let action: 'created' | 'updated';
      let tenantTransferred = false;
      // ⭐ LOT 223 — état de la convergence du realm enseignant autonome
      //    (renseigné dans chaque branche d'écriture, consommé par la
      //    vérification pré-vol et le message de retour).
      let realmSync: RealmSyncResult = { synced: false };

      // 7. Récupérer les infos du tenant pour l'email (nom, sous-domaine) —
      //    nécessaire AVANT l'envoi (le chemin « mise à jour » envoie l'email
      //    AVANT d'écrire le nouveau hash, voir ci-dessous).
      const tenant = await this.prisma.tenant.findFirst({
        where: { id: tenantId },
        select: {
          id: true,
          name: true,
          slug: true,
          subdomain: true,
          schoolSettings: { select: { phone: true, email: true, address: true } },
        },
      });

      const schoolSubdomain = tenant?.subdomain || tenant?.slug || '';
      const schoolName = tenant?.name || 'Academia Helm';
      const schoolLogoUrl = null;
      const baseDomain = process.env.APP_PUBLIC_URL || process.env.FRONTEND_URL || 'https://academiahelm.com';

      // Construire l'URL de connexion
      let loginUrl: string;
      if (schoolSubdomain) {
        const domain = baseDomain.replace(/^https?:\/\//, '');
        loginUrl = `https://${schoolSubdomain}.${domain}/login`;
      } else {
        loginUrl = `${baseDomain}/login`;
      }

      // 8. Paramètres de l'email d'identifiants (communs aux deux chemins)
      const credentialEmailParams = {
        to: normalizedEmail,
        staffFirstName: staff.firstName || '',
        staffLastName: staff.lastName || '',
        username: mainIdentifier,
        password: tempPassword,
        userRole,
        portal,
        schoolName,
        loginUrl,
        isTeacher,
        schoolLevel: staff.schoolLevel?.name || null,
        logoUrl: schoolLogoUrl,
        schoolContacts: tenant?.schoolSettings
          ? {
              phone: tenant.schoolSettings.phone || null,
              email: tenant.schoolSettings.email || null,
              address: tenant.schoolSettings.address || null,
            }
          : null,
        isRegeneration: !!existingUser,
        passwordUnchanged,
        tenantId,
        staffId,
        // ⭐ Portail enseignant : section supplémentaire quand le personnel
        //    enseigne ET a un portail école (double casquette) — le matricule
        //    y est donné pour la connexion au portail enseignant.
        hasTeacherPortal: isSchoolPortal && hasTeacherPortalAccess,
        teacherMatricule,
        teacherPortalUrl: isSchoolPortal && hasTeacherPortalAccess
          ? loginUrl.replace('/login', '/login?portal=teacher')
          : '',
      };

      if (existingUser) {
        // ⭐ FIX CROSS-TENANT (bug « Utilisateur associé non trouvé » du portail
        //    enseignant) : si le user existant appartient à un AUTRE tenant (ex:
        //    compte créé dans une autre école avec le même email), le login
        //    enseignant échoue car il cherche le User par email + tenantId.
        //    → On réassigne le user au tenant du staff : la génération
        //      d'identifiants RH est une action administrative explicite du
        //      directeur de CE tenant. On resynchronise aussi son identité
        //      (prénom/nom/rôle) avec la fiche du personnel.
        if (existingUser.tenantId && existingUser.tenantId !== tenantId) {
          tenantTransferred = true;
          this.logger.warn(
            `[generateOrRegenerate] User ${existingUser.id} (${normalizedEmail}) réassigné du tenant ` +
            `${existingUser.tenantId} vers le tenant ${tenantId} (génération d'identifiants RH par l'admin de ce tenant)`,
          );
        }

        // ⭐ LOT 215 — EMAIL D'ABORD, écriture ensuite :
        //    l'ancien ordre (update hash PUIS envoi) faisait qu'un échec d'envoi
        //    (quota fournisseur…) laissait la base avec un mot de passe que
        //    PERSONNE ne connaît — l'email précédent, lui, était déjà invalide
        //    (cas réel : log FAILED du 2026-12-05 13:27 → verrouillage total).
        //    Désormais, si l'envoi échoue, on NE TOUCHE PAS au compte : le mot
        //    de passe précédent reste valable.
        let emailSent = false;
        let emailError: string | undefined;
        // ⭐ FIX 2026-12-24 — on inspecte le RÉSULTAT de sendCredentialEmail
        //    (sendCategorized ne throw jamais) : le garde « email d'abord,
        //    écriture ensuite » (LOT 215) redevient effectif — avant ce fix,
        //    emailSent était toujours true et le mot de passe était écrasé
        //    MÊME si l'email avait échoué (compte verrouillé, personne ne
        //    connaît le nouveau mot de passe).
        try {
          const emailResult = await this.sendCredentialEmail(credentialEmailParams);
          emailSent = emailResult.success;
          emailError = emailResult.error;
          if (emailSent) {
            this.logger.log(`📧 Credential email sent to ${normalizedEmail}${passwordUnchanged ? ' (identifiants inchangés — ré-envoi)' : ''}`);
          }
        } catch (emailErr: any) {
          emailError = emailErr?.message || 'Erreur inconnue lors de l\'envoi de l\'email';
          this.logger.error(`Failed to send credential email to ${normalizedEmail}: ${emailError} — mot de passe existant CONSERVÉ (aucune écriture)`);
        }

        if (!emailSent) {
          return {
            success: false,
            message:
              `L'email n'a PAS pu être envoyé à ${normalizedEmail}. ` +
              (emailError ? `Cause : ${emailError} ` : '') +
              'AUCUN changement n\'a été appliqué : le mot de passe actuel du compte reste valable. ' +
              'Corrigez la cause puis réessayez.',
            userId: existingUser.id,
            username: mainIdentifier,
            email: normalizedEmail,
            emailSent: false,
            emailError,
          };
        }

        // ── Mise à jour du passwordHash (et du rôle / tenant / statut si nécessaire) ──
        // ⭐ HOTFIX 2026-12-07 (retour promoteur) — NE JAMAIS rabaisser le rôle
        //    d'un PROMOTEUR/PROMOTER/SUPER_ADMIN/PLATFORM_* : le promoteur est
        //    le propriétaire de l'école. Avant ce garde, la régénération
        //    d'identifiants réécrivait role: userRole (agrégé) — un promoteur
        //    cumulant un poste de direction se retrouvait DIRECTEUR/COMPTABLE/
        //    SECRETAIRE… → modules Finance et RH disparus de sa sidebar
        //    (même règle que staff-admin-assignment.service [create]).
        // ⭐ FIX 2026-12-09 (double casquette promoteur) — PROTECTION ÉTENDUE à
        //    la PROPRIÉTÉ du tenant (table user_tenants, lien onboarding) :
        //    1. rôle déjà PROMOTEUR/plateforme → conservé (inchangé) ;
        //    2. compte PROPRIÉTAIRE du tenant mais rôle déjà raboté par une
        //       régression historique (DIRECTEUR_SECONDAIRE…) → RÉPARÉ en
        //       PROMOTEUR au lieu d'être ré-écrasé par le rôle agrégé.
        const PROTECTED_ROLES = ['PROMOTEUR', 'PROMOTER', 'SUPER_ADMIN', 'PLATFORM_OWNER', 'PLATFORM_ADMIN'];
        const roleDowngradeBlocked = PROTECTED_ROLES.includes(existingUser.role || '');
        let ownerRoleRepair = false;
        if (!roleDowngradeBlocked && existingUser.id && tenantId) {
          try {
            const ownerLink = await this.prisma.userTenant.findFirst({
              where: {
                userId: existingUser.id,
                tenantId,
                isActive: true,
                role: { in: ['PROMOTEUR', 'PROMOTER', 'SCHOOL_OWNER', 'OWNER'], mode: 'insensitive' },
              },
              select: { id: true },
            });
            ownerRoleRepair = !!ownerLink;
          } catch {
            // Table user_tenants absente (migration non appliquée) — best-effort.
            ownerRoleRepair = false;
          }
        }
        if (roleDowngradeBlocked) {
          this.logger.log(
            `[generateOrRegenerate] ${normalizedEmail} : rôle existant ${existingUser.role} PROTÉGÉ — conservé (pas d'écrasement par ${userRole})`,
          );
        } else if (ownerRoleRepair) {
          this.logger.warn(
            `[generateOrRegenerate] ${normalizedEmail} : compte PROPRIÉTAIRE du tenant (user_tenants) avec rôle dégradé '${existingUser.role}' — rôle restauré PROMOTEUR (le titre promoteur prime, accès TOUS NIVEAUX) au lieu de ${userRole}`,
          );
        }
        await this.prisma.user.update({
          where: { id: existingUser.id },
          data: {
            // ⭐ RÉ-ENVOI inchangé : hash et tempPassword déjà corrects — on ne
            //    les réécrit pas (et on n'invalide rien).
            ...(passwordUnchanged ? {} : { passwordHash: hashedPassword, tempPassword }),
            ...(roleDowngradeBlocked ? {} : ownerRoleRepair ? { role: 'PROMOTEUR' } : { role: userRole }),
            // ⭐ Toujours rattacher au tenant du staff (et non garder l'ancien)
            tenantId,
            status: 'active',
            // ⭐ Resynchroniser l'identité avec la fiche du personnel
            firstName: staff.firstName || existingUser.firstName || '',
            lastName: staff.lastName || existingUser.lastName || '',
          },
        });
        userId = existingUser.id;
        action = 'updated';
        this.logger.log(`🔐 User updated: ${userId} (${normalizedEmail}) — password ${passwordUnchanged ? 'INCHANGÉ (ré-envoi)' : 'reset'} by admin${triggeredByUserId ? ` (${triggeredByUserId})` : ''}${tenantTransferred ? ' [tenant réassigné]' : ''}`);

        // ⭐ LOT 223 — CONVERGENCE DU REALM ENSEIGNANT AUTONOME :
        //    après CHAQUE écriture du hash, teacher_portal_credentials est
        //    aligné (même en ré-envoi inchangé — guérit un realm obsolète
        //    écrit par un build antérieur au lot 223). Sans cela, l'enseignant
        //    recevait un mot de passe VALIDE au portail école mais REFUSÉ au
        //    portail enseignant autonome — le symptôme « le même système qui a
        //    généré le mot de passe dit qu'il est incorrect ».
        //    ⭐ TOUJOURS synchroniser, même quand passwordUnchanged : le realm
        //    doit suivre le hash ACTIF de users.
        realmSync = await syncTeacherPortalRealm(this.prisma, userId, (passwordUnchanged ? (existingUser.passwordHash as string) : hashedPassword));
        if (realmSync.skipped) {
          this.logger.log(`[generateOrRegenerate] realm enseignant non concerné : ${realmSync.reason}`);
        } else {
          this.logger.log(`[generateOrRegenerate] realm enseignant autonome ${realmSync.created ? 'créé' : 'aligné'} pour ${normalizedEmail} (LOT 223)`);
        }
      } else {
        // ── Création d'un nouvel user ──
        //    tempPassword stocké → un renvoi ultérieur (compte jamais connecté)
        //    ré-enverra CE MÊME mot de passe au lieu d'en générer un autre.
        const newUser = await this.prisma.user.create({
          data: {
            email: normalizedEmail,
            passwordHash: hashedPassword,
            tempPassword,
            firstName: staff.firstName || '',
            lastName: staff.lastName || '',
            role: userRole,
            tenantId,
            status: 'active',
          },
        });
        userId = newUser.id;
        action = 'created';
        this.logger.log(`✅ User created: ${userId} (${normalizedEmail}) with role ${userRole}`);

        // ⭐ LOT 223 — CONVERGENCE DU REALM ENSEIGNANT AUTONOME (voir branche
        //    « updated » ci-dessus) : le nouveau compte doit accepter le mot de
        //    passe sur TOUS les portails dès la création.
        realmSync = await syncTeacherPortalRealm(this.prisma, userId, hashedPassword);
        if (realmSync.skipped) {
          this.logger.log(`[generateOrRegenerate] realm enseignant non concerné : ${realmSync.reason}`);
        }

        // Email APRÈS la création (le compte doit exister) — échec non bloquant
        // mais message honnête (le mot de passe n'est connu de personne).
        // ⭐ FIX 2026-12-24 — inspecte le RÉSULTAT (pas seulement un throw) :
        //    avant, un échec d'envoi était silencieusement converti en succès.
        const emailResult = await this.sendCredentialEmail(credentialEmailParams).catch(
          (emailErr: any): { success: boolean; error?: string } => ({
            success: false,
            error: emailErr?.message || 'Erreur inconnue lors de l\'envoi de l\'email',
          }),
        );
        if (!emailResult.success) {
          const emailError = emailResult.error || 'Erreur inconnue lors de l\'envoi de l\'email';
          this.logger.error(`Failed to send credential email to ${normalizedEmail}: ${emailError}`);
          return {
            success: true,
            message:
              `Identifiants générés avec succès, MAIS l'email n'a PAS pu être envoyé à ${normalizedEmail}. ` +
              `Cause : ${emailError} ` +
              'Le mot de passe a été changé — la personne ne le connaît pas. Réessayez l\'envoi plus tard ' +
              '(le bouton reste utilisable : tant que la personne ne s\'est pas connectée, le MÊME mot de passe sera renvoyé).',
            userId,
            username: mainIdentifier,
            email: normalizedEmail,
            emailSent: false,
            emailError,
          };
        }
        this.logger.log(`📧 Credential creation email sent to ${normalizedEmail}`);
      }

      // ⭐ LOT 222 — SYNCHRONISATION DU MIROIR ENSEIGNANT (teachers.email) :
      //    la régénération écrit le compte User derrière staff.email, mais la
      //    CONNEXION au portail enseignant résout le matricule via teachers.email.
      //    Si les deux adresses ont dérivé (email changé dans un seul des deux
      //    modules), l'enseignant ne peut pas se connecter avec le mot de passe
      //    régénéré : le matricule le ramène vers l'ANCIEN compte (hint EmailLog
      //    obsolète — cas réel Joseph CHALLA, CSP Mon Avenir Plus N'Dali,
      //    2026-12-06 : hint « 10/09 à 10h49 » = ancien compte josephchalla88).
      //    On resynchronise le miroir par matricule — best-effort, jamais
      //    bloquant pour la génération d'identifiants.
      try {
        const staffMatricule =
          staff.tenantMatricule || staff.globalMatricule || staff.employeeNumber || null;
        if (staffMatricule) {
          const mirror = await this.prisma.teacher.findFirst({
            where: { tenantId, matricule: { equals: staffMatricule, mode: 'insensitive' } },
            select: { id: true, email: true },
          });
          if (mirror && (mirror.email || '').trim().toLowerCase() !== normalizedEmail) {
            await this.prisma.teacher.update({
              where: { id: mirror.id },
              data: { email: normalizedEmail },
            });
            this.logger.log(
              `[generateOrRegenerate] Miroir Teacher ${mirror.id} : email resynchronisé (« ${mirror.email} » → « ${normalizedEmail} »)`,
            );
          }
        }
      } catch (syncErr: any) {
        this.logger.warn(
          `[generateOrRegenerate] synchro email miroir Teacher non bloquante : ${syncErr?.message}`,
        );
      }

      // 9. ⭐ LOT 223 — VÉRIFICATION PRÉ-VOL (le cœur du « une fois pour toutes ») :
      //    le système qui vient de générer le mot de passe SIMULE les chemins de
      //    connexion réels avec ce mot de passe AVANT de déclarer le succès.
      //    Toute anomalie (hash non écrit, realm enseignant obsolète, matricule
      //    résolvant vers un compte sans le nouveau mot de passe) est détectée
      //    ICI et remontée à la direction — plus jamais un faux « Identifiants
      //    envoyés » suivi d'un « mot de passe incorrect » au login.
      const preflight = await this.verifyGeneratedCredentials({
        tempPassword,
        userId,
        normalizedEmail,
        tenantId,
        isSchoolPortal,
        hasTeacherPortalAccess,
        teacherMatricule,
      });

      // 10. Message de retour — ⭐ LOT 215 : ici, l'email a TOUJOURS été envoyé
      //     avec succès (les échecs sont gérés dans chaque branche ci-dessus).
      const messageParts = [
        passwordUnchanged
          ? `Identifiants RÉ-ENVOYÉS à ${normalizedEmail} — inchangés tant que la personne ne s'est pas connectée (les emails précédents restent valables)`
          : `Identifiants ${action === 'updated' ? 'régénérés' : 'générés'} et envoyés par email à ${normalizedEmail}`,
      ];
      if (isSchoolPortal && hasTeacherPortalAccess) {
        messageParts.push(`+ identifiants portail enseignant (matricule: ${teacherMatricule})`);
      }
      if (tenantTransferred) {
        messageParts.push('— le compte existait dans un autre établissement : il a été rattaché à votre école');
      }

      const failedChecks = preflight.checks.filter((c) => c.relevant && !c.ok);
      if (preflight.ok) {
        messageParts.push(
          `✅ Connexion VÉRIFIÉE par le système sur ${preflight.checks.filter((c) => c.relevant).length} chemin(s) de connexion`,
        );
      } else {
        messageParts.push(
          `⚠️ Vérification de connexion : ${failedChecks.map((c) => `${c.path} — ${c.detail || 'échec'}`).join(' ; ')}`,
        );
      }

      return {
        success: true,
        message: messageParts.join(' '),
        userId,
        username: mainIdentifier,
        email: normalizedEmail,
        emailSent: true,
        hasTeacherProfile: isSchoolPortal && hasTeacherPortalAccess,
        teacherMatricule: isSchoolPortal && hasTeacherPortalAccess ? teacherMatricule : undefined,
        // ⭐ LOT 223 — preuves de connexion pour l'UI RH
        loginVerified: preflight.ok,
        verification: preflight.checks
          .filter((c) => c.relevant)
          .map((c) => `${c.ok ? '✓' : '✗'} ${c.path}${c.detail ? ` — ${c.detail}` : ''}`),
      };
    } catch (error: any) {
      this.logger.error(`Error generating credentials for staff ${staffId}: ${error?.message}`);
      return {
        success: false,
        message: error?.message || 'Erreur lors de la génération des identifiants',
        error: error?.message,
      };
    }
  }

  /**
   * ⭐ LOT 223 — VÉRIFICATION PRÉ-VOL DES IDENTIFIANTS GÉNÉRÉS.
   *
   * Simule les chemins de connexion RÉELS de l'application avec le mot de
   * passe qui vient d'être généré, exactement comme les services de login
   * le font (mêmes résolutions, mêmes comparaisons bcrypt) :
   *
   *   1. Compte User (hash actif)          → bcrypt.compare(users.passwordHash)
   *   2. Portail École (email, ce tenant)  → user actif rattaché au tenant
   *   3. Portail Enseignant (matricule)    → résolution teachers/staff par
   *     matricule → comptes candidats → compare (même mécanique que
   *     loginTeacher et /auth/login après les lots 218-222)
   *   4. Espace enseignant autonome (email) → teacher_portal_credentials
   *     (realm isolé — doit être aligné après la convergence LOT 223)
   *
   * Une seule règle : le système qui génère le mot de passe ne doit JAMAIS
   * être le même système qui déclare ensuite ce mot de passe « incorrect ».
   */
  private async verifyGeneratedCredentials(params: {
    tempPassword: string;
    userId: string;
    normalizedEmail: string;
    tenantId: string;
    isSchoolPortal: boolean;
    hasTeacherPortalAccess: boolean;
    teacherMatricule: string;
  }): Promise<PreflightResult> {
    const checks: PreflightCheck[] = [];
    const pwd = params.tempPassword;

    try {
      // ── 1. Le compte User porte bien le nouveau hash ──
      const user = await this.prisma.user.findUnique({
        where: { id: params.userId },
        select: { id: true, email: true, passwordHash: true, tenantId: true, status: true },
      });
      const hashOk = !!user?.passwordHash && await bcrypt.compare(pwd, user.passwordHash);
      checks.push({
        path: 'Compte utilisateur (hash actif)',
        ok: hashOk,
        relevant: true,
        detail: hashOk ? undefined : 'le mot de passe généré ne correspond pas au hash enregistré',
      });

      // ── 2. Portail École — compte actif rattaché à CET établissement ──
      const tenantUser = await this.prisma.user.findFirst({
        where: {
          email: { equals: params.normalizedEmail, mode: 'insensitive' },
          tenantId: params.tenantId,
          status: 'active',
        },
        select: { id: true, passwordHash: true },
      });
      const tenantOk = !!tenantUser?.passwordHash && await bcrypt.compare(pwd, tenantUser.passwordHash);
      checks.push({
        path: 'Portail École (email + mot de passe)',
        ok: tenantOk,
        relevant: params.isSchoolPortal,
        detail: !tenantUser
          ? 'compte actif introuvable dans cet établissement (rattachement)'
          : (!tenantOk ? 'mot de passe refusé sur le portail École' : undefined),
      });

      // ── 3. Portail Enseignant (matricule) — même résolution que loginTeacher ──
      if (params.hasTeacherPortalAccess && params.teacherMatricule) {
        const teacherRow = await this.prisma.teacher.findFirst({
          where: {
            tenantId: params.tenantId,
            matricule: { equals: params.teacherMatricule, mode: 'insensitive' },
            status: 'active',
          },
          select: { id: true, email: true },
        }).catch(() => null);

        if (!teacherRow) {
          checks.push({
            path: 'Portail Enseignant (matricule)',
            ok: false,
            relevant: true,
            detail: `profil enseignant actif introuvable pour le matricule ${params.teacherMatricule} — créez/activez le profil dans Pédagogie > Enseignants`,
          });
        } else {
          // Candidats identiques à loginTeacher : teacher.email puis staff.email
          const candidateEmails = [
            ...new Set(
              [teacherRow.email, params.normalizedEmail]
                .filter((e): e is string => !!e && !!e.trim())
                .map((e) => e.trim().toLowerCase()),
            ),
          ];
          let matriculeOk = false;
          let lastDetail = 'aucun compte actif trouvé pour les candidats du matricule';
          for (const email of candidateEmails) {
            const candidate = await this.prisma.user.findFirst({
              where: {
                tenantId: params.tenantId,
                email: { equals: email, mode: 'insensitive' },
                status: 'active',
              },
              select: { id: true, passwordHash: true, email: true },
            });
            if (!candidate?.passwordHash) {
              lastDetail = `compte User absent/inactif pour ${email}`;
              continue;
            }
            if (await bcrypt.compare(pwd, candidate.passwordHash)) {
              matriculeOk = true;
              break;
            }
            lastDetail = `mot de passe refusé pour le compte ${candidate.email}`;
          }
          checks.push({
            path: `Portail Enseignant (matricule ${params.teacherMatricule})`,
            ok: matriculeOk,
            relevant: true,
            detail: matriculeOk ? undefined : lastDetail,
          });
        }
      }

      // ── 4. Espace enseignant autonome (realm isolé) — doit être aligné ──
      const realm = await this.prisma.teacherPortalCredential.findUnique({
        where: { userId: params.userId },
        select: { passwordHash: true },
      }).catch(() => null);
      if (realm?.passwordHash) {
        const realmOk = await bcrypt.compare(pwd, realm.passwordHash);
        checks.push({
          path: 'Portail enseignant autonome (email)',
          ok: realmOk,
          relevant: true,
          detail: realmOk ? undefined : 'realm enseignant désaligné — la convergence LOT 223 n\'a pas pris effet',
        });
      } else {
        checks.push({
          path: 'Portail enseignant autonome (email)',
          ok: true,
          relevant: false,
          detail: 'aucun espace enseignant autonome pour ce compte — non concerné',
        });
      }
    } catch (err: any) {
      // La vérification ne doit jamais crasher la régénération : en cas
      // d'erreur inattendue, on rapporte l'échec de vérification honnêtement.
      checks.push({
        path: 'Vérification pré-vol',
        ok: false,
        relevant: true,
        detail: `erreur interne : ${err?.message}`,
      });
    }

    const relevant = checks.filter((c) => c.relevant);
    return { ok: relevant.length > 0 && relevant.every((c) => c.ok), checks };
  }

  /**
   * ⭐ 2026-12-24 — résolution du rôle plateforme d'un staff (identique pour
   * l'email et le WhatsApp — UNE source de vérité). Extraite de
   * generateOrRegenerateCredentials sans changement de comportement :
   *   - Priorité : staff_admin_assignments AGRÉGÉES (FIX CUMULS 2026-09-06)
   *     > refineUserRole(roleType, position) ;
   *   - accès Portail Enseignant détecté (roleType=TEACHER OU profil Teacher
   *     actif — LOT 215) → matricule enseignant résolu.
   */
  private async resolveStaffPlatformRole(
    staffId: string,
    tenantId: string,
    staff: {
      roleType?: string | null;
      position?: string | null;
      tenantMatricule?: string | null;
      globalMatricule?: string | null;
      employeeNumber?: string | null;
    },
    normalizedEmail: string,
    logTag = '[resolveStaffPlatformRole]',
  ): Promise<{
    userRole: UserRole;
    portal: Portal;
    isTeacher: boolean;
    username: string;
    hasTeacherPortalAccess: boolean;
    teacherMatricule: string;
  }> {
    let userRole: UserRole;
    // ⭐ FIX CUMULS (2026-09-06) : agrégation de toutes les affectations actives
    const adminAssignments = await this.prisma.staffAdminAssignment.findMany({
      where: { staffId, tenantId, isActive: true },
      orderBy: { startDate: 'desc' },
    });
    if (adminAssignments.length > 0) {
      const resolvedRole = resolveAggregatedUserRole(
        adminAssignments.map((a) => ({ adminRole: a.adminRole, schoolLevelCode: a.schoolLevelCode })),
      );
      userRole = resolvedRole as UserRole;
      this.logger.log(`${logTag} Role from admin assignments (aggregated): ${adminAssignments.map((a) => `${a.adminRole}@${a.schoolLevelCode}`).join(' + ')} → ${userRole}`);
    } else {
      userRole = refineUserRole(staff.roleType || '', staff.position || undefined);
      this.logger.log(`${logTag} Role from refineUserRole: roleType=${staff.roleType}, position=${staff.position} → ${userRole}`);
    }
    const portal = ROLE_PORTAL_MAP[userRole] || Portal.ECOLE;
    const isTeacher = staff.roleType === 'TEACHER';
    const username = isTeacher
      ? (staff.tenantMatricule || staff.globalMatricule || staff.employeeNumber || normalizedEmail)
      : normalizedEmail;

    // Vérifier si ce personnel a AUSSI un profil enseignant (même s'il est
    // ADMIN/COMPTABLE/DIRECTOR, il peut être habilité à enseigner).
    const teacherProfile = !isTeacher
      ? await this.prisma.teacher.findFirst({
          where: { tenantId, email: normalizedEmail, status: 'active' },
        })
      : null;
    // ⭐ LOT 215 — accès Portail Enseignant : le staff EST enseignant
    //    (roleType=TEACHER → identifiant = matricule) OU possède un profil
    //    Teacher actif (cumul admin + enseignement).
    const hasTeacherPortalAccess = isTeacher || !!teacherProfile;
    const teacherMatricule = isTeacher
      ? (staff.tenantMatricule || staff.globalMatricule || staff.employeeNumber || '')
      : (teacherProfile?.matricule || '');
    return { userRole, portal, isTeacher, username, hasTeacherPortalAccess, teacherMatricule };
  }

  /**
   * ⭐ 2026-12-24 (demande promoteur) — IDENTIFIANTS DU PERSONNEL PAR WHATSAPP
   * API (module RH > Administration — bouton unitaire + envoi groupé) : miroir
   * exact du flux parents (ParentAccountNotificationService) :
   *   1. generateOrRegenerateCredentials() : compte créé/mis à jour + EMAIL
   *      avec les identifiants complets (canal de référence, inchangé) ;
   *   2. WhatsAppCloudService.send() : modèle Meta compte_personnel_bienvenue_v2
   *      (annonce + étapes + bouton rapide « Recevoir mes identifiants ») —
   *      Meta INTERDIT les mots de passe en clair dans un modèle (6 rejets
   *      automatiques prouvés le 22/12) : le personnel clique le bouton →
   *      fenêtre de service 24 h ouverte → le webhook répond en message LIBRE
   *      avec identifiant + mot de passe RÉGÉNÉRÉ
   *      (WhatsappCloudWebhookController.sendStaffCredentialsOnDemand).
   *
   * Pré-requis : fiche ACTIVE/PENDING_SIGNATURE, email renseigné (le compte de
   * connexion est adossé à l'email) et téléphone renseigné.
   */
  async sendCredentialsByWhatsApp(
    staffId: string,
    tenantId: string,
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
    try {
      // 1. Fiche + garde-fous (statut, email, téléphone).
      const staff = await this.prisma.staff.findFirst({
        where: { id: staffId, tenantId },
        select: {
          id: true, firstName: true, lastName: true, email: true, phone: true,
          roleType: true, position: true, status: true,
          tenantMatricule: true, globalMatricule: true, employeeNumber: true,
        },
      });
      if (!staff) {
        return { success: false, message: 'Personnel introuvable', error: 'Personnel introuvable' };
      }
      if (!['ACTIVE', 'PENDING_SIGNATURE'].includes(staff.status || '')) {
        return {
          success: false,
          message: `Le personnel doit avoir un statut ACTIVE ou PENDING_SIGNATURE (actuel: ${staff.status || 'inconnu'})`,
          error: `Statut invalide: ${staff.status}`,
        };
      }
      if (!staff.email || !staff.email.trim()) {
        return {
          success: false,
          message: 'Aucune adresse email renseignée pour ce personnel — le compte de connexion est adossé à l\'email. Renseignez d\'abord son email.',
          error: 'Email manquant',
        };
      }
      const phone = (staff.phone || '').trim();
      if (!phone) {
        return {
          success: false,
          message: `Aucun téléphone renseigné pour ${staff.firstName || ''} ${staff.lastName || ''} — renseignez son numéro sur la fiche RH pour l'envoi WhatsApp (l'envoi email reste disponible).`,
          error: 'Téléphone manquant',
        };
      }

      // 2. Génération/régénération des identifiants + EMAIL (canal de
      //    référence — l'email porte les identifiants complets, exactement
      //    comme le flux parents).
      const cred = await this.generateOrRegenerateCredentials(staffId, tenantId, triggeredByUserId);
      if (!cred.success) {
        return {
          success: false,
          message: cred.message,
          emailSent: false,
          whatsappSent: false,
          error: cred.error,
        };
      }

      // 3. Libellé du rôle (même résolution que l'email — source de vérité
      //    unique resolveStaffPlatformRole).
      const normalizedEmail = staff.email.trim().toLowerCase();
      const { userRole } = await this.resolveStaffPlatformRole(
        staffId, tenantId, staff, normalizedEmail, '[sendCredentialsByWhatsApp]',
      );
      const roleLabel = ROLE_LABELS[userRole] || userRole;

      // 4. Envoi du modèle WhatsApp (annonce SANS identifiants — conforme Meta).
      //    Crédits du plan WhatsApp de l'école, consentement/journal traçés
      //    (Paramètres → WhatsApp → Historique) — même chaîne que les parents.
      const staffName = `${staff.firstName || ''} ${staff.lastName || ''}`.trim();
      const cloud = await this.whatsappCloudService.send({
        tenantId,
        module: 'hr',
        templateKey: 'compte_personnel_identifiants',
        to: phone,
        variables: {
          staff_name: staffName || 'Mme/M.',
          role_label: roleLabel,
        },
        recipientName: staffName,
        recipientType: 'STAFF',
        recipientId: staffId,
        relatedEntityId: staffId,
        relatedEntityType: 'Staff',
        triggeredBy: 'STAFF',
        triggeredByUserId,
      });

      const whatsappSent = cloud.success;
      const parts = [cred.message];
      if (whatsappSent) {
        parts.push('annonce WhatsApp envoyée (le bouton « Recevoir mes identifiants » du message lui remettra ses accès dans la conversation)');
      } else if (cloud.status === 'DISABLED') {
        parts.push('WhatsApp Cloud désactivé — annonce non envoyée');
      } else {
        parts.push(`annonce WhatsApp NON envoyée (${cloud.error || cloud.status})`);
      }

      return {
        success: true,
        message: parts.join(' — '),
        userId: cred.userId,
        username: cred.username,
        email: cred.email,
        emailSent: cred.emailSent,
        emailError: cred.emailError,
        whatsappSent,
        whatsappStatus: cloud.status,
        whatsappError: cloud.error,
      };
    } catch (error: any) {
      this.logger.error(`Error sending credentials by WhatsApp for staff ${staffId}: ${error?.message}`);
      return {
        success: false,
        message: error?.message || 'Erreur lors de l\'envoi WhatsApp des identifiants',
        error: error?.message,
      };
    }
  }

  /**
   * Charge la politique de mot de passe du tenant depuis les SecuritySettings.
   * Retourne les valeurs par défaut si aucune config n'existe en base.
   */
  private async loadPasswordPolicy(tenantId: string): Promise<PasswordPolicy> {
    try {
      const settings = await this.prisma.securitySettings.findUnique({
        where: { tenantId },
      });
      if (!settings) return { ...DEFAULT_PASSWORD_POLICY };
      return {
        minLength: settings.passwordMinLength ?? DEFAULT_PASSWORD_POLICY.minLength,
        requireUppercase: settings.passwordRequireUppercase ?? DEFAULT_PASSWORD_POLICY.requireUppercase,
        requireLowercase: settings.passwordRequireLowercase ?? DEFAULT_PASSWORD_POLICY.requireLowercase,
        requireNumbers: settings.passwordRequireNumbers ?? DEFAULT_PASSWORD_POLICY.requireNumbers,
        requireSpecial: settings.passwordRequireSpecial ?? DEFAULT_PASSWORD_POLICY.requireSpecial,
      };
    } catch (err: any) {
      this.logger.warn(`Failed to load password policy for tenant ${tenantId}, using defaults: ${err?.message}`);
      return { ...DEFAULT_PASSWORD_POLICY };
    }
  }

  /**
   * Génère un mot de passe temporaire sécurisé ET conforme à la politique
   * de sécurité du tenant (longueur minimale, complexité).
   *
   * Construction :
   *   - On choisit aléatoirement un adjectif (majuscule au début) pour remplir
   *     l'exigence majuscule.
   *   - On choisit un nom (minuscules) pour remplir l'exigence minuscule.
   *   - On ajoute des chiffres pour l'exigence chiffre.
   *   - On ajoute des caractères spéciaux si exigé.
   *   - On padde avec caractères aléatoires jusqu'à atteindre minLength.
   *   - On termine par un mélange (shuffle) pour éviter un format prédictible.
   */
  private generateSecurePassword(policy: PasswordPolicy = DEFAULT_PASSWORD_POLICY): string {
    const adjectives = [
      'Brave', 'Noble', 'Fier', 'Sage', 'Rapide', 'Fort', 'Clair', 'Lumineux',
      'Grand', 'Vif', 'Haut', 'Neuf', 'Vrai', 'Doux', 'Calme', 'Solide',
    ];
    const nouns = [
      'Lion', 'Aigle', 'Phare', 'Helm', 'Pilot', 'Guide', 'Cap', 'Voile',
      'Etoile', 'Flambeau', 'Roc', 'Ocean', 'Mont', 'Arbre', 'Boussole',
    ];

    const adj = adjectives[Math.floor(Math.random() * adjectives.length)];
    const noun = nouns[Math.floor(Math.random() * nouns.length)].toLowerCase();
    const digits = String(crypto.randomInt(100, 999));
    const parts: string[] = [];

    if (policy.requireUppercase) parts.push(adj);
    else parts.push(adj.toLowerCase());
    if (policy.requireLowercase) parts.push(noun);
    if (policy.requireNumbers) parts.push(digits);
    if (policy.requireSpecial) {
      // 1 à 2 caractères spéciaux aléatoires
      const n = crypto.randomInt(1, 3);
      let spec = '';
      for (let i = 0; i < n; i++) spec += SPECIAL_CHARS[crypto.randomInt(0, SPECIAL_CHARS.length)];
      parts.push(spec);
    }

    // Padding aléatoire pour atteindre minLength
    const allChars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789';
    let password = parts.join('');
    while (password.length < policy.minLength) {
      password += allChars[crypto.randomInt(0, allChars.length)];
    }

    // Shuffle pour éviter un format prédictible (maj-min-num-spec)
    password = this.shuffleString(password);

    // Vérification finale — si une exigence n'est pas satisfaite (cas rare),
    // on ajoute le caractère manquant à une position aléatoire.
    if (policy.requireUppercase && !/[A-Z]/.test(password)) {
      const c = 'ABCDEFGHJKLMNPQRSTUVWXYZ'[crypto.randomInt(0, 23)];
      password = this.insertAt(password, c, crypto.randomInt(0, password.length));
    }
    if (policy.requireLowercase && !/[a-z]/.test(password)) {
      const c = 'abcdefghjkmnpqrstuvwxyz'[crypto.randomInt(0, 23)];
      password = this.insertAt(password, c, crypto.randomInt(0, password.length));
    }
    if (policy.requireNumbers && !/[0-9]/.test(password)) {
      const c = String(crypto.randomInt(2, 10));
      password = this.insertAt(password, c, crypto.randomInt(0, password.length));
    }
    if (policy.requireSpecial && !new RegExp(`[${SPECIAL_CHARS}]`).test(password)) {
      const c = SPECIAL_CHARS[crypto.randomInt(0, SPECIAL_CHARS.length)];
      password = this.insertAt(password, c, crypto.randomInt(0, password.length));
    }

    return password;
  }

  private shuffleString(str: string): string {
    const arr = str.split('');
    for (let i = arr.length - 1; i > 0; i--) {
      const j = crypto.randomInt(0, i + 1);
      [arr[i], arr[j]] = [arr[j], arr[i]];
    }
    return arr.join('');
  }

  private insertAt(str: string, char: string, pos: number): string {
    return str.slice(0, pos) + char + str.slice(pos);
  }

  /**
   * Envoie l'email professionnel contenant les credentials du nouvel utilisateur.
   * Utilise le template standard Helm (renderCredentialEmail) avec header logo+nom école,
   * footer Academia Helm — cohérent avec les autres emails de recrutement.
   */
  private async sendCredentialEmail(params: {
    to: string;
    staffFirstName: string;
    staffLastName: string;
    username: string;
    password: string;
    userRole: string;
    portal: string;
    schoolName: string;
    loginUrl: string;
    isTeacher: boolean;
    schoolLevel?: string | null;
    logoUrl?: string | null;
    schoolContacts?: { phone?: string | null; email?: string | null; address?: string | null } | null;
    isRegeneration?: boolean;
    /** ⭐ LOT 215 — true si le mot de passe ré-envoyé est IDENTIQUE (compte jamais connecté) */
    passwordUnchanged?: boolean;
    tenantId?: string;
    staffId?: string;
    /** ⭐ LOT 215 — section « Portail Enseignant » (double casquette) dans l'email */
    hasTeacherPortal?: boolean;
    teacherMatricule?: string;
    teacherPortalUrl?: string;
  }): Promise<{ success: boolean; error?: string }> {
    const {
      to,
      staffFirstName,
      staffLastName,
      username,
      password,
      userRole,
      portal,
      schoolName,
      loginUrl,
      isTeacher,
      schoolLevel,
      isRegeneration = false,
      passwordUnchanged = false,
      tenantId,
      staffId,
      hasTeacherPortal = false,
      teacherMatricule = '',
      teacherPortalUrl = '',
    } = params;

    const roleLabel = ROLE_LABELS[userRole] || userRole;
    const portalLabel = PORTAL_LABELS[portal] || 'Portail École';
    // ⭐ LOT 215 — le libellé du champ suit le PORTAIL : École → adresse email,
    //    Enseignant → matricule. (L'ancien code affichait « Matricule » pour
    //    tout staff roleType=TEACHER, même quand le portail indiqué était l'école.)
    const loginLabel = portal === Portal.ECOLE ? 'Adresse email' : 'Matricule';

    // ─── Récupérer le branding complet du tenant ──────────────────────────
    // (logo via tenant_identity_profiles, pas le logoUrl null passé en param)
    const branding = tenantId ? await this.getTenantBranding(tenantId) : { schoolName };

    // ─── Générer l'email avec le template standard Helm ────────────────────
    const { subject, html } = renderCredentialEmail({
      branding,
      candidateName: `${staffFirstName} ${staffLastName}`.trim(),
      candidateFirstName: staffFirstName || 'Collaborateur',
      jobTitle: roleLabel,
      username,
      password,
      loginLabel,
      roleLabel,
      portalLabel,
      loginUrl,
      schoolLevel,
      isRegeneration,
      passwordUnchanged,
      teacherPortal: hasTeacherPortal
        ? { matricule: teacherMatricule, url: teacherPortalUrl }
        : null,
    });

    // ⭐ LOT 220 — première ligne alignée sur le NOUVEL objet horodaté
    //    (voir renderCredentialEmail) : « 🔑 NOUVEAU mot de passe (jj/mm/aaaa
    //    à HHhMM) » pour distinguer les renvois dans une boîte Gmail.
    const nowLocal = new Date(Date.now() + 60 * 60 * 1000); // UTC+1 (Afrique de l'Ouest)
    const stamp =
      `${String(nowLocal.getUTCDate()).padStart(2, '0')}/` +
      `${String(nowLocal.getUTCMonth() + 1).padStart(2, '0')}/${nowLocal.getUTCFullYear()}` +
      ` à ${String(nowLocal.getUTCHours()).padStart(2, '0')}h${String(nowLocal.getUTCMinutes()).padStart(2, '0')}`;
    const textAction = isRegeneration
      ? (passwordUnchanged
          ? `🔑 Rappel de vos identifiants — mot de passe INCHANGÉ (${stamp})`
          : `🔑 NOUVEAU mot de passe (${stamp}) — Réinitialisation de vos identifiants`)
      : 'Vos identifiants de connexion';

    const text = `
${isRegeneration ? `${textAction} — ${schoolName}` : `${schoolName} — ${textAction}`}

Bonjour ${staffFirstName} ${staffLastName},

${isRegeneration ? `Votre compte a été réinitialisé par l'administration de ${schoolName}.` : `Votre intégration au sein de ${schoolName} est finalisée.`}

Voici vos identifiants de connexion :

${loginLabel} : ${username}
Mot de passe : ${password}
Accréditation : ${roleLabel}
Portail : ${portalLabel}
${schoolLevel ? `Niveau scolaire : ${schoolLevel}` : ''}

Connectez-vous : ${loginUrl}
${hasTeacherPortal ? `

═══════════════════════════════════════════
PORTAIL ENSEIGNANT — Vos identifiants supplémentaires
═══════════════════════════════════════════

Vous êtes également habilité(e) à enseigner. Voici vos identifiants pour le portail enseignant :

Matricule enseignant : ${teacherMatricule}
Mot de passe : ${password} (identique à votre compte école)

Connectez-vous au portail enseignant : ${teacherPortalUrl}

IMPORTANT : Vous avez deux portails avec le même mot de passe.
- Portail École : connectez-vous avec votre adresse email (${username})
- Portail Enseignant : connectez-vous avec votre matricule (${teacherMatricule})
` : ''}
${passwordUnchanged ? 'NOTE : vos identifiants sont INCHANGÉS — les emails précédents restent valables, utilisez les identifiants ci-dessus.\n' : isRegeneration ? `IMPORTANT : ce mot de passe REMPLACE celui des éventuels emails précédents — n'utilisez QUE celui de cet email (objet « 🔑 NOUVEAU mot de passe » du ${stamp}). Si vous avez reçu plusieurs emails similaires, utilisez celui dont l'objet porte la date/heure la plus récente.\n` : ''}
IMPORTANT : Ce mot de passe est temporaire. Veuillez le modifier dès votre première connexion. Ne partagez jamais vos identifiants.

— ${schoolName} — Academia Helm
`;

    // ⭐ FIX 2026-12-24 — sendCategorized ne throw JAMAIS : l'issue réelle de
    // l'envoi (échec SMTP école, école non configurée, connexion expirée…)
    // est DANS le retour { success, error }. Avant ce fix, le résultat était
    // ignoré → emailSent=true systématique côté appelant → l'UI affichait
    // « Identifiants envoyés » alors que le mail n'était jamais parti.
    const sendResult = await this.emailService.sendCategorized({
      tenantId: tenantId || 'unknown',
      category: 'ADMINISTRATIF',
      subCategory: isRegeneration
        ? 'reinitialisation_identifiants_staff'
        : 'creation_identifiants_staff',
      module: 'hr',
      to,
      toName: `${staffFirstName} ${staffLastName}`.trim() || undefined,
      subject,
      html,
      text,
      fromEmail: process.env.EMAIL_FROM_NOREPLY || 'noreply@academiahelm.com',
      fromName: branding.schoolName, // ← nom de l'école, pas 'Academia Helm'
      recipientType: 'STAFF',
      recipientId: staffId,
      triggeredBy: 'SYSTEM',
      relatedEntityId: staffId,
      relatedEntityType: 'Staff',
      // ⭐ 2026-11-26 — adresse d'envoi du NIVEAU du personnel (double identité).
      levelCategory: resolveEmailLevelCategory(schoolLevel),
    });
    if (!sendResult?.success) {
      this.logger.error(
        `Credential email FAILED for ${to} — cause : ${sendResult?.error || 'inconnue'}`,
      );
    }
    return {
      success: !!sendResult?.success,
      error: sendResult?.error,
    };
  }

  /**
   * Récupère le branding (logo + nom + contact) du tenant.
   * Même logique que recruitment-notification.service.ts getTenantBranding().
   */
  private async getTenantBranding(tenantId: string): Promise<TenantBranding> {
    try {
      // 0. Récupérer le RecruiterProfile (config recruteur) pour l'email + signature
      const recruiterProfile = await this.prisma.recruiterProfile
        .findFirst({
          where: { tenantId, isActive: true },
          select: {
            fullName: true,
            email: true,
            phone: true,
            functionLabel: true,
            signatureText: true,
            signatureLogoUrl: true,
          },
        })
        .catch(() => null);

      // 1. Essayer tenant_identity_profiles (identité école)
      const profile = await this.prisma.tenantIdentityProfile.findFirst({
        where: { tenantId, isActive: true },
        select: {
          schoolName: true,
          logoUrl: true,
          address: true,
          phonePrimary: true,
          email: true,
        },
      });

      if (profile?.schoolName) {
        const apiBaseUrl = this.config.get<string>('APP_PUBLIC_URL')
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
          recruiterName: recruiterProfile?.fullName,
          recruiterEmail: recruiterProfile?.email,
          recruiterFunction: recruiterProfile?.functionLabel,
          recruiterPhone: recruiterProfile?.phone,
          signatureText: recruiterProfile?.signatureText,
          signatureLogoUrl: recruiterProfile?.signatureLogoUrl,
        };
      }

      // 2. Fallback sur le tenant directement
      const tenant = await this.prisma.tenant.findUnique({
        where: { id: tenantId },
        select: { name: true },
      });
      return {
        schoolName: tenant?.name || 'Établissement',
        recruiterName: recruiterProfile?.fullName,
        recruiterEmail: recruiterProfile?.email,
        recruiterFunction: recruiterProfile?.functionLabel,
        recruiterPhone: recruiterProfile?.phone,
        signatureText: recruiterProfile?.signatureText,
        signatureLogoUrl: recruiterProfile?.signatureLogoUrl,
      };
    } catch (err: any) {
      this.logger.warn(`getTenantBranding failed for tenant ${tenantId}: ${err.message}`);
      return { schoolName: 'Établissement' };
    }
  }
}
