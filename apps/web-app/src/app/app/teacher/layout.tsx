"use client";

/**
 * ============================================================================
 * PORTAIL ENSEIGNANT — Layout dédié
 * ============================================================================
 *
 * Sidebar spécifique pour les enseignants avec accès à :
 *   1. Dashboard
 *   2. Présence & Absences (pointage, heures sup, congés)
 *   3. Espace Pédagogique (cahier journal, fiches, registre, cahier de texte, devoirs)
 *   4. Emploi du Temps (le sien)
 *   5. Mes Classes (élèves, suivi)
 *   6. EduCast (vidéos pédagogiques)
 *   7. Travaux & Suivi
 *   8. Communication (chat)
 *
 * ⛔ Modules SUPPRIMÉS (Task 74) : Bibliothèque et ORION — retirés
 *    définitivement du portail enseignant à la demande du promoteur.
 *
 * Pas d'accès aux : Finances, RH, Paramètres, Administration générale
 * ============================================================================
 */

import { useEffect, useRef, useState } from "react";
import { useAppSession } from "@/contexts/AppSessionContext";
import { useModuleContext } from "@/hooks/useModuleContext";
import { useSchoolIdentity } from "@/hooks/useSchoolIdentity";
import Link from "next/link";
import { usePathname } from "next/navigation";
import {
  LayoutDashboard, BookOpen, CalendarDays,
  Video, ClipboardList, MessageSquare, Loader2,
  FileEdit, Wallet,
  Building2, LogOut, Menu, X, CalendarCheck, UserCog, NotebookPen, Settings,
} from "lucide-react";
import { cn } from "@/lib/utils";
import { LogoutModal } from "@/components/auth/LogoutModal";
// ⭐ « Mon profil » — photo de profil + changement de mot de passe (self-service)
import ProfileDialog from "@/components/profile/ProfileDialog";
import { useUserProfileStore } from "@/stores/user-profile-store";
// ⭐ Double casquette : bascule instantanée vers l'UI École sans déconnexion
import PortalSwitchButton from "@/components/auth/PortalSwitchButton";
// ⭐ P4 : bascule FR/EN (masquée si mono-piste — langue du profil)
import { ScopeLevelBadge } from "@/components/portals/admin/ScopeLevelBadge";
// ⭐ P4-final : libellés bilingues — un enseignant anglophone voit TOUT
//    son portail en anglais (exigence : UI = langue de la piste)
import { useL } from "@/lib/i18n/bilingual";
// ⛔ OFFLINE-FIRST DÉSACTIVÉ
// import { SyncButton } from "@/components/header/SyncButton";
// ⭐ V3-4: notifications Helm Connect pour enseignants (absences justifiées / évaluations / bulletins)
import NotificationDropdown from "@/components/notifications/NotificationDropdown";
// ⭐ 2026-09-15 : filtrage par niveau — la Planification annuelle (classes
//    Maternelle + CI à CM2) est réservée aux enseignants MATERNELLE/PRIMAIRE.
import { useSecondaryOnlyUser } from "@/hooks/useSecondaryOnlyUser";

