/**
 * ============================================================================
 * GARDE D'ACCÈS — MODULE PARAMÈTRES SYSTÈME (/app/settings)
 * ============================================================================
 * ⭐ 2026-12-17 (retour promoteur) — le module Paramètres de l'APPLICATION
 *    (identité, structure, rôles & utilisateurs, billing, cachets…) est
 *    réservé au PROMOTEUR (+ comptes plateforme/admin et gestionnaires de
 *    paramètres accrédités).
 *
 * Le DIRECTEUR (maternelle / primaire / secondaire / fusion MAT_PRI,
 * proviseur…) N'A PLUS accès au module Paramètres système : il est
 * REDIRIGÉ vers les « Paramètres » de SON portail (/app/director/settings)
 * où il appose SA signature de directeur — exactement comme les enseignants
 * avec leur « Ma signature » — afin que les bulletins et documents officiels
 * la récupèrent automatiquement (moteur partagé web ↔ mobile).
 *
 * Règle promoteur : LE TITRE PROMOTEUR PRIME — un promoteur à double
 * casquette (users.role=PROMOTER + affectation DIRECTEUR/…) n'est PAS
 * affecté par cette garde.
 *
 * Garde SERVEUR (this layout) : la redirection est effective même si le
 * directeur tape l'URL directement, sans flash du module.
 * ============================================================================
 */

import { redirect } from 'next/navigation';
import { getServerSession } from '@/lib/auth/session';

/** Rôles autorisés à ouvrir les Paramètres système. */
const SYSTEM_SETTINGS_ALLOWED_ROLES = new Set([
  'PROMOTER',
  'PROMOTEUR',
  'SCHOOL_OWNER',
  'SCHOOL_ADMIN',
  'SUPER_DIRECTOR',
  'SUPER_ADMIN',
  'IT_MANAGER',
  'SETTINGS_MANAGER',
  'ADMIN',
  'admin',
  'PLATFORM_OWNER',
  'PLATFORM_ADMIN',
  'PLATFORM_SUPER_ADMIN',
  'PLATFORM_SUPPORT',
  'PLATFORM_BILLING',
  'PLATFORM_MODERATOR',
  // Rôles de direction ÉTABLISSEMENT (périmètre école entière, héritage
  // historique des Paramètres) — les directeurs de NIVEAU restent bloqués.
  'DIRECTEUR_GENERAL',
  'DIRECTEUR_ETABLISSEMENT',
  'DIRECTOR_GENERAL',
]);

export default async function SettingsLayout({ children }: { children: React.ReactNode }) {
  const session = await getServerSession().catch(() => null);
  const role = (session?.user?.role || '').toUpperCase();

  if (role && !SYSTEM_SETTINGS_ALLOWED_ROLES.has(role)) {
    // Directeur de niveau / proviseur / surveillant… → Paramètres personnels
    // de son portail (signature de directeur appliquée aux bulletins).
    const isDirectorLike =
      /^(DIRECTEUR|DIRECTOR|PROVISEUR|DEPUTY_DIRECTOR|SCHOOL_DIRECTOR)/.test(role) &&
      !/_GENERAL$|_ETABLISSEMENT$/.test(role);
    if (isDirectorLike) {
      redirect('/app/director/settings');
    }
  }

  return <>{children}</>;
}
