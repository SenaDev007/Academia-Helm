'use client';

/**
 * ============================================================================
 * ADMIN PORTAL SHELL — Factory de shells pour les portails administratifs
 * ============================================================================
 *
 * Un seul composant, six shells : directeur, secrétaire, secrétaire-comptable,
 * comptable, surveillant, censeur. Chaque portail fournit sa navigation ÉCRITE
 * EN DUR (admin-portal-map.ts), son thème et son libellé métier — exactement
 * le modèle des portails Enseignant (TeacherLayout) et Parent (ParentLayout).
 *
 * Ce que le shell garantit :
 *   - SA sidebar (w-64, responsive, drawer mobile) avec les modules du métier
 *   - SON thème (accent par portail) et SON badge de profil métier
 *   - SON tableau de bord d'accueil (la home du portail)
 *   - AUCUN filtrage par rôle : la navigation est déclarée, pas filtrée.
 *     Seuls restent appliqués les feature flags du TENANT (module activé ?)
 *     et la garde requiresSecondary (module lié au niveau Secondaire).
 *
 * Garde défensive (défense en profondeur) : si le rôle de session n'a pas
 * vocation sur ce portail (ex: session incohérente), écran d'accès réservé
 * puis redirection vers /app. En conditions normales, le layout racine ne
 * rend ce shell QUE pour les rôles du portail (getAdminShellForRole).
 *
 * Le contenu (children) est rendu tel quel : les pages métier partagées
 * (/app/pedagogy, /app/exams, /app/finance…) s'affichent dans le shell du
 * métier avec leurs propres sous-navigations — zéro duplication.
 * ============================================================================
 */

import { useEffect, useRef, useState } from 'react';
import { useRouter } from 'next/navigation';
import Link from 'next/link';
import { usePathname } from 'next/navigation';
import {
  LayoutDashboard, Brain, School, Users, GraduationCap, Shield,
  Wallet, UserCog, MessageSquare, CalendarDays, ClipboardCheck, Receipt,
  Building2, LogOut, Menu, X, Lock, NotebookPen, Network, CalendarCheck, Settings,
} from 'lucide-react';
import type { LucideIcon } from 'lucide-react';
import { cn } from '@/lib/utils';
import { useAppSession } from '@/contexts/AppSessionContext';
import { useModuleContext } from '@/hooks/useModuleContext';
import { useSchoolIdentity } from '@/hooks/useSchoolIdentity';
import { useSchoolLevel } from '@/hooks/useSchoolLevel';
import { useEnabledFeatureCodes } from '@/hooks/useEnabledFeatureCodes';
import { LogoutModal } from '@/components/auth/LogoutModal';
// ⭐ « Mon profil » — photo de profil + changement de mot de passe (self-service)
import ProfileDialog from '@/components/profile/ProfileDialog';
import { useUserProfileStore } from '@/stores/user-profile-store';
// ⭐ Double casquette : bascule instantanée vers l'UI Enseignant sans déconnexion
import PortalSwitchButton from '@/components/auth/PortalSwitchButton';
import NotificationDropdown from '@/components/notifications/NotificationDropdown';
import { ScopeLevelBadge } from '@/components/portals/admin/ScopeLevelBadge';
// ⭐ P4-final : coquille bilingue — un directeur anglophone voit son portail 100% EN
import { useL } from '@/lib/i18n/bilingual';
import AcademicYearSelector from '@/components/pilotage/AcademicYearSelector';
import SchoolLevelSelector from '@/components/pilotage/SchoolLevelSelector';
// ⛔ 2026-09-12 : AcademicTrackSelector RETIRÉ du header portail admin — boutons
// « Piste académique / Francophone / Anglophone » jamais demandés (flag parasite).
// import AcademicTrackSelector from '@/components/pilotage/AcademicTrackSelector';
import {
  ADMIN_PORTALS,
  canRoleAccessAdminPortal,
  type AdminPortalAccent,
  type AdminPortalIcon,
} from '@/lib/auth/admin-portal-map';

// ─── Registre d'icônes (clés string sérialisables → composants lucide) ──────
// (exporté : réutilisé par AdminPortalHome pour les cartes d'accès rapide)