const TEACHER_MODULES = [
  { path: "/app/teacher", label: "Dashboard", labelEn: "Dashboard", icon: LayoutDashboard, desc: "Cours du jour, classes assignées", descEn: "Today's lessons, assigned classes" },
  { path: "/app/teacher/presence", label: "Présence & Absences", labelEn: "Attendance & Leaves", icon: CalendarCheck, desc: "Pointer ma présence, heures sup, congés et absences", descEn: "Check in, overtime, leaves and absences" },
  // ⭐ 22/11/2026 — SELF-SERVICE PAIE : fiches de paie / états de paiement
  //    émis (PDF téléchargeable) + notification mensuelle dans la cloche.
  { path: "/app/teacher/paie", label: "Ma Paie", labelEn: "My Payroll", icon: Wallet, desc: "Mes fiches de paie et états de paiement — téléchargement PDF", descEn: "My payslips and payment statements — PDF download" },
  { path: "/app/teacher/timetable", label: "Emploi du Temps", labelEn: "Timetable", icon: CalendarDays, desc: "Mon emploi du temps", descEn: "My timetable" },
  { path: "/app/teacher/annual-planning", label: "Planification annuelle", labelEn: "Annual Planning", icon: ClipboardList, desc: "Planification pédagogique officielle (CI à CM2 + Maternelle)", descEn: "Official pedagogical planning (CI to CM2 + Maternelle)" },
  { path: "/app/teacher/pedagogy", label: "Espace Pédagogique", labelEn: "Pedagogy Space", icon: BookOpen, desc: "Cahier journal, fiches, registre d'appel, cahier de texte, devoirs", descEn: "Daily log, lesson sheets, attendance register, textbook, homework" },
  { path: "/app/teacher/tasks", label: "Travaux & Suivi", labelEn: "Tasks & Tracking", icon: ClipboardList, desc: "Tâches assignées et suivi", descEn: "Assigned tasks and follow-up" },
  // ⭐ 2026-09-21 — MODULE PRÉPARATION D'EXAMEN : épreuves d'évaluation.
  //    Position exigée : JUSTE EN DESSOUS de « Travaux & Suivi », AVANT
  //    « Examens & Notes ». Signal quand une évaluation est programmée,
  //    préparation des épreuves par matière (éditeur riche complet), envoi
  //    du BLOC à la direction puis au secrétariat, catalogue hiérarchisé.
  { path: "/app/teacher/exam-preparation", label: "Préparation d'examen", labelEn: "Exam Preparation", icon: NotebookPen, desc: "Épreuves d'évaluation : signal, préparation, validation et envoi au secrétariat", descEn: "Assessment papers: signal, preparation, validation and sending to secretariat" },
  { path: "/app/teacher/exams", label: "Examens & Notes", labelEn: "Exams & Grades", icon: FileEdit, desc: "Mes évaluations et saisie de notes", descEn: "My assessments and grade entry" },
  { path: "/app/teacher/educast", label: "EduCast", labelEn: "EduCast", icon: Video, desc: "Vidéos et contenus pédagogiques", descEn: "Educational videos and content" },
  { path: "/app/teacher/communication", label: "Helm Connect", labelEn: "Helm Connect", icon: MessageSquare, desc: "Communiquez. Collaborez. Restez connectés.", descEn: "Communicate. Collaborate. Stay connected." },
  // ⭐ LOT 217 (2026-12-05) — PARAMÈTRES ENSEIGNANT : signature numérique
  //    dessinée UNE FOIS, enregistrée au nom de l'enseignant et injectée
  //    automatiquement dans les bulletins (évaluation / trimestriel / annuel)
  //    — plus de workflow directeur → enseignant → signature manuelle.
  { path: "/app/teacher/parametres", label: "Paramètres", labelEn: "Settings", icon: Settings, desc: "Ma signature numérique — enregistrée et injectée automatiquement dans les bulletins", descEn: "My digital signature — saved and auto-injected in report cards" },
];

