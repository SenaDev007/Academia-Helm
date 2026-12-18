/**
 * ============================================================================
 * PILOTAGE SIDEBAR - NAVIGATION PAR DOMAINES MÉTIER
 * ============================================================================
 * 
 * Navigation orientée "domaines métier", pas par écrans techniques.
 * S'adapte au niveau scolaire, aux modules activés, au rôle utilisateur.
 * 
 * Design V2 : Palette officielle Academia Helm
 *   - Base : blue-900 (#0A2A5E) / blue-800 (#0D3B85)
 *   - Accent : gold-500 (#F2C94C) / gold-600 (#CFA63A)
 *   - Texte : white / blue-200 / blue-300
 * 
 * Philosophie : Résumer avant de détailler
 * ============================================================================
 */

'use client';

import { useState, useMemo, useEffect, useCallback, useRef } from 'react';
import Link from 'next/link';
import { usePathname, useSearchParams } from 'next/navigation';
import {
  LayoutDashboard,
  Users,
  Wallet,
  GraduationCap,
  UserCog,
  UserPlus,
  Building,
  School,
  MessageSquare,
  ChevronLeft,
  ChevronRight,
  ChevronDown,
  Library,
  Bus,
  UtensilsCrossed,
  HeartPulse,
  ShieldCheck,
  Radio,
  ShoppingBag,
  Brain,
  BookOpen,
  Zap,
  Shield,
  Settings,
  Globe,
  Briefcase,
  CreditCard,
  ShieldAlert,
  HelpCircle,
  History,
  Lock,
  PieChart,
  BarChart3,
  Star,
  Sparkles,
  FileText,
  FileSpreadsheet,
  Image as ImageIcon,
  Mail,
  Search,
  Server,
  Palette,
  ClipboardCheck,
  // ⭐ Task 122 — Bouton « Téléchargements » (apps desktop + APK mobile) dans la sidebar
  MonitorSmartphone,
  // ⭐ 2026-09-27 — Patronats fédérés (validation rattachements Academia Federis)
  Network,
  // ⭐ CDC YEHI OR Tech §8 — Marges WhatsApp (données internes plateforme)
  CloudCog,
} from 'lucide-react';
import type { User } from '@/types';
import { useSchoolLevel } from '@/hooks/useSchoolLevel';
import { useEnabledFeatureCodes } from '@/hooks/useEnabledFeatureCodes';
import { useAdminSubdomain, getAdminBackOfficeUrl } from '@/hooks/useAdminSubdomain';
import { getPortalForRole, getVisibleModulesForRole } from '@/lib/auth/role-portal-map';
import { useModuleContext } from '@/hooks/useModuleContext';
import { useAdminContext, hasModuleAccess } from '@/hooks/useAdminContext';
import InAppReviewModal from '@/components/reviews/InAppReviewModal';
import { cachedGet, invalidateApiCache } from '@/lib/api/get-cache';
import { getSecondaryIdentity } from '@/services/settings.service';
import { useSecondaryOnlyUser } from '@/hooks/useSecondaryOnlyUser';

interface SidebarSchoolIdentity {
  schoolName: string;
  schoolAcronym?: string;
  logoUrl?: string;
}

const SCHOOL_IDENTITY_UPDATED_EVENT = 'settings-school-identity-updated';

/**
 * Construit l'URL de la landing page (domaine principal sans sous-domaine).
 * Priorité : NEXT_PUBLIC_LANDING_URL > déduction automatique.
 */
