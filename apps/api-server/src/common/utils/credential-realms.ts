/**
 * ============================================================================
 * LOT 223 — CONVERGENCE DES REALMS D'IDENTIFIANTS
 * ============================================================================
 *
 * PROBLÈME PROFESSIONNEL (exigence promoteur, 2026-12-06) :
 *   « Quand on régénère le mot de passe et qu'il le reçoit, il peut se
 *    connecter facilement. Mais le même système qui a généré le mot de passe
 *    va encore dire que le mot de passe est incorrect. C'est pas
 *    professionnel. Il faut régler ce problème UNE FOIS POUR TOUTES. »
 *
 * CAUSE STRUCTURELLE : l'application possède DEUX realms de mots de passe :
 *   1. users.passwordHash            → portails École / Plateforme / Parent
 *   2. teacher_portal_credentials    → portail enseignant AUTONOME
 *      (isolation 2026-10-16, cf. a6a369e — hash séparé jamais comparé au n°1)
 *
 * Toute écriture de mot de passe limitée au realm n°1 (régénération RH,
 * réinitialisation OTP/JWT…) laissait le realm n°2 avec un hash ANCIEN :
 * l'enseignant qui se connectait au portail autonome avec le mot de passe du
 * NOUVEL email obtenait « Identifiants invalides » — exactement le symptôme
 * signalé. Aucun des lots 215/218/220/222 n'écrivait le realm n°2.
 *
 * LA RÈGLE DÉSORMAIS APPLIQUÉE PARTOUT :
 *   « Une écriture de mot de passe = TOUS les realms convergent. »
 *
 * syncTeacherPortalRealm() est appelé par :
 *   - StaffCredentialService.createCredentialsForStaff     (signature contrat)
 *   - StaffCredentialService.generateOrRegenerateCredentials (bouton RH)
 *   - AuthService.resetPasswordWithOtp / resetPasswordWithToken
 *   - (guérison au login) TeacherPortalAuthService.login
 * ============================================================================
 */

import { Logger } from '@nestjs/common';

const logger = new Logger('CredentialRealms');

/** Rôles qui utilisent (ou peuvent utiliser) un espace/portail enseignant. */
const TEACHER_LIKE_ROLES = new Set([
  'TEACHER',
  'ENSEIGNANT',
  'INSTITUTEUR',
  'PROFESSEUR',
  'TEACHER_RESP',
]);

export interface RealmSyncResult {
  /** true si le realm enseignant est (déjà ou désormais) aligné sur le hash fourni. */
  synced: boolean;
  /** true si la ligne credential a été créée à cette occasion. */
  created?: boolean;
  /** true si la ligne credential existait et a été mise à jour. */
  updated?: boolean;
  /** true si aucune convergence n'était nécessaire (pas de realm enseignant). */
  skipped?: boolean;
  reason?: string;
}

/**
 * Aligne le realm enseignant autonome (teacher_portal_credentials) sur le
 * hash MOT DE PASSE qui vient d'être écrit dans users.passwordHash.
 *
 * ÉLIGIBILITÉ (pour ne pas créer de lignes inutiles) :
 *   - une ligne TeacherPortalCredential existe déjà pour ce user → toujours
 *     converger (c'est elle qui est comparée en priorité au login autonome) ;
 *   - sinon : rôle enseignant-like, OU espace enseignant existant
 *     (tenant de type TEACHER via userTenants ou users.tenantId).
 *
 * JAMAIS bloquant : une erreur de convergence est journalisée mais ne fait
 * pas échouer l'opération d'écriture du mot de passe (le champ optionnel
 * realmSynced du retour RH remonte l'information à l'admin).
 */
export async function syncTeacherPortalRealm(
  prisma: any,
  userId: string,
  passwordHash: string,
): Promise<RealmSyncResult> {
  try {
    const user = await prisma.user.findUnique({
      where: { id: userId },
      select: { id: true, email: true, role: true, tenantId: true },
    });
    if (!user) {
      return { synced: false, skipped: true, reason: 'utilisateur introuvable' };
    }

    const existing = await prisma.teacherPortalCredential.findUnique({
      where: { userId },
      select: { id: true, passwordHash: true },
    });

    // Déjà aligné ? (comparaison bcrypt impossible hash↔hash — on compare
    // vis-à-vis du hash SOURCE fourni via une vérification fonctionnelle :
    // si une vérification est nécessaire, l'appelant le fait avec le mot de
    // passe en clair. Ici on considère « à jour » = mise à jour explicite.)
    if (existing) {
      await prisma.teacherPortalCredential.update({
        where: { userId },
        data: { passwordHash, email: user.email },
      });
      return { synced: true, updated: true };
    }

    // Pas de ligne existante → converger uniquement si l'utilisateur a un
    // espace enseignant (sinon la ligne ne serait jamais consultée : le login
    // autonome refuse avant toute comparaison de mot de passe).
    const roleUpper = String(user.role || '').toUpperCase();
    const roleTeacherLike = TEACHER_LIKE_ROLES.has(roleUpper);

    let hasTeacherSpace = false;
    if (!roleTeacherLike) {
      const directTenant = user.tenantId
        ? await prisma.tenant.findUnique({
            where: { id: user.tenantId },
            select: { type: true },
          })
        : null;
      hasTeacherSpace = directTenant?.type === 'TEACHER';
      if (!hasTeacherSpace) {
        const linked = await prisma.userTenant.findFirst({
          where: { userId, tenant: { type: 'TEACHER' } },
          select: { id: true },
        });
        hasTeacherSpace = !!linked;
      }
    }

    if (!roleTeacherLike && !hasTeacherSpace) {
      return {
        synced: true,
        skipped: true,
        reason: 'aucun espace/portail enseignant pour ce compte',
      };
    }

    await prisma.teacherPortalCredential.create({
      data: { userId, email: user.email, passwordHash },
    });
    logger.log(
      `🔐 Realm enseignant créé et aligné pour ${user.email} (convergence LOT 223)`,
    );
    return { synced: true, created: true };
  } catch (err: any) {
    // Jamais bloquant — mais VISIBLE dans les logs pour diagnostic.
    logger.warn(
      `⚠️ syncTeacherPortalRealm(${userId}) non bloquant : ${err?.message}`,
    );
    return { synced: false, skipped: false, reason: err?.message };
  }
}