export const ICON_REGISTRY: Record<AdminPortalIcon, LucideIcon> = {
  LayoutDashboard,
  Brain,
  School,
  Users,
  GraduationCap,
  Shield,
  Wallet,
  UserCog,
  MessageSquare,
  CalendarDays,
  ClipboardCheck,
  Receipt,
  // ⭐ 2026-09-21 — Réception des épreuves (module Préparation d'examen)
  NotebookPen,
  // ⭐ 2026-09-27 — Patronats fédérés (validation rattachements Academia Federis)
  Network,
  // ⭐ 2026-11-21 — Self-service « Ma Présence & Congés » du personnel
  CalendarCheck,
  // ⭐ Module « Paramètres » du portail directeur (signature enregistrée,
  //    appliquée à tous les bulletins de ses niveaux)
  Settings,
};

// ─── Thèmes par accent ──────────────────────────────────────────────────────
// ⭐ 2026-11-27 — UNIFICATION PALETTE ÉCOLE (demande promoteur : « la palette
//    du logo ne s'applique pas aux UI par rôle — secrétaire, secrétaire
//    comptable, directeur et autres »). Avant : un métier = une couleur fixe
//    (directeur indigo, secrétaire sky, comptable emerald, surveillant teal,
//    censeur amber, secrétaire-comptable violet) → ces échelles restaient
//    figées et l'identité de l'école n'apparaissait nulle part dans le shell.
//    Désormais TOUS les portails admin partagent la couleur PRIMAIRE de
//    l'école (blue-* → variables --ah-blue-*, injectées par AppBrandTheme) ;
//    sans palette configurée, rendu Helm inchangé (fallbacks tailwind).
//    La structure Record<AdminPortalAccent, …> est conservée pour ne pas
//    toucher au type partagé (admin-portal-map).
const SCHOOL_ACTIVE = 'bg-blue-50 text-blue-700 border-l-4 border-blue-600';
const SCHOOL_AVATAR = 'bg-blue-600';
const SCHOOL_ICON_BG = 'bg-blue-100';
const SCHOOL_ICON_TEXT = 'text-blue-600';

interface AccentTheme {
  active: string;
  avatar: string;
  avatarText: string;
  iconBg: string;
  iconText: string;
  logoBg: string;
  spinner: string;
}

const ACCENT_THEMES: Record<AdminPortalAccent, AccentTheme> = {
  indigo: {
    active: SCHOOL_ACTIVE,
    avatar: SCHOOL_AVATAR, avatarText: 'text-white',
    iconBg: SCHOOL_ICON_BG, iconText: SCHOOL_ICON_TEXT,
    logoBg: SCHOOL_ICON_BG, spinner: SCHOOL_ICON_TEXT,
  },
  sky: {
    active: SCHOOL_ACTIVE,
    avatar: SCHOOL_AVATAR, avatarText: 'text-white',
    iconBg: SCHOOL_ICON_BG, iconText: SCHOOL_ICON_TEXT,
    logoBg: SCHOOL_ICON_BG, spinner: SCHOOL_ICON_TEXT,
  },
  emerald: {
    active: SCHOOL_ACTIVE,
    avatar: SCHOOL_AVATAR, avatarText: 'text-white',
    iconBg: SCHOOL_ICON_BG, iconText: SCHOOL_ICON_TEXT,
    logoBg: SCHOOL_ICON_BG, spinner: SCHOOL_ICON_TEXT,
  },
  teal: {
    active: SCHOOL_ACTIVE,
    avatar: SCHOOL_AVATAR, avatarText: 'text-white',
    iconBg: SCHOOL_ICON_BG, iconText: SCHOOL_ICON_TEXT,
    logoBg: SCHOOL_ICON_BG, spinner: SCHOOL_ICON_TEXT,
  },
  amber: {
    active: SCHOOL_ACTIVE,
    avatar: SCHOOL_AVATAR, avatarText: 'text-white',
    iconBg: SCHOOL_ICON_BG, iconText: SCHOOL_ICON_TEXT,
    logoBg: SCHOOL_ICON_BG, spinner: SCHOOL_ICON_TEXT,
  },
  violet: {
    active: SCHOOL_ACTIVE,
    avatar: SCHOOL_AVATAR, avatarText: 'text-white',
    iconBg: SCHOOL_ICON_BG, iconText: SCHOOL_ICON_TEXT,
    logoBg: SCHOOL_ICON_BG, spinner: SCHOOL_ICON_TEXT,
  },
};

// ─── Composant ──────────────────────────────────────────────────────────────