function getLandingPageUrl(): string {
  if (typeof window === 'undefined') return '/';
  try {
    // Priorité 1 : Variable d'environnement explicite (URL du site public)
    const landingUrl = process.env.NEXT_PUBLIC_LANDING_URL;
    if (landingUrl) {
      const clean = landingUrl.replace(/\/+$/, '');
      return clean;
    }
    // Priorité 2 : Déduction automatique
    const { hostname, protocol, port } = window.location;
    if (hostname === 'localhost' || hostname === '127.0.0.1') {
      return port ? `${protocol}//${hostname}:${port}` : `${protocol}//${hostname}`;
    }
    const baseDomain = process.env.NEXT_PUBLIC_BASE_DOMAIN;
    if (baseDomain) {
      const clean = baseDomain.replace(/^https?:\/\//, '').replace(/\/$/, '');
      return `https://${clean}`;
    }
    const parts = hostname.split('.');
    if (parts.length >= 3) {
      const main = parts.slice(1).join('.');
      return port ? `${protocol}//${main}:${port}` : `${protocol}//${main}`;
    }
    return `${protocol}//${hostname}${port ? ':' + port : ''}`;
  } catch {
    return '/';
  }
}

/**
 * URL de la landing page avec marqueur ?from_app=true
 * pour que le header public affiche "Retourner à l'application".
 * Inclut aussi l'URL de retour pour que le bouton puisse renvoyer vers l'app.
 */
function getLandingPageUrlFromApp(): string {
  const base = getLandingPageUrl();
  const sep = base.includes('?') ? '&' : '?';
  // Construire l'URL de retour vers l'application courante
  let returnUrl = '';
  if (typeof window !== 'undefined') {
    returnUrl = `${window.location.origin}/app`;
  }
  const returnParam = returnUrl ? `&return_url=${encodeURIComponent(returnUrl)}` : '';
  return `${base}${sep}from_app=true${returnParam}`;
}

/**
 * Renvoie l'URL absolue de l'app satellite SaisieMaster
 * (saisiemaster.academiahelm.com) — saisie de notes au format EducMaster.
 *
 * - En production : sous-domaine `saisiemaster` du domaine parent courant.
 * - En développement local : localhost:3000/saisiemaster (route interne directe,
 *   puisqu'on n'a pas de résolution DNS pour les sous-domaines en local).
 */
function getSaisieMasterUrl(): string {
  if (typeof window === 'undefined') {
    return 'https://saisiemaster.academiahelm.com';
  }
  const host = window.location.hostname || '';
  if (host === 'localhost' || host === '127.0.0.1') {
    const port = window.location.port || '3000';
    return `${window.location.protocol}//localhost:${port}/saisiemaster`;
  }
  const parts = host.split('.');
  if (parts.length >= 2) {
    const parentDomain = parts.slice(-2).join('.');
    return `${window.location.protocol}//saisiemaster.${parentDomain}`;
  }
  return `${window.location.protocol}//saisiemaster.${host}`;
}

/**
 * Modules racines qui possèdent des sous-onglets (HR, Pedagogy, Students, etc.).
 * Pour ces modules, le clic sur l'entrée sidebar navigue vers le DERNIER sous-onglet
 * visité plutôt que vers la racine du module. Évite que l'utilisateur "perde" son
 * onglet courant en cliquant sur le logo du module dans la sidebar.
 */
const MODULE_ROOTS_WITH_SUBTABS = [
  '/app/hr',
  '/app/pedagogy',
  '/app/students',
  '/app/finance',
  '/app/communication',
  '/app/exams',
];

/**
 * Clé localStorage pour mémoriser le dernier sous-onglet visité d'un module.
 */
function moduleLastPathKey(moduleRoot: string): string {
  return `pilotage:lastPath:${moduleRoot}`;
}

/**
 * Lit le dernier sous-onglet visité pour un module racine.
 * Retourne null si rien n'est mémorisé ou si la valeur n'est pas valide.
 */
function readModuleLastPath(moduleRoot: string): string | null {
  if (typeof window === 'undefined') return null;
  try {
    const v = window.localStorage.getItem(moduleLastPathKey(moduleRoot));
    if (!v) return null;
    // Validation : doit commencer par le moduleRoot et avoir au moins un segment supérieur
    if (!v.startsWith(moduleRoot + '/')) return null;
    return v;
  } catch {
    return null;
  }
}

/**
 * Mémorise le dernier sous-onglet visité pour un module racine.
 */
function writeModuleLastPath(moduleRoot: string, path: string): void {
  if (typeof window === 'undefined') return;
  try {
    // Ne mémoriser que les chemins qui sont bien des sous-chemins du module
    if (!path.startsWith(moduleRoot + '/')) return;
    // Ignorer les chemins de détail (avec [id]) — on garde seulement les sous-onglets
    // Heuristique : un sous-onglet a exactement 1 segment après le moduleRoot
    // ex: /app/hr/ia → OK ; /app/hr/staff/123 → on garde /app/hr/staff
    const tail = path.slice(moduleRoot.length + 1); // tout ce qui suit "/app/hr/"
    const firstSeg = tail.split('/')[0];
    if (!firstSeg) return;
    const candidate = `${moduleRoot}/${firstSeg}`;
    window.localStorage.setItem(moduleLastPathKey(moduleRoot), candidate);
  } catch {
    /* noop */
  }
}

/**
 * Détermine l'URL cible lorsqu'on clique sur l'entrée sidebar d'un module.
 *
 * Comportement actuel : navigue TOUJOURS vers la racine du module (tableau de bord).
 *
 * Anciennement, le clic mémorisait le dernier sous-onglet visité et y revenait.
 * Ce comportement a été retiré car il était contre-intuitif — l'utilisateur
 * s'attend à voir le tableau de bord du module quand il clique sur son entrée
 * dans la sidebar, pas à être redirigé vers un sous-onglet qu'il a visité
 * précédemment.
 */
function resolveSidebarHref(itemPath: string): string {
  return itemPath;
}

/**
 * Filtre un module en fonction de sa visibilité par accréditation.
 * Mapping chemin → catégorie de visibilité.
 */
function filterModuleByVisibility(
  path: string,
  visibility: ReturnType<typeof getVisibleModulesForRole>,
): boolean {
  if (path.startsWith('/platform')) return visibility.showPlatformModules;
  if (path.startsWith('/app/finance')) return visibility.showFinanceModules;
  if (path.startsWith('/app/pedagogy'))
    return visibility.showPedagogyModules;
  if (path.startsWith('/app/hr')) return visibility.showHrModules;
  if (path.startsWith('/app/communication')) return visibility.showCommunicationModules;
  if (path.startsWith('/app/students')) return visibility.showStudentModules;
  if (path.startsWith('/app/exams')) return visibility.showExamModules;
  if (path.startsWith('/app/settings')) return visibility.showSettingsModules;
  // Supplementary modules
  if (path.startsWith('/app/library') || path.startsWith('/app/transport') ||
      path.startsWith('/app/canteen') || path.startsWith('/app/infirmary') ||
      path.startsWith('/app/qhse') || path.startsWith('/app/educast') ||
      path.startsWith('/app/shop'))
    return visibility.showSupplementaryModules;
  // Dashboard always visible
  if (path === '/app') return true;
  return true;
}

interface PilotageSidebarProps {
  isOpen: boolean;
  onToggle: () => void;
  user?: User;
  mobileDrawerOpen?: boolean;
  onCloseMobileDrawer?: () => void;
}

/** Mapping path → featureCode (optionnel). Sans featureCode = toujours affiché.
 *  L'ordre ici est l'ordre canonique — ne pas réordonner sans demande explicite.
 *  Le filtrage par module activé/désactivé se fait dans Paramètres > Onglet Modules.
 *
 *  ⭐ requiresSecondary : si true, le module n'est affiché QUE si le niveau
 *     scolaire SECONDAIRE est activé dans Paramètres > Structure.
 *     Concerne : Vie Scolaire (surveillant), Espace Censeur, Espace Directeur.
 *     Ces modules sont spécifiques au Secondaire (conduite, conseils de classe,
 *     fraudes examens, score de risque croisé) — non pertinents pour Maternelle/Primaire.
 */
interface MainModule {
  path: string;
  label: string;
  icon: any;
  featureCode?: string;
  roles?: string[];
  requiresSecondary?: boolean;
}

const MAIN_MODULES: MainModule[] = [
  { path: '/app', label: 'Tableau de pilotage', icon: LayoutDashboard },
  { path: '/app/pedagogy', label: 'Organisation Pédagogique', icon: School, featureCode: 'PEDAGOGY' },
  // ⭐ 2026-09-29 — Espace Censeur et Espace Directeur supprimés définitivement.
  // ⭐ Ajout des DIRECTEUR_* (MATERNELLE/PRIMAIRE/SECONDAIRE/MAT_PRI) pour qu'ils voient le module Élèves
  { path: '/app/students', label: 'Élèves & Scolarité', icon: Users, iconUrl: '/icons/modules/eleves-scolarite.png', featureCode: 'STUDENTS', roles: ['SUPER_DIRECTOR', 'PLATFORM_OWNER', 'PLATFORM_SUPER_ADMIN', 'PROMOTER', 'PROMOTEUR', 'SCHOOL_OWNER', 'SCHOOL_ADMIN', 'DIRECTEUR_GENERAL', 'DIRECTEUR_ETABLISSEMENT', 'DIRECTEUR', 'DIRECTEUR_MATERNELLE', 'DIRECTEUR_PRIMAIRE', 'DIRECTEUR_SECONDAIRE', 'DIRECTEUR_MAT_PRI', 'SCOLARITE', 'SECRETAIRE', 'SECRETAIRE_GENERAL', 'SECRETAIRE_COMPTABLE', 'COMPTABLE', 'CENSEUR', 'CENSOR', 'SURVEILLANT', 'SURVEILLANT_GENERAL', 'GENERAL_MONITOR', 'ECONOME', 'INTENDANT', 'RESP_SCOLARITE', 'admin'] },
  // ⭐ Vie Scolaire — juste après Élèves & Scolarité (Secondaire uniquement)
  // ⭐ 2026-12-17 (retour promoteur) — TOUS les DIRECTEUR_* retirés : le
  //    directeur (primaire comme secondaire) n'a PAS accès au module Vie
  //    Scolaire. Restent : promoteur/plateforme, surveillants et censeurs.
  {
    path: '/app/discipline', label: 'Vie Scolaire', icon: Shield,
    requiresSecondary: true,
    roles: ['SUPER_DIRECTOR', 'PLATFORM_OWNER', 'PLATFORM_SUPER_ADMIN', 'PROMOTER', 'PROMOTEUR', 'SCHOOL_OWNER', 'SCHOOL_ADMIN', 'DIRECTEUR_GENERAL', 'DIRECTEUR_ETABLISSEMENT', 'SURVEILLANT', 'SURVEILLANT_GENERAL', 'GENERAL_MONITOR', 'CENSEUR', 'CENSOR', 'admin'],
  },
  // ⭐ 2026-12-18 (retour promoteur) — Espace Directeur RÉINTRODUIT pour le
  //    PROMOTEUR (tous niveaux) et les rôles de direction école entière : score
  //    de risque croisé + décrochage — les directeurs de niveau y accèdent via
  //    leur portail dédié (/app/director/oversight) avec leur périmètre.
  {
    path: '/app/director/oversight', label: 'Espace Directeur', icon: Brain,
    roles: ['SUPER_DIRECTOR', 'PLATFORM_OWNER', 'PLATFORM_SUPER_ADMIN', 'PROMOTER', 'PROMOTEUR', 'SCHOOL_OWNER', 'SCHOOL_ADMIN', 'DIRECTEUR_GENERAL', 'DIRECTEUR_ETABLISSEMENT', 'admin'],
  },
  // ⭐ Finance : directeurs niveau-spécifiques voient le module (consultation filtrée), mais l'accès aux sous-onglets financiers sensibles (payroll, audit, settings) sera restreint au niveau sub-tab
  { path: '/app/finance', label: 'Finances & Économat', icon: Wallet, iconUrl: '/icons/modules/finance-economat.png', featureCode: 'FINANCE', roles: ['SUPER_DIRECTOR', 'PLATFORM_OWNER', 'PLATFORM_SUPER_ADMIN', 'PLATFORM_BILLING', 'PROMOTER', 'PROMOTEUR', 'SCHOOL_OWNER', 'SCHOOL_ADMIN', 'CAISSIER', 'COMPTABLE', 'SECRETAIRE_COMPTABLE', 'ECONOME', 'INTENDANT', 'DIRECTEUR_GENERAL', 'DIRECTEUR_ETABLISSEMENT', 'DIRECTEUR_MATERNELLE', 'DIRECTEUR_PRIMAIRE', 'DIRECTEUR_SECONDAIRE', 'DIRECTEUR_MAT_PRI', 'CFO', 'FINANCE_MANAGER', 'ACCOUNTANT', 'CASHIER', 'RECOVERY_MANAGER', 'accountant', 'admin'] },
  // ⭐ Examens : tous les directeurs voient ce module (filtrage par niveau + piste via SchoolLevelSelector + AcademicTrackSelector)
  { path: '/app/exams', label: 'Examens, Notes & Bulletins', icon: GraduationCap, iconUrl: '/icons/modules/examen-notes.png', featureCode: 'EXAMS', roles: ['SUPER_DIRECTOR', 'PLATFORM_OWNER', 'PLATFORM_SUPER_ADMIN', 'PROMOTER', 'PROMOTEUR', 'SCHOOL_OWNER', 'SCHOOL_ADMIN', 'DIRECTEUR_GENERAL', 'DIRECTEUR_ETABLISSEMENT', 'DIRECTEUR', 'DIRECTEUR_MATERNELLE', 'DIRECTEUR_PRIMAIRE', 'DIRECTEUR_SECONDAIRE', 'DIRECTEUR_MAT_PRI', 'CENSEUR', 'CENSOR', 'SURVEILLANT', 'SURVEILLANT_GENERAL', 'GENERAL_MONITOR', 'TEACHER', 'TEACHER_RESP', 'ENSEIGNANT', 'RESP_SECONDAIRE', 'RESP_PRIMAIRE', 'RESP_MATERNELLE', 'PEDAGOGIC_COORDINATOR', 'SECRETAIRE', 'SECRETAIRE_GENERAL', 'SECRETAIRE_COMPTABLE', 'COMPTABLE', 'ECONOME', 'INTENDANT', 'SCOLARITE', 'RESP_SCOLARITE', 'admin'] },
  // ⭐ RH : directeurs niveau-spécifiques voient le module (overview, staff, contracts…) mais pas payroll/cnss/settings (restreint au niveau sub-tab)
  { path: '/app/hr', label: 'Personnel, RH & Paie', icon: UserCog, iconUrl: '/icons/modules/rh-personnel.png', featureCode: 'HR_PAYROLL', roles: ['SUPER_DIRECTOR', 'PLATFORM_OWNER', 'PLATFORM_SUPER_ADMIN', 'PROMOTER', 'PROMOTEUR', 'SCHOOL_OWNER', 'SCHOOL_ADMIN', 'DIRECTEUR_GENERAL', 'DIRECTEUR_ETABLISSEMENT', 'DIRECTEUR', 'DIRECTEUR_MATERNELLE', 'DIRECTEUR_PRIMAIRE', 'DIRECTEUR_SECONDAIRE', 'DIRECTEUR_MAT_PRI', 'HR_MANAGER', 'PAYROLL_MANAGER', 'SECRETAIRE_COMPTABLE', 'SCOLARITE', 'admin'] },
  { path: '/app/communication', label: 'Helm Connect', icon: MessageSquare, iconUrl: '/icons/modules/helm-connect.png', featureCode: 'COMMUNICATION' },
  // ⭐ 2026-09-27 — PATRONATS FÉDÉRÉS : validation côté école des demandes de
  //    rattachement patronat + examens nationaux (Academia Federis)
  { path: '/app/federis', label: 'Patronats & Examens', icon: Network, roles: ['SUPER_DIRECTOR', 'PLATFORM_OWNER', 'PLATFORM_SUPER_ADMIN', 'PROMOTER', 'PROMOTEUR', 'SCHOOL_OWNER', 'SCHOOL_ADMIN', 'DIRECTEUR_GENERAL', 'DIRECTEUR_ETABLISSEMENT', 'DIRECTEUR', 'DIRECTEUR_MATERNELLE', 'DIRECTEUR_PRIMAIRE', 'DIRECTEUR_SECONDAIRE', 'DIRECTEUR_MAT_PRI', 'SECRETAIRE', 'SECRETAIRE_GENERAL', 'SECRETAIRE_COMPTABLE', 'admin'] },
  { path: '/app/cms', label: 'Site Institutionnel', icon: Globe, featureCode: 'CMS', roles: ['SUPER_DIRECTOR', 'PLATFORM_OWNER', 'PLATFORM_SUPER_ADMIN', 'PROMOTER', 'PROMOTEUR', 'SCHOOL_OWNER', 'SCHOOL_ADMIN', 'DIRECTEUR_GENERAL', 'DIRECTEUR_ETABLISSEMENT', 'COMMUNICATION_MANAGER', 'admin'] },
  // 🗑️ 2026-10-15 — Module Admission standalone supprimé (intégré dans Élèves > Admissions > Paramétrage)
  // { path: '/app/admissions', label: 'Admissions', icon: UserPlus, featureCode: 'CMS', roles: [...] },
];

/**
 * Section A — Site Public : gestion du contenu du site marketing public.
 * (landing, blog, avis, pages marketing/légales, SEO, médias)
 */
const PUBLIC_SITE_MODULES = [
  { path: '/platform/cms', label: 'Contenu du site', icon: FileText },
  { path: '/platform/blog', label: 'Blog & Articles', icon: FileText },
  { path: '/platform/reviews', label: 'Avis & Témoignages', icon: Star },
  { path: '/platform/cms-pages', label: 'Pages marketing', icon: Sparkles },
  { path: '/platform/legal-pages', label: 'Pages légales', icon: FileText },
  { path: '/platform/seo', label: 'SEO & Meta', icon: Search },
  { path: '/platform/media', label: 'Médias & Images', icon: ImageIcon },
];

/**
 * Section B — Academia Helm : back-office global de la plateforme SaaS.
 * (tenants, abonnements, facturation, modules, utilisateurs, RBAC, etc.)
 */
const ACADEMIA_HELM_MODULES = [
  { path: '/platform', label: "Vue d'ensemble", icon: LayoutDashboard },
  { path: '/platform/tenants', label: 'Écoles / Tenants', icon: Building },
  { path: '/platform/subscriptions', label: 'Abonnements & Plans', icon: CreditCard },
  { path: '/platform/initial-subscriptions', label: 'Souscriptions initiales', icon: Briefcase },
  { path: '/platform/billing', label: 'Facturation', icon: PieChart },
  { path: '/platform/payments', label: 'Paiements & Transactions', icon: CreditCard },
  { path: '/platform/whatsapp-margins', label: 'Marges WhatsApp', icon: CloudCog }, // ⭐ CDC §8 — données internes YEHI OR Tech
  { path: '/platform/modules', label: 'Modules & Fonctions', icon: Zap },
  { path: '/platform/users', label: 'Utilisateurs plateforme', icon: Users },
  { path: '/platform/rbac', label: 'Rôles & Permissions', icon: Lock },
  { path: '/platform/communication', label: 'Communication & Emails', icon: Mail },
  { path: '/platform/domains', label: 'Domaines & Sous-domaines', icon: Server },
  { path: '/platform/aggregation', label: 'Agrégation globale', icon: BarChart3 },
  { path: '/platform/support', label: 'Support & Tickets', icon: HelpCircle },
  { path: '/platform/monitoring', label: 'Monitoring', icon: ShieldAlert },
  { path: '/platform/audit', label: 'Audit & Logs', icon: History },
  { path: '/platform/settings', label: 'Paramètres plateforme', icon: Settings },
];

/**
 * Section C — Academia Federis : module d'examen/certification externe.
 * (centres d'examens, candidats, compositions, délibérations) — Bientôt disponible.
 */
const FEDERIS_MODULES = [
  { path: '/platform/federis/exam-centers', label: "Centres d'examens", icon: Building },
  { path: '/platform/federis/candidates', label: 'Candidats', icon: Users },
  { path: '/platform/federis/exams', label: 'Compositions', icon: School },
  { path: '/platform/federis/deliberations', label: 'Délibérations', icon: PieChart },
];

/**
 * Section SaisieMaster : back-office de l'app satellite de saisie de notes.
 * - Prospects : directeurs inscrits sur SaisieMaster avec relances email/WhatsApp
 * - Témoignages : avis à modérer avant publication sur la landing page
 */
const SAISIEMASTER_MODULES = [
  { path: '/platform/saisiemaster/prospects', label: 'Prospects SaisieMaster', icon: Users },
  { path: '/platform/saisiemaster/testimonials', label: 'Témoignages SaisieMaster', icon: Star },
];

const SUPPLEMENTARY_MODULES = [
  { path: '/app/canteen', label: 'Cantine', icon: UtensilsCrossed, featureCode: 'CANTEEN' },
  // ⭐ 2026-10-15 — EduCast temporairement désactivé (sera réactivé ultérieurement)
  // { path: '/app/educast', label: 'EduCast', icon: Radio, featureCode: 'EDUCAST' },
  { path: '/app/shop', label: 'Academia Shop', icon: ShoppingBag, iconUrl: '/icons/modules/boutique.png', featureCode: 'SHOP' },
  // ⭐ Modules masqués temporairement — seront réactivés lors des mises à jour futures
  // { path: '/app/library', label: 'Bibliothèque', icon: Library, featureCode: 'LIBRARY' },
  // { path: '/app/transport', label: 'Transport', icon: Bus, featureCode: 'TRANSPORT' },
  // { path: '/app/infirmary', label: 'Infirmerie', icon: HeartPulse, featureCode: 'INFIRMARY' },
  // 🗑️ 2026-10-15 — QHSE module SUPPRIMÉ définitivement — retiré de la sidebar
  // { path: '/app/qhse', label: 'QHSE', icon: ShieldCheck, featureCode: 'QHSE' },
];

export default function PilotageSidebar({
  isOpen,
  onToggle,
  user,
  mobileDrawerOpen = false,
  onCloseMobileDrawer,
}: PilotageSidebarProps) {
  const pathname = usePathname();
  const searchParams = useSearchParams();
  const tenantParam = searchParams.get('tenant');
  const { currentLevel, availableLevels } = useSchoolLevel();
  const { enabledSet, loading } = useEnabledFeatureCodes();
  // ⭐ Contexte admin : rôle + niveau scolaire strict
  const { context: adminContext } = useAdminContext();

  // ⭐ Détection de l'activation du niveau Secondaire
  //    Les modules Vie Scolaire, Espace Censeur, Espace Directeur ne sont
  //    affichés QUE si le niveau SECONDAIRE est activé dans Paramètres > Structure.
  //    availableLevels contient une entrée virtuelle { code: 'ALL' } qu'on exclut.
  const secondaryEnabled = useMemo(
    () => availableLevels.some(l => l.code === 'SECONDAIRE' && l.isActive),
    [availableLevels],
  );

  // ── School identity (logo + acronym) ──
  const [schoolIdentity, setSchoolIdentity] = useState<SidebarSchoolIdentity | null>(null);

  // ⭐ 2026-12-13 — IDENTITÉ PAR NIVEAU : un compte restreint au SEUL
  //    secondaire voit le nom/logo du secondaire (Paramètres → Identité)
  //    dans la sidebar ; maternelle/primaire et comptes transverses voient
  //    l'identité globale de l'établissement.
  const secondaryOnly = useSecondaryOnlyUser();

  const loadSchoolIdentity = useCallback(async () => {
    try {
      // ⭐ PERF (chantier GTMetrix — spéc. §7) : cache partagé avec
      //    PilotageTopBar (dédup in-flight + TTL 45 s via cachedGet) →
      //    1 seule requête /api/settings/identity par vue au lieu de 2,
      //    et 0 requête en re-navigation < 45 s.
      const data = await cachedGet<any>('/api/settings/identity', async () => {
        const response = await fetch('/api/settings/identity', {
          credentials: 'include',
          cache: 'no-store',
        });
        if (!response.ok) throw new Error(`identity ${response.status}`);
        return response.json();
      });
      if (data) {
        // ⭐ 2026-12-13 — override secondaire champ à champ (nom/acronyme/logo)
        let effective: any = data;
        if (secondaryOnly) {
          try {
            const sec = await getSecondaryIdentity();
            if (sec?.configured && sec?.profile) {
              effective = {
                ...data,
                schoolName: sec.profile.schoolName || data.schoolName,
                schoolAcronym: sec.profile.schoolAcronym || data.schoolAcronym,
                logoUrl: sec.profile.logoUrl || data.logoUrl,
              };
            }
          } catch {
            /* repli : identité globale */
          }
        }
        setSchoolIdentity({
          schoolName: effective.schoolName,
          schoolAcronym: effective.schoolAcronym,
          logoUrl: effective.logoUrl,
        });
      }
    } catch (error) {
      console.error('Failed to load school identity:', error);
    }
  }, [secondaryOnly]);

  useEffect(() => {
    loadSchoolIdentity();
    const onIdentityUpdated = () => {
      invalidateApiCache('/api/settings/identity');
      void loadSchoolIdentity();
    };
    window.addEventListener(SCHOOL_IDENTITY_UPDATED_EVENT, onIdentityUpdated);
    return () => { window.removeEventListener(SCHOOL_IDENTITY_UPDATED_EVENT, onIdentityUpdated); };
  }, [loadSchoolIdentity]);

  const [mainModulesOpen, setMainModulesOpen] = useState(true);
  const [supplementaryModulesOpen, setSupplementaryModulesOpen] = useState(true);
  const [reviewModalOpen, setReviewModalOpen] = useState(false);
  // ── État d'ouverture des 3 sections du back-office plateforme ──
  const [publicSiteOpen, setPublicSiteOpen] = useState(true);
  const [academiaHelmOpen, setAcademiaHelmOpen] = useState(true);
  const [federisOpen, setFederisOpen] = useState(true);
  const [saisieMasterOpen, setSaisieMasterOpen] = useState(true);

  // ── Tenant context for in-app review modal ──
  const { tenant } = useModuleContext();
  const tenantId = tenant?.id;
  const tenantName = tenant?.name || schoolIdentity?.schoolName || '';
  const userFullName = user
    ? `${user.firstName || ''} ${user.lastName || ''}`.trim()
    : '';

  // ── Accreditation-based module visibility ──
  const moduleVisibility = useMemo(
    () => getVisibleModulesForRole(user?.role || ''),
    [user?.role],
  );

  const userPortal = useMemo(
    () => getPortalForRole(user?.role || ''),
    [user?.role],
  );

  const showModule = (featureCode?: string, roles?: string[]) => {
    const isFeatureEnabled = !featureCode || loading || enabledSet.has(featureCode);
    const isRoleAuthorized = !roles || !user?.role || roles.includes(user.role);
    return isFeatureEnabled && isRoleAuthorized;
  };

  // ⭐ Mapping path → module key pour le filtrage par adminContext
  const pathToModuleKey = (path: string): string => {
    if (path === '/app') return 'dashboard';
    if (path.startsWith('/app/students')) return 'students';
    if (path.startsWith('/app/pedagogy')) return 'pedagogy';
    if (path.startsWith('/app/exams')) return 'exams';
    if (path.startsWith('/app/finance')) return 'finance';
    if (path.startsWith('/app/hr')) return 'hr';
    if (path.startsWith('/app/communication')) return 'communication';
    if (path.startsWith('/app/discipline')) return 'discipline';
    // ⭐ 2026-09-29 — Espace Censeur et Espace Directeur supprimés.
    // ⭐ 2026-09-27 — Patronats fédérés (Academia Federis)
    if (path.startsWith('/app/federis')) return 'federis';
    if (path.startsWith('/app/cms')) return 'cms';
    if (path.startsWith('/app/settings')) return 'settings';
    return 'dashboard';
  };

  // ⭐ 2026-12-08 (double casquette promoteur + directeur) — quand le CONTEXTE
  //    ADMIN expose un promoteur (my-context renvoie PROMOTEUR dès que
  //    users.role est promoteur OU qu'une affectation PROMOTEUR existe), la
  //    fonction promoteur PRIME : TOUS les modules sont visibles, sans égards
  //    pour users.role (qui peut être figé, suffixé ou historiquement raboté
  //    vers un poste de direction) ni pour le filtre par rôle getVisibleModulesForRole.
  const isPromoteurContext =
    adminContext?.adminRole === 'PROMOTEUR' || adminContext?.adminRole === 'PROMOTER';

  // ⭐ 2026-12-17 (retour promoteur) — le module PARAMÈTRES SYSTÈME
  //    (/app/settings : identité, structure, rôles & utilisateurs, billing…)
  //    est réservé au promoteur + comptes plateforme/admin et gestionnaires
  //    de paramètres. Les directeurs n'y accèdent plus (ils utilisent le
  //    « Paramètres » de LEUR portail → signature de directeur). Le contexte
  //    pas encore chargé ne bloque pas (même règle que hasModuleAccess) ;
  //    un promoteur à double casquette (users.role=PROMOTER avec affectation
  //    DIRECTEUR) reste autorisé via son rôle.
  const SYSTEM_SETTINGS_ROLES = [
    'PROMOTER', 'PROMOTEUR', 'SCHOOL_OWNER', 'SCHOOL_ADMIN', 'SUPER_DIRECTOR',
    'SUPER_ADMIN', 'IT_MANAGER', 'SETTINGS_MANAGER', 'admin',
  ];
  const canSeeSystemSettings =
    isPromoteurContext ||
    !adminContext ||
    adminContext.schoolLevelCodes.length === 0 ||
    SYSTEM_SETTINGS_ROLES.includes(adminContext.adminRole || '') ||
    SYSTEM_SETTINGS_ROLES.includes(user?.role || '');

  const mainModules = useMemo(
    () => MAIN_MODULES.filter((m) => {
      const moduleKey = pathToModuleKey(m.path);
      const featureOk = !m.featureCode || loading || enabledSet.has(m.featureCode);
      const roleOk = isPromoteurContext || !m.roles || !user?.role || (m.roles as string[]).includes(user.role);
      const accredOk = isPromoteurContext || filterModuleByVisibility(m.path, moduleVisibility);
      // ⭐ Filtrage par contexte admin (rôle + niveau scolaire strict)
      const adminOk = isPromoteurContext || hasModuleAccess(adminContext, moduleKey);
      // ⭐ Filtrage par niveau Secondaire activé (Vie Scolaire, Censeur, Directeur)
      const secondaryOk = !m.requiresSecondary || secondaryEnabled;
      // ⭐ 2026-09-16 — ACCRÉDITATION PROMOTEUR : un module explicitement
      //    accordé (RH > Administration → Accréditations, table
      //    staff_accreditations, exposé via my-context.extraModules) débloque
      //    l'accès MÊME si le rôle de base ne voit pas ce module (ex: donner
      //    Finance à un Directeur, RH à un enseignant). La feature doit rester
      //    activée côté tenant, et le périmètre de niveau (AccessScopeGuard)
      //    continue de s'appliquer sur les données.
      const promoted = moduleKey !== 'dashboard' && !!adminContext?.extraModules?.includes(moduleKey);
      return featureOk && secondaryOk && adminOk && (promoted || (roleOk && accredOk));
    }),
    [enabledSet, loading, user?.role, moduleVisibility, adminContext, secondaryEnabled, isPromoteurContext],
  );

  const supplementaryModules = useMemo(
    () => SUPPLEMENTARY_MODULES.filter((m) => {
      const featureOk = !m.featureCode || loading || enabledSet.has(m.featureCode);
      const accredOk = isPromoteurContext || filterModuleByVisibility(m.path, moduleVisibility);
      return featureOk && accredOk;
    }),
    [enabledSet, loading, moduleVisibility, isPromoteurContext],
  );

  const publicSiteModules = useMemo(() => PUBLIC_SITE_MODULES, []);
  const academiaHelmModules = useMemo(() => ACADEMIA_HELM_MODULES, []);
  const federisModules = useMemo(() => FEDERIS_MODULES, []);
  const saisieMasterModules = useMemo(() => SAISIEMASTER_MODULES, []);

  const isPlatformOwner =
    user?.role === 'PLATFORM_OWNER' ||
    user?.role === 'PLATFORM_SUPER_ADMIN';
  // Les modules /platform/* (back-office global Academia Helm) ne sont
  // accessibles QUE via admin.academiahelm.com. Sur tout autre sous-domaine
  // (y compris le domaine principal), ils sont masqués de la sidebar.
  // Un lien "Back-Office Academia Helm" est proposé en bas de sidebar pour
  // permettre aux platform owners de basculer vers admin.academiahelm.com.
  const isAdminSubdomain = useAdminSubdomain();
  const isPlatformPortal = (user?.portal === 'PLATFORM' || isPlatformOwner) && isAdminSubdomain;

  const isActive = (path: string) => {
    // Routes racines : correspondance exacte uniquement
    // (sinon /platform matche /platform/subscriptions, /app matche /app/hr, etc.)
    if (path === '/app' || path === '/platform') {
      return pathname === path;
    }
    // Sous-routes : startsWith avec frontière de segment
    // ex: /platform/tenants matche /platform/tenants/xxx mais pas /platform/tenants-config
    return pathname === path || pathname.startsWith(path + '/');
  };

  // Fermer le drawer mobile à la navigation
  useEffect(() => {
    onCloseMobileDrawer?.();
  }, [pathname, onCloseMobileDrawer]);

  // ── Mémorisation du dernier sous-onglet visité DÉSACTIVÉE ──
  // Anciennement, le clic sur l'entrée sidebar d'un module revenait au dernier
  // sous-onglet visité. Ce comportement a été retiré — le clic va maintenant
  // toujours à la racine du module (tableau de bord).
  // Le code de mémorisation est conservé ci-dessous en commentaire pour référence.
  //
  // useEffect(() => {
  //   if (!pathname) return;
  //   for (const root of MODULE_ROOTS_WITH_SUBTABS) {
  //     if (pathname.startsWith(root + '/')) {
  //       writeModuleLastPath(root, pathname);
  //     }
  //   }
  // }, [pathname]);

  // Sur mobile drawer ou PC étendu : afficher les libellés
  const effectiveOpen = mobileDrawerOpen || isOpen;

  // ── Level display helpers ──
  const getLevelLabel = (code?: string) => {
    if (!code) return 'Tous les niveaux';
    if (code === 'ALL' || code === 'TOUS_LES_NIVEAUX') return 'Tous les niveaux';
    if (code === 'MATERNELLE') return 'Maternelle';
    if (code === 'PRIMAIRE') return 'Primaire';
    if (code === 'SECONDAIRE') return 'Secondaire';
    return code;
  };

  const getLevelColor = (code?: string) => {
    if (code === 'MATERNELLE') return 'from-pink-400 to-rose-400';
    if (code === 'PRIMAIRE') return 'from-emerald-400 to-green-400';
    if (code === 'SECONDAIRE') return 'from-violet-400 to-purple-400';
    return 'from-gold-400 to-gold-500';
  };

  // ── Render navigation item ──
  const renderNavItem = (item: { path: string; label: string; icon: any; iconUrl?: string }, isGeneral = false) => {
    const Icon = item.icon;
    const active = isActive(item.path);
    const resolvedPath = resolveSidebarHref(item.path);
    const href = tenantParam ? `${resolvedPath}?tenant=${tenantParam}` : resolvedPath;

    return (
      <Link
        key={item.path}
        href={href}
        prefetch={false}
        onClick={onCloseMobileDrawer}
        className={`group relative flex items-center space-x-3 px-3 py-2.5 rounded-xl transition-all duration-200 ${
          active
            ? 'bg-white/[0.12] text-white shadow-lg shadow-black/10'
            : 'text-blue-200/80 hover:bg-white/[0.06] hover:text-white'
        }`}
        title={!effectiveOpen ? item.label : undefined}
      >
        {active && (
          <div className="absolute left-0 top-1/2 -translate-y-1/2 w-[3px] h-7 rounded-r-full bg-gradient-to-b from-gold-400 to-gold-600 shadow-sm shadow-gold-500/40" />
        )}
        {/* ⭐ Icône lucide-react restaurée sur chaque bouton (Issue: restore lucide icons) */}
        <Icon className={`w-[18px] h-[18px] flex-shrink-0 transition-all duration-200 ${
          active ? 'text-gold-400 scale-110' : 'text-blue-300/70 group-hover:text-blue-100 group-hover:scale-105'
        }`} />
        {effectiveOpen && (
          <span className={`text-[13px] transition-all duration-200 whitespace-nowrap overflow-hidden text-ellipsis flex-1 ${
            active ? 'font-semibold text-white' : 'font-medium'
          }`} title={item.label}>{item.label}</span>
        )}
        {active && effectiveOpen && (
          <div className="ml-auto w-1.5 h-1.5 bg-gold-400 rounded-full flex-shrink-0 shadow-sm shadow-gold-400/60" />
        )}
        {/* Hover glow effect */}
        {!active && (
          <div className="absolute inset-0 rounded-xl opacity-0 group-hover:opacity-100 transition-opacity duration-300 pointer-events-none bg-gradient-to-r from-transparent via-white/[0.02] to-transparent" />
        )}
      </Link>
    );
  };

  // ── Render icon-only item (collapsed sidebar) ──
  const renderIconItem = (item: { path: string; label: string; icon: any }) => {
    const Icon = item.icon;
    const active = isActive(item.path);
    // Cohérent avec renderNavItem : navigue vers le dernier sous-onglet visité.
    const resolvedPath = resolveSidebarHref(item.path);
    const href = tenantParam ? `${resolvedPath}?tenant=${tenantParam}` : resolvedPath;

    return (
      <Link
        key={item.path}
        href={href}
        prefetch={false}
        onClick={onCloseMobileDrawer}
        className={`group relative flex items-center justify-center p-2.5 rounded-xl transition-all duration-200 min-h-[44px] min-w-[44px] ${
          active
            ? 'bg-white/[0.12] text-white shadow-lg shadow-black/10'
            : 'text-blue-200/70 hover:bg-white/[0.06] hover:text-white'
        }`}
        title={item.label}
      >
        {active && (
          <div className="absolute left-0 top-1/2 -translate-y-1/2 w-[3px] h-7 rounded-r-full bg-gradient-to-b from-gold-400 to-gold-600" />
        )}
        {/* ⭐ Icône lucide-react restaurée sur chaque bouton (collapsed sidebar) */}
        <Icon className={`w-[18px] h-[18px] flex-shrink-0 transition-transform duration-200 ${
          active ? 'text-gold-400 scale-110' : 'group-hover:scale-110'
        }`} />
      </Link>
    );
  };

  // ── Render a platform sidebar section (header + collapsible items) ──
  // Used for the 3 back-office sections: Site Public, Academia Helm, Academia Federis.
  const renderPlatformSection = (
    title: string,
    SectionIcon: any,
    items: Array<{ path: string; label: string; icon: any }>,
    open: boolean,
    setOpen: (v: boolean) => void,
    badge?: string,
    isFirst: boolean = false,
  ) => {
    return (
      <div className="mb-5">
        {effectiveOpen ? (
          <>
            <button
              type="button"
              onClick={() => setOpen(!open)}
              className="w-full flex items-center justify-between px-3 py-2 rounded-lg hover:bg-white/[0.04] transition-colors text-left group/section"
            >
              <span className="flex items-center gap-2 text-[10px] font-semibold text-blue-200/80 uppercase tracking-[0.15em]">
                <SectionIcon className="w-3.5 h-3.5" />
                {title}
                {badge && (
                  <span className="ml-1 px-1.5 py-0.5 rounded-full bg-gold-500/15 text-gold-300/90 text-[8px] font-semibold normal-case tracking-normal">
                    {badge}
                  </span>
                )}
              </span>
              <ChevronDown
                className={`w-3.5 h-3.5 text-blue-200/80 transition-transform duration-200 ${
                  open ? 'rotate-0' : '-rotate-90'
                }`}
              />
            </button>
            {open && (
              <div className="mt-1.5 space-y-0.5">
                {items.map((item) => renderNavItem(item))}
              </div>
            )}
          </>
        ) : (
          <div className={isFirst ? '' : 'pt-2 mt-1 border-t border-white/[0.06]'}>
            {items.map((item) => renderIconItem(item))}
          </div>
        )}
      </div>
    );
  };

  const sidebarContent = (
    <div className="flex flex-col h-full">
      {/* ── Toggle only (school identity is already shown in the top header) ── */}
      <div className="px-4 py-4 border-b border-white/[0.08]">
        {effectiveOpen ? (
          <div className="flex items-center justify-end">
            <button
              onClick={onToggle}
              className="hidden lg:flex p-1.5 rounded-lg hover:bg-white/[0.08] transition-all duration-200 text-blue-300/60 hover:text-white min-h-[36px] min-w-[36px] items-center justify-center"
              aria-label="Réduire la barre latérale"
            >
              <ChevronLeft className="w-4 h-4" />
            </button>
          </div>
        ) : (
          <div className="flex flex-col items-center">
            <button
              onClick={onToggle}
              className="hidden lg:flex p-1.5 rounded-lg hover:bg-white/[0.08] transition-all duration-200 text-blue-300/60 hover:text-white min-h-[36px] min-w-[36px] items-center justify-center"
              aria-label="Étendre la barre latérale"
            >
              <ChevronRight className="w-4 h-4" />
            </button>
          </div>
        )}
      </div>

      {/* Mobile: bouton fermer en haut du drawer */}
      {onCloseMobileDrawer && (
        <div className="flex lg:hidden items-center justify-between px-4 py-2.5 border-b border-white/[0.08]">
          <span className="text-sm font-semibold text-white/80">Menu</span>
          <button
            onClick={onCloseMobileDrawer}
            className="p-2 rounded-lg hover:bg-white/[0.08] min-h-[44px] min-w-[44px] flex items-center justify-center text-blue-200"
            aria-label="Fermer le menu"
          >
            <ChevronLeft className="w-5 h-5" />
          </button>
        </div>
      )}

      {/* ── Navigation ── */}
      <nav className="flex-1 overflow-y-auto px-3 py-4 space-y-1 scrollbar-thin scrollbar-thumb-white/10 scrollbar-track-transparent">
        {/* Modules Principaux — MASQUÉS sur le back-office admin */}
        {!isPlatformPortal && (
        <div className="mb-5">
          {effectiveOpen ? (
            <>
              <button
                type="button"
                onClick={() => setMainModulesOpen(!mainModulesOpen)}
                className="w-full flex items-center justify-between px-3 py-2 rounded-lg hover:bg-white/[0.04] transition-colors text-left group/section"
              >
                <span className="text-[10px] font-semibold text-blue-200/80 uppercase tracking-[0.15em]">
                  Modules principaux
                </span>
                <ChevronDown
                  className={`w-3.5 h-3.5 text-blue-200/80 transition-transform duration-200 group-hover/section:text-blue-200 ${
                    mainModulesOpen ? 'rotate-0' : '-rotate-90'
                  }`}
                />
              </button>
              {mainModulesOpen && (
                <div className="mt-1.5 space-y-0.5">
                  {mainModules.map((item) => renderNavItem(item))}
                </div>
              )}
            </>
          ) : (
            mainModules.map((item) => renderIconItem(item))
          )}
        </div>
        )}

        {/* Modules Plateforme — 3 sections : Site Public / Academia Helm / Academia Federis */}
        {isPlatformPortal && (
          <>
            {renderPlatformSection(
              'Site Public',
              Globe,
              publicSiteModules,
              publicSiteOpen,
              setPublicSiteOpen,
              undefined,
              true,
            )}
            {renderPlatformSection(
              'Academia Helm',
              GraduationCap,
              academiaHelmModules,
              academiaHelmOpen,
              setAcademiaHelmOpen,
            )}
            {renderPlatformSection(
              'Academia Federis',
              BookOpen,
              federisModules,
              federisOpen,
              setFederisOpen,
              'Bientôt disponible',
            )}
            {renderPlatformSection(
              'SaisieMaster',
              FileSpreadsheet,
              saisieMasterModules,
              saisieMasterOpen,
              setSaisieMasterOpen,
            )}
          </>
        )}

        {/* Modules Supplémentaires — MASQUÉS sur le back-office admin */}
        {!isPlatformPortal && (
        <div className="mb-5">
          {effectiveOpen ? (
            <>
              <button
                type="button"
                onClick={() => setSupplementaryModulesOpen(!supplementaryModulesOpen)}
                className="w-full flex items-center justify-between px-3 py-2 rounded-lg hover:bg-white/[0.04] transition-colors text-left group/section"
              >
                <span className="text-[10px] font-semibold text-blue-200/80 uppercase tracking-[0.15em]">
                  Modules supplémentaires
                </span>
                <ChevronDown
                  className={`w-3.5 h-3.5 text-blue-200/80 transition-transform duration-200 group-hover/section:text-blue-200 ${
                    supplementaryModulesOpen ? 'rotate-0' : '-rotate-90'
                  }`}
                />
              </button>
              {supplementaryModulesOpen && (
                <div className="mt-1.5 space-y-0.5">
                  {supplementaryModules.map((item) => renderNavItem(item))}
                </div>
              )}
            </>
          ) : (
            supplementaryModules.map((item) => renderIconItem(item))
          )}
        </div>
        )}

        {/* ── Bottom Links ── */}
        <div className="mt-auto pt-3 border-t border-white/[0.06]">
          {/* Back-Office Academia Helm (admin.academiahelm.com) — visible uniquement
              pour les platform owners qui ne sont PAS déjà sur le sous-domaine admin. */}
          {isPlatformOwner && !isAdminSubdomain && (
            <a
              href={typeof window !== 'undefined' ? getAdminBackOfficeUrl('/platform') : '#'}
              target="_blank"
              rel="noopener noreferrer"
              onClick={onCloseMobileDrawer}
              className="group flex items-center space-x-3 px-3 py-2.5 rounded-xl transition-all duration-200 text-gold-300/90 hover:bg-gold-500/10 hover:text-gold-200 border border-gold-500/20 mb-1"
              title={!effectiveOpen ? 'Back-Office Academia Helm (admin.academiahelm.com)' : undefined}
            >
              <Shield className="w-[18px] h-[18px] flex-shrink-0 transition-transform duration-200 group-hover:scale-110" />
              {effectiveOpen && (
                <div className="flex-1 min-w-0">
                  <div className="text-[13px] font-semibold whitespace-nowrap overflow-hidden text-ellipsis">Back-Office Academia Helm</div>
                  <div className="text-[9px] text-gold-400/60 uppercase tracking-wider">admin.academiahelm.com</div>
                </div>
              )}
            </a>
          )}
          {/* ⭐ SaisieMaster supprimé de la sidebar — pas pertinent pour les écoles */}
          {/* Visiter le site public */}
          <Link
            href={typeof window !== 'undefined' ? getLandingPageUrlFromApp() : '/'}
            prefetch={false}
            onClick={onCloseMobileDrawer}
            className="group flex items-center space-x-3 px-3 py-2.5 rounded-xl transition-all duration-200 text-blue-100/80 hover:bg-white/[0.04] hover:text-white"
            title={!effectiveOpen ? 'Visiter le site' : undefined}
            {...(typeof window !== 'undefined' && getLandingPageUrl() !== '/' ? { target: '_blank', rel: 'noopener noreferrer' } : {})}
          >
            <Globe className="w-[18px] h-[18px] flex-shrink-0 transition-transform duration-200 group-hover:scale-105" />
            {effectiveOpen && (
              <span className="text-[13px] font-medium whitespace-nowrap overflow-hidden text-ellipsis flex-1">Visiter le site</span>
            )}
          </Link>
          {/* ⭐ Task 122 — Téléchargements : apps desktop (setup Windows,
              .deb/.tar.gz Linux) + APK mobile signé, hébergées sur notre canal
              releases.academiahelm.com. Visible pour tous les utilisateurs
              (page publique /downloads, nouvel onglet → l'app reste ouverte). */}
          <Link
            href="/downloads"
            prefetch={false}
            target="_blank"
            rel="noopener noreferrer"
            onClick={onCloseMobileDrawer}
            className="group flex items-center space-x-3 px-3 py-2.5 rounded-xl transition-all duration-200 text-blue-100/80 hover:bg-white/[0.04] hover:text-white"
            title={!effectiveOpen ? 'Télécharger les applications (desktop + mobile)' : undefined}
          >
            <MonitorSmartphone className="w-[18px] h-[18px] flex-shrink-0 transition-transform duration-200 group-hover:scale-105" />
            {effectiveOpen && (
              <span className="text-[13px] font-medium whitespace-nowrap overflow-hidden text-ellipsis flex-1">Téléchargements</span>
            )}
          </Link>
          {/* Paramètres — ⭐ 2026-12-17 (retour promoteur) : le module
              PARAMÈTRES SYSTÈME est réservé au promoteur (et aux comptes
              plateforme/admin + gestionnaires de paramètres). Les directeurs
              n'y accèdent plus : ils disposent de « Paramètres » dans LEUR
              portail (/app/director/settings — signature de directeur
              appliquée automatiquement aux bulletins), même principe que la
              « Ma signature » des enseignants. */}
          {canSeeSystemSettings && (
          <Link
            href={tenantParam ? `/app/settings?tenant=${tenantParam}` : '/app/settings'}
            prefetch={false}
            onClick={onCloseMobileDrawer}
            className={`group flex items-center space-x-3 px-3 py-2.5 rounded-xl transition-all duration-200 ${
              isActive('/app/settings')
                ? 'bg-white/[0.12] text-white relative'
                : 'text-blue-100/80 hover:bg-white/[0.04] hover:text-white'
            }`}
            title={!effectiveOpen ? 'Paramètres' : undefined}
          >
            {isActive('/app/settings') && (
              <div className="absolute left-0 top-1/2 -translate-y-1/2 w-[3px] h-7 rounded-r-full bg-gradient-to-b from-gold-400 to-gold-600" />
            )}
            <Settings className={`w-[18px] h-[18px] flex-shrink-0 transition-transform duration-200 ${
              isActive('/app/settings') ? 'text-gold-400 scale-110' : 'group-hover:scale-105'
            }`} />
            {effectiveOpen && (
              <span className={`text-[13px] whitespace-nowrap overflow-hidden text-ellipsis flex-1 ${
                isActive('/app/settings') ? 'font-semibold' : 'font-medium'
              }`}>Paramètres</span>
            )}
            {isActive('/app/settings') && effectiveOpen && (
              <div className="ml-auto w-1.5 h-1.5 bg-gold-400 rounded-full flex-shrink-0" />
            )}
          </Link>
          )}
          {/* Donner mon avis — visible pour tous les utilisateurs tenant
              connectés (sauf sur le sous-domaine admin qui est réservé au
              back-office plateforme). Ouvre le modal InAppReviewModal qui
              soumet l'avis avec tenantId → auto-approuvé → visible immédiatement
              sur la landing page publique.
              POSITION : en tout dernier de la sidebar, après Paramètres. */}
          {!isAdminSubdomain && tenantId && (
            <button
              type="button"
              onClick={() => {
                setReviewModalOpen(true);
                onCloseMobileDrawer?.();
              }}
              className="group w-full flex items-center space-x-3 px-3 py-2.5 rounded-xl transition-all duration-200 text-gold-300/90 hover:bg-gold-500/10 hover:text-gold-200 border border-gold-500/20 mt-1"
              title={!effectiveOpen ? 'Donner mon avis' : undefined}
            >
              <Star className="w-[18px] h-[18px] flex-shrink-0 transition-transform duration-200 group-hover:scale-110" />
              {effectiveOpen && (
                <div className="flex-1 min-w-0 text-left">
                  <div className="text-[13px] font-semibold whitespace-nowrap overflow-hidden text-ellipsis">Donner mon avis</div>
                  <div className="text-[9px] text-gold-400/60 uppercase tracking-wider">Partagez votre expérience</div>
                </div>
              )}
            </button>
          )}
        </div>
      </nav>

      {/* ── Footer - Niveau actif — masqué sur le back-office admin ── */}
      {!isPlatformPortal && (
      <div className="border-t border-white/[0.06]">
        {effectiveOpen ? (
          <div className="p-4">
            <p className="text-[10px] font-semibold text-blue-200/80 uppercase tracking-[0.15em] mb-2.5">Niveau actif</p>
            {currentLevel ? (
              <div className="flex items-center space-x-3 bg-white/[0.05] rounded-xl px-3 py-2.5">
                <div className={`w-2.5 h-2.5 rounded-full bg-gradient-to-br ${getLevelColor(currentLevel.code)} shadow-sm animate-pulse`} />
                <p className="text-sm font-semibold text-white">{getLevelLabel(currentLevel.code)}</p>
              </div>
            ) : (
              <div className="flex items-center space-x-3 bg-white/[0.05] rounded-xl px-3 py-2.5">
                <div className="w-2.5 h-2.5 rounded-full bg-blue-300/80" />
                <p className="text-sm font-medium text-blue-100/80">Non défini</p>
              </div>
            )}
          </div>
        ) : (
          currentLevel && (
            <div className="flex justify-center py-3">
              <div className={`w-2.5 h-2.5 rounded-full bg-gradient-to-br ${getLevelColor(currentLevel.code)} shadow-sm animate-pulse`} title={getLevelLabel(currentLevel.code)} />
            </div>
          )
        )}
      </div>
      )}
    </div>
  );

  return (
    <>
      {/* 1. Mobile : drawer overlay — z-[60] au-dessus de la TopBar (z-50) et du backdrop (z-[55]) */}
      <aside
        className={`fixed left-0 top-0 h-full w-72 z-[60] lg:hidden flex flex-col bg-blue-900 text-white shadow-2xl transition-transform duration-300 ease-in-out ${
          mobileDrawerOpen ? 'translate-x-0' : '-translate-x-full'
        }`}
        role="dialog"
        aria-label="Menu de navigation"
        aria-hidden={!mobileDrawerOpen}
      >
        {/* Subtle top glow */}
        <div className="absolute top-0 left-0 right-0 h-32 bg-gradient-to-b from-gold-500/[0.04] to-transparent pointer-events-none" />
        <div className="relative z-10 flex flex-col h-full">
          {sidebarContent}
        </div>
      </aside>

      {/* 2. Tablette : icônes seules (md → lg) */}
      <aside
        className="hidden md:flex lg:hidden fixed left-0 top-[56px] h-[calc(100vh-56px)] w-16 flex-col bg-blue-900 text-white z-40 shadow-xl"
        aria-label="Navigation raccourcie"
      >
        {/* Subtle side glow */}
        <div className="absolute top-0 left-0 bottom-0 w-1 bg-gradient-to-b from-gold-500/20 via-transparent to-transparent pointer-events-none" />
        <nav className="flex-1 overflow-y-auto p-2 space-y-0.5 relative z-10">
          {mainModules.map((item) => renderIconItem(item))}
          {supplementaryModules.map((item) => renderIconItem(item))}
        </nav>
        <div className="relative z-10 border-t border-white/[0.06] py-2 space-y-0.5">
          {/* ⭐ SaisieMaster supprimé de la sidebar tablette aussi */}
          <Link
            href={typeof window !== 'undefined' ? getLandingPageUrlFromApp() : '/'}
            prefetch={false}
            className="flex items-center justify-center p-2.5 rounded-xl text-blue-100/80 hover:bg-white/[0.04] hover:text-white min-h-[44px] min-w-[44px]"
            title="Visiter le site"
            {...(typeof window !== 'undefined' && getLandingPageUrl() !== '/' ? { target: '_blank', rel: 'noopener noreferrer' } : {})}
          >
            <Globe className="w-[18px] h-[18px] flex-shrink-0" />
          </Link>
          <Link
            href="/app/settings"
            prefetch={false}
            className={`flex items-center justify-center p-2.5 rounded-xl transition-all duration-200 min-h-[44px] min-w-[44px] ${
              isActive('/app/settings')
                ? 'bg-white/[0.12] text-white'
                : 'text-blue-100/80 hover:bg-white/[0.04] hover:text-white'
            }`}
            title="Paramètres"
          >
            <Settings className={`w-[18px] h-[18px] flex-shrink-0 ${isActive('/app/settings') ? 'text-gold-400' : ''}`} />
          </Link>
          {/* Donner mon avis — en dernier, après Paramètres (cohérent avec la sidebar desktop) */}
          {!isAdminSubdomain && tenantId && (
            <button
              type="button"
              onClick={() => {
                setReviewModalOpen(true);
                onCloseMobileDrawer?.();
              }}
              className="flex items-center justify-center p-2.5 rounded-xl transition-all duration-200 text-gold-300/90 hover:bg-gold-500/10 hover:text-gold-200 border border-gold-500/20 min-h-[44px] min-w-[44px]"
              title="Donner mon avis"
            >
              <Star className="w-[18px] h-[18px] flex-shrink-0" />
            </button>
          )}
        </div>
      </aside>

      {/* 3. PC : sidebar complète ou icônes (lg+) */}
      <aside
        className={`hidden lg:flex fixed left-0 top-[56px] h-[calc(100vh-56px)] bg-blue-900 text-white transition-all duration-300 ease-in-out z-40 shadow-xl flex-col ${
          isOpen ? 'w-64' : 'w-16'
        }`}
        aria-label="Navigation principale"
      >
        {/* Subtle top glow */}
        <div className="absolute top-0 left-0 right-0 h-40 bg-gradient-to-b from-gold-500/[0.03] to-transparent pointer-events-none" />
        {/* Subtle left accent line */}
        <div className="absolute top-0 left-0 bottom-0 w-[1px] bg-gradient-to-b from-gold-500/10 via-transparent to-gold-500/5 pointer-events-none" />
        <div className="relative z-10 flex flex-col h-full">
          {sidebarContent}
        </div>
      </aside>

      {/* Modal "Donner mon avis" — visible pour tous les utilisateurs tenant.
          Passe tenantId au backend → auto-APPROVED → visible immédiatement
          sur la landing page publique. */}
      {!isAdminSubdomain && tenantId && (
        <InAppReviewModal
          isOpen={reviewModalOpen}
          onClose={() => setReviewModalOpen(false)}
          authorName={userFullName}
          schoolName={tenantName}
          tenantId={tenantId}
        />
      )}
    </>
  );
}