export default function TeacherLayout({ children }: { children: React.ReactNode }) {
  const { user, tenant } = useAppSession();
  const { academicYear } = useModuleContext();
  const { identity: school } = useSchoolIdentity();
  const pathname = usePathname();
  const [logoutOpen, setLogoutOpen] = useState(false);
  const [loggingOut, setLoggingOut] = useState(false);
  const [mobileSidebarOpen, setMobileSidebarOpen] = useState(false);
  // ⭐ 2026-09-18 (shell à hauteur fixe) — le scroll vit dans <main> : au
  //    changement de route, on remet la zone de contenu en haut.
  const mainScrollRef = useRef<HTMLElement | null>(null);
  useEffect(() => {
    mainScrollRef.current?.scrollTo({ top: 0 });
  }, [pathname]);
  // ⭐ « Mon profil » — dialogue partagé (photo + mot de passe). Hooks AVANT
  //    l'early-return « année scolaire » (règles React hooks).
  const [profileDialogOpen, setProfileDialogOpen] = useState(false);
  // ⭐ Photo PERSO > photo du dossier RH — même priorité que « Mon profil »
  //    (sinon la photo RH ne s'affichait que dans le modal, pas dans la sidebar)
  const profileAvatarUrl = useUserProfileStore(
    (s) => s.profile?.avatarUrl ?? s.profile?.hrPhotoUrl ?? null,
  );
  const ensureProfileLoaded = useUserProfileStore((s) => s.ensureLoaded);
  useEffect(() => {
    void ensureProfileLoaded();
  }, [ensureProfileLoaded]);
  // ⭐ P4-final : libellés dans la langue du profil (piste EN → anglais)
  const L = useL();
  // ⭐ 2026-09-15 : hook AVANT tout early-return (règle des hooks) — filtrage
  //    par niveau : la Planification annuelle est réservée MATERNELLE/PRIMAIRE.
  const isSecondaryOnly = useSecondaryOnlyUser();

  const handleLogout = async () => {
    setLoggingOut(true);
    try {
      await fetch("/api/auth/logout", { method: "POST", credentials: "include" });
    } catch {
      // silent — on redirige de toute façon
    }
    // ⭐ FIX : rediriger vers le portail enseignant (pas le login admin)
    //    On garde le tenant slug pour pré-remplir le formulaire de login.
    //    Le portal=TEACHER permet à LoginPage d'afficher directement le bon onglet.
    const tenantSlug = tenant?.slug || (typeof window !== 'undefined' ? new URLSearchParams(window.location.search).get('tenant') : null);
    const loginUrl = new URL('/login', window.location.origin);
    if (tenantSlug) loginUrl.searchParams.set('tenant', tenantSlug);
    loginUrl.searchParams.set('portal', 'teacher');
    window.location.href = loginUrl.toString();
  };

  if (!academicYear?.id) {
    return (
      <div className="flex items-center justify-center min-h-screen">
        <Loader2 className="h-8 w-8 animate-spin text-blue-600" />
      </div>
    );
  }

  const teacherName = user ? `${user.firstName} ${user.lastName}`.trim() : L("Enseignant", "Teacher");
  // ⭐ 2026-09-15 : un enseignant affecté au SEUL secondaire ne voit pas la
  //    Planification annuelle (fonctionnalité Maternelle + Primaire).
  const visibleTeacherModules = TEACHER_MODULES.filter(
    (m) => !isSecondaryOnly || m.path !== "/app/teacher/annual-planning",
  );
  const activeModule = visibleTeacherModules.find((m) => pathname === m.path || (m.path !== "/app/teacher" && pathname.startsWith(m.path)));
  const currentModuleLabel = activeModule ? L(activeModule.label, activeModule.labelEn) : L("Portail Enseignant", "Teacher Portal");

  return (
    // ⭐ 2026-09-18 (retour promoteur) — SHELL À HAUTEUR FIXE (app-shell-vh =
    //    100vh/100dvh, voir globals.css) + overflow-hidden : le scroll ne vit
    //    QUE dans <main> (overflow-y-auto) — la sidebar (fixed) reste ancrée
    //    à gauche en permanence, la page ne défile plus « à l'infini ».
    //    Même comportement que l'UI promoteur (PilotageLayout).
    <div className="app-shell-vh overflow-hidden bg-slate-50">
      {/* ⭐ Overlay mobile — sombre la page quand la sidebar est ouverte */}
      {mobileSidebarOpen && (
        <div
          className="fixed inset-0 z-40 bg-black/50 lg:hidden"
          onClick={() => setMobileSidebarOpen(false)}
        />
      )}

      {/* Sidebar enseignant — responsive :
          - Desktop (lg+) : fixed left, width 64, toujours visible
          - Mobile (<lg) : fixed left, width 64, translate-x quand fermée */}
      <aside
        className={cn(
          "w-64 bg-white border-r border-slate-200 flex flex-col fixed inset-y-0 left-0 z-50 transition-transform duration-300",
          // Mobile : drawer qui se ferme
          mobileSidebarOpen ? "translate-x-0" : "-translate-x-full lg:translate-x-0"
        )}
      >
        {/* Logo + Nom école + Profil + bouton fermer mobile */}
        <div className="h-20 flex items-center gap-3 px-4 border-b border-slate-200">
          {school?.logoUrl ? (
            <img src={school.logoUrl} alt={school.schoolName} className="h-10 w-10 rounded-lg object-cover" />
          ) : (
            <div className="h-10 w-10 rounded-lg bg-blue-100 flex items-center justify-center flex-shrink-0">
              <Building2 className="h-5 w-5 text-blue-600" />
            </div>
          )}
          <div className="min-w-0 flex-1">
            <p className="text-xs font-bold text-slate-900 truncate">{school?.schoolName || tenant?.name || L("École", "School")}</p>
            <p className="text-[10px] text-slate-400">{academicYear?.label || ""}</p>
          </div>
          {/* Bouton fermer (mobile only) */}
          <button
            onClick={() => setMobileSidebarOpen(false)}
            className="lg:hidden p-1.5 text-slate-400 hover:bg-slate-100 rounded-lg"
            aria-label={L("Fermer le menu", "Close menu")}
          >
            <X className="h-5 w-5" />
          </button>
        </div>

        {/* Profil enseignant — photo ou initiales.
            ⭐ Cliquable : ouvre « Mon profil » (photo + mot de passe). */}
        <div className="px-4 py-3 border-b border-slate-100">
          <button
            type="button"
            onClick={() => setProfileDialogOpen(true)}
            className="w-full flex items-center gap-2 rounded-lg p-1 -mx-1 hover:bg-slate-50 transition-colors text-left"
            title={L("Modifier mon profil (photo, mot de passe)", "Edit my profile (photo, password)")}
          >
            {/* ⭐ Avatar : photo fraîche (API Mon profil) > session > initiales */}
            {(profileAvatarUrl || (user as { photoUrl?: string; avatarUrl?: string })?.photoUrl || (user as { avatarUrl?: string })?.avatarUrl) ? (
              <img
                src={(profileAvatarUrl || (user as { photoUrl?: string; avatarUrl?: string })?.photoUrl || (user as { avatarUrl?: string })?.avatarUrl) as string}
                alt={teacherName}
                className="h-8 w-8 rounded-full object-cover flex-shrink-0 border border-slate-200"
              />
            ) : (
              <div className="h-8 w-8 rounded-full bg-blue-600 flex items-center justify-center flex-shrink-0 text-white text-xs font-bold">
                {(user?.firstName?.[0] || '')}{(user?.lastName?.[0] || '')}
              </div>
            )}
            <div className="min-w-0">
              <p className="text-sm font-semibold text-slate-900 truncate">{teacherName}</p>
              <p className="text-[10px] text-slate-400">{L("Enseignant", "Teacher")}</p>
            </div>
          </button>
        </div>

        {/* Navigation */}
        <nav className="flex-1 overflow-y-auto py-4 px-2 space-y-1">
          {/* ⭐ lot 221 (fix) : on mappe visibleTeacherModules (filtrée par
              niveau — la Planification annuelle est masquée pour un enseignant
              du seul secondaire) et non TEACHER_MODULES : le filtre calculé
              ligne ~143 n'était JAMAIS appliqué à la sidebar. */}
          {visibleTeacherModules.map((mod) => {
            const isActive = pathname === mod.path || (mod.path !== "/app/teacher" && pathname.startsWith(mod.path));
            const Icon = mod.icon;
            return (
              <Link
                key={mod.path}
                href={mod.path}
                prefetch={false}
                onClick={() => setMobileSidebarOpen(false)}
                className={cn(
                  "flex items-center gap-3 px-3 py-2.5 rounded-lg text-sm font-medium transition-all",
                  isActive
                    ? "bg-blue-50 text-blue-700 border-l-4 border-blue-600"
                    : "text-slate-600 hover:bg-slate-50 hover:text-slate-900 border-l-4 border-transparent"
                )}
                title={L(mod.desc, mod.descEn)}
              >
                <Icon className="h-5 w-5 flex-shrink-0" />
                <span className="truncate">{L(mod.label, mod.labelEn)}</span>
              </Link>
            );
          })}
        </nav>

        {/* Footer */}
        <div className="p-3 border-t border-slate-200 space-y-1">
          {/* ⭐ Double casquette (ex : secrétaire + enseignant) : bascule vers
              l'UI École SANS déconnexion — visible seulement si l'utilisateur
              dispose d'un rôle administratif / poste admin actif. */}
          <PortalSwitchButton target="SCHOOL" tenantSlugFallback={tenant?.slug} />
          {/* ⭐ « Mon profil » — photo de profil + changement de mot de passe */}
          <button
            onClick={() => setProfileDialogOpen(true)}
            className="w-full flex items-center gap-2 px-3 py-2 rounded-lg text-xs text-slate-600 hover:bg-slate-50 hover:text-slate-900"
          >
            <UserCog className="h-4 w-4" />
            <span>{L("Mon profil", "My profile")}</span>
          </button>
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
          role: L("Enseignant", "Teacher"),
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
              className="lg:hidden p-2 text-slate-600 hover:bg-slate-100 rounded-lg"
              aria-label={L("Ouvrir le menu", "Open menu")}
            >
              <Menu className="h-5 w-5" />
            </button>
            <h1 className="text-base sm:text-lg font-bold text-slate-900 truncate">
              {currentModuleLabel}
            </h1>
          </div>
          <div className="flex items-center gap-2 flex-shrink-0">
            {/* ⭐ 2026-12-09 (exigence promoteur) — le switcher FR/EN quitte
                l'en-tête enseignant : la langue UI suit le profil (piste).
                Badge du niveau du périmètre à la place (parité mobile). */}
            <ScopeLevelBadge />
            {/* ⭐ V3-4: Cloche notifications enseignant (absences justifiées / évaluations / examens) */}
            <NotificationDropdown />
            {/* ⛔ OFFLINE-FIRST DÉSACTIVÉ — SyncButton supprimé */}
            {/* <SyncButton /> */}
            <span className="text-xs sm:text-sm text-slate-500">
              {academicYear?.label || ""}
            </span>
          </div>
        </header>

        {/* Contenu de la page */}
        {/* ⭐ 2026-09-18 (shell à hauteur fixe) : <main> est le CONTENEUR DE
            SCROLL (flex-1 min-h-0 overflow-y-auto) ; les paddings historiques
            (p-3 sm:p-4 lg:p-6) vivent à l'intérieur, inchangés. */}
        <main ref={mainScrollRef} className="flex-1 min-h-0 overflow-y-auto">
          <div className="p-3 sm:p-4 lg:p-6">
            <div className="min-w-0">
              {children}
            </div>
          </div>
        </main>
      </div>
    </div>
  );
}