export interface AdminPortalShellProps {
  /** Clé du portail ('director', 'secretaire', …) — sérialisable server→client */
  portalKey: keyof typeof ADMIN_PORTALS;
  children: React.ReactNode;
}

export default function AdminPortalShell({ portalKey, children }: AdminPortalShellProps) {
  const config = ADMIN_PORTALS[portalKey];
  const theme = ACCENT_THEMES[config.accent];

  const { user, tenant } = useAppSession();
  const { academicYear } = useModuleContext();
  const { identity: school } = useSchoolIdentity();
  const { availableLevels } = useSchoolLevel();
  const { enabledSet, loading: featuresLoading } = useEnabledFeatureCodes();
  const pathname = usePathname();
  const router = useRouter();
  // ⭐ P4-final : libellés dans la langue du profil (piste EN → anglais)
  const L = useL();

  const [logoutOpen, setLogoutOpen] = useState(false);
  const [loggingOut, setLoggingOut] = useState(false);
  const [mobileSidebarOpen, setMobileSidebarOpen] = useState(false);
  // ⭐ « Mon profil » — dialogue partagé (photo + mot de passe). Hooks AVANT les
  //    early-returns (règles React hooks — ne jamais les rendre conditionnels).
  const [profileDialogOpen, setProfileDialogOpen] = useState(false);
  // ⭐ Avatar frais (source API) : photo PERSO > photo du dossier RH >
  //    session serveur — même priorité que le dialogue « Mon profil »
  //    (sans le repli RH, la photo ne s'affichait QUE dans le modal).
  const profileAvatarUrl = useUserProfileStore(
    (s) => s.profile?.avatarUrl ?? s.profile?.hrPhotoUrl ?? null,
  );
  const ensureProfileLoaded = useUserProfileStore((s) => s.ensureLoaded);
  useEffect(() => {
    void ensureProfileLoaded();
  }, [ensureProfileLoaded]);

  // ⭐ 2026-09-18 (shell à hauteur fixe) — le scroll vit dans <main> : au
  //    changement de route, on remet la zone de contenu en haut (comportement
  //    standard d'un shell applicatif — la nouvelle page démarre en haut).
  const mainScrollRef = useRef<HTMLElement | null>(null);
  useEffect(() => {
    mainScrollRef.current?.scrollTo({ top: 0 });
  }, [pathname]);

  // ─── Garde défensive : rôle sans vocation sur CE portail → /app ──────────
  // (En conditions normales, le layout racine ne rend ce shell que pour les
  //  rôles du portail — ceci couvre les sessions incohérentes.)
  const authorized = user ? canRoleAccessAdminPortal(user.role, config.key) : false;

  useEffect(() => {
    if (user && !authorized) {
      router.replace('/app');
    }
  }, [user, authorized, router]);

  // ─── Navigation du portail : modules déclarés + feature flags tenant ──────
  //    (AUCUN filtrage par rôle — la navigation est propre au métier.)
  const secondaryEnabled = availableLevels.some((l) => l.code === 'SECONDAIRE' && l.isActive);

  const modules = config.modules.filter((m) => {
    const featureOk = !m.featureCode || featuresLoading || enabledSet.has(m.featureCode);
    const secondaryOk = !m.requiresSecondary || secondaryEnabled;
    return featureOk && secondaryOk;
  });

  // ─── Déconnexion (retour sur l'onglet de login du portail école) ──────────
  const handleLogout = async () => {
    setLoggingOut(true);
    try {
      await fetch('/api/auth/logout', { method: 'POST', credentials: 'include' });
    } catch {
      // silent — on redirige de toute façon
    }
    const tenantSlug =
      tenant?.slug ||
      (typeof window !== 'undefined'
        ? new URLSearchParams(window.location.search).get('tenant')
        : null);
    const loginUrl = new URL('/login', window.location.origin);
    if (tenantSlug) loginUrl.searchParams.set('tenant', tenantSlug);
    loginUrl.searchParams.set('portal', config.loginPortal);
    window.location.href = loginUrl.toString();
  };

  // ─── Garde d'accès (défense en profondeur) ────────────────────────────────
  if (user && !authorized) {
    return (
      <div className="min-h-screen flex items-center justify-center bg-slate-50">
        <div className="text-center p-8">
          <Lock className={cn('w-12 h-12 mx-auto mb-3', theme.iconText)} />
          <h2 className="text-lg font-bold text-slate-900 mb-2">{L("Accès réservé", "Restricted access")}</h2>
          <p className="text-sm text-slate-500 max-w-sm mx-auto">
            {L(
              `${config.label} est réservé au métier « ${config.roleLabel} ». Redirection…`,
              `${L(config.label, config.labelEn)} is reserved for the "${L(config.roleLabel, config.roleLabelEn)}" role. Redirecting…`,
            )}
          </p>
        </div>
      </div>
    );
  }

  // ─── Année scolaire : PLUS DE BLOCAGE PLEIN ÉCRAN (Task 73 — 2026-09-17) ──
  // AVANT : `if (!academicYear?.id) return <spinner plein écran>` → TOUTE
  // l'UI (sidebar + topbar + sélecteurs année/niveau/piste) attendait la
  // requête année scolaire (~1-2 s en production) avant même de s'afficher.
  // Le promoteur (PilotageLayout) n'a JAMAIS eu ce blocage : sa topbar et son
  // sélecteur de niveau s'affichent immédiatement, le label d'année arrive
  // quand il arrive. C'est LE pattern demandé (« suivre le même pattern que
  // l'UI promoteur ») : on rend le shell tout de suite ; les dashboards
  // (children) gèrent déjà leur propre état de chargement par requête.
  // L'année reste lisible via academicYear?.label || '' (sidebar) — vide
  // pendant ~1 s, jamais de rideau.

  const userName = user ? `${user.firstName} ${user.lastName}`.trim() : L(config.roleLabel, config.roleLabelEn);
  // ⭐ Photo de profil : source API fraîche (store « Mon profil ») avec repli
  //    sur la session serveur (avatarUrl/photoUrl si présents dans le payload).
  const sessionPhoto =
    (user as { avatarUrl?: string; photoUrl?: string } | null | undefined)?.avatarUrl ||
    (user as { photoUrl?: string } | null | undefined)?.photoUrl ||
    undefined;
  const userPhoto = profileAvatarUrl || sessionPhoto;
  const activeModule = modules.find(
    (m) => pathname === m.path || (m.path !== config.path && pathname.startsWith(m.path))
  );
  const currentModuleLabel = activeModule
    ? L(activeModule.label, activeModule.labelEn || activeModule.label)
    : L(config.label, config.labelEn);

  return (
    // ⭐ 2026-09-18 (retour promoteur) — SHELL À HAUTEUR FIXE : la racine
    //    verrouille sa hauteur au viewport (app-shell-vh = 100vh/100dvh, voir
    //    globals.css) + overflow-hidden. Le scroll ne vit QUE dans <main>
    //    (overflow-y-auto) : la sidebar (fixed) reste ancrée à gauche en
    //    permanence et la page ne défile plus « à l'infini » — exactement le
    //    comportement de l'UI promoteur (PilotageLayout) : la page courante
    //    (les onglets ouverts) défile DANS son conteneur, rien d'autre.
    <div className="app-shell-vh overflow-hidden bg-slate-50">
      {/* ⭐ Overlay mobile — sombre la page quand la sidebar est ouverte */}
      {mobileSidebarOpen && (
        <div
          className="fixed inset-0 z-40 bg-black/50 lg:hidden"
          onClick={() => setMobileSidebarOpen(false)}
        />
      )}

      {/* Sidebar du portail — responsive :
          - Desktop (lg+) : fixed left, width 64, toujours visible
          - Mobile (<lg) : fixed left, width 64, translate-x quand fermée */}
      <aside
        className={cn(
          'w-64 bg-white border-r border-slate-200 flex flex-col fixed inset-y-0 left-0 z-50 transition-transform duration-300',
          mobileSidebarOpen ? 'translate-x-0' : '-translate-x-full lg:translate-x-0'
        )}
      >
        {/* Logo + Nom école + bouton fermer mobile */}
        <div className="h-20 flex items-center gap-3 px-4 border-b border-slate-200">
          {school?.logoUrl ? (
            <img src={school.logoUrl} alt={school.schoolName} className="h-10 w-10 rounded-lg object-cover" />
          ) : (
            <div className={cn('h-10 w-10 rounded-lg flex items-center justify-center flex-shrink-0', theme.logoBg)}>
              <Building2 className={cn('h-5 w-5', theme.iconText)} />
            </div>
          )}
          <div className="min-w-0 flex-1">
            <p className="text-xs font-bold text-slate-900 truncate">
              {school?.schoolName || tenant?.name || L('École', 'School')}
            </p>
            <p className="text-[10px] text-slate-400">{academicYear?.label || ''}</p>
          </div>
          {/* Bouton fermer (mobile only) */}
          <button
            onClick={() => setMobileSidebarOpen(false)}
            className="lg:hidden flex h-11 w-11 items-center justify-center text-slate-400 hover:bg-slate-100 rounded-lg"
            aria-label={L("Fermer le menu", "Close menu")}
          >
            <X className="h-5 w-5" />
          </button>
        </div>

        {/* Profil du métier — photo ou initiales + badge du portail.
            ⭐ Cliquable : ouvre « Mon profil » (photo + mot de passe). */}
        <div className="px-4 py-3 border-b border-slate-100">
          <button
            type="button"
            onClick={() => setProfileDialogOpen(true)}
            className="w-full flex items-center gap-2 rounded-lg p-1 -mx-1 hover:bg-slate-50 transition-colors text-left"
            title={L("Modifier mon profil (photo, mot de passe)", "Edit my profile (photo, password)")}
          >
            {userPhoto ? (
              <img
                src={userPhoto}
                alt={userName}
                className="h-8 w-8 rounded-full object-cover flex-shrink-0 border border-slate-200"
              />
            ) : (
              <div
                className={cn(
                  'h-8 w-8 rounded-full flex items-center justify-center flex-shrink-0 text-xs font-bold',
                  theme.avatar,
                  theme.avatarText
                )}
              >
                {(user?.firstName?.[0] || '')}
                {(user?.lastName?.[0] || '')}
              </div>
            )}
            <div className="min-w-0">
              <p className="text-sm font-semibold text-slate-900 truncate">{userName}</p>
              <p className={cn('text-[10px] font-semibold', theme.iconText)}>{L(config.roleLabel, config.roleLabelEn)}</p>
            </div>
          </button>
        </div>

        {/* Navigation — modules du métier, en dur */}
        <nav className="flex-1 overflow-y-auto py-4 px-2 space-y-1">
          {modules.map((mod) => {
            const Icon = ICON_REGISTRY[mod.icon];
            const isActive =
              pathname === mod.path || (mod.path !== config.path && pathname.startsWith(mod.path));
            return (
              <Link
                key={mod.path}
                href={mod.path}
                prefetch={false}
                onClick={() => setMobileSidebarOpen(false)}
                className={cn(
                  'flex items-center gap-3 px-3 py-2.5 rounded-lg text-sm font-medium transition-all',
                  isActive
                    ? theme.active
                    : 'text-slate-600 hover:bg-slate-50 hover:text-slate-900 border-l-4 border-transparent'
                )}
                title={L(mod.desc, mod.descEn || mod.desc)}
              >
                <Icon className="h-5 w-5 flex-shrink-0" />
                <span className="truncate">{L(mod.label, mod.labelEn || mod.label)}</span>
              </Link>
            );
          })}
        </nav>

        {/* Footer */}
        <div className="p-3 border-t border-slate-200 space-y-1">
          {/* ⭐ « Mon profil » — photo de profil + changement de mot de passe */}
          <button
            onClick={() => setProfileDialogOpen(true)}
            className="w-full flex items-center gap-2 px-3 py-2 rounded-lg text-xs text-slate-600 hover:bg-slate-50 hover:text-slate-900"
          >
            <UserCog className="h-4 w-4" />
            <span>{L("Mon profil", "My profile")}</span>
          </button>
          {/* ⭐ Double casquette (ex : secrétaire + enseignant) : bascule vers
              l'UI Enseignant SANS déconnexion — visible seulement si
              l'utilisateur dispose d'un profil Teacher actif. */}
          <PortalSwitchButton target="TEACHER" tenantSlugFallback={tenant?.slug} />
          <button
            onClick={() => setLogoutOpen(true)}
            className="w-full flex items-center gap-2 px-3 py-2 rounded-lg text-xs text-red-600 hover:bg-red-50 hover:text-red-700"
          >
            <LogOut className="h-4 w-4" />
            <span>{L("Se déconnecter", "Log out")}</span>
          </button>
        </div>
      </aside>

      {/* Modal de confirmation de déconnexion */}
      <LogoutModal
        open={logoutOpen}
        onClose={() => setLogoutOpen(false)}
        onConfirm={handleLogout}
        loading={loggingOut}
        userName={user ? `${user.firstName} ${user.lastName}`.trim() : undefined}
      />

      {/* ⭐ « Mon profil » — photo de profil + changement de mot de passe (self-service) */}
      <ProfileDialog
        open={profileDialogOpen}
        onClose={() => setProfileDialogOpen(false)}
        fallbackUser={{
          firstName: user?.firstName,
          lastName: user?.lastName,
          email: user?.email,
          role: L(config.roleLabel, config.roleLabelEn),
        }}
      />

      {/* Contenu principal — responsive :
          - Desktop (lg+) : ml-64 pour laisser place à la sidebar fixed
          - Mobile (<lg) : ml-0, pas de marge (la sidebar est en drawer)
          ⭐ 2026-09-18 : colonne pleine hauteur (h-full flex flex-col) —
          header shrink-0 + zone de contenu scrollable (flex-1 overflow-y-auto) */}
      <div className="lg:ml-64 min-w-0 h-full flex flex-col">
        {/* Top bar — responsive avec bouton hamburger mobile */}
        <header className="h-16 shrink-0 bg-white border-b border-slate-200 flex items-center justify-between px-4 sm:px-6 z-30">
          <div className="flex items-center gap-3 min-w-0">
            {/* Bouton hamburger (mobile only) */}
            <button
              onClick={() => setMobileSidebarOpen(true)}
              className="lg:hidden flex h-11 w-11 items-center justify-center text-slate-600 hover:bg-slate-100 rounded-lg"
              aria-label={L("Ouvrir le menu", "Open menu")}
            >
              <Menu className="h-5 w-5" />
            </button>
            <h1 className="text-base sm:text-lg font-bold text-slate-900 truncate">
              {currentModuleLabel}
            </h1>
          </div>
          <div className="flex items-center gap-2 sm:gap-3 flex-shrink-0">
            {/* Cloche notifications (validations, alertes, messages) */}
            <NotificationDropdown />
            {/* ⭐ 2026-12-09 (exigence promoteur) — le switcher FR/EN quitte
                l'en-tête staff : francophone = français uniquement,
                anglophone = anglais uniquement (langue du profil). Le badge
                du NIVEAU du périmètre s'affiche à la place (parité mobile). */}
            <ScopeLevelBadge />
            {/* Sélecteurs de contexte global (année / niveau / piste) — les mêmes
                que la topbar partagée : les dashboards métier (examens, pédagogie,
                finances…) consomment ces contextes et restent pilotables. */}
            <div className="hidden sm:flex items-center gap-2 md:gap-3">
              <AcademicYearSelector />
              <SchoolLevelSelector />
              {/* ⛔ AcademicTrackSelector retiré (2026-09-12) — boutons jamais demandés */}
            </div>
          </div>
        </header>

        {/* Contenu de la page */}
        {/* ⭐ FIX 2026-09-18 (demande promoteur) : MÊME conteneur que l'UI
            promoteur (PilotageLayout) — `max-w-7xl mx-auto` + paddings
            responsive p-4/md:p-6/lg:p-8. Avant : `p-3 sm:p-4 lg:p-6` SANS
            max-width → le contenu s'étirait sur toute la largeur (cartes
            étirées/pas aérées, ex : onglet Multi-caisses et son sous-onglet
            Caisses dans les portails comptable et secrétaire-comptable).
            Désormais les pages métier partagées (/app/finance…) s'affichent
            EXACTEMENT comme dans l'UI promoteur : colonne centrée de 1280px,
            cartes bien aérées.
            ⭐ FIX 2026-09-18 (2e passe — shell à hauteur fixe) : <main> est
            désormais le CONTENEUR DE SCROLL (flex-1 min-h-0 overflow-y-auto,
            pleine largeur → barre de défilement au bord du viewport comme
            dans l'UI promoteur) ; le conteneur centré max-w-7xl + paddings
            vit À L'INTÉRIEUR de la zone scrollable. */}
        <main ref={mainScrollRef} className="flex-1 min-h-0 overflow-y-auto">
          <div className="p-4 md:p-6 lg:p-8 max-w-7xl mx-auto w-full">
            <div className="min-w-0">{children}</div>
          </div>
        </main>
      </div>
    </div>
  );
}
