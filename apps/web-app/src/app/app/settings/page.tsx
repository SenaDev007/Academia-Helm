/**
 * ============================================================================
 * MODULE TRANSVERSAL — PARAMÈTRES DE L'APPLICATION
 * ============================================================================
 * Plateforme de pilotage éducatif - Academia Helm
 * ============================================================================
 */

'use client';

import { useState, useEffect, useCallback, useMemo, useRef } from 'react';
import { useConfirmDialog } from '@/components/ui/confirm-dialog';
import { useQueryClient } from '@tanstack/react-query';
import { settingsKeys } from '@/lib/query/settings-keys';
import { academicYearsKeys } from '@/lib/query/academic-years-keys';
import { FlagIcon } from '@/components/ui/flag-icon';
import {
  buildAcademicYearsSnapshot,
  hydrateAcademicYearsFromBootstrap,
} from '@/lib/query/academic-years-fetch';
import type { SettingsBootstrapPayload } from '@/lib/query/fetch-settings-bootstrap';
import { useSettingsBootstrapQuery } from '@/hooks/useSettingsBootstrapQuery';
import { useSearchParams, usePathname, useRouter } from 'next/navigation';
import NextImage from 'next/image';
import {
  Globe, Shield, Brain, CloudOff, History,
  ToggleLeft, ToggleRight, Stamp, GraduationCap, Languages,
  Bell, Users, Calendar, Save, Loader2, CheckCircle, AlertCircle,
  Mail, UserCog, Lock, Key, Smartphone, CreditCard, Receipt, RefreshCw,
  Upload, Image, CalendarDays, UserCircle, School, Archive, CalendarRange,
  Pencil, CopyPlus, Layers, Wallet, Plus, X, Trash2,
  GitMerge, Split, Info, Clock, Building2, PenTool
} from 'lucide-react';
// ⭐ DOUBLE CASQUETTE PROMOTEUR-DIRECTEUR : onglet « Ma signature de directeur » —
//    le promoteur qui dirige aussi un niveau enregistre SA signature (requise
//    sur les bulletins) — même module que le portail directeur.
import DirectorSignatureSettings from '@/components/settings/DirectorSignatureSettings';
// ⭐ Icône WhatsApp officielle (logo SVG inline, vert #25D366) — onglet WhatsApp
import { WhatsAppIcon } from '@/components/finance/OfficialIcons';
import { ModuleHeader } from '@/components/modules/blueprint';
import StampDesigner from '@/components/settings/StampDesigner';
import SchoolCalendarConfigSection from '@/components/settings/SchoolCalendarConfigSection';
// ⭐ Tâche 181 — onglet E-mail (envoi via le Gmail de chaque école)
import { SchoolEmailTab } from '@/components/settings/SchoolEmailTab';
// ⭐ LOT 225 — onglet WhatsApp (l'import manquait depuis le lot 224 →
// « ReferenceError: WhatsappSettingsTab is not defined » → Erreur du module
// sur TOUTE la page Paramètres en production).
import WhatsappSettingsTab from '@/components/settings/WhatsappSettingsTab';
// ⭐ 2026-12-07 (retour promoteur) — MA SIGNATURE DE DIRECTION : le directeur /
//    la directrice dessine sa signature UNE FOIS (Paramètres → Identité) et
//    elle est apposée automatiquement sur les bulletins de tous les élèves de
//    son périmètre (primaire → maternelle+primaire ; secondaire → secondaire ;
//    promoteur → tous les niveaux).
import DirectorSignatureCard from '@/components/settings/DirectorSignatureCard';
import { PaymentsSettingsSection } from '@/components/settings/fedapay/PaymentsSettingsSection';
import { useAppSession } from '@/contexts/AppSessionContext';
import * as settingsService from '@/services/settings.service';
import { pedagogyService } from '@/services/pedagogy.service';
import { useAdminStructureMode } from '@/hooks/useAdminStructureMode';
import {
  SETTINGS_SCHOOL_LEVELS_UPDATED_EVENT,
  SETTINGS_BILINGUAL_UPDATED_EVENT,
} from '@/lib/settings/events';
import { formatGradeLabel, formatCurrency } from '@/lib/utils';
import { compressImageFileToDataUrl } from '@/lib/media';
import { PlatformImage } from '@/components/media/PlatformImage';
import { SchoolGeolocationSettings } from '@/components/settings/SchoolGeolocationSettings';
import { MultiSchoolSettingsSection } from '@/components/settings/MultiSchoolSettingsSection';

// ⭐ 2026-12-02 (batch 208, retour promoteur) — catalogue officiel :
// jamais afficher le code interne SEED/GROW/LEAD/NETWORK à l'école.
const PLAN_DISPLAY_NAMES: Record<string, string> = {
  SEED: 'Helm Essentiel',
  GROW: 'Helm Croissance',
  LEAD: 'Helm Performance',
  NETWORK: 'Helm Institution',
};

function planDisplayName(plan?: string | null): string {
  if (!plan) return 'N/A';
  const upper = String(plan).toUpperCase();
  return PLAN_DISPLAY_NAMES[upper] || plan;
}

/** Tranche d'effectif lisible (ex : « 51 à 150 élèves ») */
function planStudentRange(plan: { studentMin?: number; studentMax?: number | null }): string | null {
  if (plan.studentMin == null && plan.studentMax == null) return null;
  const min = plan.studentMin ?? 1;
  if (plan.studentMax == null) return `${min} élèves et plus`;
  return `${min} à ${plan.studentMax} élèves`;
}

/** Format d’affichage des dates d’année scolaire (conforme calendrier officiel, évite décalage timezone) */
function toInputDate(date: Date | string | null | undefined): string {
  if (date == null) return '';
  const d = typeof date === 'string' ? new Date(date) : date;
  if (Number.isNaN(d.getTime())) return '';
  return d.toISOString().slice(0, 10);
}

function formatAcademicDate(date: Date | string | null | undefined, options?: { weekday?: boolean }): string {
  if (date == null) return '—';
  const d = typeof date === 'string' ? new Date(date) : date;
  if (Number.isNaN(d.getTime())) return '—';
  return d.toLocaleDateString('fr-FR', {
    timeZone: 'UTC',
    weekday: options?.weekday ? 'long' : undefined,
    day: 'numeric',
    month: 'long',
    year: 'numeric',
  });
}

/** Affiche un nom de rôle pour l'UI : PLATFORM_OWNER → "PLATFORM OWNER", PLATFORM_ADMIN → "PLATFORM ADMIN" */
function formatRoleDisplayName(name: string | null | undefined): string {
  if (name == null || name === '') return '';
  return String(name).replace(/_/g, ' ');
}

/**
 * Génère un mot de passe d'aperçu conforme à la politique de sécurité
 * renseignée dans le formulaire. Réplique côté frontend la logique du
 * StaffCredentialService.generateSecurePassword() côté backend — l'aperçu
 * montre à l'admin à quoi ressemblera le mot de passe temporaire envoyé
 * aux enseignants/personnel via le module RH.
 *
 * Remarque : l'aperçu n'est PAS utilisé comme mot de passe réel. Le backend
 * génère son propre mot de passe avec crypto.randomInt pour une entropie forte.
 */
function generateSamplePassword(form: any): string {
  const minLength = Math.min(20, Math.max(6, Number(form.passwordMinLength ?? 8)));
  const requireUppercase = !!form.passwordRequireUppercase;
  const requireLowercase = !!form.passwordRequireLowercase;
  const requireNumbers = !!form.passwordRequireNumbers;
  const requireSpecial = !!form.passwordRequireSpecial;

  const adjectives = ['Brave', 'Noble', 'Fier', 'Sage', 'Rapide', 'Fort', 'Clair', 'Lumineux', 'Grand', 'Vif'];
  const nouns = ['Lion', 'Aigle', 'Phare', 'Helm', 'Pilot', 'Guide', 'Cap', 'Voile', 'Etoile', 'Flambeau'];
  const SPECIAL = '!@#$%^&*?';
  const ALL = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789';

  const pick = <T,>(arr: T[]): T => arr[Math.floor(Math.random() * arr.length)];

  const parts: string[] = [];
  const adj = pick(adjectives);
  const noun = pick(nouns).toLowerCase();
  const digits = String(Math.floor(Math.random() * 900) + 100);

  if (requireUppercase) parts.push(adj); else parts.push(adj.toLowerCase());
  if (requireLowercase) parts.push(noun);
  if (requireNumbers) parts.push(digits);
  if (requireSpecial) {
    const n = Math.floor(Math.random() * 2) + 1;
    let s = '';
    for (let i = 0; i < n; i++) s += SPECIAL[Math.floor(Math.random() * SPECIAL.length)];
    parts.push(s);
  }

  let pwd = parts.join('');
  while (pwd.length < minLength) pwd += ALL[Math.floor(Math.random() * ALL.length)];

  // Shuffle (Fisher-Yates)
  const arr = pwd.split('');
  for (let i = arr.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    [arr[i], arr[j]] = [arr[j], arr[i]];
  }
  pwd = arr.join('');

  // Garanties finales
  if (requireUppercase && !/[A-Z]/.test(pwd)) pwd = pwd.slice(0, -1) + 'A';
  if (requireLowercase && !/[a-z]/.test(pwd)) pwd = pwd.slice(0, -1) + 'a';
  if (requireNumbers && !/[0-9]/.test(pwd)) pwd = pwd.slice(0, -1) + '5';
  if (requireSpecial && !new RegExp(`[${SPECIAL}]`).test(pwd)) pwd = pwd.slice(0, -1) + '!';

  return pwd;
}

type TabId = 'identity' | 'group' | 'academic-year' | 'school-calendar' | 'structure' | 'admin-structure' | 'departments' | 'bilingual' | 'features' |
             'roles' | 'email' | 'whatsapp' | 'billing' | 'security' | 'seals' | 'appareils' | 'director-signature'
             // Removed tabs (kept in type for URL compat): communication, payments, orion, atlas, offline, history
             | 'communication' | 'payments' | 'orion' | 'atlas' | 'offline' | 'history';

/**
 * Badge visuel pour le type d'appareil (mobile / tablet / desktop / unknown)
 * Détecte le type à partir du deviceType ou du userAgent.
 */
function DeviceTypeBadge({ type, userAgent }: { type?: string; userAgent?: string }) {
  const t = (type || '').toLowerCase();
  const ua = (userAgent || '').toLowerCase();
  let label = 'Inconnu';
  let color = 'bg-gray-100 text-gray-700';
  let icon = '?';

  if (t.includes('mobile') || t.includes('phone') || ua.includes('mobile') || ua.includes('android') || ua.includes('iphone')) {
    label = 'Smartphone';
    color = 'bg-purple-100 text-purple-700';
    icon = 'M';
  } else if (t.includes('tablet') || t.includes('ipad') || ua.includes('ipad') || ua.includes('tablet')) {
    label = 'Tablette';
    color = 'bg-indigo-100 text-indigo-700';
    icon = 'T';
  } else if (t.includes('desktop') || t.includes('pc') || t.includes('laptop') || ua.includes('windows') || ua.includes('macintosh') || ua.includes('linux')) {
    label = 'Ordinateur';
    color = 'bg-blue-100 text-blue-700';
    icon = 'D';
  } else if (t) {
    label = type;
  }

  return (
    <span className={`inline-flex items-center gap-1 px-2 py-0.5 rounded text-xs font-medium ${color}`}>
      <span className="font-mono font-bold">{icon}</span>
      {label}
    </span>
  );
}

/**
 * Badge visuel pour le type d'action dans l'historique de connexion.
 */
function ActionBadge({ action }: { action: string }) {
  const map: Record<string, { label: string; color: string }> = {
    LOGIN: { label: 'Connexion', color: 'bg-blue-100 text-blue-700' },
    LOGOUT: { label: 'Déconnexion', color: 'bg-gray-100 text-gray-700' },
    LOGIN_FAILED: { label: 'Échec connexion', color: 'bg-red-100 text-red-700' },
    DEVICE_REVOKED: { label: 'Appareil révoqué', color: 'bg-red-100 text-red-700' },
    DEVICE_APPROVED: { label: 'Appareil approuvé', color: 'bg-green-100 text-green-700' },
    LOCKOUT: { label: 'Verrouillage', color: 'bg-amber-100 text-amber-700' },
    OTP_SENT: { label: 'OTP envoyé', color: 'bg-purple-100 text-purple-700' },
    OTP_VERIFIED: { label: 'OTP vérifié', color: 'bg-green-100 text-green-700' },
  };
  const cfg = map[action] || { label: action, color: 'bg-gray-100 text-gray-700' };
  return (
    <span className={`inline-flex items-center px-2 py-0.5 rounded text-xs font-medium ${cfg.color}`}>
      {cfg.label}
    </span>
  );
}

const SETTINGS_TAB_IDS: TabId[] = [
  'identity', 'group', 'academic-year', 'structure', 'departments', 'bilingual', 'features',
  'roles', 'email', 'whatsapp', 'billing', 'security', 'appareils',
  // school-calendar, admin-structure et seals conservés dans le type pour compat URL
  // mais retirés de l'affichage (fusionnés dans academic-year, departments)
  'school-calendar', 'admin-structure', 'seals',
  // Retirés de l'affichage mais conservés pour compat URL ancienne
  // (history supprimé définitivement le 2026-11-27 — retour promoteur)
  'communication', 'payments', 'orion', 'atlas', 'offline',
];

/** ⭐ Rôles autorisés à voir l'onglet « Écoles & Groupe » (multi-écoles). */
const PROMOTER_GROUP_SETTINGS_ROLES = ['PROMOTER', 'PROMOTEUR', 'SCHOOL_OWNER', 'SUPER_DIRECTOR'];

/* ⭐ Onglet « Modules » (Paramètres) — périmètre d'affichage.
 * Seuls les modules ci-dessous figurent dans l'onglet. Les modules non
 * disponibles sont masqués (filtrés) et listés dans SETTINGS_HIDDEN_MODULE_CODES.
 * ⚠️ Libellé : le module COMMUNICATION s'appelle désormais « Helm Connect ». */
const SETTINGS_VISIBLE_MODULE_CODES: string[] = [
  'STUDENTS',      // Élèves & Scolarité
  'FINANCE',       // Finances
  'EXAMS',         // Examens, Notes
  'PEDAGOGY',      // Organisation Pédagogique
  'HR_PAYROLL',    // Personnel RH
  'COMMUNICATION', // Helm Connect
  'CANTEEN',       // Cantine
  'INFIRMARY',     // Infirmerie
  'EDUCAST',       // EduCast
  'SHOP',          // Academia Shop
];
/* Modules masqués de l'onglet (pas encore disponibles / hors périmètre actuel).
 * Retirer un code de cet ensemble (et le décommenter dans l'onglet) pour le réafficher. */
const SETTINGS_HIDDEN_MODULE_CODES = new Set<string>([
  'CMS',        // Site Institutionnel
  'LIBRARY',    // Bibliothèque — non disponible
  'TRANSPORT',  // Transport — non disponible
  'QHSE',       // QHSE — supprimé définitivement
  'ORION',      // ORION
  'ATLAS',      // ATLAS
  'OFFLINE_SYNC', // Synchronisation en ligne
  // ⭐ 2026-10-15 — Infirmerie et EduCast temporairement masqués (pas encore fonctionnels)
  'INFIRMARY',  // Infirmerie — pas encore activé
  'EDUCAST',    // EduCast — temporairement désactivé
]);

const SCHOOL_IDENTITY_UPDATED_EVENT = 'settings-school-identity-updated';

interface Toast {
  type: 'success' | 'error';
  message: string;
}

export default function SettingsPage() {
  const confirmDialog = useConfirmDialog();
  const searchParams = useSearchParams();
  const pathname = usePathname();
  const router = useRouter();
  const queryClient = useQueryClient();
  const { user, tenant } = useAppSession();
  // ⭐ Mode d'administration scolaire (SEPARATE | FUSED_MATERNELLE_PRIMAIRE)
  //    Exposé dans l'onglet Structure pour permettre à l'école de fusionner
  //    l'administration Maternelle + Primaire.
  const adminStructure = useAdminStructureMode();
  // ⭐ DOUBLE CASQUETTE PROMOTEUR-DIRECTEUR (retour promoteur) : si le
  //    promoteur dirige aussi un niveau (fiche school_directors ou affectation
  //    DIRECTEUR/MAT_PRI…), l'onglet « Ma signature de directeur » apparaît
  //    dans CES Paramètres — sa signature est requise sur les bulletins.
  const [isDirectorToo, setIsDirectorToo] = useState(false);
  useEffect(() => {
    let cancelled = false;
    fetch('/api/hr/director-signature', { credentials: 'include', cache: 'no-store' })
      .then((r) => (r.ok ? r.json() : null))
      .then((data) => {
        if (!cancelled && data?.levels && data.levels.length > 0) setIsDirectorToo(true);
      })
      .catch(() => { /* pas directeur / erreur réseau — onglet masqué */ });
    return () => { cancelled = true; };
  }, []);
  const urlTenantId = searchParams.get('tenant_id');
  /** Rôles pouvant cibler un autre tenant (query) ou retomber sur le tenant du JWT */
  const isCrossTenantRole =
    (user?.role as string) === 'PLATFORM_OWNER' ||
    (user?.role as string) === 'PLATFORM_ADMIN' ||
    (user?.role as string) === 'SUPER_ADMIN';
  const effectiveTenantId =
    isCrossTenantRole || !tenant?.id ? urlTenantId || tenant?.id : tenant?.id;
  const isPlatformOwner = user?.role === 'PLATFORM_OWNER';
  /** Spec : Appareils autorisés accessible par PLATFORM_OWNER, PLATFORM_ADMIN, Promoteur, DIRECTOR, ADMIN */
  const canAccessDevices =
    !!user?.role &&
    ['PLATFORM_OWNER', 'PLATFORM_ADMIN', 'PROMOTEUR', 'PROMOTER', 'DIRECTOR', 'ADMIN'].includes(user.role);

  /**
   * ⭐ Tâche 181 — Onglet E-mail : visible avec la permission PARAMETRES:email
   * (attribuée par défaut à la direction et aux administrateurs). PROMOTEUR et
   * rôles plateforme ont un bypass côté API ; DIRECTEUR l'a via le bootstrap
   * RBAC ; les rôles personnalisés l'obtiennent via l'onglet Rôles.
   */
  const canAccessSchoolEmail =
    !!user?.role && (
      ['PLATFORM_OWNER', 'PLATFORM_ADMIN', 'PROMOTEUR', 'PROMOTER', 'DIRECTOR', 'DIRECTEUR', 'ADMIN'].includes(user.role) ||
      (Array.isArray(user.permissions) && user.permissions.includes('PARAMETRES_email'))
    );

  // ⭐ CDC YEHI OR Tech — onglet WhatsApp : même périmètre que l'onglet E-mail
  //    (permission dédiée côté serveur settings/whatsapp/* — direction + admin).
  const canAccessWhatsapp =
    !!user?.role && (
      ['PLATFORM_OWNER', 'PLATFORM_ADMIN', 'PROMOTEUR', 'PROMOTER', 'DIRECTOR', 'DIRECTEUR', 'ADMIN'].includes(user.role) ||
      (Array.isArray(user.permissions) && user.permissions.includes('PARAMETRES_whatsapp'))
    );

  const [availableTenantsForPO, setAvailableTenantsForPO] = useState<{ tenantId: string; name?: string }[]>([]);
  const [loadingTenantsPO, setLoadingTenantsPO] = useState(false);

  const [activeTab, setActiveTab] = useState<TabId>('identity');

  const tabFromUrl = searchParams.get('tab');
  const REMOVED_TABS_REDIRECT: Record<string, TabId> = {
    communication: 'roles',
    payments: 'billing',
    orion: 'security',
    atlas: 'security',
    offline: 'security',
    // ⭐ 2026-11-27 — onglet Historique supprimé définitivement (retour
    //    promoteur) : les anciennes URL ?tab=history sont redirigées
    history: 'security',
  };
  useEffect(() => {
    if (!tabFromUrl) return;
    if (REMOVED_TABS_REDIRECT[tabFromUrl]) {
      setActiveTab(REMOVED_TABS_REDIRECT[tabFromUrl]);
      return;
    }
    if (SETTINGS_TAB_IDS.includes(tabFromUrl as TabId)) {
      setActiveTab(tabFromUrl as TabId);
    }
  }, [tabFromUrl]);
  /** Prêt après première application du bootstrap (évite flash formulaires vides). */
  const [pageReady, setPageReady] = useState(false);
  const shouldApplyBootstrapRef = useRef(true);
  const [saving, setSaving] = useState(false);
  const [toast, setToast] = useState<Toast | null>(null);

  // États pour les données
  const [generalSettings, setGeneralSettings] = useState<any>(null);
  const [features, setFeatures] = useState<any[]>([]);
  const [securitySettings, setSecuritySettings] = useState<any>(null);
  const [orionSettings, setOrionSettings] = useState<any>(null);
  const [atlasSettings, setAtlasSettings] = useState<any>(null);
  const [offlineSyncSettings, setOfflineSyncSettings] = useState<any>(null);
  const [devicesList, setDevicesList] = useState<Array<{
    id: string;
    deviceName: string | null;
    deviceType: string;
    lastUsedAt: string | null;
    lastSyncAt: string | null;
    createdAt: string;
    user?: { id: string; email: string; firstName: string | null; lastName: string | null };
  }>>([]);
  const [devicesLoading, setDevicesLoading] = useState(false);
  // ⭐ Sous-onglets de l'onglet "Appareils autorisés" : 'connected' | 'history'
  const [devicesSubTab, setDevicesSubTab] = useState<'connected' | 'history'>('connected');
  // ⭐ Filtre de période pour les appareils connectés : '30d' | 'month' | 'quarter' | 'year'
  const [devicesPeriod, setDevicesPeriod] = useState<'30d' | 'month' | 'quarter' | 'year'>('30d');
  // ⭐ Données pour l'historique de connexion
  const [loginHistory, setLoginHistory] = useState<any[]>([]);
  const [loginHistoryLoading, setLoginHistoryLoading] = useState(false);
  const [loginHistoryPage, setLoginHistoryPage] = useState(1);
  const [loginHistoryTotalPages, setLoginHistoryTotalPages] = useState(1);
  const [loginHistoryTotal, setLoginHistoryTotal] = useState(0);
  const [loginHistoryFilter, setLoginHistoryFilter] = useState<{ action?: string; status?: string }>({});
  // ⭐ 2026-11-27 — onglet « Historique » (des modifications) SUPPRIMÉ
  //    définitivement (retour promoteur). Les états history* ont été retirés.
  const [academicYears, setAcademicYears] = useState<any[]>([]);
  const [activeAcademicYear, setActiveAcademicYear] = useState<any>(null);
  const [academicYearAction, setAcademicYearAction] = useState<'activate' | 'close' | 'generate' | null>(null);
  const [academicYearTargetId, setAcademicYearTargetId] = useState<string | null>(null);
  const [academicYearBusy, setAcademicYearBusy] = useState(false);
  const [editingYearId, setEditingYearId] = useState<string | null>(null);
  const [editingYearForm, setEditingYearForm] = useState<{ preEntryDate: string; officialStartDate: string; startDate: string; endDate: string } | null>(null);
  const [editingYearBusy, setEditingYearBusy] = useState(false);
  const [academicPeriods, setAcademicPeriods] = useState<settingsService.AcademicPeriod[]>([]);
  const [periodYearId, setPeriodYearId] = useState<string | null>(null);
  const [periodBusy, setPeriodBusy] = useState(false);
  const [showNewPeriodForm, setShowNewPeriodForm] = useState(false);
  const [newPeriodForm, setNewPeriodForm] = useState<{ name: string; type: settingsService.AcademicPeriodType; periodOrder: number; startDate: string; endDate: string }>({
    name: '', type: 'TRIMESTER', periodOrder: 1, startDate: '', endDate: '',
  });
  const [editingPeriodId, setEditingPeriodId] = useState<string | null>(null);
  const [editingPeriodForm, setEditingPeriodForm] = useState<{ name: string; type: settingsService.AcademicPeriodType; periodOrder: number; startDate: string; endDate: string } | null>(null);
  const [pedagogicalStructure, setPedagogicalStructure] = useState<any>(null);
  const [bilingualSettings, setBilingualSettings] = useState<any>(null);
  const [communicationSettings, setCommunicationSettings] = useState<any>(null);
  const [roles, setRoles] = useState<any[]>([]);
  const [permissions, setPermissions] = useState<any[]>([]);
  const [usersWithRoles, setUsersWithRoles] = useState<any[]>([]);
  const [billingSettings, setBillingSettings] = useState<any>(null);
  // ⭐ Loading state pour le rechargement dynamique des données de facturation
  const [billingLoading, setBillingLoading] = useState(false);
  const [availablePlans, setAvailablePlans] = useState<any[]>([]);
  const [invoices, setInvoices] = useState<any[]>([]);

  // Identité versionnée
  const [identityProfile, setIdentityProfile] = useState<any>(null);
  const [identityVersions, setIdentityVersions] = useState<any[]>([]);
  const [documentPreview, setDocumentPreview] = useState<any>(null);
  const [changeReason, setChangeReason] = useState('');
  const [showVersionHistory, setShowVersionHistory] = useState(false);

  // ⭐ Identité du niveau Secondaire (écoles combinées maternelle+primaire+secondaire).
  //    Override séparé de l'identité versionnée : SES propres boutons de
  //    sauvegarde (PUT/DELETE /identity/secondary), PAS de dispatch
  //    SCHOOL_IDENTITY_UPDATED_EVENT (l'en-tête de l'app reste l'identité globale).
  const [secondaryNameModalOpen, setSecondaryNameModalOpen] = useState(false);
  const [secondaryIdentityForm, setSecondaryIdentityForm] = useState<any>({
    schoolName: '',
    schoolAcronym: '',
    slogan: '',
    phonePrimary: '',
    phoneSecondary: '',
    whatsapp: '',
    email: '',
    website: '',
    address: '',
    city: '',
    department: '',
    postalCode: '',
    country: '',
  });
  const [secondaryLogoUrl, setSecondaryLogoUrl] = useState('');
  const [secondaryConfigured, setSecondaryConfigured] = useState(false);
  const [secondarySaving, setSecondarySaving] = useState(false);
  // Mise en évidence de la section après réponse « Oui, il est différent » au modal
  const [focusSecondaryIdentity, setFocusSecondaryIdentity] = useState(false);
  const [secondaryHighlight, setSecondaryHighlight] = useState(false);
  const secondarySectionRef = useRef<HTMLDivElement | null>(null);

  // Formulaires modifiés
  const [identityForm, setIdentityForm] = useState<any>({});
  const [communicationForm, setCommunicationForm] = useState<any>({});
  const [billingForm, setBillingForm] = useState<any>({});
  const [securityForm, setSecurityForm] = useState<any>({});
  // ⭐ Seed pour régénérer l'aperçu live du mot de passe dans l'onglet Sécurité
  const [securityPreviewSeed, setSecurityPreviewSeed] = useState(0);
  const [orionForm, setOrionForm] = useState<any>({});
  const [atlasForm, setAtlasForm] = useState<any>({});
  const [offlineForm, setOfflineForm] = useState<any>({});
  const [structureForm, setStructureForm] = useState<any>({});
  const [educationStructure, setEducationStructure] = useState<{ levels?: any[] } | null>(null);
  const [structureYearId, setStructureYearId] = useState<string | null>(null);
  const [educationClassrooms, setEducationClassrooms] = useState<any[]>([]);
  const [structureBusy, setStructureBusy] = useState(false);
  /** ⭐ 2026-11-17 — Erreurs PERSISTANTES de l'onglet Structure (suppression de
   *  classe officielle refusée, etc.). Un toast de 4 s est trop éphémère pour
   *  un refus métier important (« 8 élèves inscrits — réaffectez d'abord ») :
   *  l'école ne voyait rien et percevait la suppression comme cassée. */
  const [structureError, setStructureError] = useState<string | null>(null);
  const [newClassroomGradeId, setNewClassroomGradeId] = useState<string | null>(null);
  const [newClassroomName, setNewClassroomName] = useState('');
  const [newClassroomCapacity, setNewClassroomCapacity] = useState<number | ''>('');
  const [editingClassroomId, setEditingClassroomId] = useState<string | null>(null);
  const [editingClassroomName, setEditingClassroomName] = useState('');
  const [editingClassroomCapacity, setEditingClassroomCapacity] = useState<number | ''>('');
  const [editingClassroomSeriesCode, setEditingClassroomSeriesCode] = useState('');
  const [showBulkCreate, setShowBulkCreate] = useState(false);
  const [bulkGradeId, setBulkGradeId] = useState<string | null>(null);
  const [bulkCount, setBulkCount] = useState<number>(3);
  const [bulkSuffixType, setBulkSuffixType] = useState<'letters' | 'numbers'>('letters');
  const [bulkCapacity, setBulkCapacity] = useState<number | ''>('');
  // ── Sections par classe (subdivisions A/B/C, table `classes`) ──
  const [classSections, setClassSections] = useState<any[]>([]);
  // AcademicClasses (table `pedagogy_academic_classes`) chargées pour l'année
  // active. Utilisées pour mapper Classroom.id → AcademicClass.id lors de la
  // création de sections (la FK officialClassId référence pedagogy_academic_classes,
  // pas classrooms). Sans ce mapping, la création échoue avec P2003
  // "référence est valide, l'entité liée n'existe pas".
  const [academicClasses, setAcademicClasses] = useState<any[]>([]);
  const [sectionsBusy, setSectionsBusy] = useState(false);
  const [newSectionAcademicClassId, setNewSectionAcademicClassId] = useState<string | null>(null);
  const [newSectionName, setNewSectionName] = useState('');
  const [newSectionCode, setNewSectionCode] = useState('');
  const [newSectionCapacity, setNewSectionCapacity] = useState<number | ''>('');
  // Création multiple de sections
  const [showBulkSections, setShowBulkSections] = useState(false);
  const [bulkSectionAcademicClassId, setBulkSectionAcademicClassId] = useState<string | null>(null);
  const [bulkSectionCount, setBulkSectionCount] = useState<number>(2);
  const [bulkSectionSuffixType, setBulkSectionSuffixType] = useState<'letters' | 'numbers'>('letters');
  const [bulkSectionCapacity, setBulkSectionCapacity] = useState<number | ''>('');
  // Sélection multiple de grades pour création groupée de classes officielles
  const [selectedGradeIds, setSelectedGradeIds] = useState<Set<string>>(new Set());
  const [showBulkOfficialClasses, setShowBulkOfficialClasses] = useState(false);
  // ── Séries du 2nd cycle secondaire (CRUD) ──
  // Permet à l'utilisateur d'ajouter/supprimer des séries (G1, G2, F1-F4, etc.)
  // L'ajout crée automatiquement les 3 grades (2nde X, 1ère X, Terminale X).
  const [educationSeriesList, setEducationSeriesList] = useState<any[]>([]);
  const [newSeriesCode, setNewSeriesCode] = useState('');
  const [newSeriesName, setNewSeriesName] = useState('');
  const [seriesBusy, setSeriesBusy] = useState(false);
  const [bilingualForm, setBilingualForm] = useState<any>({});
  const [bilingualBillingImpact, setBilingualBillingImpact] = useState<{ monthly?: number | null; annual?: number; monthsFree?: number; currency?: string; source?: string } | null>(null);
  const [bilingualMigrationNeeded, setBilingualMigrationNeeded] = useState<boolean | null>(null);

  const allGradesFromStructure = useMemo(() => {
    const levels = educationStructure?.levels ?? [];
    const out: { id: string; name: string; code: string; cycle: { name: string }; level: { name: string }; series?: { code: string; name?: string; order?: number } }[] = [];
    levels.forEach((l: any) => l.cycles?.forEach((c: any) => c.grades?.forEach((g: any) => out.push({ ...g, cycle: c, level: l }))));
    return out;
  }, [educationStructure?.levels]);

  /**
   * Grades groupés par <optgroup> pour les <select> de l'UI.
   * Format : [{ label: 'MATERNELLE', grades: [...] }, { label: 'PRIMAIRE', grades: [...] }, ...]
   *
   * Règles de regroupement :
   * - Maternelle et Primaire : un seul optgroup par niveau (cycle = grade, pas besoin de distinguer)
   * - Secondaire : un optgroup par cycle (« SECONDAIRE — 1er cycle », « SECONDAIRE — 2nd cycle »)
   *   pour distinguer 6ème/5ème/4ème/3ème (1er cycle) de 2nde/1ère/Terminale (2nd cycle)
   * - Le label affiché est uniquement le nom du grade (ex : « CE1 », « 2nde B », « Terminale D »)
   *   — la série est déjà dans le nom du grade, pas besoin de la répéter.
   */
  const groupedGradesForSelect = useMemo(() => {
    const groups: Array<{ label: string; grades: Array<{ id: string; name: string; disabled: boolean }> }> = [];
    const groupMap: Record<string, number> = {};
    for (const g of allGradesFromStructure) {
      const levelName = g.level?.name || '';
      const cycleName = g.cycle?.name || '';
      let groupLabel: string;
      if (levelName.toUpperCase() === 'SECONDAIRE') {
        // Pour le secondaire, distinguer les cycles
        groupLabel = `SECONDAIRE — ${cycleName}`;
      } else {
        // Maternelle / Primaire : un seul groupe par niveau
        groupLabel = levelName.toUpperCase();
      }
      if (!(groupLabel in groupMap)) {
        groupMap[groupLabel] = groups.length;
        groups.push({ label: groupLabel, grades: [] });
      }
      // ⭐ flag « disabled » : les grades désactivés (ex. 2nd cycle par défaut)
      //    sont signalés dans les listes déroulantes.
      groups[groupMap[groupLabel]].grades.push({ id: g.id, name: g.name, disabled: g.isEnabled === false });
    }
    return groups;
  }, [allGradesFromStructure]);

  /** Classes physiques triées par ordre niveau → cycle → grade → nom (pour le tableau). */
  const sortedClassrooms = useMemo(() => {
    const list = [...(educationClassrooms ?? [])];
    const levelOrder = (name: string) => {
      if (name === 'MATERNELLE') return 0;
      if (name === 'PRIMAIRE') return 1;
      if (name === 'SECONDAIRE') return 2;
      return 99;
    };
    list.sort((a: any, b: any) => {
      const lA = a.grade?.cycle?.level;
      const lB = b.grade?.cycle?.level;
      const ordL = (lA?.order ?? levelOrder(lA?.name ?? '')) - (lB?.order ?? levelOrder(lB?.name ?? ''));
      if (ordL !== 0) return ordL;
      const ordC = (a.grade?.cycle?.order ?? 0) - (b.grade?.cycle?.order ?? 0);
      if (ordC !== 0) return ordC;
      const ordG = (a.grade?.order ?? 0) - (b.grade?.order ?? 0);
      if (ordG !== 0) return ordG;
      return (a.name ?? '').localeCompare(b.name ?? '', 'fr');
    });
    return list;
  }, [educationClassrooms]);

  /** Classes physiques groupées par (niveau, cycle) pour l'affichage visuel séparé.
   *  Structure : [{ key, levelLabel, cycleLabel?, classrooms: [] }]
   *  - Maternelle (cycle fusionné)
   *  - Primaire (cycle fusionné)
   *  - Secondaire — 1er cycle
   *  - Secondaire — 2nd cycle
   *  L'ordre des groupes est canonique : Maternelle → Primaire → 1er cycle → 2nd cycle.
   *  L'ordre des classes au sein de chaque groupe suit CANONICAL_CLASS_ORDER
   *  (6e → 5e → 4e → 3e pour le 1er cycle ; 2nde → 1ère → Terminale pour le 2nd). */
  const groupedClassroomsByLevelCycle = useMemo(() => {
    // Ordre canonique des groupes
    const GROUP_ORDER: Record<string, number> = {
      'MATERNELLE': 0,
      'PRIMAIRE': 1,
      'SECONDAIRE|1er cycle': 2,
      'SECONDAIRE|2nd cycle': 3,
    };
    // Pour ordonner les classes au sein d'un groupe
    const classOrder = (name: string): number => {
      const lower = (name || '').toLowerCase().trim();
      const ORDER = [
        'maternelle 1', 'maternelle 2',
        'ci', 'cp', 'ce1', 'ce2', 'cm1', 'cm2',
        '6eme', '6e', '5eme', '5e', '4eme', '4e', '3eme', '3e',
        '2nde', 'seconde', '1ere', '1ère', 'premiere', 'première',
        'terminale', 'tle', 'terminal',
      ];
      const idx = ORDER.indexOf(lower);
      if (idx >= 0) return idx;
      for (let i = 0; i < ORDER.length; i++) {
        if (lower.startsWith(ORDER[i])) return i;
      }
      return ORDER.length;
    };

    const groups: Record<string, { levelLabel: string; cycleLabel?: string; classrooms: any[] }> = {};
    for (const c of sortedClassrooms) {
      const levelName = c.grade?.cycle?.level?.name ?? 'AUTRE';
      const cycleName = c.grade?.cycle?.name ?? '';
      // Pour Maternelle et Primaire, on fusionne les cycles en un seul groupe
      // (sinon on aurait un groupe par cycle "CI", "CP", etc. — trop fragmenté).
      // Pour Secondaire, on sépare 1er cycle et 2nd cycle.
      let groupKey: string;
      let levelLabel: string;
      let cycleLabel: string | undefined;
      if (levelName === 'MATERNELLE') {
        groupKey = 'MATERNELLE';
        levelLabel = 'Maternelle';
      } else if (levelName === 'PRIMAIRE') {
        groupKey = 'PRIMAIRE';
        levelLabel = 'Primaire';
      } else if (levelName === 'SECONDAIRE') {
        groupKey = `SECONDAIRE|${cycleName}`;
        levelLabel = 'Secondaire';
        cycleLabel = cycleName;
      } else {
        groupKey = levelName;
        levelLabel = levelName;
      }
      if (!groups[groupKey]) {
        groups[groupKey] = { levelLabel, cycleLabel, classrooms: [] };
      }
      groups[groupKey].classrooms.push(c);
    }
    // Trier les classes dans chaque groupe par ordre canonique
    for (const k of Object.keys(groups)) {
      groups[k].classrooms.sort((a: any, b: any) => {
        const ordA = classOrder(a.name ?? '');
        const ordB = classOrder(b.name ?? '');
        if (ordA !== ordB) return ordA - ordB;
        return (a.name ?? '').localeCompare(b.name ?? '', 'fr');
      });
    }
    // Retourner les groupes triés par ordre canonique
    return Object.entries(groups)
      .map(([key, val]) => ({ key, ...val }))
      .sort((a, b) => (GROUP_ORDER[a.key] ?? 99) - (GROUP_ORDER[b.key] ?? 99));
  }, [sortedClassrooms]);

  /** Séries du 2nd cycle secondaire. Liste de secours si l'API ne renvoie pas les séries.
   *  Inclut les séries classiques (A1, A2, B, C, D) + séries techniques (G1, G2, F1-F4)
   *  alignées sur le système éducatif béninois. L'utilisateur peut ajouter/supprimer
   *  des séries via l'UI "Structure pédagogique > Séries du 2nd cycle". */
  const SECOND_CYCLE_SERIES_FALLBACK = [
    { code: 'A1', name: 'Série A1', order: 1 },
    { code: 'A2', name: 'Série A2', order: 2 },
    { code: 'B', name: 'Série B', order: 3 },
    { code: 'C', name: 'Série C', order: 4 },
    { code: 'D', name: 'Série D', order: 5 },
    { code: 'G1', name: 'Série G1 (Génie Civil)', order: 6 },
    { code: 'G2', name: 'Série G2 (Bâtiment)', order: 7 },
    { code: 'F1', name: 'Série F1 (Électrotechnique)', order: 8 },
    { code: 'F2', name: 'Série F2 (Mécanique)', order: 9 },
    { code: 'F3', name: 'Série F3 (Électronique)', order: 10 },
    { code: 'F4', name: 'Série F4 (Maintenance)', order: 11 },
  ];
  const secondCycleSeriesOptions = useMemo(() => {
    const grades = allGradesFromStructure.filter(
      (g: any) => g?.level?.name === 'SECONDAIRE' && g?.cycle?.name === '2nd cycle' && g?.series
    );
    const byCode = new Map<string, { code: string; name?: string; order?: number }>();
    grades.forEach((g: any) => {
      if (g.series && !byCode.has(g.series.code)) byCode.set(g.series.code, g.series);
    });
    const fromApi = Array.from(byCode.values()).sort((a: any, b: any) => (a.order ?? 0) - (b.order ?? 0));
    return fromApi.length > 0 ? fromApi : SECOND_CYCLE_SERIES_FALLBACK;
  }, [allGradesFromStructure]);

  const [selectedSecondCycleSeriesCode, setSelectedSecondCycleSeriesCode] = useState<string>('');

  useEffect(() => {
    if (!newClassroomGradeId) {
      setSelectedSecondCycleSeriesCode('');
      return;
    }
    const g = allGradesFromStructure.find((x: any) => x.id === newClassroomGradeId);
    const is2nd = g?.level?.name === 'SECONDAIRE' && g?.cycle?.name === '2nd cycle';
    if (!is2nd || g?.series) setSelectedSecondCycleSeriesCode('');
  }, [newClassroomGradeId, allGradesFromStructure]);

  const showToast = useCallback((type: 'success' | 'error', message: string) => {
    setToast({ type, message });
    setTimeout(() => setToast(null), 4000);
  }, []);

  const notifySchoolIdentityUpdated = useCallback(() => {
    if (typeof window === 'undefined') return;
    window.dispatchEvent(new CustomEvent(SCHOOL_IDENTITY_UPDATED_EVENT));
  }, []);

  const notifySchoolLevelsUpdated = useCallback(() => {
    if (typeof window === 'undefined') return;
    window.dispatchEvent(new CustomEvent(SETTINGS_SCHOOL_LEVELS_UPDATED_EVENT));
  }, []);

  const {
    data: bootstrapData,
    isError: bootstrapQueryFailed,
    error: bootstrapQueryError,
  } = useSettingsBootstrapQuery(effectiveTenantId);

  const applyBootstrapPayload = useCallback(
    (data: SettingsBootstrapPayload) => {
      const {
        general,
        featuresData,
        security,
        orion,
        atlas,
        offline,
        academicYearsResult,
        structure,
        bilingual,
        communication,
        rolesData,
        permissionsData,
        usersData,
        billing,
        plans,
        invoicesData,
        identity,
        identityHist,
        educationHierarchy,
        bilingualExtras,
      } = data;

      setGeneralSettings(general);
      setIdentityForm(general || {});

      if (identity) {
        const id = identity as Record<string, unknown>;
        setIdentityProfile(identity);
        setIdentityForm({
          schoolName: (id.schoolName as string) || '',
          schoolAcronym: (id.schoolAcronym as string) || '',
          schoolType: (id.schoolType as string) || 'PRIVEE',
          authorizationNumber: (id.authorizationNumber as string) || '',
          foundationDate:
            typeof id.foundationDate === 'string' ? id.foundationDate.split('T')[0] : '',
          devise: (id.slogan as string) || '',
          address: (id.address as string) || '',
          city: (id.city as string) || '',
          department: (id.department as string) || '',
          country: (id.country as string) || 'BJ',
          postalCode: (id.postalCode as string) || '',
          phonePrimary: (id.phonePrimary as string) || '',
          phoneSecondary: (id.phoneSecondary as string) || '',
          whatsapp: (id.whatsapp as string) || '',
          email: (id.email as string) || '',
          website: (id.website as string) || '',
          currency: (id.currency as string) || 'XOF',
          timezone: (id.timezone as string) || 'Africa/Porto-Novo',
          logoUrl: (id.logoUrl as string) || '',
        });
      }
      setIdentityVersions(identityHist?.versions || []);
      setFeatures(Array.isArray(featuresData) ? featuresData : []);
      setSecuritySettings(security);
      setSecurityForm(security || {});
      setOrionSettings(orion);
      setOrionForm(orion || {});
      setAtlasSettings(atlas);
      setAtlasForm(atlas || {});
      setOfflineSyncSettings(offline);
      setOfflineForm(offline || {});
      const years = (academicYearsResult?.years ?? []) as any[];
      const activeYear = (academicYearsResult?.activeYear ?? null) as any;
      const yearList = years || [];
      const hasActiveInList = activeYear && yearList.some((y: any) => y.id === activeYear.id);
      setAcademicYears(
        hasActiveInList ? yearList : (activeYear ? [activeYear, ...yearList] : yearList),
      );
      setActiveAcademicYear(activeYear || null);
      const defaultYearId = activeYear?.id ?? yearList[0]?.id ?? null;
      setPeriodYearId(defaultYearId);

      const edu = educationHierarchy as { levels?: any[] } | null | undefined;
      if (edu?.levels) {
        setEducationStructure(edu as any);
      } else {
        setEducationStructure((edu || { levels: [] }) as any);
      }

      setBilingualBillingImpact(bilingualExtras?.impact ?? null);
      setBilingualMigrationNeeded(
        bilingualExtras?.migrationNeeded !== undefined && bilingualExtras?.migrationNeeded !== null
          ? bilingualExtras.migrationNeeded
          : null,
      );

      setPedagogicalStructure(structure);
      setStructureForm(structure || {});
      setBilingualSettings(bilingual);
      setBilingualForm(bilingual || {});
      setCommunicationSettings(communication);
      setCommunicationForm(communication || {});
      const finalRoles = Array.isArray(rolesData) ? rolesData : [];
      const finalPermissions = Array.isArray(permissionsData) ? permissionsData : [];
      const needsBootstrap = finalRoles.length === 0 || finalPermissions.length === 0;
      const finalUsers = Array.isArray(usersData) ? usersData : [];

      setRoles(finalRoles);
      setPermissions(finalPermissions);
      setUsersWithRoles(finalUsers);
      setBillingSettings(billing);
      setBillingForm(billing || {});
      setAvailablePlans((Array.isArray(plans) ? plans : plans ?? []) as any[]);
      setInvoices((Array.isArray(invoicesData) ? invoicesData : invoicesData ?? []) as any[]);

      if (needsBootstrap) {
        void (async () => {
          try {
            await settingsService.ensureRbacInitialized();
            const [rolesAfter, permsAfter, usersAfter] = await Promise.all([
              settingsService.getRoles(effectiveTenantId ?? undefined).catch(() => []),
              settingsService.getPermissions().catch(() => []),
              effectiveTenantId
                ? settingsService.getUsersWithRoles(effectiveTenantId).catch(() => [])
                : Promise.resolve(finalUsers),
            ]);
            const r = Array.isArray(rolesAfter) ? rolesAfter : [];
            const p = Array.isArray(permsAfter) ? permsAfter : [];
            const u = Array.isArray(usersAfter) ? usersAfter : finalUsers;
            setRoles(r);
            setPermissions(p);
            setUsersWithRoles(u);
            if (r.length > 0 || p.length > 0) {
              showToast('success', 'Rôles et permissions initialisés et enregistrés en BDD');
            }
          } catch (e: unknown) {
            const msg =
              e instanceof Error ? e.message : "Impossible d'initialiser les rôles (vérifiez l'API)";
            showToast('error', msg);
          }
        })();
      }
    },
    [effectiveTenantId, showToast],
  );

  useEffect(() => {
    setPageReady(false);
    shouldApplyBootstrapRef.current = true;
  }, [effectiveTenantId]);

  const settingsErrorToastShownRef = useRef(false);
  useEffect(() => {
    if (!bootstrapQueryFailed) {
      settingsErrorToastShownRef.current = false;
      return;
    }
    if (settingsErrorToastShownRef.current) return;
    settingsErrorToastShownRef.current = true;
    console.error('Error loading settings:', bootstrapQueryError);
    showToast('error', 'Erreur lors du chargement des paramètres');
    setPageReady(true);
  }, [bootstrapQueryFailed, bootstrapQueryError, showToast]);

  useEffect(() => {
    if (!bootstrapData) return;
    if (!shouldApplyBootstrapRef.current) return;
    shouldApplyBootstrapRef.current = false;
    hydrateAcademicYearsFromBootstrap(queryClient, effectiveTenantId, bootstrapData);
    applyBootstrapPayload(bootstrapData);
    setPageReady(true);
  }, [bootstrapData, effectiveTenantId, queryClient, applyBootstrapPayload]);

  const loading = !pageReady;

  /** Périodes : rechargées dès que l’année sélectionnée change (préchargées au montage via le bootstrap). */
  useEffect(() => {
    if (!periodYearId || !effectiveTenantId) {
      if (!periodYearId) setAcademicPeriods([]);
      return;
    }
    let cancelled = false;
    (async () => {
      try {
        const list = await settingsService.getAcademicYearPeriods(periodYearId, effectiveTenantId);
        if (!cancelled) setAcademicPeriods(Array.isArray(list) ? list : []);
      } catch (_) {
        if (!cancelled) setAcademicPeriods([]);
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [periodYearId, effectiveTenantId]);

  /** Classes physiques : préchargées au montage ; rechargement si année structure ou année active change. */
  useEffect(() => {
    const yearId = structureYearId || activeAcademicYear?.id;
    if (!yearId || !effectiveTenantId) {
      if (!structureYearId && !activeAcademicYear?.id) setEducationClassrooms([]);
      return;
    }
    let cancelled = false;
    (async () => {
      try {
        const list = await settingsService.getEducationClassrooms(yearId, effectiveTenantId);
        if (!cancelled) setEducationClassrooms(Array.isArray(list) ? list : []);
      } catch (_) {
        if (!cancelled) setEducationClassrooms([]);
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [structureYearId, activeAcademicYear?.id, effectiveTenantId]);

  // Charger la liste des établissements pour le PO (onglet Année scolaire)
  useEffect(() => {
    if (!isPlatformOwner || activeTab !== 'academic-year') return;
    let cancelled = false;
    setLoadingTenantsPO(true);
    (async () => {
      try {
        const token = typeof window !== 'undefined' ? localStorage.getItem('accessToken') : null;
        if (!token) return;
        const res = await fetch('/api/auth/available-tenants', {
          headers: { Authorization: `Bearer ${token}` },
        });
        if (cancelled || !res.ok) return;
        const data = await res.json();
        if (cancelled) return;
        setAvailableTenantsForPO(
          Array.isArray(data) ? data.map((t: any) => ({ tenantId: t.tenantId || t.id, name: t.name || t.tenantName })) : []
        );
      } catch (_) {}
      finally {
        if (!cancelled) setLoadingTenantsPO(false);
      }
    })();
    return () => { cancelled = true; };
  }, [isPlatformOwner, activeTab]);

  useEffect(() => {
    // ⭐ 2026-11-27 — l'appel mort à GET /api/sync/devices (404 côté API —
    //    SyncController n'a jamais exposé d'endpoint devices) est SUPPRIMÉ.
    //    Les données réelles viennent du sous-onglet « Appareils connectés »
    //    ci-dessous (GET /api/auth/devices/connected — route BFF enfin créée).
    if (activeTab !== 'appareils') return;
  }, [activeTab]);

  // ⭐ Lazy-load des appareils connectés récents quand l'utilisateur ouvre
  // le sous-onglet "Appareils connectés" (filtre par période).
  useEffect(() => {
    if (activeTab !== 'appareils' || devicesSubTab !== 'connected') return;
    let cancelled = false;
    setDevicesLoading(true);
    settingsService.getConnectedDevices({ period: devicesPeriod, tenantId: effectiveTenantId })
      .then((data) => {
        if (!cancelled) {
          const devices = data?.devices ?? (Array.isArray(data) ? data : []);
          setDevicesList(devices);
        }
      })
      .catch(() => { if (!cancelled) setDevicesList([]); })
      .finally(() => { if (!cancelled) setDevicesLoading(false); });
    return () => { cancelled = true; };
  }, [activeTab, devicesSubTab, devicesPeriod, effectiveTenantId]);

  // ⭐ Lazy-load de l'historique de connexion quand l'utilisateur ouvre
  // le sous-onglet "Historique".
  useEffect(() => {
    if (activeTab !== 'appareils' || devicesSubTab !== 'history') return;
    let cancelled = false;
    setLoginHistoryLoading(true);
    settingsService.getLoginHistory({
      page: loginHistoryPage,
      limit: 50,
      tenantId: effectiveTenantId,
      action: loginHistoryFilter.action,
      status: loginHistoryFilter.status,
    })
      .then((data) => {
        if (!cancelled) {
          setLoginHistory(data?.logs ?? []);
          setLoginHistoryTotal(data?.pagination?.total ?? 0);
          setLoginHistoryTotalPages(data?.pagination?.totalPages ?? 1);
        }
      })
      .catch(() => {
        if (!cancelled) {
          setLoginHistory([]);
          setLoginHistoryTotal(0);
          setLoginHistoryTotalPages(1);
        }
      })
      .finally(() => { if (!cancelled) setLoginHistoryLoading(false); });
    return () => { cancelled = true; };
  }, [activeTab, devicesSubTab, loginHistoryPage, loginHistoryFilter, effectiveTenantId]);

  // ⭐ Lazy-load billing data when user opens Facturation tab — ensures fresh
  // data after tenant changes or after subscription updates.
  useEffect(() => {
    if (activeTab !== 'billing') return;
    let cancelled = false;
    setBillingLoading(true);
    const tid = effectiveTenantId ?? undefined;
    Promise.all([
      settingsService.getBillingSettings(tid).catch(() => null),
      settingsService.getAvailablePlans().catch(() => []),
      settingsService.getBillingInvoices({ limit: 20 }, tid).catch(() => []),
    ])
      .then(([billing, plans, invoicesData]) => {
        if (cancelled) return;
        setBillingSettings(billing);
        setBillingForm(billing || {});
        setAvailablePlans((Array.isArray(plans) ? plans : []) as any[]);
        setInvoices((Array.isArray(invoicesData) ? invoicesData : []) as any[]);
      })
      .finally(() => { if (!cancelled) setBillingLoading(false); });
    return () => { cancelled = true; };
  }, [activeTab, effectiveTenantId]);

  const handleSaveIdentity = async () => {
    if (!changeReason.trim()) {
      showToast('error', 'Veuillez indiquer la raison de la modification');
      return;
    }
    try {
      setSaving(true);
      // Mapper devise vers slogan pour l'API ; cachets/signatures sont gérés dans l'onglet Cachets (par niveau)
      const { devise, stampUrl: _s, directorSignatureUrl: _d, ...rest } = identityForm;
      const newVersion = await settingsService.createIdentityVersion(
        { ...rest, slogan: devise, changeReason: changeReason.trim() },
        effectiveTenantId ?? undefined
      );
      showToast('success', `Nouvelle version ${newVersion.version} créée`);
      setIdentityProfile(newVersion);
      setChangeReason('');
      notifySchoolIdentityUpdated();
      // Recharger l'historique
      const histData = await settingsService.getIdentityHistory({ limit: 20 }, effectiveTenantId ?? undefined);
      setIdentityVersions(histData?.versions || []);
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de l\'enregistrement');
    } finally {
      setSaving(false);
    }
  };

  const handleRestoreVersion = async (versionId: string, versionNum: number) => {
    const ok = await confirmDialog.info(`Une nouvelle version sera créée à partir de la version ${versionNum}. Voulez-vous continuer ?`, `Restaurer la version ${versionNum}`);
    if (!ok) return;
    try {
      setSaving(true);
      const restored = await settingsService.activateIdentityVersion(versionId, `Restauration de la version ${versionNum}`, effectiveTenantId ?? undefined);
      showToast('success', `Version ${restored.version} restaurée`);
      setIdentityProfile(restored);
      notifySchoolIdentityUpdated();
      // Mettre à jour le formulaire
      setIdentityForm({
        schoolName: restored.schoolName || '',
        schoolAcronym: restored.schoolAcronym || '',
        schoolType: restored.schoolType || 'PRIVEE',
        authorizationNumber: restored.authorizationNumber || '',
        foundationDate: restored.foundationDate?.split('T')[0] || '',
        devise: restored.slogan || '',
        address: restored.address || '',
        city: restored.city || '',
        department: restored.department || '',
        country: restored.country || 'BJ',
        phonePrimary: restored.phonePrimary || '',
        phoneSecondary: restored.phoneSecondary || '',
        whatsapp: restored.whatsapp || '',
        email: restored.email || '',
        website: restored.website || '',
        currency: restored.currency || 'XOF',
        timezone: restored.timezone || 'Africa/Porto-Novo',
        logoUrl: restored.logoUrl || '',
      });
      // Recharger l'historique
      const histData = await settingsService.getIdentityHistory({ limit: 20 }, effectiveTenantId ?? undefined);
      setIdentityVersions(histData?.versions || []);
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de la restauration');
    } finally {
      setSaving(false);
    }
  };

  // ============================================================================
  // ⭐ IDENTITÉ DU NIVEAU SECONDAIRE (écoles combinées — secondaire ≠ maternelle/primaire)
  //    Override séparé : ces données ne remplacent celles de l'établissement
  //    QUE sur les documents du secondaire. Sauvegarde indépendante de
  //    l'identité versionnée (createIdentityVersion) — pas de version, pas de
  //    dispatch SCHOOL_IDENTITY_UPDATED_EVENT.
  // ============================================================================

  const SECONDARY_IDENTITY_EMPTY_FORM = {
    schoolName: '',
    schoolAcronym: '',
    slogan: '',
    phonePrimary: '',
    phoneSecondary: '',
    whatsapp: '',
    email: '',
    website: '',
    address: '',
    city: '',
    department: '',
    postalCode: '',
    country: '',
  };

  const loadSecondaryIdentity = useCallback(async () => {
    try {
      const data = await settingsService.getSecondaryIdentity(effectiveTenantId ?? undefined);
      const profile = data?.configured ? data?.profile : null;
      setSecondaryConfigured(!!data?.configured);
      setSecondaryIdentityForm({
        schoolName: profile?.schoolName || '',
        schoolAcronym: profile?.schoolAcronym || '',
        slogan: profile?.slogan || '',
        phonePrimary: profile?.phonePrimary || '',
        phoneSecondary: profile?.phoneSecondary || '',
        whatsapp: profile?.whatsapp || '',
        email: profile?.email || '',
        website: profile?.website || '',
        address: profile?.address || '',
        city: profile?.city || '',
        department: profile?.department || '',
        postalCode: profile?.postalCode || '',
        country: profile?.country || '',
      });
      setSecondaryLogoUrl(profile?.logoUrl || '');
    } catch (err) {
      console.error('Failed to load secondary identity:', err);
      setSecondaryConfigured(false);
    }
  }, [effectiveTenantId]);

  // Lazy-load quand l'onglet Identité est ouvert (données toujours à jour,
  // même après activation du secondaire ou changement de tenant).
  useEffect(() => {
    if (activeTab !== 'identity') return;
    loadSecondaryIdentity();
  }, [activeTab, loadSecondaryIdentity]);

  // Mise en évidence à l'arrivée : scroll + ring bleu 2 s, puis retour à la normale.
  useEffect(() => {
    if (!focusSecondaryIdentity || activeTab !== 'identity') return;
    secondarySectionRef.current?.scrollIntoView({ behavior: 'smooth', block: 'start' });
    setSecondaryHighlight(true);
    setFocusSecondaryIdentity(false);
    window.setTimeout(() => setSecondaryHighlight(false), 2000);
  }, [focusSecondaryIdentity, activeTab]);

  const handleSaveSecondaryIdentity = async () => {
    const schoolName = (secondaryIdentityForm.schoolName || '').trim();
    if (!schoolName) {
      showToast('error', "Le nom de l'établissement du secondaire est requis.");
      return;
    }
    try {
      setSecondarySaving(true);
      const trimField = (v: unknown) => (typeof v === 'string' ? v.trim() : '');
      await settingsService.saveSecondaryIdentity(
        {
          schoolName,
          schoolAcronym: trimField(secondaryIdentityForm.schoolAcronym),
          slogan: trimField(secondaryIdentityForm.slogan),
          phonePrimary: trimField(secondaryIdentityForm.phonePrimary),
          phoneSecondary: trimField(secondaryIdentityForm.phoneSecondary),
          whatsapp: trimField(secondaryIdentityForm.whatsapp),
          email: trimField(secondaryIdentityForm.email),
          website: trimField(secondaryIdentityForm.website),
          address: trimField(secondaryIdentityForm.address),
          city: trimField(secondaryIdentityForm.city),
          department: trimField(secondaryIdentityForm.department),
          postalCode: trimField(secondaryIdentityForm.postalCode),
          country: trimField(secondaryIdentityForm.country),
          logoUrl: secondaryLogoUrl || '',
          changeReason: "Configuration de l'identité du niveau secondaire",
        },
        effectiveTenantId ?? undefined
      );
      showToast('success', 'Identité du niveau secondaire enregistrée.');
      await loadSecondaryIdentity();
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de l\'enregistrement');
    } finally {
      setSecondarySaving(false);
    }
  };

  const handleDeleteSecondaryIdentity = async () => {
    const ok = await confirmDialog.danger(
      "L'identité propre au niveau secondaire sera supprimée : le secondaire reprendra le nom, les contacts et le logo de l'établissement (maternelle/primaire) sur tous ses documents.",
      "Réutiliser l'identité maternelle/primaire"
    );
    if (!ok) return;
    try {
      setSecondarySaving(true);
      await settingsService.deleteSecondaryIdentity(
        "Retour à l'identité unique",
        effectiveTenantId ?? undefined
      );
      showToast('success', 'Identité secondaire supprimée — le secondaire partage désormais l\'identité de l\'établissement.');
      setSecondaryIdentityForm({ ...SECONDARY_IDENTITY_EMPTY_FORM });
      setSecondaryLogoUrl('');
      await loadSecondaryIdentity();
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de la suppression');
    } finally {
      setSecondarySaving(false);
    }
  };

  const reloadAcademicYears = async () => {
    if (!effectiveTenantId) {
      setAcademicYears([]);
      setActiveAcademicYear(null);
      return;
    }
    try {
      const [years, active] = await Promise.all([
        settingsService.getAcademicYears(effectiveTenantId),
        settingsService.getActiveAcademicYear(effectiveTenantId),
      ]);
      setAcademicYears(years || []);
      setActiveAcademicYear(active || null);
      queryClient.setQueryData(
        academicYearsKeys.snapshot(effectiveTenantId ?? 'no-tenant'),
        buildAcademicYearsSnapshot(years, active),
      );
      queryClient.setQueryData<SettingsBootstrapPayload>(
        settingsKeys.bootstrap(effectiveTenantId),
        (prev) => {
          if (!prev) return prev;
          return {
            ...prev,
            academicYearsResult: {
              years: years ?? [],
              activeYear: active ?? null,
            },
          };
        },
      );
    } catch (_) {}
  };

  const handleGenerateNextAcademicYear = async () => {
    setAcademicYearAction('generate');
    setAcademicYearTargetId(null);
  };

  const handleConfirmAcademicYearAction = async () => {
    if (!academicYearAction) return;
    try {
      setAcademicYearBusy(true);
      if (academicYearAction === 'generate') {
        const created = await settingsService.generateNextAcademicYear(effectiveTenantId);
        showToast('success', `Année ${created.name} créée. Vous pouvez l'activer quand vous le souhaitez.`);
      } else if (academicYearAction === 'activate' && academicYearTargetId) {
        await settingsService.activateAcademicYear(academicYearTargetId, effectiveTenantId);
        showToast('success', 'Année scolaire activée. Toutes les données seront désormais rattachées à cette année.');
      } else if (academicYearAction === 'close' && academicYearTargetId) {
        await settingsService.closeAcademicYear(academicYearTargetId, effectiveTenantId);
        showToast('success', 'Année clôturée. Elle est désormais en lecture seule.');
      }
      setAcademicYearAction(null);
      setAcademicYearTargetId(null);
      await reloadAcademicYears();
    } catch (error: any) {
      showToast('error', error.message || 'Erreur');
    } finally {
      setAcademicYearBusy(false);
    }
  };

  const handleCancelAcademicYearAction = () => {
    setAcademicYearAction(null);
    setAcademicYearTargetId(null);
  };

  const handleStartEditAcademicYearDates = (year: { id: string; preEntryDate?: Date | string | null; officialStartDate?: Date | string | null; startDate?: Date | string; endDate?: Date | string | null }) => {
    setEditingYearId(year.id);
    setEditingYearForm({
      preEntryDate: toInputDate(year.preEntryDate),
      officialStartDate: toInputDate(year.officialStartDate ?? year.startDate),
      startDate: toInputDate(year.startDate),
      endDate: toInputDate(year.endDate),
    });
  };

  const handleCancelEditAcademicYearDates = () => {
    setEditingYearId(null);
    setEditingYearForm(null);
  };

  const handleSaveAcademicYearDates = async () => {
    if (!editingYearId || !editingYearForm) return;
    try {
      setEditingYearBusy(true);
      await settingsService.updateAcademicYear(editingYearId, {
        preEntryDate: editingYearForm.preEntryDate || undefined,
        officialStartDate: editingYearForm.officialStartDate || undefined,
        startDate: editingYearForm.startDate || undefined,
        endDate: editingYearForm.endDate || undefined,
      }, effectiveTenantId ?? undefined);
      showToast('success', 'Dates mises à jour.');
      setEditingYearId(null);
      setEditingYearForm(null);
      await reloadAcademicYears();
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de l\'enregistrement');
    } finally {
      setEditingYearBusy(false);
    }
  };

  const reloadPeriods = useCallback(async () => {
    if (!periodYearId || !effectiveTenantId) return;
    try {
      const list = await settingsService.getAcademicYearPeriods(periodYearId, effectiveTenantId);
      setAcademicPeriods(Array.isArray(list) ? list : []);
    } catch (_) {
      setAcademicPeriods([]);
    }
  }, [periodYearId, effectiveTenantId]);

  const handleCreatePeriod = async () => {
    if (!periodYearId || !newPeriodForm.name.trim() || !newPeriodForm.startDate || !newPeriodForm.endDate) {
      showToast('error', 'Nom et dates début/fin requis.');
      return;
    }
    try {
      setPeriodBusy(true);
      await settingsService.createAcademicPeriod(
        periodYearId,
        {
          name: newPeriodForm.name.trim(),
          type: newPeriodForm.type,
          periodOrder: newPeriodForm.periodOrder,
          startDate: newPeriodForm.startDate,
          endDate: newPeriodForm.endDate,
        },
        effectiveTenantId ?? undefined
      );
      showToast('success', 'Période créée.');
      setShowNewPeriodForm(false);
      setNewPeriodForm({ name: '', type: 'TRIMESTER', periodOrder: academicPeriods.length + 1, startDate: '', endDate: '' });
      await reloadPeriods();
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de la création');
    } finally {
      setPeriodBusy(false);
    }
  };

  const handleActivatePeriod = async (id: string) => {
    try {
      setPeriodBusy(true);
      await settingsService.activateAcademicPeriod(id, effectiveTenantId ?? undefined);
      showToast('success', 'Période activée.');
      await reloadPeriods();
    } catch (error: any) {
      showToast('error', error.message || 'Erreur');
    } finally {
      setPeriodBusy(false);
    }
  };

  const handleClosePeriod = async (id: string) => {
    try {
      setPeriodBusy(true);
      await settingsService.closeAcademicPeriod(id, effectiveTenantId ?? undefined);
      showToast('success', 'Période clôturée. Les notes et absences ne pourront plus être modifiées.');
      await reloadPeriods();
    } catch (error: any) {
      showToast('error', error.message || 'Erreur');
    } finally {
      setPeriodBusy(false);
    }
  };

  const handleStartEditPeriod = (p: settingsService.AcademicPeriod) => {
    setEditingPeriodId(p.id);
    setEditingPeriodForm({
      name: p.name,
      type: p.type,
      periodOrder: p.periodOrder,
      startDate: toInputDate(p.startDate) || (typeof p.startDate === 'string' ? p.startDate.slice(0, 10) : ''),
      endDate: toInputDate(p.endDate) || (typeof p.endDate === 'string' ? p.endDate.slice(0, 10) : ''),
    });
  };

  const handleCancelEditPeriod = () => {
    setEditingPeriodId(null);
    setEditingPeriodForm(null);
  };

  const handleCreateDefaultPeriods = async () => {
    if (!periodYearId) return;
    try {
      setPeriodBusy(true);
      await settingsService.createDefaultAcademicPeriods(periodYearId, effectiveTenantId ?? undefined);
      showToast('success', 'Les 3 trimestres ont été créés. Vous pouvez les modifier ou en ajouter d\'autres.');
      await reloadPeriods();
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de la création');
    } finally {
      setPeriodBusy(false);
    }
  };

  const handleSavePeriodEdit = async () => {
    if (!editingPeriodId || !editingPeriodForm) return;
    if (!editingPeriodForm.name.trim() || !editingPeriodForm.startDate || !editingPeriodForm.endDate) {
      showToast('error', 'Nom et dates début/fin requis.');
      return;
    }
    try {
      setPeriodBusy(true);
      await settingsService.updateAcademicPeriod(
        editingPeriodId,
        {
          name: editingPeriodForm.name.trim(),
          type: editingPeriodForm.type,
          periodOrder: editingPeriodForm.periodOrder,
          startDate: editingPeriodForm.startDate,
          endDate: editingPeriodForm.endDate,
        },
        effectiveTenantId ?? undefined
      );
      showToast('success', 'Période mise à jour.');
      setEditingPeriodId(null);
      setEditingPeriodForm(null);
      await reloadPeriods();
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de l\'enregistrement');
    } finally {
      setPeriodBusy(false);
    }
  };

  const handleSaveSecurity = async () => {
    try {
      setSaving(true);
      const tid = effectiveTenantId ?? undefined;
      await settingsService.updateSecuritySettings(securityForm, tid);
      showToast('success', 'Paramètres de sécurité enregistrés');
      const updated = await settingsService.getSecuritySettings(tid);
      setSecuritySettings(updated);
      setSecurityForm(updated || {});
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de l\'enregistrement');
    } finally {
      setSaving(false);
    }
  };

  const handleSaveOrion = async () => {
    try {
      setSaving(true);
      const tid = effectiveTenantId ?? undefined;
      await settingsService.updateOrionSettings(orionForm, tid);
      showToast('success', 'Paramètres ORION enregistrés');
      const updated = await settingsService.getOrionSettings(tid);
      setOrionSettings(updated);
      setOrionForm(updated || {});
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de l\'enregistrement');
    } finally {
      setSaving(false);
    }
  };

  const handleSaveAtlas = async () => {
    try {
      setSaving(true);
      const tid = effectiveTenantId ?? undefined;
      await settingsService.updateAtlasSettings(atlasForm, tid);
      showToast('success', 'Paramètres ATLAS enregistrés');
      const updated = await settingsService.getAtlasSettings(tid);
      setAtlasSettings(updated);
      setAtlasForm(updated || {});
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de l\'enregistrement');
    } finally {
      setSaving(false);
    }
  };

  const handleSaveOffline = async () => {
    try {
      setSaving(true);
      const tid = effectiveTenantId ?? undefined;
      await settingsService.updateOfflineSyncSettings(offlineForm, tid);
      showToast('success', 'Paramètres offline enregistrés');
      const updated = await settingsService.getOfflineSyncSettings(tid);
      setOfflineSyncSettings(updated);
      setOfflineForm(updated || {});
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de l\'enregistrement');
    } finally {
      setSaving(false);
    }
  };

  const handleSaveStructure = async () => {
    try {
      setSaving(true);
      await settingsService.updatePedagogicalStructure(structureForm, effectiveTenantId ?? undefined);
      showToast('success', 'Structure pédagogique enregistrée');
      const updated = await settingsService.getPedagogicalStructure(effectiveTenantId ?? undefined);
      setPedagogicalStructure(updated);
      setStructureForm(updated || {});
      notifySchoolLevelsUpdated();
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de l\'enregistrement');
    } finally {
      setSaving(false);
    }
  };

  const handleInitializeEducationStructure = async () => {
    try {
      setStructureBusy(true);
      const res = await settingsService.initializeEducationStructure(effectiveTenantId ?? undefined);
      setEducationStructure(res || { levels: res?.levels ?? [] });
      showToast('success', 'Structure pédagogique initialisée (niveaux, cycles, classes pédagogiques).');
      notifySchoolLevelsUpdated();
    } catch (error: any) {
      showToast('error', error.message || 'Erreur');
    } finally {
      setStructureBusy(false);
    }
  };

  const handleSetEducationLevelEnabled = async (levelId: string, isEnabled: boolean, levelName?: string) => {
    try {
      setStructureBusy(true);
      await settingsService.setEducationLevelEnabled(levelId, isEnabled, effectiveTenantId ?? undefined);
      const res = await settingsService.getEducationStructure(effectiveTenantId ?? undefined);
      if (res?.levels) setEducationStructure(res);
      showToast('success', isEnabled ? 'Niveau activé' : 'Niveau désactivé');
      notifySchoolLevelsUpdated();
      // ⭐ Écoles combinées : après l'activation du SECONDAIRE, si aucune
      //    identité secondaire n'est configurée, demander si le secondaire
      //    porte un nom différent du maternelle/primaire (modal → onglet Identité).
      if (isEnabled && (levelName === 'SECONDAIRE' || levelName === 'SECONDARY')) {
        try {
          const secondary = await settingsService.getSecondaryIdentity(effectiveTenantId ?? undefined);
          if (!secondary?.configured) setSecondaryNameModalOpen(true);
        } catch {
          // non bloquant : la section reste configurable depuis l'onglet Identité
        }
      }
    } catch (error: any) {
      showToast('error', error.message || 'Erreur');
    } finally {
      setStructureBusy(false);
    }
  };

  /**
   * ⭐ Active/désactive individuellement une classe pédagogique (EducationGrade).
   *    Permet à l'école de n'activer que les classes réellement disponibles
   *    au niveau Secondaire (ex: 6e+5e mais pas 2nde si pas de 2nd cycle).
   */
  const handleSetEducationGradeEnabled = async (gradeId: string, isEnabled: boolean) => {
    try {
      setStructureBusy(true);
      await settingsService.setEducationGradeEnabled(gradeId, isEnabled, effectiveTenantId ?? undefined);
      const res = await settingsService.getEducationStructure(effectiveTenantId ?? undefined);
      if (res?.levels) setEducationStructure(res);
      showToast('success', isEnabled ? 'Classe activée' : 'Classe désactivée');
      notifySchoolLevelsUpdated();
    } catch (error: any) {
      showToast('error', error.message || 'Erreur');
    } finally {
      setStructureBusy(false);
    }
  };

  // ── Séries du 2nd cycle secondaire (CRUD) ──
  // Charger la liste des séries depuis le backend
  const loadEducationSeries = useCallback(async () => {
    try {
      const data = await settingsService.listEducationSeries(effectiveTenantId ?? undefined);
      setEducationSeriesList(Array.isArray(data) ? data : []);
    } catch (err) {
      console.error('Failed to load education series:', err);
      setEducationSeriesList([]);
    }
  }, [effectiveTenantId]);

  useEffect(() => {
    loadEducationSeries();
  }, [loadEducationSeries]);

  // Ajouter une nouvelle série + auto-crée les 3 grades (2nde X, 1ère X, Terminale X)
  const handleCreateSeries = async () => {
    const code = (newSeriesCode || '').trim().toUpperCase();
    if (!code) {
      showToast('error', 'Le code de la série est requis (ex. G1, F2).');
      return;
    }
    try {
      setSeriesBusy(true);
      await settingsService.createEducationSeries(
        { code, name: newSeriesName.trim() || undefined },
        effectiveTenantId ?? undefined,
      );
      // Recharger la liste des séries + la structure (nouveaux grades)
      await loadEducationSeries();
      const res = await settingsService.getEducationStructure(effectiveTenantId ?? undefined);
      if (res?.levels) setEducationStructure(res);
      setNewSeriesCode('');
      setNewSeriesName('');
      showToast('success', `Série ${code} créée. Les 3 grades (2nde ${code}, 1ère ${code}, Terminale ${code}) ont été générés automatiquement.`);
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de la création de la série');
    } finally {
      setSeriesBusy(false);
    }
  };

  // Supprimer une série + ses 3 grades (si aucune classe physique n'y est liée)
  const handleDeleteSeries = async (seriesId: string, seriesCode: string) => {
    if (!window.confirm(`Supprimer la série "${seriesCode}" ? Les 3 grades (2nde ${seriesCode}, 1ère ${seriesCode}, Terminale ${seriesCode}) seront supprimés. Action irréversible.`)) return;
    try {
      setSeriesBusy(true);
      setStructureError(null);
      await settingsService.deleteEducationSeries(seriesId, effectiveTenantId ?? undefined);
      await loadEducationSeries();
      const res = await settingsService.getEducationStructure(effectiveTenantId ?? undefined);
      if (res?.levels) setEducationStructure(res);
      showToast('success', `Série ${seriesCode} supprimée.`);
    } catch (error: any) {
      const msg = error.message || 'Erreur lors de la suppression de la série';
      showToast('error', msg);
      // ⭐ Bandeau persistant : le refus (classes liées…) reste visible jusqu'à fermeture manuelle
      setStructureError(`Suppression de la série « ${seriesCode} » refusée : ${msg}`);
    } finally {
      setSeriesBusy(false);
    }
  };

  const structureYearIdOrActive = structureYearId || activeAcademicYear?.id;
  const handleCreateEducationClassroom = async () => {
    if (!newClassroomGradeId || !structureYearIdOrActive) {
      showToast('error', 'Sélectionnez une classe pédagogique et une année.');
      return;
    }
    const name = (newClassroomName || '').trim();
    if (!name) {
      showToast('error', 'Nom de la classe officielle requis (ex. CE1).');
      return;
    }
    try {
      setStructureBusy(true);
      await settingsService.createEducationClassroom(
        {
          academicYearId: structureYearIdOrActive,
          gradeId: newClassroomGradeId,
          name,
          capacity: newClassroomCapacity === '' ? undefined : Number(newClassroomCapacity),
        },
        effectiveTenantId ?? undefined
      );
      setNewClassroomGradeId(null);
      setNewClassroomName('');
      setNewClassroomCapacity('');
      const list = await settingsService.getEducationClassrooms(structureYearIdOrActive, effectiveTenantId ?? undefined);
      setEducationClassrooms(Array.isArray(list) ? list : []);
      showToast('success', 'Classe officielle créée.');
    } catch (error: any) {
      showToast('error', error.message || 'Erreur');
    } finally {
      setStructureBusy(false);
    }
  };

  /**
   * Création groupée de classes officielles : pour chaque grade sélectionné,
   * crée un Classroom avec name = grade.name (le nom du grade suffit, pas
   * besoin de suffixe A/B — les suffixes sont pour les sections physiques).
   * Les grades déjà créés (présents dans educationClassrooms) sont ignorés
   * automatiquement côté backend (POST /education/classrooms est idempotent
   * sur la combinaison année + grade).
   */
  const handleBulkCreateOfficialClasses = async () => {
    if (!structureYearIdOrActive) {
      showToast('error', 'Sélectionnez une année scolaire.');
      return;
    }
    if (selectedGradeIds.size === 0) {
      showToast('error', 'Sélectionnez au moins une classe officielle à créer.');
      return;
    }
    try {
      setStructureBusy(true);
      let created = 0;
      let skipped = 0;
      const toCreate = allGradesFromStructure.filter((g) => selectedGradeIds.has(g.id));
      for (const grade of toCreate) {
        try {
          await settingsService.createEducationClassroom(
            {
              academicYearId: structureYearIdOrActive,
              gradeId: grade.id,
              name: grade.name,
            },
            effectiveTenantId ?? undefined
          );
          created++;
        } catch (err: any) {
          // Si la classe existe déjà (conflit unique), on compte comme skip
          const msg = String(err?.message || '');
          if (msg.includes('existe') || msg.includes('conflit') || msg.includes('unique') || msg.includes('Conflict') || msg.includes('duplicate')) {
            skipped++;
          } else {
            console.warn(`Failed to create classroom for ${grade.name}:`, msg);
            skipped++;
          }
        }
      }
      const list = await settingsService.getEducationClassrooms(structureYearIdOrActive, effectiveTenantId ?? undefined);
      setEducationClassrooms(Array.isArray(list) ? list : []);
      setSelectedGradeIds(new Set());
      setShowBulkOfficialClasses(false);
      showToast(
        'success',
        `${created} classe(s) officielle(s) créée(s)${skipped > 0 ? `, ${skipped} ignorée(s) (déjà existantes)` : ''}.`
      );
    } catch (error: any) {
      showToast('error', error.message || 'Erreur');
    } finally {
      setStructureBusy(false);
    }
  };

  const toggleGradeSelection = (gradeId: string) => {
    setSelectedGradeIds((prev) => {
      const next = new Set(prev);
      if (next.has(gradeId)) next.delete(gradeId);
      else next.add(gradeId);
      return next;
    });
  };

  const toggleAllGradesInGroup = (group: { label: string; grades: Array<{ id: string; name: string }> }) => {
    setSelectedGradeIds((prev) => {
      const next = new Set(prev);
      const allSelected = group.grades.every((g) => next.has(g.id));
      if (allSelected) {
        // Tout est sélectionné → désélectionner tout ce groupe
        group.grades.forEach((g) => next.delete(g.id));
      } else {
        // Sinon → sélectionner tout ce groupe
        group.grades.forEach((g) => next.add(g.id));
      }
      return next;
    });
  };

  const handleArchiveEducationClassroom = async (id: string) => {
    try {
      setStructureBusy(true);
      setStructureError(null);
      await settingsService.archiveEducationClassroom(id, effectiveTenantId ?? undefined);
      if (structureYearIdOrActive) {
        const list = await settingsService.getEducationClassrooms(structureYearIdOrActive, effectiveTenantId ?? undefined);
        setEducationClassrooms(Array.isArray(list) ? list : []);
      }
      showToast('success', 'Classe archivée.');
    } catch (error: any) {
      showToast('error', error.message || 'Erreur');
    } finally {
      setStructureBusy(false);
    }
  };

  /**
   * Suppression définitive d'une classe officielle (Classroom).
   * Affiche un modal de confirmation professionnel expliquant les conséquences
   * et que l'action est irréversible. Le backend refusera si des élèves y sont
   * inscrits ou si des sections physiques y sont liées.
   */
  const handleDeleteEducationClassroom = async (id: string, name: string) => {
    const ok = await confirmDialog.danger(
      `La classe officielle « ${name} » sera définitivement supprimée. Cette action est irréversible.`,
      'Supprimer définitivement la classe officielle',
      'Contrairement à l\'archivage, cette suppression retire définitivement la classe des listes. Si des élèves y sont inscrits ou si des sections physiques y sont liées, la suppression sera refusée — réaffectez/supprimez-les d\'abord. L\'historique pédagogique (matières, bulletins passés) est préservé.',
    );
    if (!ok) return;
    try {
      setStructureBusy(true);
      setStructureError(null);
      await settingsService.deleteEducationClassroom(id, effectiveTenantId ?? undefined);
      if (structureYearIdOrActive) {
        const list = await settingsService.getEducationClassrooms(structureYearIdOrActive, effectiveTenantId ?? undefined);
        setEducationClassrooms(Array.isArray(list) ? list : []);
      }
      showToast('success', `Classe officielle « ${name} » supprimée définitivement.`);
    } catch (error: any) {
      const msg = error.message || 'Erreur lors de la suppression';
      showToast('error', msg);
      // ⭐ Bandeau PERSISTANT : un refus métier (« N élèves inscrits —
      //    réaffectez d'abord ») ne doit pas disparaître en 4 s. L'école
      //    voyait « rien ne se passe » et jugeait la suppression cassée.
      setStructureError(`Suppression de la classe officielle « ${name} » refusée : ${msg}`);
    } finally {
      setStructureBusy(false);
    }
  };

  const handleDuplicateEducationClassrooms = async () => {
    if (!structureYearIdOrActive || !academicYears.length) {
      showToast('error', 'Sélectionnez une année source.');
      return;
    }
    // Année suivante = ordre chronologique (tri par startDate)
    const sorted = [...academicYears].sort(
      (a: any, b: any) => new Date(a.startDate).getTime() - new Date(b.startDate).getTime()
    );
    const idx = sorted.findIndex((y: any) => y.id === structureYearIdOrActive);
    const nextYear = idx >= 0 && idx < sorted.length - 1 ? sorted[idx + 1] : null;
    if (!nextYear) {
      showToast('error', 'Aucune année scolaire suivante. Créez la prochaine année (ex. 2026-2027) pour dupliquer vers.');
      return;
    }
    try {
      setStructureBusy(true);
      const res = await settingsService.duplicateEducationClassrooms(
        structureYearIdOrActive,
        nextYear.id,
        effectiveTenantId ?? undefined
      );
      showToast('success', `${res?.duplicated ?? 0} classe(s) dupliquée(s) vers ${nextYear.name}.`);
      setStructureYearId(nextYear.id);
      const list = await settingsService.getEducationClassrooms(nextYear.id, effectiveTenantId ?? undefined);
      setEducationClassrooms(Array.isArray(list) ? list : []);
    } catch (error: any) {
      showToast('error', error.message || 'Erreur');
    } finally {
      setStructureBusy(false);
    }
  };

  const handleUpdateEducationClassroom = async () => {
    if (!editingClassroomId || !structureYearIdOrActive) return;
    const name = (editingClassroomName || '').trim();
    if (!name) {
      showToast('error', 'Nom de la classe requis.');
      return;
    }
    const editingRow = educationClassrooms.find((x: any) => x.id === editingClassroomId);
    const isSecondCycle = editingRow?.grade?.level?.name === 'SECONDAIRE' && editingRow?.grade?.cycle?.name === '2nd cycle';
    let gradeId: string | undefined;
    if (isSecondCycle && editingClassroomSeriesCode && allGradesFromStructure.length) {
      const baseRaw = (editingRow?.grade?.name ?? '').split(' ')[0] ?? '';
      const base = baseRaw === 'Tle' ? 'Terminale' : baseRaw;
      const newGrade = allGradesFromStructure.find(
        (g: any) => g?.level?.name === 'SECONDAIRE' && g?.cycle?.name === '2nd cycle' && g.series?.code === editingClassroomSeriesCode && (g.name.startsWith(base) || g.name.startsWith(baseRaw))
      );
      if (newGrade && newGrade.id !== editingRow?.grade?.id) gradeId = newGrade.id;
    }
    try {
      setStructureBusy(true);
      await settingsService.updateEducationClassroom(
        editingClassroomId,
        {
          name,
          capacity: editingClassroomCapacity === '' ? undefined : Number(editingClassroomCapacity),
          ...(gradeId && { gradeId }),
        },
        effectiveTenantId ?? undefined
      );
      setEditingClassroomId(null);
      setEditingClassroomName('');
      setEditingClassroomCapacity('');
      setEditingClassroomSeriesCode('');
      const list = await settingsService.getEducationClassrooms(structureYearIdOrActive, effectiveTenantId ?? undefined);
      setEducationClassrooms(Array.isArray(list) ? list : []);
      showToast('success', 'Classe mise à jour.');
    } catch (error: any) {
      showToast('error', error.message || 'Erreur');
    } finally {
      setStructureBusy(false);
    }
  };

  const handleBulkCreateClassrooms = async () => {
    if (!bulkGradeId || !structureYearIdOrActive || bulkCount < 1 || bulkCount > 30) {
      showToast('error', 'Sélectionnez un grade et un nombre de classes (1 à 30).');
      return;
    }
    const grade = allGradesFromStructure.find((g: any) => g.id === bulkGradeId);
    const prefix = grade?.name ?? '';
    const names: string[] = [];
    if (bulkSuffixType === 'letters') {
      for (let i = 0; i < bulkCount; i++) {
        names.push(`${prefix} ${String.fromCharCode(65 + i)}`.trim());
      }
    } else {
      for (let i = 1; i <= bulkCount; i++) {
        names.push(`${prefix} ${i}`.trim());
      }
    }
    const capacity = bulkCapacity === '' ? undefined : Number(bulkCapacity);
    try {
      setStructureBusy(true);
      let created = 0;
      for (const name of names) {
        await settingsService.createEducationClassroom(
          {
            academicYearId: structureYearIdOrActive,
            gradeId: bulkGradeId,
            name,
            capacity,
          },
          effectiveTenantId ?? undefined
        );
        created++;
      }
      const list = await settingsService.getEducationClassrooms(structureYearIdOrActive, effectiveTenantId ?? undefined);
      setEducationClassrooms(Array.isArray(list) ? list : []);
      showToast('success', `${created} classe(s) créée(s) : ${names.join(', ')}`);
      setShowBulkCreate(false);
      setBulkGradeId(null);
      setBulkCount(3);
      setBulkCapacity('');
    } catch (error: any) {
      showToast('error', error.message || 'Erreur');
    } finally {
      setStructureBusy(false);
    }
  };

  // ─────────────────────────────────────────────────────────────────────────
  // SECTIONS PAR CLASSE (subdivisions A/B/C, table `classes`)
  // ─────────────────────────────────────────────────────────────────────────
  // Les sections sont les subdivisions physiques d'une classe officielle.
  // Exemples : « CE1 A », « CE1 B », « 6ème 1 ».
  // Chaque classe officielle (AcademicClass) a AU MOINS une section, créée
  // automatiquement par le backend. L'UI ci-dessous permet d'en ajouter
  // manuellement (pour les écoles avec plusieurs sections par classe).

  const loadClassSections = useCallback(async () => {
    if (!structureYearIdOrActive) {
      setClassSections([]);
      return;
    }
    try {
      const res = await fetch(
        `/api/pedagogy/academic-structure/sections?academicYearId=${structureYearIdOrActive}`,
        { credentials: 'include', cache: 'no-store' }
      );
      if (res.ok) {
        const data = await res.json();
        setClassSections(Array.isArray(data) ? data : []);
      } else {
        setClassSections([]);
      }
    } catch (err) {
      console.error('Failed to load class sections:', err);
      setClassSections([]);
    }
  }, [structureYearIdOrActive]);

  // Charger les AcademicClasses (pedagogy_academic_classes) pour l'année active.
  // Ces classes sont nécessaires pour mapper Classroom.id → AcademicClass.id
  // lors de la création de sections (la FK officialClassId pointe vers
  // pedagogy_academic_classes, pas classrooms). Sans ce mapping, la création
  // échoue avec P2003 "référence est valide, l'entité liée n'existe pas".
  const loadAcademicClasses = useCallback(async () => {
    if (!structureYearIdOrActive) {
      setAcademicClasses([]);
      return;
    }
    try {
      const data = await pedagogyService.getAcademicClasses(structureYearIdOrActive);
      setAcademicClasses(Array.isArray(data) ? data : []);
    } catch (err) {
      console.error('Failed to load academic classes:', err);
      setAcademicClasses([]);
    }
  }, [structureYearIdOrActive]);

  useEffect(() => {
    loadClassSections();
    loadAcademicClasses();
  }, [loadClassSections, loadAcademicClasses]);

  const handleCreateClassSection = async () => {
    if (!newSectionAcademicClassId || !structureYearIdOrActive) {
      showToast('error', 'Sélectionnez une classe officielle.');
      return;
    }
    const name = (newSectionName || '').trim();
    if (!name) {
      showToast('error', 'Nom de la section requis (ex. « CE1 A »).');
      return;
    }
    // Auto-générer le code si vide (ex : « CE1 A » → « CE1_A »)
    const code = (newSectionCode || '').trim() || name.replace(/\s+/g, '_').toUpperCase();
    try {
      setSectionsBusy(true);
      const res = await fetch(`/api/pedagogy/academic-structure/sections${effectiveTenantId ? `?tenant_id=${encodeURIComponent(effectiveTenantId)}` : ''}`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        credentials: 'include',
        body: JSON.stringify({
          academicYearId: structureYearIdOrActive,
          academicClassId: newSectionAcademicClassId,
          name,
          code,
          capacity: newSectionCapacity === '' ? undefined : Number(newSectionCapacity),
          tenantId: effectiveTenantId || undefined,
        }),
      });
      if (!res.ok) {
        const err = await res.json().catch(() => ({}));
        throw new Error(err.message || err.error || `Erreur ${res.status}`);
      }
      setNewSectionAcademicClassId(null);
      setNewSectionName('');
      setNewSectionCode('');
      setNewSectionCapacity('');
      await loadClassSections();
      showToast('success', 'Section créée.');
    } catch (error: any) {
      showToast('error', error.message || 'Erreur');
    } finally {
      setSectionsBusy(false);
    }
  };

  const handleDeleteClassSection = async (id: string, name: string) => {
    const ok = await confirmDialog.danger(
      `La section « ${name} » sera définitivement supprimée. Cette action est irréversible.`,
      'Supprimer la section',
      'Si des élèves sont actuellement affectés à cette section, la suppression sera refusée — réaffectez-les d\'abord à une autre section. Une fois la section supprimée, vous pourrez toujours en recréer une via « Synchroniser les sections ».',
    );
    if (!ok) return;
    try {
      setSectionsBusy(true);
      const res = await fetch(`/api/pedagogy/academic-structure/sections/${id}`, {
        method: 'DELETE',
        credentials: 'include',
      });
      if (!res.ok) {
        const err = await res.json().catch(() => ({}));
        throw new Error(err.message || err.error || `Erreur ${res.status}`);
      }
      await loadClassSections();
      showToast('success', `Section « ${name} » supprimée.`);
    } catch (error: any) {
      showToast('error', error.message || 'Erreur');
    } finally {
      setSectionsBusy(false);
    }
  };

  const handleSyncSections = async () => {
    if (!structureYearIdOrActive) return;
    try {
      setSectionsBusy(true);
      const res = await fetch(
        `/api/pedagogy/academic-structure/sections/sync?academicYearId=${structureYearIdOrActive}`,
        { method: 'POST', credentials: 'include' }
      );
      if (!res.ok) {
        const err = await res.json().catch(() => ({}));
        throw new Error(err.message || err.error || `Erreur ${res.status}`);
      }
      const result = await res.json();
      // result = { created, existing, synced }
      //   - synced    : nb de NOUVELLES classes officielles (AcademicClass) créées
      //                 depuis les Classrooms (table `classrooms`) qui n'avaient
      //                 pas encore d'équivalent dans `pedagogy_academic_classes`.
      //   - created   : nb de NOUVELLES sections (Class) créées pour des
      //                 AcademicClasses qui n'avaient aucune section.
      //   - existing  : nb d'AcademicClasses qui avaient déjà au moins une section.
      await loadClassSections();
      // Recharger aussi les AcademicClasses car la sync peut en créer de nouvelles
      // (Classroom → AcademicClass). Sans cela, le dropdown "Sections par classe"
      // continue d'envoyer des Classroom.id au lieu des AcademicClass.id.
      await loadAcademicClasses();
      const parts: string[] = [];
      if (result.synced > 0) {
        parts.push(`${result.synced} nouvelle(s) classe(s) officielle(s) détectée(s)`);
      }
      if (result.created > 0) {
        parts.push(`${result.created} section(s) créée(s)`);
      }
      if (result.existing > 0) {
        parts.push(`${result.existing} section(s) déjà existante(s)`);
      }
      const msg = parts.length > 0
        ? `Synchronisation terminée : ${parts.join(', ')}.`
        : 'Synchronisation terminée : aucune nouvelle classe ou section à créer. Tout est à jour.';
      showToast('success', msg);
    } catch (error: any) {
      showToast('error', error.message || 'Erreur');
    } finally {
      setSectionsBusy(false);
    }
  };

  // Création multiple de sections (CE1 A, CE1 B, CE1 C…) pour une classe officielle
  const handleBulkCreateSections = async () => {
    if (!bulkSectionAcademicClassId || !structureYearIdOrActive) {
      showToast('error', 'Sélectionnez une classe officielle.');
      return;
    }
    if (bulkSectionCount < 1 || bulkSectionCount > 30) {
      showToast('error', 'Le nombre de sections doit être entre 1 et 30.');
      return;
    }
    const academicClass = academicClassesForSections.find((c: any) => c.id === bulkSectionAcademicClassId);
    if (!academicClass) {
      showToast('error', 'Classe officielle introuvable.');
      return;
    }
    const baseName = academicClass.label || academicClass.code || 'Classe';
    const suffixes: string[] = [];
    if (bulkSectionSuffixType === 'letters') {
      for (let i = 0; i < bulkSectionCount; i++) {
        suffixes.push(String.fromCharCode(65 + i)); // A, B, C, …
      }
    } else {
      for (let i = 1; i <= bulkSectionCount; i++) {
        suffixes.push(String(i));
      }
    }
    const capacity = bulkSectionCapacity === '' ? undefined : Number(bulkSectionCapacity);
    try {
      setSectionsBusy(true);
      let created = 0;
      let skipped = 0;
      for (const suffix of suffixes) {
        const name = `${baseName} ${suffix}`;
        const code = `${baseName.replace(/\s+/g, '_').toUpperCase()}_${suffix}`;
        try {
          const res = await fetch(`/api/pedagogy/academic-structure/sections`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            credentials: 'include',
            body: JSON.stringify({
              academicYearId: structureYearIdOrActive,
              academicClassId: bulkSectionAcademicClassId,
              name,
              code,
              capacity,
            }),
          });
          if (res.ok) {
            created++;
          } else {
            const err = await res.json().catch(() => ({}));
            // Si la section existe déjà (conflit de code), on compte comme skip sans planter
            if (String(err.message || '').includes('existe déjà') || res.status === 409) {
              skipped++;
            } else {
              console.warn(`Failed to create section ${name}:`, err.message);
              skipped++;
            }
          }
        } catch {
          skipped++;
        }
      }
      await loadClassSections();
      setShowBulkSections(false);
      setBulkSectionAcademicClassId(null);
      setBulkSectionCount(2);
      setBulkSectionCapacity('');
      showToast(
        'success',
        `${created} section(s) créée(s)${skipped > 0 ? `, ${skipped} ignorée(s) (déjà existantes ou erreur)` : ''}.`
      );
    } catch (error: any) {
      showToast('error', error.message || 'Erreur');
    } finally {
      setSectionsBusy(false);
    }
  };

  // Liste des AcademicClass actives pour cette année (pour le <select> du formulaire)
  // On utilise les classrooms déjà chargés (ils sont liés aux AcademicClass via le sync auto)
  const academicClassesForSections = useMemo(() => {
    // Les classrooms sont chargés pour cette année ; on en déduit les classes officielles uniques.
    // ⚠️ IMPORTANT : On envoie l'AcademicClass.id (pas Classroom.id) si une AcademicClass
    // correspondante existe (match par nom). Sans cela, la création de section échoue
    // avec P2003 "référence est valide, l'entité liée n'existe pas" car la FK
    // officialClassId référence pedagogy_academic_classes, pas classrooms.
    const seen = new Set<string>();
    return sortedClassrooms
      .filter((c: any) => {
        const key = c.grade?.id || c.name;
        if (!key || seen.has(key)) return false;
        seen.add(key);
        return true;
      })
      .map((c: any) => {
        // Chercher l'AcademicClass correspondante (par nom + tenant + année)
        const matchingAc = academicClasses.find((ac: any) => ac.name === c.name);
        return {
          id: matchingAc?.id || c.id, // AcademicClass.id si trouvé, sinon Classroom.id (le backend fera le fallback)
          label: c.name,
          code: c.code,
          isAcademicClass: !!matchingAc, // pour debug/UI
        };
      });
  }, [sortedClassrooms, academicClasses]);

  // Ordre canonique d'affichage des classes officielles (par nom normalisé).
  // Maternelle → Primaire (CI, CP, CE1, CE2, CM1, CM2) → Secondaire 1er cycle (6e→3e) → 2nd cycle (2nde→Terminale).
  const CANONICAL_CLASS_ORDER = [
    'maternelle 1', 'maternelle 2',
    'ci', 'cp', 'ce1', 'ce2', 'cm1', 'cm2',
    '6eme', '6e', '5eme', '5e', '4eme', '4e', '3eme', '3e',
    '2nde', 'seconde', '1ere', '1ère', 'premiere', 'première',
    'terminale', 'tle', 'terminal',
  ];
  const getClassCanonicalOrder = (name: string): number => {
    const lower = (name || '').toLowerCase().trim();
    // Match exact
    const idx = CANONICAL_CLASS_ORDER.indexOf(lower);
    if (idx >= 0) return idx;
    // Match par préfixe (ex: « 2nde B » commence par « 2nde », « Terminale D » par « terminale »)
    for (let i = 0; i < CANONICAL_CLASS_ORDER.length; i++) {
      if (lower.startsWith(CANONICAL_CLASS_ORDER[i])) return i;
    }
    return CANONICAL_CLASS_ORDER.length; // Inconnu → à la fin
  };

  // Groupage des sections par classe officielle pour l'affichage.
  // Tri par ordre canonique (Maternelle 1 → Maternelle 2 → CI → ... → Terminale D).
  const sectionsByOfficialClass = useMemo(() => {
    const map: Record<string, { officialClass: any; sections: any[] }> = {};
    for (const s of classSections) {
      const ocId = s.officialClass?.id || 'none';
      if (!map[ocId]) {
        map[ocId] = { officialClass: s.officialClass, sections: [] };
      }
      map[ocId].sections.push(s);
    }
    // Trier les groupes par ordre canonique du nom de la classe officielle
    return Object.values(map).sort((a, b) => {
      const an = a.officialClass?.name || '';
      const bn = b.officialClass?.name || '';
      const ao = getClassCanonicalOrder(an);
      const bo = getClassCanonicalOrder(bn);
      if (ao !== bo) return ao - bo;
      // Même préfixe → tri alphabétique secondaire (ex: « 2nde A1 » vs « 2nde B »)
      return an.localeCompare(bn);
    });
  }, [classSections]);

  /** Sections par classe groupées par (niveau, cycle) pour l'affichage visuel séparé.
   *  Structure : [{ key, levelLabel, cycleLabel?, groups: [{ officialClass, sections }] }]
   *  - Maternelle (cycle fusionné)
   *  - Primaire (cycle fusionné)
   *  - Secondaire — 1er cycle
   *  - Secondaire — 2nd cycle
   *  L'ordre des groupes est canonique : Maternelle → Primaire → 1er cycle → 2nd cycle.
   *  L'ordre des classes officielles au sein de chaque groupe suit CANONICAL_CLASS_ORDER
   *  (déjà appliqué par sectionsByOfficialClass). */
  const groupedSectionsByLevelCycle = useMemo(() => {
    // Ordre canonique des groupes
    const GROUP_ORDER: Record<string, number> = {
      'MATERNELLE': 0,
      'PRIMAIRE': 1,
      'SECONDAIRE|1er cycle': 2,
      'SECONDAIRE|2nd cycle': 3,
    };
    const groups: Record<string, { levelLabel: string; cycleLabel?: string; items: typeof sectionsByOfficialClass }> = {};
    for (const item of sectionsByOfficialClass) {
      const levelName = item.officialClass?.level?.name ?? 'AUTRE';
      const cycleName = item.officialClass?.cycle?.name ?? '';
      // Pour Maternelle et Primaire, on fusionne les cycles en un seul groupe
      // (sinon on aurait un groupe par cycle "CI", "CP", etc. — trop fragmenté).
      // Pour Secondaire, on sépare 1er cycle et 2nd cycle.
      let groupKey: string;
      let levelLabel: string;
      let cycleLabel: string | undefined;
      if (levelName === 'Maternelle' || levelName === 'MATERNELLE') {
        groupKey = 'MATERNELLE';
        levelLabel = 'Maternelle';
      } else if (levelName === 'Primaire' || levelName === 'PRIMAIRE') {
        groupKey = 'PRIMAIRE';
        levelLabel = 'Primaire';
      } else if (levelName === 'Secondaire' || levelName === 'SECONDAIRE') {
        groupKey = `SECONDAIRE|${cycleName}`;
        levelLabel = 'Secondaire';
        cycleLabel = cycleName;
      } else {
        groupKey = levelName;
        levelLabel = levelName;
      }
      if (!groups[groupKey]) {
        groups[groupKey] = { levelLabel, cycleLabel, items: [] };
      }
      groups[groupKey].items.push(item);
    }
    // Retourner les groupes triés par ordre canonique
    return Object.entries(groups)
      .map(([key, val]) => ({ key, ...val }))
      .sort((a, b) => (GROUP_ORDER[a.key] ?? 99) - (GROUP_ORDER[b.key] ?? 99));
  }, [sectionsByOfficialClass]);

  // État d'édition inline d'une section (id de la section en cours d'édition)
  const [editingSectionId, setEditingSectionId] = useState<string | null>(null);
  const [editingSectionName, setEditingSectionName] = useState('');
  const [editingSectionCode, setEditingSectionCode] = useState('');
  const [editingSectionCapacity, setEditingSectionCapacity] = useState<number | ''>('');

  const handleUpdateClassSection = async (id: string) => {
    const name = (editingSectionName || '').trim();
    if (!name) {
      showToast('error', 'Le nom de la section est requis.');
      return;
    }
    try {
      setSectionsBusy(true);
      const body: any = { name };
      if (editingSectionCode.trim()) body.code = editingSectionCode.trim();
      body.capacity = editingSectionCapacity === '' ? null : Number(editingSectionCapacity);

      const res = await fetch(`/api/pedagogy/academic-structure/sections/${id}`, {
        method: 'PUT',
        headers: { 'Content-Type': 'application/json' },
        credentials: 'include',
        body: JSON.stringify(body),
      });
      if (!res.ok) {
        const err = await res.json().catch(() => ({}));
        throw new Error(err.message || err.error || `Erreur ${res.status}`);
      }
      await loadClassSections();
      setEditingSectionId(null);
      setEditingSectionName('');
      setEditingSectionCode('');
      setEditingSectionCapacity('');
      showToast('success', 'Section mise à jour.');
    } catch (error: any) {
      showToast('error', error.message || 'Erreur');
    } finally {
      setSectionsBusy(false);
    }
  };

  const handleSaveBilingual = async () => {
    try {
      setSaving(true);
      // ⭐ Si l'utilisateur veut activer le bilingue ET qu'il n'est pas encore activé,
      //    on doit envoyer le code OTP saisi.
      const payload = { ...bilingualForm };
      if (bilingualForm.isEnabled && !bilingualSettings?.isEnabled && bilingualOtpInput) {
        payload.otpCode = bilingualOtpInput;
      }
      await settingsService.updateBilingualSettings(payload, effectiveTenantId ?? undefined);
      showToast('success', 'Paramètres bilingues enregistrés');
      const updated = await settingsService.getBilingualSettings(effectiveTenantId ?? undefined);
      setBilingualSettings(updated);
      setBilingualForm(updated || {});
      // ⭐ Recharger aussi le statut d'expiration
      try {
        const status = await settingsService.getBilingualExpiryStatus(effectiveTenantId ?? undefined);
        setBilingualExpiryStatus(status);
      } catch {}
      // Réinitialiser le champ OTP après succès
      setBilingualOtpInput('');
      if (typeof window !== 'undefined') {
        window.dispatchEvent(new CustomEvent(SETTINGS_BILINGUAL_UPDATED_EVENT));
      }
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de l\'enregistrement');
    } finally {
      setSaving(false);
    }
  };

  // ⭐ State pour le flux OTP d'activation bilingue
  const [bilingualOtpInput, setBilingualOtpInput] = useState('');
  const [requestingOtp, setRequestingOtp] = useState(false);
  const [bilingualExpiryStatus, setBilingualExpiryStatus] = useState<any>(null);

  // ⭐ Charger le statut d'expiration au montage + quand le tenant change
  useEffect(() => {
    if (!effectiveTenantId) return;
    (async () => {
      try {
        const status = await settingsService.getBilingualExpiryStatus(effectiveTenantId);
        setBilingualExpiryStatus(status);
      } catch (e) {
        console.warn('Failed to load bilingual expiry status:', e);
      }
    })();
  }, [effectiveTenantId, activeTab === 'bilingual']);

  // ⭐ Re-seed manuel de la structure pédagogique EN
  //    Appelé par le bouton "Créer la structure EN" dans l'onglet Bilingue.
  //    Idempotent : peut être appelé plusieurs fois sans effet de bord.
  //    Note : les matières EN ne sont PAS créées automatiquement — l'admin les
  //    crée manuellement dans le module Pédagogie (elles sont spécifiques à la piste EN).
  const [seedingEnStructure, setSeedingEnStructure] = useState(false);
  const handleSeedEnStructure = async () => {
    try {
      setSeedingEnStructure(true);
      const result = await settingsService.seedBilingualEnStructure(effectiveTenantId ?? undefined);
      const stats = result || {};
      showToast(
        'success',
        `Structure EN créée : ${stats.academicClassesCreated || 0} classe(s) académique(s), ` +
        `${stats.classroomsCreated || 0} classe(s) physique(s). ` +
        `Pensez à créer les matières anglophones spécifiques dans le module Pédagogie.`,
      );
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de la création de la structure EN');
    } finally {
      setSeedingEnStructure(false);
    }
  };

  const handleToggleFeature = async (featureCode: string, currentlyEnabled: boolean) => {
    try {
      setSaving(true);
      const tid = effectiveTenantId ?? undefined;
      if (currentlyEnabled) {
        await settingsService.disableFeature(featureCode, 'Désactivation depuis les paramètres', tid);
      } else {
        await settingsService.enableFeature(featureCode, 'Activation depuis les paramètres', tid);
      }
      showToast('success', `Module ${currentlyEnabled ? 'désactivé' : 'activé'}`);
      const updated = await settingsService.getFeatures(tid);
      setFeatures(Array.isArray(updated) ? updated : []);
      if (typeof window !== 'undefined') window.dispatchEvent(new Event('settings:features-updated'));
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de la modification');
    } finally {
      setSaving(false);
    }
  };

  const handleToggleAllModules = async (enableAll: boolean) => {
    try {
      setSaving(true);
      const tid = effectiveTenantId ?? undefined;
      // ⭐ Ne basculer que les modules AFFICHÉS dans l'onglet (les modules
      //    masqués — Bibliothèque, Transport, QHSE, ORION, ATLAS, sync en
      //    ligne… — restent intouchés).
      const current = (features as { featureCode: string; isEnabled: boolean }[]);
      const targets = current.filter(
        (f) => SETTINGS_VISIBLE_MODULE_CODES.includes(f.featureCode) && Boolean(f.isEnabled) !== enableAll,
      );
      if (targets.length === 0) {
        showToast(
          'success',
          enableAll
            ? 'Tous les modules affichés sont déjà activés'
            : 'Tous les modules affichés sont déjà désactivés',
        );
        return;
      }
      await Promise.all(
        targets.map((f) =>
          enableAll
            ? settingsService.enableFeature(f.featureCode, 'Activation globale depuis les paramètres', tid)
            : settingsService.disableFeature(f.featureCode, 'Désactivation globale depuis les paramètres', tid),
        ),
      );
      showToast('success', `${targets.length} module(s) ${enableAll ? 'activé(s)' : 'désactivé(s)'}`);
      const updated = await settingsService.getFeatures(tid);
      setFeatures(Array.isArray(updated) ? updated : []);
      if (typeof window !== 'undefined') window.dispatchEvent(new Event('settings:features-updated'));
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de la modification');
    } finally {
      setSaving(false);
    }
  };

  const handleSaveCommunication = async () => {
    try {
      setSaving(true);
      const tid = effectiveTenantId ?? undefined;
      await settingsService.updateCommunicationSettings(communicationForm, tid);
      showToast('success', 'Paramètres de communication enregistrés');
      const updated = await settingsService.getCommunicationSettings(tid);
      setCommunicationSettings(updated);
      setCommunicationForm(updated || {});
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de l\'enregistrement');
    } finally {
      setSaving(false);
    }
  };

  const handleTestSms = async () => {
    try {
      setSaving(true);
      await settingsService.testSms();
      showToast('success', 'SMS de test envoyé');
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de l\'envoi du SMS de test');
    } finally {
      setSaving(false);
    }
  };

  const handleTestEmail = async () => {
    try {
      setSaving(true);
      await settingsService.testEmail();
      showToast('success', 'Email de test envoyé');
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de l\'envoi de l\'email de test');
    } finally {
      setSaving(false);
    }
  };

  const [editingRole, setEditingRole] = useState<any>(null);
  const [roleForm, setRoleForm] = useState<any>({ name: '', description: '', isSystemRole: false, canAccessOrion: false, canAccessAtlas: false, allowedLevelIds: [], permissionIds: [] });
  const [editingRolePermissionIds, setEditingRolePermissionIds] = useState<string[]>([]);
  const [editingPermissionsRoleId, setEditingPermissionsRoleId] = useState<string | null>(null);
  const [assignRoleUserId, setAssignRoleUserId] = useState<string | null>(null);
  // ⭐ Rôles en cours de sélection (multi-attribution) pour l'utilisateur en édition
  const [pendingAssignRoleIds, setPendingAssignRoleIds] = useState<string[]>([]);
  const [permissionFilterModule, setPermissionFilterModule] = useState<string>('');
  const [matrixModuleFilter, setMatrixModuleFilter] = useState<string>('');
  // ⭐ Sous-onglets de l'onglet "Rôles" : 'roles' (gestion des rôles) | 'users' (liste des utilisateurs)
  const [rolesSubTab, setRolesSubTab] = useState<'roles' | 'users'>('roles');

  const permissionsGrouped = useMemo(() => {
    const g: Record<string, { id: string; name: string; resource: string; action: string }[]> = {};
    for (const p of permissions || []) {
      const res = (p as { resource?: string }).resource ?? '';
      if (!g[res]) g[res] = [];
      g[res].push(p as { id: string; name: string; resource: string; action: string });
    }
    return g;
  }, [permissions]);

  /** Libellés des modules pour la matrice (RBAC) */
  const RESOURCE_LABELS: Record<string, string> = {
    ELEVES: 'Élèves & Scolarité',
    INSCRIPTIONS: 'Inscriptions',
    DOCUMENTS_SCOLAIRES: 'Documents scolaires',
    ORGANISATION_PEDAGOGIQUE: 'Organisation pédagogique',
    MATERIEL_PEDAGOGIQUE: 'Matériel pédagogique',
    EXAMENS: 'Examens',
    BULLETINS: 'Notes & Bulletins',
    FINANCES: 'Finances & Économat',
    RECOUVREMENT: 'Recouvrement',
    DEPENSES: 'Dépenses',
    RH: 'Personnel, RH & Paie',
    PAIE: 'Paie',
    COMMUNICATION: 'Helm Connect',
    PARAMETRES: 'Paramètres',
    ANNEES_SCOLAIRES: 'Années scolaires',
    ORION: 'ORION',
    ATLAS: 'ATLAS',
    QHSE: 'QHSE',
    BIBLIOTHEQUE: 'Bibliothèque',
    TRANSPORT: 'Transport',
    CANTINE: 'Cantine',
    INFIRMERIE: 'Infirmerie',
    EDUCAST: 'EduCast',
    BOUTIQUE: 'Academia Shop',
  };

  /** Rôles plateforme (PLATFORM_OWNER, PLATFORM_ADMIN) vs rôles école (tenant + autres système) */
  const { platformRoles, schoolRoles } = useMemo(() => {
    const list = Array.isArray(roles) ? roles : [];
    const platformNames = ['PLATFORM_OWNER', 'PLATFORM_ADMIN'];
    const platform = list.filter((r: any) => platformNames.includes(r.name));
    const school = list.filter((r: any) => !platformNames.includes(r.name));
    return { platformRoles: platform, schoolRoles: school };
  }, [roles]);

  const handleInitializeRbac = async () => {
    try {
      setSaving(true);
      await settingsService.ensureRbacInitialized();
      showToast('success', 'Rôles et permissions initialisés');
      const tid = effectiveTenantId ?? undefined;
      const [rolesAfter, permsAfter, usersAfter] = await Promise.all([
        settingsService.getRoles(tid).catch(() => []),
        settingsService.getPermissions().catch(() => []),
        effectiveTenantId ? settingsService.getUsersWithRoles(tid).catch(() => []) : Promise.resolve([]),
      ]);
      setRoles(Array.isArray(rolesAfter) ? rolesAfter : []);
      setPermissions(Array.isArray(permsAfter) ? permsAfter : []);
      if (Array.isArray(usersAfter)) setUsersWithRoles(usersAfter);
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de l\'initialisation RBAC');
    } finally {
      setSaving(false);
    }
  };

  /** Pour la matrice : ensemble des permissionIds par rôle */
  const rolePermissionSet = useMemo(() => {
    const m: Record<string, Set<string>> = {};
    for (const r of Array.isArray(roles) ? roles : []) {
      m[r.id] = new Set((r.rolePermissions || []).map((rp: any) => rp.permissionId));
    }
    return m;
  }, [roles]);

  const handleCreateRole = async () => {
    try {
      setSaving(true);
      const tid = effectiveTenantId ?? undefined;
      await settingsService.createRole(roleForm, tid);
      showToast('success', 'Rôle créé avec succès');
      const updated = await settingsService.getRoles(tid);
      setRoles(updated || []);
      setRoleForm({ name: '', description: '', isSystemRole: false, canAccessOrion: false, canAccessAtlas: false, allowedLevelIds: [], permissionIds: [] });
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de la création du rôle');
    } finally {
      setSaving(false);
    }
  };

  const handleUpdateRole = async (roleId: string) => {
    try {
      setSaving(true);
      const tid = effectiveTenantId ?? undefined;
      await settingsService.updateRole(roleId, editingRole, tid);
      showToast('success', 'Rôle mis à jour');
      const updated = await settingsService.getRoles(tid);
      setRoles(updated || []);
      setEditingRole(null);
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de la mise à jour');
    } finally {
      setSaving(false);
    }
  };

  const handleDeleteRole = async (roleId: string) => {
    const ok = await confirmDialog.danger('Ce rôle sera définitivement supprimé et ne pourra plus être assigné.', 'Supprimer le rôle');
    if (!ok) return;
    try {
      setSaving(true);
      const tid = effectiveTenantId ?? undefined;
      await settingsService.deleteRole(roleId, tid);
      showToast('success', 'Rôle supprimé');
      const updated = await settingsService.getRoles(tid);
      setRoles(updated || []);
    } catch (error: any) {
      showToast('error', error.message || 'Impossible de supprimer ce rôle');
    } finally {
      setSaving(false);
    }
  };

  const handleSaveRolePermissions = async (roleId: string) => {
    try {
      setSaving(true);
      const tid = effectiveTenantId ?? undefined;
      await settingsService.updateRolePermissions(roleId, editingRolePermissionIds, tid);
      showToast('success', 'Permissions enregistrées');
      const updated = await settingsService.getRoles(tid);
      setRoles(Array.isArray(updated) ? updated : []);
      const role = Array.isArray(updated) ? updated.find((r: any) => r.id === roleId) : null;
      setEditingRolePermissionIds(role?.rolePermissions?.map((rp: any) => rp.permissionId) ?? []);
      setEditingPermissionsRoleId(null);
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de l\'enregistrement des permissions');
    } finally {
      setSaving(false);
    }
  };

  const handleAssignRole = async (userId: string, roleId: string) => {
    try {
      setSaving(true);
      const tid = effectiveTenantId ?? undefined;
      await settingsService.assignRoleToUser(userId, roleId, tid);
      showToast('success', 'Rôle attribué');
      const updated = await settingsService.getUsersWithRoles(tid);
      setUsersWithRoles(Array.isArray(updated) ? updated : []);
      setAssignRoleUserId(null);
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de l\'attribution');
    } finally {
      setSaving(false);
    }
  };

  const handleRevokeRole = async (userId: string, roleId: string) => {
    const ok = await confirmDialog.warning('Ce rôle sera retiré de cet utilisateur. Voulez-vous continuer ?', 'Révoquer le rôle');
    if (!ok) return;
    try {
      setSaving(true);
      const tid = effectiveTenantId ?? undefined;
      await settingsService.revokeRoleFromUser(userId, roleId, tid);
      showToast('success', 'Rôle révoqué');
      const updated = await settingsService.getUsersWithRoles(tid);
      setUsersWithRoles(Array.isArray(updated) ? updated : []);
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de la révocation');
    } finally {
      setSaving(false);
    }
  };

  const handleSaveBilling = async () => {
    try {
      setSaving(true);
      const tid = effectiveTenantId ?? undefined;
      await settingsService.updateBillingSettings({
        billingCycle: billingForm.billingCycle,
        autoRenew: billingForm.autoRenew,
      }, tid);
      showToast('success', 'Paramètres de facturation enregistrés');
      const updated = await settingsService.getBillingSettings(tid);
      setBillingSettings(updated);
      setBillingForm(updated || {});
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors de l\'enregistrement');
    } finally {
      setSaving(false);
    }
  };

  const handleChangePlan = async (planCode: string) => {
    const ok = await confirmDialog.warning('Le plan de votre abonnement sera modifié. Les changements prendront effet à la prochaine facturation.', 'Changer de plan');
    if (!ok) return;
    try {
      setSaving(true);
      const tid = effectiveTenantId ?? undefined;
      await settingsService.changePlan(planCode, tid);
      showToast('success', 'Plan changé avec succès');
      const updated = await settingsService.getBillingSettings(tid);
      setBillingSettings(updated);
      setBillingForm(updated || {});
    } catch (error: any) {
      showToast('error', error.message || 'Erreur lors du changement de plan');
    } finally {
      setSaving(false);
    }
  };

  const tabs = [
    { id: 'identity' as TabId, label: 'Identité', icon: Globe },
    // ⭐ MULTI-ÉCOLES — onglet promoteur : écoles du groupe + activation
    //    d'une école annexe (payante, contrat conforme au Word). Visible
    //    uniquement pour les rôles promoteur.
    ...(PROMOTER_GROUP_SETTINGS_ROLES.includes(user?.role || '')
      ? [{ id: 'group' as TabId, label: 'Écoles & Groupe', icon: Building2 }]
      : []),
    { id: 'academic-year' as TabId, label: 'Année scolaire', icon: Calendar },
    // ⭐ Onglet Bilingue AVANT Structure : l'utilisateur doit activer le mode bilingue
    //    AVANT de configurer la structure pédagogique, car l'activation bilingue
    //    auto-crée la structure EN (Nursery/Primary) miroir de la structure FR.
    //    Si on active le bilingue APRÈS avoir créé la structure FR, le seed
    //    synchronise quand même, mais c'est plus propre de l'activer avant.
    ...(billingSettings?.planDetails?.bilingualAllowed !== false ? [{ id: 'bilingual' as TabId, label: 'Bilingue', icon: Languages }] : []),
    { id: 'structure' as TabId, label: 'Structure', icon: GraduationCap },
    // ⭐ DOUBLE CASQUETTE PROMOTEUR-DIRECTEUR : onglet signature du directeur
    //    (visible seulement si le compte dirige aussi un niveau scolaire)
    ...(isDirectorToo ? [{ id: 'director-signature' as TabId, label: 'Ma signature de directeur', icon: PenTool }] : []),
    // ⭐ Cachets et Tampons déplacé vers le module RH → onglet "Administration".
    //    La génération des cachets (circulaire, rectangulaire, nominatif) se fait
    //    maintenant directement depuis l'espace administration du module RH.
    // school-calendar fusionné dans academic-year (plus d'onglet séparé)
    { id: 'features' as TabId, label: 'Modules', icon: ToggleLeft },
    { id: 'roles' as TabId, label: 'Rôles', icon: UserCog },
    // ⭐ Tâche 181 — onglet E-mail (juste après Rôles, permission PARAMETRES:email)
    ...(canAccessSchoolEmail ? [{ id: 'email' as TabId, label: 'E-mail', icon: Mail }] : []),
    // ⭐ CDC YEHI OR Tech — onglet WhatsApp juste après l'onglet E-mail (§4)
    ...(canAccessWhatsapp ? [{ id: 'whatsapp' as TabId, label: 'WhatsApp', icon: WhatsAppIcon }] : []),
    { id: 'billing' as TabId, label: 'Facturation', icon: CreditCard },
    { id: 'security' as TabId, label: 'Sécurité', icon: Shield },
    // ⭐ Onglet Cachets supprimé — fusionné dans "Administration et Cachets"
    // { id: 'seals' as TabId, label: 'Cachets', icon: Stamp },
    { id: 'appareils' as TabId, label: 'Appareils autorisés', icon: Smartphone },
    // (⭐ 2026-11-27 — onglet « Historique » supprimé définitivement, retour promoteur)
  ];

  const renderTabContent = () => {
    switch (activeTab) {
      case 'identity':
        return (
          <div className="space-y-4">
            {/* ⭐ Localisation GPS école — pour pointage géolocalisé des enseignants */}
            <SchoolGeolocationSettings />

            {/* ⭐ 2026-12-07 (retour promoteur) — Ma signature de direction :
                dessinée une fois, apposée automatiquement sur les bulletins de
                tous les élèves du périmètre du directeur / de la directrice. */}
            <DirectorSignatureCard />

            {/* Header avec version actuelle */}
            <div className="bg-gradient-to-r from-blue-600 to-blue-700 rounded-lg p-4 text-white">
              <div className="flex justify-between items-center">
                <div>
                  <h3 className="text-lg font-bold">Source Légale de Vérité</h3>
                  <p className="text-blue-100 text-sm">Identité institutionnelle versionnée</p>
                </div>
                <div className="text-right">
                  {identityProfile && (
                    <>
                      <div className="text-2xl font-bold">v{identityProfile.version}</div>
                      <div className="text-xs text-blue-200">
                        {identityProfile.activatedAt && new Date(identityProfile.activatedAt).toLocaleDateString('fr-FR')}
                      </div>
                    </>
                  )}
                </div>
              </div>
              <button
                onClick={() => setShowVersionHistory(!showVersionHistory)}
                className="mt-2 text-sm text-blue-200 hover:text-white underline"
              >
                {showVersionHistory ? 'Masquer l\'historique' : 'Voir l\'historique des versions'}
              </button>
            </div>

            {/* Historique des versions */}
            {showVersionHistory && (
              <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-4">
                <h4 className="font-semibold text-gray-800 mb-3">Historique des versions</h4>
                {identityVersions.length === 0 ? (
                  <p className="text-gray-500 text-sm">Aucune version antérieure</p>
                ) : (
                  <div className="space-y-2 max-h-48 overflow-y-auto">
                    {identityVersions.map((v: any) => (
                      <div key={v.id} className={`flex justify-between items-center p-2 rounded ${v.isActive ? 'bg-green-50 border border-green-200' : 'bg-gray-50'}`}>
                        <div>
                          <span className="font-medium">v{v.version}</span>
                          <span className="text-sm text-gray-600 ml-2">{v.schoolName}</span>
                          {v.isActive && <span className="ml-2 text-xs bg-green-500 text-white px-2 py-0.5 rounded">Active</span>}
                        </div>
                        <div className="flex items-center gap-2">
                          <span className="text-xs text-gray-500">{new Date(v.createdAt).toLocaleDateString('fr-FR')}</span>
                          {!v.isActive && (
                            <button onClick={() => handleRestoreVersion(v.id, v.version)} className="text-xs text-blue-600 hover:underline">
                              Restaurer
                            </button>
                          )}
                        </div>
                      </div>
                    ))}
                  </div>
                )}
              </div>
            )}

            {/* Section 1: Informations Légales */}
            <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-4">
              <h4 className="font-semibold text-gray-800 mb-3 flex items-center gap-2">
                <Shield className="w-4 h-4 text-blue-600" />
                1. Informations Légales
              </h4>
              <div className="grid grid-cols-2 md:grid-cols-4 gap-3">
                <div className="col-span-2">
                  <label className="block text-xs font-medium text-gray-600 mb-1">Nom officiel *</label>
                  <input type="text" className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500" value={identityForm.schoolName || ''} onChange={(e) => setIdentityForm({ ...identityForm, schoolName: e.target.value })} placeholder="Collège d'Enseignement Général de Porto-Novo" />
                </div>
                <div>
                  <label className="block text-xs font-medium text-gray-600 mb-1">Sigle</label>
                  <input type="text" className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500" value={identityForm.schoolAcronym || ''} onChange={(e) => setIdentityForm({ ...identityForm, schoolAcronym: e.target.value })} placeholder="CEG PN" />
                </div>
                <div>
                  <label className="block text-xs font-medium text-gray-600 mb-1">Type</label>
                  <select className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500" value={identityForm.schoolType || 'PRIVEE'} onChange={(e) => setIdentityForm({ ...identityForm, schoolType: e.target.value })}>
                    <option value="PUBLIQUE">Publique</option>
                    <option value="PRIVEE">Privée</option>
                    <option value="CONFESSIONNELLE">Confessionnelle</option>
                    <option value="INSTITUT">Institut</option>
                    <option value="UNIVERSITE">Université</option>
                  </select>
                </div>
                <div>
                  <label className="block text-xs font-medium text-gray-600 mb-1">N° Autorisation</label>
                  <input type="text" className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500" value={identityForm.authorizationNumber || ''} onChange={(e) => setIdentityForm({ ...identityForm, authorizationNumber: e.target.value })} placeholder="MEMP/2024/001" />
                </div>
                <div>
                  <label className="block text-xs font-medium text-gray-600 mb-1">Date de création</label>
                  <input type="date" className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500" value={identityForm.foundationDate || ''} onChange={(e) => setIdentityForm({ ...identityForm, foundationDate: e.target.value })} />
                </div>
                <div className="col-span-2">
                  <label className="block text-xs font-medium text-gray-600 mb-1">Devise</label>
                  <input type="text" className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500" value={identityForm.devise || ''} onChange={(e) => setIdentityForm({ ...identityForm, devise: e.target.value })} placeholder="Discipline - Fraternité - Travail" />
                </div>
              </div>
            </div>

            {/* Section 2: Contacts */}
            <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-4">
              <h4 className="font-semibold text-gray-800 mb-3 flex items-center gap-2">
                <Bell className="w-4 h-4 text-green-600" />
                2. Contacts
              </h4>
              <div className="grid grid-cols-2 md:grid-cols-4 gap-3">
                <div>
                  <label className="block text-xs font-medium text-gray-600 mb-1">Tél. principal</label>
                  <input type="tel" className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500" value={identityForm.phonePrimary || ''} onChange={(e) => setIdentityForm({ ...identityForm, phonePrimary: e.target.value })} placeholder="01 XX XX XX XX" maxLength={14} />
                </div>
                <div>
                  <label className="block text-xs font-medium text-gray-600 mb-1">Tél. secondaire</label>
                  <input type="tel" className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500" value={identityForm.phoneSecondary || ''} onChange={(e) => setIdentityForm({ ...identityForm, phoneSecondary: e.target.value })} placeholder="01 XX XX XX XX" maxLength={14} />
                </div>
                <div>
                  <label className="block text-xs font-medium text-gray-600 mb-1">WhatsApp (E.164)</label>
                  <input type="tel" className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500" value={identityForm.whatsapp || ''} onChange={(e) => setIdentityForm({ ...identityForm, whatsapp: e.target.value })} placeholder="+229 97 12 34 56" />
                </div>
                <div>
                  <label className="block text-xs font-medium text-gray-600 mb-1">Email officiel</label>
                  <input type="email" className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500" value={identityForm.email || ''} onChange={(e) => setIdentityForm({ ...identityForm, email: e.target.value })} placeholder="contact@ecole.bj" />
                </div>
                <div>
                  <label className="block text-xs font-medium text-gray-600 mb-1">Site web</label>
                  <input type="url" className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500" value={identityForm.website || ''} onChange={(e) => setIdentityForm({ ...identityForm, website: e.target.value })} placeholder="https://www.ecole.bj" />
                </div>
              </div>
            </div>

            {/* Section 3: Localisation */}
            <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-4">
              <h4 className="font-semibold text-gray-800 mb-3 flex items-center gap-2">
                <Globe className="w-4 h-4 text-purple-600" />
                3. Localisation
              </h4>
              <div className="grid grid-cols-2 md:grid-cols-4 gap-3">
                <div>
                  <label className="block text-xs font-medium text-gray-600 mb-1">Pays</label>
                  <div className="w-full px-2 py-1.5 text-sm border border-gray-200 rounded-md bg-gray-50 text-gray-700 inline-flex items-center gap-2">
                    {(() => {
                      // ⭐ Batch 212 — les 7 pays de la sous-région (paramètres
                      // de l'école tenante : identité / localisation)
                      const countryMap: Record<string, { code: string; label: string }> = {
                        'BJ': { code: 'BJ', label: 'Bénin' },
                        'TG': { code: 'TG', label: 'Togo' },
                        'CI': { code: 'CI', label: "Côte d'Ivoire" },
                        'SN': { code: 'SN', label: 'Sénégal' },
                        'ML': { code: 'ML', label: 'Mali' },
                        'NE': { code: 'NE', label: 'Niger' },
                        'BF': { code: 'BF', label: 'Burkina Faso' },
                      };
                      const c = countryMap[identityForm.country] || { code: 'BJ', label: 'Bénin' };
                      return <><FlagIcon code={c.code} size="sm" /> {c.label}</>;
                    })()}
                  </div>
                </div>
                <div>
                  <label className="block text-xs font-medium text-gray-600 mb-1">Département / Région</label>
                  <input type="text" className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500" value={identityForm.department || ''} onChange={(e) => setIdentityForm({ ...identityForm, department: e.target.value })} placeholder="Ouémé" />
                </div>
                <div>
                  <label className="block text-xs font-medium text-gray-600 mb-1">Ville</label>
                  <input type="text" className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500" value={identityForm.city || ''} onChange={(e) => setIdentityForm({ ...identityForm, city: e.target.value })} placeholder="Porto-Novo" />
                </div>
                <div>
                  <label className="block text-xs font-medium text-gray-600 mb-1">Code postal</label>
                  <input type="text" className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500" value={identityForm.postalCode || ''} onChange={(e) => setIdentityForm({ ...identityForm, postalCode: e.target.value })} placeholder="01 BP 123" />
                </div>
                <div className="col-span-2 md:col-span-4">
                  <label className="block text-xs font-medium text-gray-600 mb-1">Adresse complète</label>
                  <input type="text" className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500" value={identityForm.address || ''} onChange={(e) => setIdentityForm({ ...identityForm, address: e.target.value })} placeholder="Quartier Djègandji, Rue 123, Lot 456" />
                </div>
                <div>
                  <label className="block text-xs font-medium text-gray-600 mb-1">Fuseau horaire</label>
                  <select className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500" value={identityForm.timezone || 'Africa/Porto-Novo'} onChange={(e) => setIdentityForm({ ...identityForm, timezone: e.target.value })}>
                    <option value="Africa/Porto-Novo">BJ — Porto-Novo (UTC+1)</option>
                    <option value="Africa/Lome">TG — Lomé (UTC+0)</option>
                    <option value="Africa/Abidjan">CI — Abidjan (UTC+0)</option>
                  </select>
                </div>
                <div>
                  <label className="block text-xs font-medium text-gray-600 mb-1">Monnaie</label>
                  <select className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500" value={identityForm.currency || 'XOF'} onChange={(e) => setIdentityForm({ ...identityForm, currency: e.target.value })}>
                    <option value="XOF">XOF - Franc CFA (F CFA)</option>
                    <option value="EUR">EUR - Euro (€)</option>
                  </select>
                </div>
              </div>
            </div>

            {/* Section 4: Branding Officiel */}
            <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-4">
              <h4 className="font-semibold text-gray-800 mb-3 flex items-center gap-2">
                <Image className="w-4 h-4 text-orange-600" />
                4. Branding Officiel
              </h4>
              <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
                <div className="border border-dashed border-gray-300 rounded-lg p-3 text-center">
                  {identityForm.logoUrl ? (
                    <PlatformImage
                      src={identityForm.logoUrl}
                      alt="Logo"
                      width={64}
                      height={64}
                      className="mx-auto object-contain mb-2"
                    />
                  ) : (
                    <Image className="w-12 h-12 mx-auto text-gray-300 mb-2" />
                  )}
                  <p className="text-xs font-medium text-gray-700 mb-2">Logo officiel</p>
                  <label className="cursor-pointer inline-flex items-center gap-1 px-2 py-1 text-xs bg-gray-100 rounded hover:bg-gray-200">
                    <Upload className="w-3 h-3" /> Téléverser
                    <input
                      type="file"
                      accept="image/*"
                      className="hidden"
                      onChange={async (e) => {
                        const f = e.target.files?.[0];
                        e.target.value = '';
                        if (!f) return;
                        try {
                          const dataUrl = await compressImageFileToDataUrl(f, {
                            maxEdge: 1024,
                            quality: 0.82,
                            mimeType: 'image/jpeg',
                          });
                          setIdentityForm((prev: any) => ({ ...prev, logoUrl: dataUrl }));
                        } catch {
                          showToast('error', 'Impossible de traiter cette image. Essayez un autre fichier (JPG, PNG).');
                        }
                      }}
                    />
                  </label>
                </div>
              </div>
              <p className="text-xs text-gray-500 mt-2">
                Cachets et signatures : configurés par niveau scolaire dans l&apos;onglet <strong>Cachets</strong>.
              </p>
            </div>

            {/* Section 5: Aperçu Document */}
            <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-4">
              <h4 className="font-semibold text-gray-800 mb-3 flex items-center gap-2">
                <Receipt className="w-4 h-4 text-red-600" />
                5. Aperçu Document Officiel
              </h4>
              <div className="border border-gray-300 rounded-lg p-4 bg-gray-50">
                <div className="flex items-start gap-4 mb-4">
                  {identityForm.logoUrl && (
                    <PlatformImage src={identityForm.logoUrl} alt="Logo" width={64} height={64} className="object-contain" />
                  )}
                  <div className="flex-1">
                    <h5 className="font-bold text-lg">{identityForm.schoolName || 'Nom de l\'établissement'}</h5>
                    {identityForm.schoolAcronym && <p className="text-sm text-gray-600">({identityForm.schoolAcronym})</p>}
                    <p className="text-xs text-gray-500 italic">{identityForm.devise || 'Devise de l\'établissement'}</p>
                  </div>
                </div>
                <div className="grid grid-cols-2 gap-2 text-xs text-gray-600 border-t pt-2">
                  <div>Adresse : {identityForm.address || '-'}, {identityForm.city || '-'}</div>
                  <div>Tél : {identityForm.phonePrimary || '-'}</div>
                  <div>Email : {identityForm.email || '-'}</div>
                  <div>N° Auth. : {identityForm.authorizationNumber || '-'}</div>
                </div>
                <div className="flex justify-end gap-4 mt-4 pt-2 border-t text-xs text-gray-500">
                  Cachets et signatures du niveau sélectionné dans l&apos;app sont utilisés sur les documents (onglet Cachets).
                </div>
              </div>
            </div>

            {/* ⭐ Section 6 : Identité du niveau Secondaire (écoles combinées)
                Sauvegarde INDÉPENDANTE de l'identité versionnée ci-dessous :
                PUT/DELETE /identity/secondary, pas de version, pas de dispatch
                SCHOOL_IDENTITY_UPDATED_EVENT (l'en-tête de l'app reste global). */}
            <div
              ref={secondarySectionRef}
              id="identite-secondaire"
              className={`bg-white rounded-lg shadow-sm border p-4 transition-shadow ${
                secondaryHighlight ? 'ring-2 ring-blue-500 border-blue-300' : 'border-gray-200'
              }`}
            >
              <h4 className="font-semibold text-gray-800 mb-2 flex items-center gap-2 flex-wrap">
                <Building2 className="w-4 h-4 text-violet-600" />
                6. Identité du niveau Secondaire
                <span className="inline-flex items-center px-2 py-0.5 rounded text-xs font-medium bg-violet-100 text-violet-800 border border-violet-200">
                  Secondaire
                </span>
                {secondaryConfigured ? (
                  <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded text-xs font-medium bg-green-100 text-green-800 border border-green-200">
                    <CheckCircle className="w-3 h-3" />
                    Identité propre configurée
                  </span>
                ) : (
                  <span className="inline-flex items-center px-2 py-0.5 rounded text-xs font-medium bg-gray-100 text-gray-600 border border-gray-200">
                    Identité partagée (maternelle/primaire)
                  </span>
                )}
              </h4>
              <p className="text-sm text-gray-500 mb-3">
                Pour les écoles dont le secondaire porte un nom différent. Ces informations remplacent celles de l&apos;établissement UNIQUEMENT sur les documents du secondaire (bulletins, reçus, listes, PV, cartes scolaires, économat). Le site institutionnel public conserve l&apos;identité maternelle/primaire.
              </p>

              <div className="grid grid-cols-2 md:grid-cols-4 gap-3">
                <div className="col-span-2">
                  <label className="block text-sm font-medium text-gray-700 mb-1">Nom du secondaire *</label>
                  <input
                    type="text"
                    className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500"
                    value={secondaryIdentityForm.schoolName || ''}
                    onChange={(e) => setSecondaryIdentityForm({ ...secondaryIdentityForm, schoolName: e.target.value })}
                    placeholder="Collège d'Enseignement Général de Porto-Novo"
                  />
                </div>
                <div>
                  <label className="block text-sm font-medium text-gray-700 mb-1">Sigle</label>
                  <input
                    type="text"
                    className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500"
                    value={secondaryIdentityForm.schoolAcronym || ''}
                    onChange={(e) => setSecondaryIdentityForm({ ...secondaryIdentityForm, schoolAcronym: e.target.value })}
                    placeholder="CEG PN"
                    maxLength={32}
                  />
                </div>
                <div>
                  <label className="block text-sm font-medium text-gray-700 mb-1">Devise / slogan</label>
                  <input
                    type="text"
                    className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500"
                    value={secondaryIdentityForm.slogan || ''}
                    onChange={(e) => setSecondaryIdentityForm({ ...secondaryIdentityForm, slogan: e.target.value })}
                    placeholder="Discipline - Fraternité - Travail"
                    maxLength={300}
                  />
                </div>
                <div>
                  <label className="block text-sm font-medium text-gray-700 mb-1">Téléphone principal</label>
                  <input
                    type="tel"
                    className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500"
                    value={secondaryIdentityForm.phonePrimary || ''}
                    onChange={(e) => setSecondaryIdentityForm({ ...secondaryIdentityForm, phonePrimary: e.target.value })}
                    placeholder="01 XX XX XX XX"
                    maxLength={40}
                  />
                </div>
                <div>
                  <label className="block text-sm font-medium text-gray-700 mb-1">Téléphone secondaire</label>
                  <input
                    type="tel"
                    className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500"
                    value={secondaryIdentityForm.phoneSecondary || ''}
                    onChange={(e) => setSecondaryIdentityForm({ ...secondaryIdentityForm, phoneSecondary: e.target.value })}
                    placeholder="01 XX XX XX XX"
                    maxLength={40}
                  />
                </div>
                <div>
                  <label className="block text-sm font-medium text-gray-700 mb-1">WhatsApp</label>
                  <input
                    type="tel"
                    className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500"
                    value={secondaryIdentityForm.whatsapp || ''}
                    onChange={(e) => setSecondaryIdentityForm({ ...secondaryIdentityForm, whatsapp: e.target.value })}
                    placeholder="+229 97 12 34 56"
                    maxLength={40}
                  />
                </div>
                <div>
                  <label className="block text-sm font-medium text-gray-700 mb-1">Email</label>
                  <input
                    type="email"
                    className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500"
                    value={secondaryIdentityForm.email || ''}
                    onChange={(e) => setSecondaryIdentityForm({ ...secondaryIdentityForm, email: e.target.value })}
                    placeholder="contact@secondaire.bj"
                    maxLength={160}
                  />
                </div>
                <div>
                  <label className="block text-sm font-medium text-gray-700 mb-1">Site web</label>
                  <input
                    type="url"
                    className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500"
                    value={secondaryIdentityForm.website || ''}
                    onChange={(e) => setSecondaryIdentityForm({ ...secondaryIdentityForm, website: e.target.value })}
                    placeholder="https://www.secondaire.bj"
                    maxLength={200}
                  />
                </div>
                <div className="col-span-2 md:col-span-4">
                  <label className="block text-sm font-medium text-gray-700 mb-1">Adresse</label>
                  <input
                    type="text"
                    className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500"
                    value={secondaryIdentityForm.address || ''}
                    onChange={(e) => setSecondaryIdentityForm({ ...secondaryIdentityForm, address: e.target.value })}
                    placeholder="Quartier Djègandji, Rue 123, Lot 456"
                    maxLength={300}
                  />
                </div>
                <div>
                  <label className="block text-sm font-medium text-gray-700 mb-1">Ville</label>
                  <input
                    type="text"
                    className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500"
                    value={secondaryIdentityForm.city || ''}
                    onChange={(e) => setSecondaryIdentityForm({ ...secondaryIdentityForm, city: e.target.value })}
                    placeholder="Porto-Novo"
                    maxLength={100}
                  />
                </div>
                <div>
                  <label className="block text-sm font-medium text-gray-700 mb-1">Département</label>
                  <input
                    type="text"
                    className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500"
                    value={secondaryIdentityForm.department || ''}
                    onChange={(e) => setSecondaryIdentityForm({ ...secondaryIdentityForm, department: e.target.value })}
                    placeholder="Ouémé"
                    maxLength={100}
                  />
                </div>
                <div>
                  <label className="block text-sm font-medium text-gray-700 mb-1">Code postal</label>
                  <input
                    type="text"
                    className="w-full px-2 py-1.5 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500"
                    value={secondaryIdentityForm.postalCode || ''}
                    onChange={(e) => setSecondaryIdentityForm({ ...secondaryIdentityForm, postalCode: e.target.value })}
                    placeholder="01 BP 123"
                    maxLength={20}
                  />
                </div>
              </div>

              {/* Logo du secondaire — même pattern que le branding global (compressImageFileToDataUrl) */}
              <div className="mt-4 grid grid-cols-1 md:grid-cols-3 gap-4">
                <div className="border border-dashed border-gray-300 rounded-lg p-3 text-center">
                  {secondaryLogoUrl ? (
                    <PlatformImage
                      src={secondaryLogoUrl}
                      alt="Logo du secondaire"
                      width={64}
                      height={64}
                      className="mx-auto object-contain mb-2 h-16"
                    />
                  ) : (
                    <Image className="w-12 h-12 mx-auto text-gray-300 mb-2" />
                  )}
                  <p className="text-xs font-medium text-gray-700 mb-2">Logo du secondaire</p>
                  <div className="flex items-center justify-center gap-2">
                    <label className="cursor-pointer inline-flex items-center gap-1 px-2 py-1 text-xs bg-gray-100 rounded hover:bg-gray-200">
                      <Upload className="w-3 h-3" /> Changer le logo
                      <input
                        type="file"
                        accept="image/*"
                        className="hidden"
                        onChange={async (e) => {
                          const f = e.target.files?.[0];
                          e.target.value = '';
                          if (!f) return;
                          try {
                            const dataUrl = await compressImageFileToDataUrl(f, {
                              maxEdge: 1024,
                              quality: 0.82,
                              mimeType: 'image/jpeg',
                            });
                            setSecondaryLogoUrl(dataUrl);
                          } catch {
                            showToast('error', 'Impossible de traiter cette image. Essayez un autre fichier (JPG, PNG).');
                          }
                        }}
                      />
                    </label>
                    {secondaryLogoUrl && (
                      <button
                        type="button"
                        onClick={() => setSecondaryLogoUrl('')}
                        className="inline-flex items-center gap-1 px-2 py-1 text-xs text-red-600 hover:bg-red-50 rounded"
                      >
                        <X className="w-3 h-3" /> Retirer
                      </button>
                    )}
                  </div>
                </div>
              </div>
              <p className="text-xs text-gray-500 mt-2">
                Champ laissé vide = l&apos;identité globale de l&apos;établissement est utilisée pour ce champ.
              </p>

              {/* Sauvegarde propre au secondaire — ne touche PAS au flux versionné global */}
              <div className="mt-4 flex flex-wrap items-center justify-end gap-2 border-t pt-4">
                <button
                  type="button"
                  onClick={handleSaveSecondaryIdentity}
                  disabled={secondarySaving || !(secondaryIdentityForm.schoolName || '').trim()}
                  className="flex items-center gap-2 px-4 py-2 bg-blue-600 text-white rounded-md hover:bg-blue-700 disabled:opacity-50"
                >
                  {secondarySaving ? <Loader2 className="w-4 h-4 animate-spin" /> : <Save className="w-4 h-4" />}
                  Enregistrer l&apos;identité secondaire
                </button>
                {secondaryConfigured && (
                  <button
                    type="button"
                    onClick={handleDeleteSecondaryIdentity}
                    disabled={secondarySaving}
                    className="flex items-center gap-2 px-4 py-2 border border-red-300 text-red-700 rounded-md hover:bg-red-50 disabled:opacity-50"
                  >
                    <Trash2 className="w-4 h-4" />
                    Réutiliser l&apos;identité maternelle/primaire
                  </button>
                )}
              </div>
            </div>

            {/* Sauvegarde avec raison obligatoire */}
            <div className="bg-yellow-50 border border-yellow-200 rounded-lg p-4">
              <div className="flex items-start gap-3">
                <AlertCircle className="w-5 h-5 text-yellow-600 mt-0.5" />
                <div className="flex-1">
                  <p className="text-sm text-yellow-800 font-medium">Modification versionnée</p>
                  <p className="text-xs text-yellow-700 mb-2">Chaque modification crée une nouvelle version. Indiquez la raison du changement.</p>
                  <input
                    type="text"
                    className="w-full px-3 py-2 text-sm border border-yellow-300 rounded-md focus:ring-2 focus:ring-yellow-500"
                    placeholder="Raison de la modification (obligatoire)"
                    value={changeReason}
                    onChange={(e) => setChangeReason(e.target.value)}
                  />
                </div>
              </div>
              <div className="mt-3 flex justify-end">
                <button
                  onClick={handleSaveIdentity}
                  disabled={saving || !changeReason.trim()}
                  className="flex items-center gap-2 px-4 py-2 bg-blue-600 text-white rounded-md hover:bg-blue-700 disabled:opacity-50"
                >
                  {saving ? <Loader2 className="w-4 h-4 animate-spin" /> : <Save className="w-4 h-4" />}
                  Créer une nouvelle version
                </button>
              </div>
            </div>
          </div>
        );

      case 'academic-year':
        return (
          <>
          <div className="space-y-6">
            {/* Sélecteur d'établissement pour Plateforme Owner */}
            {isPlatformOwner && (
              <div className="bg-amber-50 border border-amber-200 rounded-lg p-4">
                <h3 className="text-sm font-semibold text-amber-900 mb-2">Établissement à gérer</h3>
                {!effectiveTenantId ? (
                  <>
                    <p className="text-sm text-amber-800 mb-3">
                      Sélectionnez un établissement pour voir et gérer ses années scolaires.
                    </p>
                    {loadingTenantsPO ? (
                      <div className="flex items-center gap-2 text-amber-700">
                        <Loader2 className="w-4 h-4 animate-spin" />
                        <span className="text-sm">Chargement des établissements…</span>
                      </div>
                    ) : availableTenantsForPO.length > 0 ? (
                      <select
                        className="w-full max-w-md px-3 py-2 border border-amber-300 rounded-md bg-white text-gray-900 focus:outline-none focus:ring-2 focus:ring-amber-500"
                        value=""
                        onChange={(e) => {
                          const id = e.target.value;
                          if (id) router.push(`${pathname}?tenant_id=${encodeURIComponent(id)}`);
                        }}
                      >
                        <option value="">— Choisir un établissement —</option>
                        {availableTenantsForPO.map((t) => (
                          <option key={t.tenantId} value={t.tenantId}>
                            {t.name || t.tenantId}
                          </option>
                        ))}
                      </select>
                    ) : (
                      <p className="text-sm text-amber-700">Aucun établissement accessible. Ajoutez <code className="bg-amber-100 px-1 rounded">?tenant_id=xxx</code> dans l’URL.</p>
                    )}
                  </>
                ) : (
                  <div className="flex flex-wrap items-center gap-2">
                    <span className="text-sm text-amber-800">
                      Établissement : <strong>{availableTenantsForPO.find((t) => t.tenantId === effectiveTenantId)?.name || effectiveTenantId}</strong>
                    </span>
                    <button
                      type="button"
                      onClick={() => router.push(pathname)}
                      className="text-sm text-amber-700 hover:text-amber-900 underline"
                    >
                      Changer
                    </button>
                  </div>
                )}
              </div>
            )}

            {/* Message si aucun établissement en contexte (non-PO) */}
            {!isPlatformOwner && !effectiveTenantId && (
              <div className="bg-amber-50 border border-amber-200 rounded-lg p-4">
                <p className="text-sm text-amber-800">
                  Contexte établissement manquant. Reconnectez-vous ou{' '}
                  <a href="/auth/login" className="font-medium text-amber-900 underline hover:no-underline">
                    sélectionnez un établissement
                  </a>
                  .
                </p>
              </div>
            )}

            {/* Carte Année active */}
            <div className="min-h-[140px] bg-blue-900 bg-gradient-to-r from-blue-900 to-blue-800 rounded-xl shadow-lg p-6 text-white">
                <div className="flex items-center gap-2 mb-1">
                <Calendar className="w-5 h-5 text-white/80 shrink-0" aria-hidden />
                <h3 className="text-lg font-bold">Année scolaire en cours</h3>
              </div>
              <p className="text-white/90 text-sm mb-4 ml-7">Contexte par défaut pour toutes les données (élèves, notes, finances, KPI)</p>
              {activeAcademicYear ? (
                <div className="flex flex-wrap items-center gap-6">
                  <div>
                    <div className="text-2xl font-bold">{activeAcademicYear.name}</div>
                    <div className="text-white/90 text-sm">{activeAcademicYear.label}</div>
                  </div>
                  <div className="flex flex-wrap gap-4 text-sm">
                    <span className="inline-flex items-center gap-1.5">
                      <CalendarDays className="w-4 h-4 text-white/80 shrink-0" aria-hidden />
                      <strong>Pré-rentrée :</strong>{' '}
                      {formatAcademicDate(activeAcademicYear.preEntryDate, { weekday: true })}
                    </span>
                    <span className="inline-flex items-center gap-1.5">
                      <CalendarDays className="w-4 h-4 text-white/80 shrink-0" aria-hidden />
                      <strong>Rentrée (début des activités pédagogiques) :</strong>{' '}
                      {formatAcademicDate(activeAcademicYear.officialStartDate ?? activeAcademicYear.startDate, { weekday: true })}
                    </span>
                    <span className="inline-flex items-center gap-1.5">
                      <CalendarDays className="w-4 h-4 text-white/80 shrink-0" aria-hidden />
                      <strong>Fin (dernier jour de classe) :</strong>{' '}
                      {formatAcademicDate(activeAcademicYear.endDate)}
                    </span>
                  </div>
                  {activeAcademicYear._count && (
                    <div className="inline-flex items-center gap-2 text-white/90 text-sm">
                      <UserCircle className="w-4 h-4 text-white/80 shrink-0" aria-hidden />
                      <span>{activeAcademicYear._count.students ?? 0} élèves</span>
                      <span className="text-white/70">·</span>
                      <School className="w-4 h-4 text-white/80 shrink-0" aria-hidden />
                      <span>{activeAcademicYear._count.classes ?? 0} classes</span>
                    </div>
                  )}
                </div>
              ) : (
                <div className="text-white/90 ml-7">
                  Aucune année active. Créez une année ou activez-en une dans l’historique ci-dessous.
                </div>
              )}
            </div>

            {/* Formulaire modification des dates */}
            {editingYearId && editingYearForm && (() => {
              const editingYear = activeAcademicYear?.id === editingYearId ? activeAcademicYear : academicYears.find((y: any) => y.id === editingYearId);
              return (
                <div className="bg-amber-50 border border-amber-200 rounded-lg shadow-sm p-5">
                  <h4 className="font-semibold text-gray-900 mb-1">
                    Modifier les dates — {editingYear?.name ?? editingYearId}
                  </h4>
                  <p className="text-sm text-gray-600 mb-4">Ajustez les dates ci-dessous puis cliquez sur Enregistrer.</p>
                  <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-4 mb-4">
                    <div>
                      <label className="block text-sm font-medium text-gray-700 mb-1">Pré-rentrée</label>
                      <input
                        type="date"
                        value={editingYearForm.preEntryDate}
                        onChange={(e) => setEditingYearForm({ ...editingYearForm, preEntryDate: e.target.value })}
                        className="w-full rounded-md border border-gray-300 px-3 py-2 text-sm"
                      />
                    </div>
                    <div>
                      <label className="block text-sm font-medium text-gray-700 mb-1">Rentrée officielle</label>
                      <input
                        type="date"
                        value={editingYearForm.officialStartDate}
                        onChange={(e) => setEditingYearForm({ ...editingYearForm, officialStartDate: e.target.value })}
                        className="w-full rounded-md border border-gray-300 px-3 py-2 text-sm"
                      />
                    </div>
                    <div>
                      <label className="block text-sm font-medium text-gray-700 mb-1">Début (activités)</label>
                      <input
                        type="date"
                        value={editingYearForm.startDate}
                        onChange={(e) => setEditingYearForm({ ...editingYearForm, startDate: e.target.value })}
                        className="w-full rounded-md border border-gray-300 px-3 py-2 text-sm"
                      />
                    </div>
                    <div>
                      <label className="block text-sm font-medium text-gray-700 mb-1">Fin (dernier jour)</label>
                      <input
                        type="date"
                        value={editingYearForm.endDate}
                        onChange={(e) => setEditingYearForm({ ...editingYearForm, endDate: e.target.value })}
                        className="w-full rounded-md border border-gray-300 px-3 py-2 text-sm"
                      />
                    </div>
                  </div>
                  <div className="flex items-center gap-2">
                    <button
                      type="button"
                      onClick={handleSaveAcademicYearDates}
                      disabled={editingYearBusy}
                      className="inline-flex items-center gap-1.5 px-3 py-1.5 text-sm bg-blue-600 text-white rounded-md hover:bg-blue-700 disabled:opacity-50"
                    >
                      {editingYearBusy ? <Loader2 className="w-4 h-4 animate-spin" aria-hidden /> : <Save className="w-4 h-4" aria-hidden />}
                      Enregistrer
                    </button>
                    <button
                      type="button"
                      onClick={handleCancelEditAcademicYearDates}
                      disabled={editingYearBusy}
                      className="inline-flex items-center gap-1.5 px-3 py-1.5 text-sm border border-gray-300 rounded-md text-gray-700 hover:bg-gray-100 disabled:opacity-50"
                    >
                      Annuler
                    </button>
                  </div>
                </div>
              );
            })()}

            {/* Confirmation critique */}
            {(academicYearAction === 'generate' || (academicYearAction && academicYearTargetId)) && (
              <div className="bg-gray-100 border border-gray-200 rounded-lg p-4 flex items-center justify-between">
                <div>
                  {academicYearAction === 'generate' && (
                    <p className="text-gray-900 font-medium">Générer la prochaine année scolaire ?</p>
                  )}
                  {academicYearAction === 'activate' && academicYearTargetId && (
                    <p className="text-gray-900 font-medium">Activer cette année ? Toutes les nouvelles données y seront rattachées.</p>
                  )}
                  {academicYearAction === 'close' && academicYearTargetId && (
                    <p className="text-gray-900 font-medium">Clôturer cette année ? Elle passera en lecture seule.</p>
                  )}
                </div>
                <div className="flex gap-2">
                  <button
                    onClick={handleCancelAcademicYearAction}
                    className="px-3 py-1.5 text-sm border border-gray-300 rounded-md text-gray-700 hover:bg-gray-200"
                  >
                    Annuler
                  </button>
                  <button
                    onClick={handleConfirmAcademicYearAction}
                    disabled={academicYearBusy}
                    className="px-3 py-1.5 text-sm bg-blue-600 text-white rounded-md hover:bg-blue-700 disabled:opacity-50"
                  >
                    {academicYearBusy ? 'En cours…' : 'Confirmer'}
                  </button>
                </div>
              </div>
            )}

            {/* Actions globales */}
            <div className="flex flex-wrap gap-3">
              <button
                type="button"
                onClick={handleGenerateNextAcademicYear}
                disabled={academicYearBusy}
                className="inline-flex items-center gap-2 px-4 py-2 bg-blue-600 text-white rounded-lg hover:bg-blue-700 disabled:opacity-50 text-sm font-medium shadow-sm"
              >
                <RefreshCw className="w-4 h-4 shrink-0" aria-hidden />
                Préparer la prochaine année
              </button>
            </div>

            {/* Historique des années */}
            <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-6 min-h-[200px]">
              <h3 className="text-lg font-semibold text-gray-900 mb-4 flex items-center gap-2">
                <History className="w-5 h-5 text-blue-600 shrink-0" aria-hidden />
                Historique des années
              </h3>
              {academicYears.length === 0 ? (
                <div className="text-center py-8 text-gray-500">
                  <Calendar className="w-12 h-12 mx-auto mb-4 text-gray-300" aria-hidden />
                  <p>Aucune année scolaire. Cliquez sur « Préparer la prochaine année » pour en créer une.</p>
                </div>
              ) : (
                <div className="space-y-3">
                  {academicYears.map((year) => (
                    <div
                      key={year.id}
                      className={`p-4 border rounded-lg flex flex-wrap items-center justify-between gap-3 ${
                        year.isActive ? 'border-blue-600 bg-blue-50' : year.isClosed ? 'border-gray-200 bg-gray-50' : 'border-gray-200 bg-white'
                      }`}
                    >
                      <div className="flex flex-wrap items-center gap-4">
                        <div className="flex items-center gap-2">
                          <CalendarDays className="w-5 h-5 text-blue-600 shrink-0 mt-0.5" aria-hidden />
                          <div>
                            <h4 className="font-semibold text-gray-900">{year.name}</h4>
                            <p className="text-sm text-gray-600">{year.label}</p>
                            <p className="text-xs text-gray-500 mt-1">
                              Pré-rentrée : {formatAcademicDate(year.preEntryDate)} · Rentrée : {formatAcademicDate(year.officialStartDate ?? year.startDate)} · Fin : {formatAcademicDate(year.endDate)}
                            </p>
                          </div>
                        </div>
                        <div className="flex items-center gap-2">
                          {year.isActive && (
                            <span className="inline-flex items-center gap-1 px-2 py-1 text-xs bg-blue-100 text-blue-800 rounded-full font-medium">
                              <CheckCircle className="w-3.5 h-3.5 shrink-0" aria-hidden />
                              Active
                            </span>
                          )}
                          {year.isClosed && (
                            <span className="inline-flex items-center gap-1 px-2 py-1 text-xs bg-gray-200 text-gray-700 rounded-full">
                              <Archive className="w-3.5 h-3.5 shrink-0" aria-hidden />
                              Clôturée
                            </span>
                          )}
                          {year._count && (
                            <span className="inline-flex items-center gap-1.5 text-xs text-gray-500">
                              <UserCircle className="w-3.5 h-3.5 shrink-0" aria-hidden />
                              {year._count.students ?? 0} élèves
                              <School className="w-3.5 h-3.5 shrink-0" aria-hidden />
                              {year._count.classes ?? 0} classes
                            </span>
                          )}
                        </div>
                      </div>
                        <button
                          type="button"
                          onClick={() => {
                            if (year.isActive) return;
                            setAcademicYearAction('activate');
                            setAcademicYearTargetId(year.id);
                          }}
                          disabled={academicYearBusy || year.isActive}
                          title={year.isActive ? 'Cette année est déjà active' : 'Rendre cette année active'}
                          className="inline-flex items-center gap-1.5 px-3 py-1.5 text-sm bg-blue-600 text-white rounded-md hover:bg-blue-700 disabled:opacity-50 disabled:cursor-not-allowed"
                        >
                          <CheckCircle className="w-3.5 h-3.5" aria-hidden />
                          Activer
                        </button>
                        <button
                          type="button"
                          onClick={() => {
                            if (year.isActive || year.isClosed) return;
                            setAcademicYearAction('close');
                            setAcademicYearTargetId(year.id);
                          }}
                          disabled={academicYearBusy || year.isActive || year.isClosed}
                          title={
                            year.isActive
                              ? 'Activez une autre année avant de clôturer celle-ci'
                              : year.isClosed
                                ? 'Cette année est déjà clôturée'
                                : 'Clôturer cette année (lecture seule)'
                          }
                          className="inline-flex items-center gap-1.5 px-3 py-1.5 text-sm border border-gray-300 rounded-md text-gray-700 hover:bg-gray-100 disabled:opacity-50 disabled:cursor-not-allowed"
                        >
                          <Archive className="w-3.5 h-3.5" aria-hidden />
                          Clôturer
                        </button>
                    </div>
                  ))}
                </div>
              )}
            </div>

            {/* Périodes académiques (trimestres / semestres) */}
            {academicYears.length > 0 && (
            <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-6">
                <h3 className="text-lg font-semibold text-gray-900 mb-2 flex items-center gap-2">
                  <CalendarRange className="w-5 h-5 text-blue-600 shrink-0" aria-hidden />
                  Périodes académiques
                </h3>
                <p className="text-sm text-gray-600 mb-4">
                  Définissez les trimestres, semestres ou séquences pour les notes, bulletins et statistiques. Une seule période peut être active à la fois.
                </p>
                <div className="mb-4">
                  <label className="block text-sm font-medium text-gray-700 mb-1">Année scolaire</label>
                  <select
                    value={periodYearId ?? ''}
                    onChange={(e) => {
                      setPeriodYearId(e.target.value || null);
                      setEditingPeriodId(null);
                      setEditingPeriodForm(null);
                    }}
                    className="w-full max-w-xs rounded-md border border-gray-300 px-3 py-2 text-sm"
                  >
                    <option value="">Sélectionner une année</option>
                    {academicYears.map((y: any) => (
                      <option key={y.id} value={y.id}>{y.name} — {y.label}</option>
                    ))}
                  </select>
                </div>
                {periodYearId && (
                  <>
                    {!showNewPeriodForm ? (
                      <button
                        type="button"
                        onClick={() => {
                          setShowNewPeriodForm(true);
                          setNewPeriodForm({
                            name: '',
                            type: 'TRIMESTER',
                            periodOrder: academicPeriods.length + 1,
                            startDate: academicYears.find((y: any) => y.id === periodYearId)?.startDate ? toInputDate(academicYears.find((y: any) => y.id === periodYearId).startDate) : '',
                            endDate: academicYears.find((y: any) => y.id === periodYearId)?.endDate ? toInputDate(academicYears.find((y: any) => y.id === periodYearId).endDate) : '',
                          });
                        }}
                        disabled={periodBusy}
                        className="inline-flex items-center gap-1.5 px-3 py-1.5 text-sm bg-blue-600 text-white rounded-md hover:bg-blue-700 disabled:opacity-50 mb-4"
                      >
                        <CalendarRange className="w-3.5 h-3.5" aria-hidden />
                        Ajouter une période
                      </button>
                    ) : (
                      <div className="border border-gray-200 rounded-lg p-4 mb-4 bg-gray-50">
                        <h4 className="font-medium text-gray-900 mb-3">Nouvelle période</h4>
                        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-3 mb-3">
                <div>
                            <label className="block text-xs font-medium text-gray-600 mb-1">Nom</label>
                  <input
                    type="text"
                              value={newPeriodForm.name}
                              onChange={(e) => setNewPeriodForm({ ...newPeriodForm, name: e.target.value })}
                              placeholder="ex. Trimestre 1"
                              className="w-full rounded border border-gray-300 px-2 py-1.5 text-sm"
                  />
                </div>
                <div>
                            <label className="block text-xs font-medium text-gray-600 mb-1">Type</label>
                  <select
                              value={newPeriodForm.type}
                              onChange={(e) => setNewPeriodForm({ ...newPeriodForm, type: e.target.value as settingsService.AcademicPeriodType })}
                              className="w-full rounded border border-gray-300 px-2 py-1.5 text-sm"
                            >
                              <option value="TRIMESTER">Trimestre</option>
                              <option value="SEMESTER">Semestre</option>
                              <option value="SEQUENCE">Séquence</option>
                              <option value="CUSTOM">Personnalisé</option>
                  </select>
                </div>
                <div>
                            <label className="block text-xs font-medium text-gray-600 mb-1">Ordre</label>
                            <input
                              type="number"
                              min={1}
                              value={newPeriodForm.periodOrder}
                              onChange={(e) => setNewPeriodForm({ ...newPeriodForm, periodOrder: parseInt(e.target.value, 10) || 1 })}
                              className="w-full rounded border border-gray-300 px-2 py-1.5 text-sm"
                            />
                          </div>
                          <div className="sm:col-span-2 lg:col-span-1" />
                          <div>
                            <label className="block text-xs font-medium text-gray-600 mb-1">Début</label>
                            <input
                              type="date"
                              value={newPeriodForm.startDate}
                              onChange={(e) => setNewPeriodForm({ ...newPeriodForm, startDate: e.target.value })}
                              className="w-full rounded border border-gray-300 px-2 py-1.5 text-sm"
                            />
                          </div>
                          <div>
                            <label className="block text-xs font-medium text-gray-600 mb-1">Fin</label>
                            <input
                              type="date"
                              value={newPeriodForm.endDate}
                              onChange={(e) => setNewPeriodForm({ ...newPeriodForm, endDate: e.target.value })}
                              className="w-full rounded border border-gray-300 px-2 py-1.5 text-sm"
                            />
                          </div>
                        </div>
                        <div className="flex gap-2">
                          <button
                            type="button"
                            onClick={handleCreatePeriod}
                            disabled={periodBusy}
                            className="inline-flex items-center gap-1.5 px-3 py-1.5 text-sm bg-blue-600 text-white rounded-md hover:bg-blue-700 disabled:opacity-50"
                          >
                            {periodBusy ? <Loader2 className="w-3.5 h-3.5 animate-spin" aria-hidden /> : <Save className="w-3.5 h-3.5" aria-hidden />}
                            Créer
                          </button>
                          <button
                            type="button"
                            onClick={() => setShowNewPeriodForm(false)}
                            disabled={periodBusy}
                            className="inline-flex items-center gap-1.5 px-3 py-1.5 text-sm border border-gray-300 rounded-md text-gray-700 hover:bg-gray-100"
                          >
                            Annuler
                          </button>
                        </div>
                      </div>
                    )}
                    {/* Bouton visible uniquement quand l'année sélectionnée n'a aucune période (trimestres/semestres) */}
                    {academicPeriods.length === 0 ? (
                      <div className="py-4 space-y-3">
                        <p className="text-sm text-gray-500">Aucune période pour cette année.</p>
                        <button
                          type="button"
                          onClick={handleCreateDefaultPeriods}
                          disabled={periodBusy}
                          className="inline-flex items-center gap-2 px-4 py-2 text-sm font-medium bg-blue-600 text-white rounded-md hover:bg-blue-700 disabled:opacity-50"
                        >
                          {periodBusy ? <Loader2 className="w-4 h-4 animate-spin" aria-hidden /> : <CalendarRange className="w-4 h-4" aria-hidden />}
                          Créer les 3 trimestres par défaut
                        </button>
                        <p className="text-xs text-gray-400">Ou ajoutez une période manuellement avec le bouton ci-dessus.</p>
                      </div>
                    ) : (
                      <div className="space-y-2">
                        {academicPeriods.map((p) => (
                          <div
                            key={p.id}
                            className={`p-3 border rounded-lg flex flex-wrap items-center justify-between gap-2 ${
                              p.isActive ? 'border-blue-600 bg-blue-50' : p.isClosed ? 'border-gray-200 bg-gray-50' : 'border-gray-200 bg-white'
                            }`}
                          >
                            {editingPeriodId === p.id && editingPeriodForm ? (
                              <div className="w-full space-y-3">
                                <h4 className="font-medium text-gray-900">Modifier la période</h4>
                                <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-3">
                                  <div>
                                    <label className="block text-xs font-medium text-gray-600 mb-1">Nom</label>
                                    <input
                                      type="text"
                                      value={editingPeriodForm.name}
                                      onChange={(e) => setEditingPeriodForm({ ...editingPeriodForm, name: e.target.value })}
                                      className="w-full rounded border border-gray-300 px-2 py-1.5 text-sm"
                                    />
                                  </div>
                                  <div>
                                    <label className="block text-xs font-medium text-gray-600 mb-1">Type</label>
                  <select
                                      value={editingPeriodForm.type}
                                      onChange={(e) => setEditingPeriodForm({ ...editingPeriodForm, type: e.target.value as settingsService.AcademicPeriodType })}
                                      className="w-full rounded border border-gray-300 px-2 py-1.5 text-sm"
                                    >
                                      <option value="TRIMESTER">Trimestre</option>
                                      <option value="SEMESTER">Semestre</option>
                                      <option value="SEQUENCE">Séquence</option>
                                      <option value="CUSTOM">Personnalisé</option>
                                    </select>
                                  </div>
                                  <div>
                                    <label className="block text-xs font-medium text-gray-600 mb-1">Ordre</label>
                                    <input
                                      type="number"
                                      min={1}
                                      value={editingPeriodForm.periodOrder}
                                      onChange={(e) => setEditingPeriodForm({ ...editingPeriodForm, periodOrder: parseInt(e.target.value, 10) || 1 })}
                                      className="w-full rounded border border-gray-300 px-2 py-1.5 text-sm"
                                    />
                                  </div>
                                  <div />
                                  <div>
                                    <label className="block text-xs font-medium text-gray-600 mb-1">Début</label>
                                    <input
                                      type="date"
                                      value={editingPeriodForm.startDate}
                                      onChange={(e) => setEditingPeriodForm({ ...editingPeriodForm, startDate: e.target.value })}
                                      className="w-full rounded border border-gray-300 px-2 py-1.5 text-sm"
                                    />
                                  </div>
                                  <div>
                                    <label className="block text-xs font-medium text-gray-600 mb-1">Fin</label>
                                    <input
                                      type="date"
                                      value={editingPeriodForm.endDate}
                                      onChange={(e) => setEditingPeriodForm({ ...editingPeriodForm, endDate: e.target.value })}
                                      className="w-full rounded border border-gray-300 px-2 py-1.5 text-sm"
                                    />
                                  </div>
                                </div>
                                <div className="flex gap-2">
                                  <button
                                    type="button"
                                    onClick={handleSavePeriodEdit}
                                    disabled={periodBusy}
                                    className="inline-flex items-center gap-1.5 px-3 py-1.5 text-sm bg-blue-600 text-white rounded-md hover:bg-blue-700 disabled:opacity-50"
                                  >
                                    {periodBusy ? <Loader2 className="w-3.5 h-3.5 animate-spin" aria-hidden /> : <Save className="w-3.5 h-3.5" aria-hidden />}
                                    Enregistrer
                                  </button>
                                  <button
                                    type="button"
                                    onClick={handleCancelEditPeriod}
                                    disabled={periodBusy}
                                    className="inline-flex items-center gap-1.5 px-3 py-1.5 text-sm border border-gray-300 rounded-md text-gray-700 hover:bg-gray-100"
                                  >
                                    Annuler
                                  </button>
                                </div>
                              </div>
                            ) : (
                              <>
                                <div className="flex items-center gap-2">
                                  <span className="font-medium text-gray-900">{p.name}</span>
                                  <span className="text-xs text-gray-500">
                                    {p.type === 'TRIMESTER' ? 'Trimestre' : p.type === 'SEMESTER' ? 'Semestre' : p.type === 'SEQUENCE' ? 'Séquence' : 'Personnalisé'}
                                  </span>
                                  <span className="text-xs text-gray-600">
                                    {toInputDate(p.startDate) || p.startDate} → {toInputDate(p.endDate) || p.endDate}
                                  </span>
                                  {p.isActive && (
                                    <span className="inline-flex items-center gap-1 px-1.5 py-0.5 text-xs bg-blue-100 text-blue-800 rounded font-medium">
                                      <CheckCircle className="w-3 h-3" aria-hidden /> Active
                                    </span>
                                  )}
                                  {p.isClosed && (
                                    <span className="inline-flex items-center gap-1 px-1.5 py-0.5 text-xs bg-gray-200 text-gray-700 rounded">
                                      <Lock className="w-3 h-3" aria-hidden /> Clôturée
                                    </span>
                                  )}
                                </div>
                                <div className="flex items-center gap-1">
                                  <button
                                    type="button"
                                    onClick={() => handleStartEditPeriod(p)}
                                    disabled={periodBusy || p.isClosed}
                                    title={p.isClosed ? 'Période clôturée : modification impossible' : 'Modifier nom, type, ordre et dates'}
                                    className="inline-flex items-center gap-1 px-2 py-1 text-xs border border-gray-300 rounded text-gray-700 hover:bg-gray-100 disabled:opacity-50 disabled:cursor-not-allowed"
                                  >
                                    Modifier
                                  </button>
                                  <button
                                    type="button"
                                    onClick={() => handleActivatePeriod(p.id)}
                                    disabled={periodBusy || p.isActive || p.isClosed}
                                    title={p.isClosed ? 'Période clôturée' : p.isActive ? 'Déjà active' : 'Activer cette période'}
                                    className="inline-flex items-center gap-1 px-2 py-1 text-xs bg-blue-600 text-white rounded hover:bg-blue-700 disabled:opacity-50 disabled:cursor-not-allowed"
                                  >
                                    Activer
                                  </button>
                                  <button
                                    type="button"
                                    onClick={() => handleClosePeriod(p.id)}
                                    disabled={periodBusy || p.isClosed}
                                    title={p.isClosed ? 'Déjà clôturée' : 'Clôturer (bloque les modifications notes/absences)'}
                                    className="inline-flex items-center gap-1 px-2 py-1 text-xs border border-gray-300 rounded text-gray-700 hover:bg-gray-100 disabled:opacity-50 disabled:cursor-not-allowed"
                                  >
                                    Clôturer
                                  </button>
                                </div>
                              </>
                            )}
                          </div>
                        ))}
                      </div>
                    )}
                  </>
                )}
              </div>
            )}
          </div>

          {/* ⭐ Section Calendrier scolaire (fusionnée depuis l'onglet séparé) */}
          <div className="mt-6">
            <SchoolCalendarConfigSection tenantId={effectiveTenantId} showToast={showToast} />
          </div>
        </>);

      case 'school-calendar':
        // ⭐ Fusionné dans 'academic-year' — rediriger
        return null;

      case 'admin-structure':
        // ⭐ Supprimé : la structure administrative est désormais gérée
        //    dans le module RH → onglet "Administration". Rediriger vers null
        //    pour les anciens signets (l'utilisateur doit utiliser le module RH).
        return null;

      // ⭐ Cachets et Tampons déplacé vers le module RH → onglet "Administration".
      //    La génération des cachets (circulaire, rectangulaire, nominatif) se fait
      //    maintenant directement depuis l'espace administration du module RH,
      //    avec le moteur de rendu professionnel (effet encre SVG).
      case 'departments':
        return null;

      case 'structure':
        const levels = educationStructure?.levels ?? [];
        const allGrades = allGradesFromStructure;
        const isSecondCycleSecondary = (g: any) => g?.level?.name === 'SECONDAIRE' && g?.cycle?.name === '2nd cycle';
        const selectedGradeForClassroom = newClassroomGradeId ? allGrades.find((g: any) => g.id === newClassroomGradeId) : null;
        const selectedGradeForBulk = bulkGradeId ? allGrades.find((g: any) => g.id === bulkGradeId) : null;
        const showSeriesReminderAdd = !!selectedGradeForClassroom && isSecondCycleSecondary(selectedGradeForClassroom);
        const showSeriesReminderBulk = !!selectedGradeForBulk && isSecondCycleSecondary(selectedGradeForBulk);
        return (
          <div className="space-y-6">
            {/* ⭐ 2026-11-17 — BANDEAU D'ERREUR PERSISTANT de l'onglet Structure :
                refus de suppression de classe officielle / série avec la raison
                exacte (élèves inscrits, sections liées…). Remplace le toast de 4 s
                que l'école ne voyait pas → « la suppression ne fonctionne pas ». */}
            {structureError && (
              <div className="bg-red-50 border border-red-300 rounded-lg p-4 flex items-start gap-3" role="alert">
                <AlertCircle className="w-5 h-5 text-red-600 flex-shrink-0 mt-0.5" />
                <div className="flex-1 text-sm text-red-800">
                  <p className="font-semibold">Action refusée</p>
                  <p className="mt-1">{structureError}</p>
                </div>
                <button
                  type="button"
                  onClick={() => setStructureError(null)}
                  className="text-red-500 hover:text-red-700 p-1"
                  title="Fermer"
                  aria-label="Fermer l'avertissement"
                >
                  <X className="w-4 h-4" />
                </button>
              </div>
            )}
            {/* ═════════════════════════════════════════════════════════════
                ⭐ MODE D'ADMINISTRATION — Fusion Maternelle + Primaire
                Toggle pour notifier au système que les niveaux Maternelle et
                Primaire sont fusionnés (même staff gère les 2 niveaux).
                Ce mode est consommé par :
                  - SchoolLevelSelector (affiche "Maternelle + Primaire" groupé)
                  - UnifiedAdministrationWorkspace (HR — filtre par levelIds)
                  - LevelScopeGuard (backend — étend l'accès MAT↔PRI)
                  - StaffAdminAssignment (valide le code MAT_PRI)
                Secondaire reste TOUJOURS séparé.
                ═══════════════════════════════════════════════════════════════ */}
            <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-6">
              <div className="flex items-center gap-2 mb-1">
                <GitMerge className="w-5 h-5 text-amber-600" />
                <h3 className="text-lg font-semibold text-gray-900">Mode d'administration</h3>
              </div>
              <p className="text-sm text-gray-600 mb-4">
                Définissez comment l'administration de votre école est organisée. Ce choix affecte le sélecteur de niveau, le module RH (affectation du personnel) et les permissions d'accès aux données.
              </p>

              {adminStructure.loading && (
                <div className="flex items-center gap-2 text-sm text-gray-500 mb-3">
                  <Loader2 className="w-4 h-4 animate-spin" />
                  Chargement du mode d'administration…
                </div>
              )}

              {adminStructure.error && (
                <div className="flex items-start gap-2 p-3 mb-3 rounded-lg bg-red-50 border border-red-200 text-sm text-red-700">
                  <AlertCircle className="w-4 h-4 mt-0.5 flex-shrink-0" />
                  <span>{adminStructure.error}</span>
                </div>
              )}

              <div className="grid grid-cols-1 md:grid-cols-2 gap-3 mb-4">
                {/* Option SEPARATE */}
                <button
                  type="button"
                  onClick={() => adminStructure.setMode('SEPARATE').catch(() => {})}
                  disabled={adminStructure.loading || adminStructure.mode === 'SEPARATE'}
                  className={`text-left p-4 rounded-lg border-2 transition relative ${
                    adminStructure.mode === 'SEPARATE'
                      ? 'border-blue-500 bg-blue-50'
                      : 'border-gray-200 bg-white hover:border-gray-300'
                  } ${adminStructure.loading ? 'opacity-60 cursor-not-allowed' : 'cursor-pointer'}`}
                >
                  <div className="flex items-start gap-3">
                    <Split className={`w-6 h-6 flex-shrink-0 ${adminStructure.mode === 'SEPARATE' ? 'text-blue-600' : 'text-gray-400'}`} />
                    <div className="flex-1">
                      <div className="font-semibold text-gray-900 mb-1">Niveaux séparés</div>
                      <p className="text-xs text-gray-600 leading-relaxed">
                        Chaque niveau (Maternelle, Primaire, Secondaire) a sa propre administration : directeur, secrétaire, secrétaire-comptable, etc.
                      </p>
                    </div>
                  </div>
                  {adminStructure.mode === 'SEPARATE' && (
                    <CheckCircle className="absolute top-3 right-3 w-5 h-5 text-blue-600" />
                  )}
                </button>

                {/* Option FUSED_MATERNELLE_PRIMAIRE */}
                <button
                  type="button"
                  onClick={() => adminStructure.setMode('FUSED_MATERNELLE_PRIMAIRE').catch(() => {})}
                  disabled={adminStructure.loading || adminStructure.mode === 'FUSED_MATERNELLE_PRIMAIRE'}
                  className={`text-left p-4 rounded-lg border-2 transition relative ${
                    adminStructure.mode === 'FUSED_MATERNELLE_PRIMAIRE'
                      ? 'border-amber-500 bg-amber-50'
                      : 'border-gray-200 bg-white hover:border-gray-300'
                  } ${adminStructure.loading ? 'opacity-60 cursor-not-allowed' : 'cursor-pointer'}`}
                >
                  <div className="flex items-start gap-3">
                    <GitMerge className={`w-6 h-6 flex-shrink-0 ${adminStructure.mode === 'FUSED_MATERNELLE_PRIMAIRE' ? 'text-amber-600' : 'text-gray-400'}`} />
                    <div className="flex-1">
                      <div className="font-semibold text-gray-900 mb-1">
                        Maternelle + Primaire fusionnés
                      </div>
                      <p className="text-xs text-gray-600 leading-relaxed">
                        Un même staff (directeur, secrétaire, secrétaire-comptable…) gère simultanément la Maternelle ET le Primaire. Le Secondaire reste toujours séparé.
                      </p>
                    </div>
                  </div>
                  {adminStructure.mode === 'FUSED_MATERNELLE_PRIMAIRE' && (
                    <CheckCircle className="absolute top-3 right-3 w-5 h-5 text-amber-600" />
                  )}
                </button>
              </div>

              {/* Info banner */}
              <div className="flex items-start gap-2 p-3 rounded-lg bg-sky-50 border border-sky-200 text-xs text-sky-800">
                <Info className="w-4 h-4 mt-0.5 flex-shrink-0" />
                <div>
                  <p className="font-semibold mb-1">Aperçu des unités administratives</p>
                  {adminStructure.groups.length > 0 ? (
                    <div className="flex flex-wrap gap-1.5 mt-1">
                      {adminStructure.groups.map((g) => (
                        <span
                          key={g.unit}
                          className={`inline-flex items-center gap-1 px-2 py-0.5 rounded text-xs font-medium ${
                            g.unit === 'MAT_PRI'
                              ? 'bg-amber-100 text-amber-800 border border-amber-200'
                              : g.unit === 'SEC'
                              ? 'bg-violet-100 text-violet-800 border border-violet-200'
                              : 'bg-slate-100 text-slate-700 border border-slate-200'
                          }`}
                        >
                          {g.unit === 'MAT_PRI' && <GitMerge className="w-3 h-3" />}
                          {g.label}
                        </span>
                      ))}
                    </div>
                  ) : (
                    <p className="text-slate-500">Aucune unité configurée — initialisez d'abord la structure pédagogique ci-dessous.</p>
                  )}
                  <p className="mt-2 text-slate-600">
                    Le sélecteur de niveau (en haut de chaque module) affichera automatiquement « Maternelle + Primaire » groupé lorsque le mode fusionné est actif.
                  </p>
                </div>
              </div>
            </div>

            <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-6">
              <h3 className="text-lg font-semibold text-gray-900 mb-1">Structure pédagogique</h3>
              <p className="text-sm text-gray-600 mb-2">
                Hiérarchie académique officielle (élèves, notes, bulletins et ORION en dépendent) :
              </p>
              <p className="text-xs text-gray-500 mb-4">
                École → Année scolaire → Niveau (Maternelle / Primaire / Secondaire) → Cycle → Classe officielle (CE1, 6ème…) → Section physique (CE1 A, CE1 B, 6ème 2…).
              </p>
              {levels.length === 0 ? (
                <div className="py-6 text-center">
                  <p className="text-gray-600 mb-4">Aucune structure. Initialisez les niveaux, cycles et classes pédagogiques par défaut.</p>
                  <button
                    type="button"
                    onClick={handleInitializeEducationStructure}
                    disabled={structureBusy}
                    className="inline-flex items-center gap-2 px-4 py-2 bg-blue-600 text-white rounded-md hover:bg-blue-700 disabled:opacity-50"
                  >
                    {structureBusy ? <Loader2 className="w-4 h-4 animate-spin" /> : <GraduationCap className="w-4 h-4" />}
                    Initialiser la structure par défaut
                  </button>
                </div>
              ) : (
                <div className="space-y-4">
                  {levels.map((level: any) => (
                    <div key={level.id} className={`border rounded-lg overflow-hidden ${level.isEnabled ? 'border-gray-200 bg-white' : 'border-gray-100 bg-gray-50'}`}>
                      <div className="flex items-center justify-between px-4 py-3 bg-gray-50 border-b">
                        <span className="font-semibold text-gray-900">{level.name}</span>
                        <button
                          type="button"
                          onClick={() => handleSetEducationLevelEnabled(level.id, !level.isEnabled, level.name)}
                          disabled={structureBusy}
                          className="p-1"
                        >
                          {level.isEnabled ? (
                            <ToggleRight className="w-6 h-6 text-green-600" aria-label="Désactiver le niveau" />
                          ) : (
                            <ToggleLeft className="w-6 h-6 text-gray-400" aria-label="Activer le niveau" />
                          )}
                        </button>
                      </div>
                      {level.isEnabled && level.cycles?.length > 0 && (
                        <div className="p-3 space-y-2">
                          {level.cycles.map((cycle: any) => (
                            <div key={cycle.id} className="ml-2">
                              <div className="text-sm font-medium text-gray-700 mb-1">{cycle.name}</div>
                              <div className="flex flex-wrap gap-2 ml-2">
                                {(cycle.grades || []).map((grade: any) => {
                                  const gradeEnabled = grade.isEnabled !== false;
                                  // ⭐ Pour le niveau SECONDAIRE, on affiche un toggle individuel
                                  //    sur chaque classe (6e, 5e, 2nde, etc.) pour permettre
                                  //    à l'école de n'activer que les classes réellement disponibles.
                                  const isSecondary = level.name === 'SECONDAIRE';
                                  return (
                                    <span
                                      key={grade.id}
                                      className={`inline-flex items-center gap-1.5 flex-wrap rounded ${gradeEnabled ? '' : 'opacity-40'}`}
                                    >
                                      <span
                                        className={`inline-flex items-center px-2 py-0.5 rounded text-sm ${
                                          gradeEnabled
                                            ? 'bg-blue-50 text-blue-800'
                                            : 'bg-gray-100 text-gray-500 line-through'
                                        }`}
                                      >
                                        {formatGradeLabel(grade.name)}
                                      </span>
                                      {grade.series && (
                                        <span
                                          className="inline-flex items-center px-1.5 py-0.5 rounded bg-amber-50 text-amber-800 text-xs font-medium"
                                          title="Série"
                                        >
                                          Série {grade.series.code}
                                        </span>
                                      )}
                                      {isSecondary && (
                                        <button
                                          type="button"
                                          onClick={() => handleSetEducationGradeEnabled(grade.id, !gradeEnabled)}
                                          disabled={structureBusy}
                                          className="p-0.5"
                                          title={gradeEnabled ? 'Désactiver cette classe' : 'Activer cette classe'}
                                        >
                                          {gradeEnabled ? (
                                            <ToggleRight className="w-5 h-5 text-green-600" aria-label="Désactiver la classe" />
                                          ) : (
                                            <ToggleLeft className="w-5 h-5 text-gray-400" aria-label="Activer la classe" />
                                          )}
                                        </button>
                                      )}
                                    </span>
                                  );
                                })}
                              </div>
                            </div>
                          ))}
                          {level.name === 'SECONDAIRE' && (
                            <p className="text-xs text-gray-500 ml-2 mt-1">
                              💡 Par défaut, seules les classes du 1er cycle (6ème → 3ème) sont activées ;
                              celles du 2nd cycle (2nde, 1ère, Terminale) sont désactivées — activez uniquement
                              les classes/séries réellement disponibles dans votre école. Les classes désactivées
                              n'apparaîtront pas dans les listes déroulantes.
                            </p>
                          )}
                        </div>
                      )}
                    </div>
                  ))}
                </div>
              )}
            </div>

            {/* ─── Séries du 2nd cycle secondaire (CRUD) ───
                Permet à l'utilisateur d'ajouter/supprimer des séries (G1, G2, F1-F4, etc.).
                L'ajout crée automatiquement les 3 grades (2nde X, 1ère X, Terminale X).
                Ces séries sont ensuite disponibles dans le dropdown "Série" de la section
                "Classe officielle" ci-dessous. */}
            {levels.length > 0 && levels.some((l: any) => l.name === 'SECONDAIRE' && l.isEnabled) && (
              <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-6">
                <div className="flex items-center justify-between mb-2">
                  <h3 className="text-lg font-semibold text-gray-900">Séries du 2nd cycle secondaire</h3>
                  <span className="inline-flex items-center px-2 py-0.5 rounded-full text-[10px] font-medium bg-amber-50 text-amber-700 border border-amber-200">
                    {educationSeriesList.length} série(s)
                  </span>
                </div>
                <p className="text-sm text-gray-600 mb-4">
                  Catalogue des séries du 2nd cycle (A1, A2, B, C, D, G1, G2, F1–F4…). L'ajout d'une série crée automatiquement les 3 grades correspondants (2nde X, 1ère X, Terminale X) qui seront disponibles pour créer les classes officielles ci-dessous.
                </p>

                {/* Liste des séries existantes */}
                <div className="flex flex-wrap gap-2 mb-4">
                  {educationSeriesList.length === 0 ? (
                    <p className="text-sm text-gray-500 italic">Aucune série. Ajoutez-en ci-dessous.</p>
                  ) : (
                    educationSeriesList.map((s: any) => (
                      <div
                        key={s.id}
                        className="inline-flex items-center gap-2 px-3 py-1.5 rounded-full bg-amber-50 border border-amber-200 text-amber-900"
                        title={s.name || `Série ${s.code}`}
                      >
                        <span className="font-bold text-sm">{s.code}</span>
                        {s.name && s.name !== `Série ${s.code}` && (
                          <span className="text-xs text-amber-700 truncate max-w-[200px]">— {s.name.replace(/^Série\s+/, '')}</span>
                        )}
                        <button
                          type="button"
                          onClick={() => handleDeleteSeries(s.id, s.code)}
                          disabled={seriesBusy}
                          className="ml-1 text-amber-500 hover:text-red-600 disabled:opacity-50"
                          title={`Supprimer la série ${s.code}`}
                        >
                          <X className="w-3.5 h-3.5" />
                        </button>
                      </div>
                    ))
                  )}
                </div>

                {/* Formulaire d'ajout d'une série */}
                <div className="border-t border-gray-100 pt-4">
                  <div className="text-xs font-medium text-gray-700 mb-2 uppercase tracking-wide">Ajouter une série</div>
                  <div className="flex flex-wrap items-end gap-3">
                    <div>
                      <label className="block text-xs text-gray-600 mb-1">Code *</label>
                      <input
                        type="text"
                        value={newSeriesCode}
                        onChange={(e) => setNewSeriesCode(e.target.value.toUpperCase().replace(/[^A-Z0-9]/g, ''))}
                        placeholder="ex. G1, F2"
                        maxLength={6}
                        className="rounded border border-gray-300 px-3 py-1.5 text-sm w-24 uppercase"
                        disabled={seriesBusy}
                      />
                    </div>
                    <div className="flex-1 min-w-[200px]">
                      <label className="block text-xs text-gray-600 mb-1">Nom (optionnel)</label>
                      <input
                        type="text"
                        value={newSeriesName}
                        onChange={(e) => setNewSeriesName(e.target.value)}
                        placeholder="ex. Série G1 (Génie Civil)"
                        className="rounded border border-gray-300 px-3 py-1.5 text-sm w-full"
                        disabled={seriesBusy}
                      />
                    </div>
                    <button
                      type="button"
                      onClick={handleCreateSeries}
                      disabled={seriesBusy || !newSeriesCode.trim()}
                      className="inline-flex items-center gap-1.5 px-4 py-2 bg-amber-600 text-white rounded-md text-sm font-medium hover:bg-amber-700 disabled:opacity-50"
                    >
                      {seriesBusy ? <Loader2 className="w-4 h-4 animate-spin" /> : <Plus className="w-4 h-4" />}
                      Ajouter la série
                    </button>
                  </div>
                  <p className="text-[11px] text-gray-500 mt-2">
                    💡 La série sera créée dans le cycle « 2nd cycle » du niveau SECONDAIRE, avec 3 grades (2nde {newSeriesCode || 'X'}, 1ère {newSeriesCode || 'X'}, Terminale {newSeriesCode || 'X'}), créés désactivés par défaut. Activez-les dans la structure ci-dessus, puis créez les classes officielles ci-dessous.
                  </p>
                </div>
              </div>
            )}

            {levels.length > 0 && (
              <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-6">
                <h3 className="text-lg font-semibold text-gray-900 mb-2">Classe officielle (par année)</h3>
                <p className="text-sm text-gray-600 mb-4">
                  Déclarez les classes officielles (CE1, CM2, 6ème…) pour chaque année scolaire. Une classe officielle correspond à un grade défini dans la structure pédagogique ci-dessus. Pour subdiviser une classe en sections A/B/C (ex : « CE1 A », « CE1 B »), utilisez la section « Sections par classe » plus bas.
                </p>
                <div className="mb-4">
                  <label className="block text-sm font-medium text-gray-700 mb-1">Année scolaire</label>
                  <select
                    value={structureYearIdOrActive ?? ''}
                    onChange={(e) => setStructureYearId(e.target.value || null)}
                    className="w-full max-w-xs rounded-md border border-gray-300 px-3 py-2 text-sm"
                  >
                    <option value="">Sélectionner une année</option>
                    {academicYears.map((y: any) => (
                      <option key={y.id} value={y.id}>{y.name}</option>
                    ))}
                  </select>
                </div>
                {structureYearIdOrActive && (
                  <>
                    <div className="flex flex-wrap items-center gap-3 mb-4">
                      <select
                        value={newClassroomGradeId ?? ''}
                        onChange={(e) => setNewClassroomGradeId(e.target.value || null)}
                        className="rounded-md border border-gray-300 px-3 py-2 text-sm"
                      >
                        <option value="">Classe officielle (grade)</option>
                        {groupedGradesForSelect.map((grp) => (
                          <optgroup key={grp.label} label={grp.label}>
                            {grp.grades.map((g) => (
                              <option key={g.id} value={g.id} className={g.disabled ? 'text-gray-400' : ''}>
                                {formatGradeLabel(g.name)}{g.disabled ? ' (désactivée)' : ''}
                              </option>
                            ))}
                          </optgroup>
                        ))}
                      </select>
                      <input
                        type="text"
                        value={newClassroomName}
                        onChange={(e) => setNewClassroomName(e.target.value)}
                        placeholder="ex. CE1, 6ème, Terminale D"
                        className="rounded-md border border-gray-300 px-3 py-2 text-sm w-56"
                      />
                        <button
                        type="button"
                        onClick={handleCreateEducationClassroom}
                        disabled={!!(structureBusy || !newClassroomGradeId || !newClassroomName.trim() || (showSeriesReminderAdd && !selectedGradeForClassroom?.series?.code && !selectedSecondCycleSeriesCode))}
                        className="inline-flex items-center gap-1.5 px-3 py-2 text-sm bg-blue-600 text-white rounded-md hover:bg-blue-700 disabled:opacity-50"
                      >
                        {structureBusy ? <Loader2 className="w-4 h-4 animate-spin" /> : <Save className="w-4 h-4" />}
                        Ajouter la classe officielle
                      </button>
                    </div>
                    {showSeriesReminderAdd && (
                      <div className="mb-4">
                        <label className="block text-sm font-medium text-gray-700 mb-1">Série (2nd cycle secondaire) <span className="text-amber-600">*</span></label>
                        <select
                          value={selectedGradeForClassroom?.series?.code ?? selectedSecondCycleSeriesCode ?? ''}
                          onChange={(e) => {
                            const code = e.target.value;
                            if (!selectedGradeForClassroom) return;
                            if (!code) {
                              setSelectedSecondCycleSeriesCode('');
                              return;
                            }
                            const base = selectedGradeForClassroom.name.split(' ')[0];
                            const newGrade = allGrades.find(
                              (g: any) => g?.level?.name === 'SECONDAIRE' && g?.cycle?.name === '2nd cycle' && g.name.startsWith(base) && g.series?.code === code
                            );
                            if (newGrade) {
                              setNewClassroomGradeId(newGrade.id);
                              setSelectedSecondCycleSeriesCode('');
                            } else {
                              setSelectedSecondCycleSeriesCode(code);
                            }
                          }}
                          className="rounded-md border border-amber-300 bg-amber-50/50 px-3 py-2 text-sm w-48"
                        >
                          <option value="">Choisir la série</option>
                          {secondCycleSeriesOptions.map((s: any) => (
                            <option key={s.code} value={s.code}>{s.code} — {s.name ?? s.code}</option>
                          ))}
                        </select>
                        <p className="text-xs text-gray-500 mt-1">Obligatoire pour le 2nd cycle secondaire (A1, A2, B, C, D).</p>
                      </div>
                    )}
                    <div className="flex flex-wrap gap-2 mb-4">
                      <button
                        type="button"
                        onClick={() => setShowBulkOfficialClasses(!showBulkOfficialClasses)}
                        className="inline-flex items-center gap-1.5 px-3 py-1.5 text-sm border border-blue-300 bg-blue-50 text-blue-700 rounded-md hover:bg-blue-100"
                      >
                        <Layers className="w-3.5 h-3.5" />
                        Sélection multiple
                      </button>
                      <button
                        type="button"
                        onClick={handleDuplicateEducationClassrooms}
                        disabled={structureBusy || academicYears.length < 2}
                        className="inline-flex items-center gap-1.5 px-3 py-1.5 text-sm border border-gray-300 rounded-md text-gray-700 hover:bg-gray-100 disabled:opacity-50"
                      >
                        <RefreshCw className="w-3.5 h-3.5" />
                        Dupliquer les classes vers l&apos;année suivante
                      </button>
                    </div>
                    {showBulkOfficialClasses && (
                      <div className="mb-4 p-4 bg-blue-50 rounded-lg border border-blue-200">
                        <div className="flex items-center justify-between mb-3">
                          <h4 className="text-sm font-semibold text-gray-700">
                            Sélectionnez les classes officielles à créer
                          </h4>
                          <span className="text-xs text-gray-500">
                            {selectedGradeIds.size} sélectionnée(s)
                          </span>
                        </div>
                        <div className="space-y-3 max-h-72 overflow-y-auto bg-white rounded-md p-3 border border-gray-200">
                          {groupedGradesForSelect.map((grp) => {
                            const groupAllSelected = grp.grades.every((g) => selectedGradeIds.has(g.id));
                            const groupSomeSelected = grp.grades.some((g) => selectedGradeIds.has(g.id));
                            return (
                              <div key={grp.label}>
                                <label className="flex items-center gap-2 mb-1.5 cursor-pointer">
                                  <input
                                    type="checkbox"
                                    checked={groupAllSelected}
                                    ref={(el) => {
                                      if (el) el.indeterminate = groupSomeSelected && !groupAllSelected;
                                    }}
                                    onChange={() => toggleAllGradesInGroup(grp)}
                                    className="w-4 h-4 rounded border-gray-300 text-blue-600 focus:ring-blue-500"
                                  />
                                  <span className="text-xs font-bold uppercase tracking-wide text-gray-700">
                                    {grp.label}
                                  </span>
                                </label>
                                <div className="grid grid-cols-2 sm:grid-cols-3 md:grid-cols-4 gap-1.5 pl-6">
                                  {grp.grades.map((g) => (
                                    <label
                                      key={g.id}
                                      className={`flex items-center gap-2 px-2 py-1 rounded text-sm cursor-pointer transition-colors ${
                                        selectedGradeIds.has(g.id)
                                          ? 'bg-blue-100 text-blue-800 font-medium'
                                          : 'text-gray-700 hover:bg-gray-50'
                                      }`}
                                    >
                                      <input
                                        type="checkbox"
                                        checked={selectedGradeIds.has(g.id)}
                                        onChange={() => toggleGradeSelection(g.id)}
                                        className="w-3.5 h-3.5 rounded border-gray-300 text-blue-600 focus:ring-blue-500"
                                      />
                                      {formatGradeLabel(g.name)}
                                      {g.disabled && (
                                        <span className="text-[10px] text-gray-400 italic">(désactivée)</span>
                                      )}
                                    </label>
                                  ))}
                                </div>
                              </div>
                            );
                          })}
                        </div>
                        <div className="flex items-center justify-between mt-3">
                          <button
                            type="button"
                            onClick={() => {
                              if (selectedGradeIds.size === allGradesFromStructure.length) {
                                setSelectedGradeIds(new Set());
                              } else {
                                setSelectedGradeIds(new Set(allGradesFromStructure.map((g) => g.id)));
                              }
                            }}
                            className="text-xs font-semibold text-blue-700 hover:underline"
                          >
                            {selectedGradeIds.size === allGradesFromStructure.length
                              ? 'Tout désélectionner'
                              : 'Tout sélectionner'}
                          </button>
                          <div className="flex gap-2">
                            <button
                              type="button"
                              onClick={() => {
                                setShowBulkOfficialClasses(false);
                                setSelectedGradeIds(new Set());
                              }}
                              className="px-3 py-1.5 text-sm border border-gray-300 rounded-md text-gray-700 hover:bg-gray-100"
                            >
                              Annuler
                            </button>
                            <button
                              type="button"
                              onClick={handleBulkCreateOfficialClasses}
                              disabled={structureBusy || selectedGradeIds.size === 0}
                              className="inline-flex items-center gap-1.5 px-4 py-1.5 text-sm bg-blue-600 text-white rounded-md hover:bg-blue-700 disabled:opacity-50"
                            >
                              {structureBusy ? <Loader2 className="w-4 h-4 animate-spin" /> : <Save className="w-4 h-4" />}
                              Enregistrer ({selectedGradeIds.size})
                            </button>
                          </div>
                        </div>
                      </div>
                    )}
                    {sortedClassrooms.length === 0 ? (
                      <p className="text-sm text-gray-500 py-4">Aucune classe officielle pour cette année. Ajoutez-en ci-dessus ou utilisez « Sélection multiple ».</p>
                    ) : (
                      <div className="space-y-4">
                        {groupedClassroomsByLevelCycle.map((group: any) => {
                          // Couleur du header selon le niveau
                          const headerColor =
                            group.key === 'MATERNELLE' ? 'bg-pink-50 border-pink-200 text-pink-900' :
                            group.key === 'PRIMAIRE' ? 'bg-blue-50 border-blue-200 text-blue-900' :
                            group.key.startsWith('SECONDAIRE|1er') ? 'bg-purple-50 border-purple-200 text-purple-900' :
                            group.key.startsWith('SECONDAIRE|2nd') ? 'bg-indigo-50 border-indigo-200 text-indigo-900' :
                            'bg-gray-50 border-gray-200 text-gray-900';
                          return (
                            <div key={group.key} className="border border-gray-200 rounded-lg overflow-hidden">
                              {/* Header du groupe (niveau + cycle) */}
                              <div className={`px-4 py-2 border-b font-semibold text-sm flex items-center justify-between ${headerColor}`}>
                                <span>
                                  {group.levelLabel}
                                  {group.cycleLabel && (
                                    <span className="ml-2 text-xs font-normal opacity-80">— {group.cycleLabel}</span>
                                  )}
                                </span>
                                <span className="text-[10px] font-normal opacity-70">
                                  {group.classrooms.length} classe(s)
                                </span>
                              </div>
                              {/* Tableau des classes de ce groupe */}
                              <div className="overflow-x-auto">
                                <table className="min-w-full text-sm">
                                  <thead>
                                    <tr className="bg-gray-50 border-b border-gray-200">
                                      <th className="text-left py-2 px-3 font-medium text-gray-700">Nom</th>
                                      <th className="text-left py-2 px-3 font-medium text-gray-700">Classe pédagogique</th>
                                      <th className="text-left py-2 px-3 font-medium text-gray-700 w-20">Série</th>
                                      {/* ⭐ Dépendances qui bloquent la suppression (informé AVANT la tentative) */}
                                      <th className="text-left py-2 px-3 font-medium text-gray-700">Élèves / Sections</th>
                                      <th className="text-right py-2 px-3 font-medium text-gray-700">Actions</th>
                                    </tr>
                                  </thead>
                                  <tbody>
                                    {group.classrooms.map((c: any) => (
                                      <tr key={c.id} className="border-b border-gray-100 last:border-0">
                                        <td className="py-2 px-3">
                                          {editingClassroomId === c.id ? (
                                            <input
                                              type="text"
                                              value={editingClassroomName}
                                              onChange={(e) => setEditingClassroomName(e.target.value)}
                                              className="rounded border border-gray-300 px-2 py-1 w-full max-w-[140px]"
                                              autoFocus
                                            />
                                          ) : (
                                            <span className="font-medium">{formatGradeLabel(c.name)}</span>
                                          )}
                                        </td>
                                        <td className="py-2 px-3 text-gray-600">{formatGradeLabel(c.grade?.name) || '—'}</td>
                                        <td className="py-2 px-3 text-gray-600">
                                          {editingClassroomId === c.id &&
                                          c.grade?.level?.name === 'SECONDAIRE' &&
                                          c.grade?.cycle?.name === '2nd cycle' ? (
                                            <select
                                              value={editingClassroomSeriesCode}
                                              onChange={(e) => setEditingClassroomSeriesCode(e.target.value)}
                                              className="rounded border border-gray-300 px-2 py-1 text-sm min-w-[4rem] w-24 bg-white cursor-pointer focus:ring-2 focus:ring-blue-500 focus:border-blue-500"
                                              aria-label="Série"
                                            >
                                              <option value="">—</option>
                                              {(secondCycleSeriesOptions.length > 0 ? secondCycleSeriesOptions : SECOND_CYCLE_SERIES_FALLBACK).map((s: any) => (
                                                <option key={s.code} value={s.code}>{s.code}</option>
                                              ))}
                                            </select>
                                          ) : (
                                            c.grade?.series?.code ?? '—'
                                          )}
                                        </td>
                                        {/* ⭐ Dépendances de la classe officielle — rendent le refus de
                                            suppression PRÉVISIBLE (le backend refuse si > 0). */}
                                        <td className="py-2 px-3">
                                          {(c.linkedStudentEnrollmentsCount ?? 0) > 0 || (c.linkedSectionsCount ?? 0) > 0 ? (
                                            <div className="flex flex-wrap gap-1">
                                              {(c.linkedStudentEnrollmentsCount ?? 0) > 0 && (
                                                <span className="inline-flex items-center px-1.5 py-0.5 rounded bg-amber-100 text-amber-800 text-[10px] font-semibold whitespace-nowrap"
                                                      title="Des élèves sont inscrits sur cette classe officielle — la suppression sera refusée jusqu'à leur réaffectation">
                                                  {c.linkedStudentEnrollmentsCount} élève{c.linkedStudentEnrollmentsCount > 1 ? 's' : ''}
                                                </span>
                                              )}
                                              {(c.linkedSectionsCount ?? 0) > 0 && (
                                                <span className="inline-flex items-center px-1.5 py-0.5 rounded bg-blue-100 text-blue-800 text-[10px] font-semibold whitespace-nowrap"
                                                      title="Des sections physiques (A/B/C…) sont liées — supprimez-les d'abord dans « Sections par classe »">
                                                  {c.linkedSectionsCount} section{c.linkedSectionsCount > 1 ? 's' : ''}
                                                </span>
                                              )}
                                            </div>
                                          ) : (
                                            <span className="text-[10px] text-emerald-600 font-semibold" title="Aucun élève ni section — la suppression définitive est possible">
                                              supprimable
                                            </span>
                                          )}
                                        </td>
                                        <td className="py-2 px-3 text-right">
                                          {editingClassroomId === c.id ? (
                                            <span className="flex items-center justify-end gap-1">
                                              <button
                                                type="button"
                                                onClick={handleUpdateEducationClassroom}
                                                disabled={structureBusy}
                                                className="text-blue-600 hover:underline text-xs disabled:opacity-50"
                                              >
                                                Enregistrer
                                              </button>
                                              <button
                                                type="button"
                                                onClick={() => { setEditingClassroomId(null); setEditingClassroomName(''); setEditingClassroomCapacity(''); setEditingClassroomSeriesCode(''); }}
                                                className="text-gray-500 hover:underline text-xs"
                                              >
                                                Annuler
                                              </button>
                                            </span>
                                          ) : (
                                            <span className="flex items-center justify-end gap-2">
                                              <button
                                                type="button"
                                                onClick={() => {
                                                  setEditingClassroomId(c.id);
                                                  setEditingClassroomName(c.name ?? '');
                                                  setEditingClassroomCapacity(c.capacity ?? '');
                                                  setEditingClassroomSeriesCode(c.grade?.series?.code ?? '');
                                                }}
                                                disabled={structureBusy}
                                                className="text-gray-500 hover:text-blue-600 disabled:opacity-50"
                                                title="Modifier"
                                              >
                                                <Pencil className="w-3.5 h-3.5" />
                                              </button>
                                              <button
                                                type="button"
                                                onClick={() => handleArchiveEducationClassroom(c.id)}
                                                disabled={structureBusy}
                                                className="text-gray-500 hover:text-amber-600 disabled:opacity-50 text-xs"
                                                title="Archiver (désactiver sans supprimer)"
                                              >
                                                Archiver
                                              </button>
                                              <button
                                                type="button"
                                                onClick={() => handleDeleteEducationClassroom(c.id, c.name ?? '')}
                                                disabled={structureBusy}
                                                className="text-gray-500 hover:text-red-600 disabled:opacity-50"
                                                title={
                                                  (c.linkedStudentEnrollmentsCount ?? 0) > 0
                                                    ? `Supprimer définitivement — refusé actuellement : ${c.linkedStudentEnrollmentsCount} élève(s) inscrit(s). Réaffectez-les d'abord à une autre classe.`
                                                    : (c.linkedSectionsCount ?? 0) > 0
                                                      ? `Supprimer définitivement — refusé actuellement : ${c.linkedSectionsCount} section(s) liée(s). Supprimez-les d'abord.`
                                                      : 'Supprimer définitivement'
                                                }
                                              >
                                                <Trash2 className="w-3.5 h-3.5" />
                                              </button>
                                            </span>
                                          )}
                                        </td>
                                      </tr>
                                    ))}
                                  </tbody>
                                </table>
                              </div>
                            </div>
                          );
                        })}
                      </div>
                    )}
                  </>
                )}
              </div>
            )}

            {/* ─── SECTIONS PAR CLASSE (subdivisions A/B/C, table `classes`) ─── */}
            {levels.length > 0 && (
              <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-6">
                <div className="flex items-start justify-between mb-2">
                  <div>
                    <h3 className="text-lg font-semibold text-gray-900 mb-1">Sections par classe</h3>
                    <p className="text-sm text-gray-600">
                      Subdivisions physiques des classes officielles (ex : « CE1 A », « CE1 B »). Chaque classe officielle a au moins une section, créée automatiquement. Les élèves, bulletins et affectations enseignants se font au niveau des sections.
                    </p>
                  </div>
                  <div className="flex gap-2">
                    <button
                      type="button"
                      onClick={() => setShowBulkSections(!showBulkSections)}
                      disabled={sectionsBusy || !structureYearIdOrActive}
                      className="text-xs font-semibold px-3 py-1.5 rounded-md border border-gray-300 bg-white text-gray-700 hover:bg-gray-100 disabled:opacity-50"
                      title="Créer plusieurs sections d'un coup (ex : CE1 A, CE1 B, CE1 C)"
                    >
                      Création multiple
                    </button>
                    <button
                      type="button"
                      onClick={handleSyncSections}
                      disabled={sectionsBusy || !structureYearIdOrActive}
                      className="text-xs font-semibold px-3 py-1.5 rounded-md border border-blue-300 bg-blue-50 text-blue-700 hover:bg-blue-100 disabled:opacity-50"
                      title="Recréer les sections manquantes pour chaque classe officielle"
                    >
                      Synchroniser
                    </button>
                  </div>
                </div>

                {/* Création multiple de sections */}
                {showBulkSections && (
                  <div className="mt-4 mb-4 p-4 bg-blue-50 rounded-md border border-blue-200">
                    <h4 className="text-sm font-semibold text-gray-700 mb-3">Créer plusieurs sections d&apos;un coup</h4>
                    <div className="flex flex-wrap items-center gap-3">
                      <select
                        value={bulkSectionAcademicClassId ?? ''}
                        onChange={(e) => setBulkSectionAcademicClassId(e.target.value || null)}
                        className="rounded-md border border-gray-300 px-3 py-2 text-sm"
                      >
                        <option value="">Classe officielle</option>
                        {academicClassesForSections.map((c: any) => (
                          <option key={c.id} value={c.id}>{c.label}</option>
                        ))}
                      </select>
                      <label className="flex items-center gap-2 text-sm">
                        <span>Nombre :</span>
                        <input
                          type="number"
                          min={1}
                          max={30}
                          value={bulkSectionCount}
                          onChange={(e) => setBulkSectionCount(Math.min(30, Math.max(1, parseInt(e.target.value, 10) || 1)))}
                          className="rounded-md border border-gray-300 px-2 py-1.5 w-16 text-sm"
                        />
                      </label>
                      <label className="flex items-center gap-2 text-sm">
                        <span>Suffixe :</span>
                        <select
                          value={bulkSectionSuffixType}
                          onChange={(e) => setBulkSectionSuffixType(e.target.value as 'letters' | 'numbers')}
                          className="rounded-md border border-gray-300 px-2 py-1.5 text-sm"
                        >
                          <option value="letters">Lettres (A, B, C…)</option>
                          <option value="numbers">Chiffres (1, 2, 3…)</option>
                        </select>
                      </label>
                      <input
                        type="number"
                        min={1}
                        placeholder="Capacité (opt.)"
                        value={bulkSectionCapacity}
                        onChange={(e) => setBulkSectionCapacity(e.target.value === '' ? '' : parseInt(e.target.value, 10) || '')}
                        className="rounded-md border border-gray-300 px-2 py-1.5 w-28 text-sm"
                      />
                      <button
                        type="button"
                        onClick={handleBulkCreateSections}
                        disabled={sectionsBusy || !bulkSectionAcademicClassId}
                        className="inline-flex items-center gap-1.5 px-3 py-2 text-sm bg-blue-600 text-white rounded-md hover:bg-blue-700 disabled:opacity-50"
                      >
                        {sectionsBusy ? 'Création…' : `Créer les ${bulkSectionCount} sections`}
                      </button>
                    </div>
                    <p className="text-xs text-gray-500 mt-2">
                      Ex. classe officielle CE1, 3 sections, lettres → CE1 A, CE1 B, CE1 C
                    </p>
                  </div>
                )}

                {/* Formulaire d'ajout d'une section */}
                <div className="mt-4 mb-4 p-4 bg-gray-50 rounded-md border border-gray-200">
                  <h4 className="text-sm font-semibold text-gray-700 mb-2">Ajouter une section</h4>
                  <div className="grid grid-cols-1 sm:grid-cols-4 gap-3">
                    <div>
                      <label className="block text-xs font-medium text-gray-600 mb-1">Classe officielle</label>
                      <select
                        value={newSectionAcademicClassId ?? ''}
                        onChange={(e) => setNewSectionAcademicClassId(e.target.value || null)}
                        className="w-full rounded-md border border-gray-300 px-2 py-1.5 text-sm"
                      >
                        <option value="">Choisir…</option>
                        {academicClassesForSections.map((c: any) => (
                          <option key={c.id} value={c.id}>{c.label}</option>
                        ))}
                      </select>
                    </div>
                    <div>
                      <label className="block text-xs font-medium text-gray-600 mb-1">Nom de la section</label>
                      <input
                        type="text"
                        placeholder="ex : CE1 A"
                        value={newSectionName}
                        onChange={(e) => setNewSectionName(e.target.value)}
                        className="w-full rounded-md border border-gray-300 px-2 py-1.5 text-sm"
                      />
                    </div>
                    <div>
                      <label className="block text-xs font-medium text-gray-600 mb-1">Code (optionnel)</label>
                      <input
                        type="text"
                        placeholder="ex : CE1_A"
                        value={newSectionCode}
                        onChange={(e) => setNewSectionCode(e.target.value)}
                        className="w-full rounded-md border border-gray-300 px-2 py-1.5 text-sm"
                      />
                    </div>
                    <div>
                      <label className="block text-xs font-medium text-gray-600 mb-1">Capacité</label>
                      <input
                        type="number"
                        min={1}
                        placeholder="—"
                        value={newSectionCapacity}
                        onChange={(e) => setNewSectionCapacity(e.target.value === '' ? '' : parseInt(e.target.value, 10) || '')}
                        className="w-full rounded-md border border-gray-300 px-2 py-1.5 text-sm"
                      />
                    </div>
                  </div>
                  <div className="mt-3 flex justify-end">
                    <button
                      type="button"
                      onClick={handleCreateClassSection}
                      disabled={sectionsBusy}
                      className="text-sm font-semibold px-4 py-1.5 rounded-md bg-blue-600 text-white hover:bg-blue-700 disabled:opacity-50"
                    >
                      {sectionsBusy ? 'Création…' : 'Ajouter la section'}
                    </button>
                  </div>
                </div>

                {/* Liste des sections groupées par niveau/cycle puis par classe officielle
                    (table avec édition). Répartition visuelle identique à celle des
                    classes officielles : Maternelle / Primaire / Secondaire 1er cycle /
                    Secondaire 2nd cycle, avec ordre canonique des classes au sein de
                    chaque groupe. */}
                {sectionsByOfficialClass.length === 0 ? (
                  <p className="text-sm text-gray-500 py-4">
                    {structureYearIdOrActive
                      ? 'Aucune section pour cette année. Utilisez « Synchroniser » pour créer une section par défaut par classe officielle, ou ajoutez-en manuellement ci-dessus.'
                      : 'Sélectionnez une année scolaire.'}
                  </p>
                ) : (
                  <div className="space-y-4">
                    {groupedSectionsByLevelCycle.map((group: any) => {
                      // Couleur du header selon le niveau (identique aux classes officielles)
                      const headerColor =
                        group.key === 'MATERNELLE' ? 'bg-pink-50 border-pink-200 text-pink-900' :
                        group.key === 'PRIMAIRE' ? 'bg-blue-50 border-blue-200 text-blue-900' :
                        group.key.startsWith('SECONDAIRE|1er') ? 'bg-purple-50 border-purple-200 text-purple-900' :
                        group.key.startsWith('SECONDAIRE|2nd') ? 'bg-indigo-50 border-indigo-200 text-indigo-900' :
                        'bg-gray-50 border-gray-200 text-gray-900';
                      const totalSections = group.items.reduce((sum: number, it: any) => sum + it.sections.length, 0);
                      return (
                        <div key={group.key} className="border border-gray-200 rounded-lg overflow-hidden">
                          {/* Header du groupe (niveau + cycle) */}
                          <div className={`px-4 py-2 border-b font-semibold text-sm flex items-center justify-between ${headerColor}`}>
                            <span>
                              {group.levelLabel}
                              {group.cycleLabel && (
                                <span className="ml-2 text-xs font-normal opacity-80">— {group.cycleLabel}</span>
                              )}
                            </span>
                            <span className="text-[10px] font-normal opacity-70">
                              {group.items.length} classe(s) · {totalSections} section(s)
                            </span>
                          </div>
                          {/* Sous-groupes : une carte par classe officielle */}
                          <div className="p-3 space-y-3 bg-gray-50/30">
                            {group.items.map(({ officialClass, sections }: any) => (
                              <div key={officialClass?.id || 'none'} className="border border-gray-200 rounded-md overflow-hidden bg-white">
                                <div className="bg-slate-50 px-3 py-2 border-b border-gray-200">
                                  <h5 className="text-sm font-semibold text-gray-800">
                                    {officialClass?.name || 'Classe inconnue'}
                                    <span className="ml-2 text-xs font-normal text-gray-500">
                                      {sections.length} section{sections.length > 1 ? 's' : ''}
                                    </span>
                                  </h5>
                                </div>
                                <table className="min-w-full text-sm">
                                  <thead>
                                    <tr className="bg-white text-left text-xs font-semibold uppercase tracking-wide text-gray-500 border-b border-gray-100">
                                      <th className="px-3 py-2 w-1/3">Nom</th>
                                      <th className="px-3 py-2 w-1/4">Code</th>
                                      <th className="px-3 py-2 w-1/6">Capacité</th>
                                      <th className="px-3 py-2 text-right w-1/6">Actions</th>
                                    </tr>
                                  </thead>
                                  <tbody>
                                    {sections.map((s: any) => (
                                      <tr key={s.id} className="border-b border-gray-50 last:border-0 hover:bg-slate-50/60">
                                        <td className="px-3 py-2">
                                          {editingSectionId === s.id ? (
                                            <input
                                              type="text"
                                              value={editingSectionName}
                                              onChange={(e) => setEditingSectionName(e.target.value)}
                                              className="rounded border border-gray-300 px-2 py-1 w-full text-sm"
                                              autoFocus
                                            />
                                          ) : (
                                            <span className="font-medium text-gray-800">{s.name}</span>
                                          )}
                                        </td>
                                        <td className="px-3 py-2 text-gray-600">
                                          {editingSectionId === s.id ? (
                                            <input
                                              type="text"
                                              value={editingSectionCode}
                                              onChange={(e) => setEditingSectionCode(e.target.value)}
                                              className="rounded border border-gray-300 px-2 py-1 w-full text-sm"
                                            />
                                          ) : (
                                            <span className="font-mono text-xs">{s.code || '—'}</span>
                                          )}
                                        </td>
                                        <td className="px-3 py-2 text-gray-600">
                                          {editingSectionId === s.id ? (
                                            <input
                                              type="number"
                                              min={1}
                                              value={editingSectionCapacity}
                                              onChange={(e) => setEditingSectionCapacity(e.target.value === '' ? '' : parseInt(e.target.value, 10) || '')}
                                              placeholder="—"
                                              className="rounded border border-gray-300 px-2 py-1 w-20 text-sm"
                                            />
                                          ) : (
                                            <span>{s.capacity != null ? s.capacity : '—'}</span>
                                          )}
                                        </td>
                                        <td className="px-3 py-2 text-right">
                                          {editingSectionId === s.id ? (
                                            <span className="flex items-center justify-end gap-2">
                                              <button
                                                type="button"
                                                onClick={() => handleUpdateClassSection(s.id)}
                                                disabled={sectionsBusy}
                                                className="text-xs font-semibold text-blue-600 hover:underline disabled:opacity-50"
                                              >
                                                Enregistrer
                                              </button>
                                              <button
                                                type="button"
                                                onClick={() => {
                                                  setEditingSectionId(null);
                                                  setEditingSectionName('');
                                                  setEditingSectionCode('');
                                                  setEditingSectionCapacity('');
                                                }}
                                                className="text-xs font-semibold text-gray-500 hover:underline"
                                              >
                                                Annuler
                                              </button>
                                            </span>
                                          ) : (
                                            <span className="flex items-center justify-end gap-3">
                                              <button
                                                type="button"
                                                onClick={() => {
                                                  setEditingSectionId(s.id);
                                                  setEditingSectionName(s.name || '');
                                                  setEditingSectionCode(s.code || '');
                                                  setEditingSectionCapacity(s.capacity ?? '');
                                                }}
                                                disabled={sectionsBusy}
                                                className="text-xs font-semibold text-blue-600 hover:underline disabled:opacity-50"
                                              >
                                                Modifier
                                              </button>
                                              <button
                                                type="button"
                                                onClick={() => handleDeleteClassSection(s.id, s.name)}
                                                disabled={sectionsBusy}
                                                className="text-xs font-semibold text-red-600 hover:underline disabled:opacity-50"
                                              >
                                                Supprimer
                                              </button>
                                            </span>
                                          )}
                                        </td>
                                      </tr>
                                    ))}
                                  </tbody>
                                </table>
                              </div>
                            ))}
                          </div>
                        </div>
                      );
                    })}
                  </div>
                )}
              </div>
            )}
          </div>
        );

      case 'bilingual':
        const migrationNeeded = bilingualMigrationNeeded ?? bilingualSettings?.migrationRequired ?? false;
        const wantsToEnable = bilingualForm.isEnabled && !bilingualSettings?.isEnabled;
        return (
          <div className="space-y-6">
            <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-6">
              <h3 className="text-lg font-semibold text-gray-800 mb-2">Option bilingue</h3>
              <p className="text-sm text-gray-600 mb-4">
                Mode académique structurant : mêmes élèves et classes, mais matières, notes, bulletins et statistiques séparés en français et anglais. Impacte la structure pédagogique, les matières, les notes, les bulletins, les tableaux d&apos;honneur, la tarification et ORION.
              </p>

              {/* Avertissement critique à l'activation */}
              {wantsToEnable && (
                <div className="mb-4 p-4 bg-amber-50 border border-amber-200 rounded-lg">
                  <p className="text-sm font-medium text-amber-900 flex items-start gap-2">
                    <AlertCircle className="w-5 h-5 shrink-0 mt-0.5" />
                    <span>
                      L&apos;activation du bilingue déclenche un supplément tarifaire et peut nécessiter une migration si vous avez déjà des matières ou notes. Vous ne pourrez pas désactiver le bilingue tant que des données anglaises existent.
                    </span>
                  </p>
                  {migrationNeeded && (
                    <label className="mt-3 flex items-center gap-2 text-sm text-amber-800 cursor-pointer">
                      <input
                        type="checkbox"
                        checked={!!bilingualForm.billingImpactAcknowledged}
                        onChange={(e) => setBilingualForm({ ...bilingualForm, billingImpactAcknowledged: e.target.checked })}
                        className="rounded border-amber-300"
                      />
                      J&apos;ai pris connaissance de l&apos;impact sur la facturation et de la migration éventuelle.
                    </label>
                  )}
                </div>
              )}

              <div className="space-y-4">
                {/* ⭐ Toggle principal — Activer le mode bilingue */}
                <div className="flex items-center justify-between p-4 border border-gray-200 rounded-lg">
                  <div>
                    <h4 className="font-semibold text-gray-800">Activer le mode bilingue</h4>
                    <p className="text-sm text-gray-600">
                      Séparation pédagogique automatique FR / EN (matières, bulletins, statistiques)
                    </p>
                  </div>
                  <button
                    onClick={() => setBilingualForm({ ...bilingualForm, isEnabled: !bilingualForm.isEnabled })}
                    className="p-2"
                  >
                    {bilingualForm.isEnabled ? (
                      <ToggleRight className="w-6 h-6 text-green-600" />
                    ) : (
                      <ToggleLeft className="w-6 h-6 text-gray-400" />
                    )}
                  </button>
                </div>

                {/* ⭐ Info sur ce qui se passe automatiquement quand le bilingue est activé */}
                {bilingualForm.isEnabled && (
                  <div className="p-4 bg-blue-50 border border-blue-200 rounded-lg">
                    <h4 className="text-sm font-semibold text-blue-900 mb-2 flex items-center gap-2">
                      <Info className="w-4 h-4" />
                      Ce qui se passe automatiquement
                    </h4>
                    <ul className="text-sm text-blue-800 space-y-1 list-disc list-inside">
                      <li>Séparation automatique des <strong>matières anglophones</strong> et <strong>francophones</strong></li>
                      <li><strong>Bulletins séparés</strong> par piste linguistique (FR et EN)</li>
                      <li>Création automatique de la <strong>structure EN miroir</strong> (Nursery 1/2, Primary 1-6) dans l&apos;onglet Structure</li>
                      <li>Espace Pédagogique EN dédié (Scheme of Work, Attendance, etc.)</li>
                    </ul>
                  </div>
                )}

                {/* ⭐ Section OTP — affichée quand l'utilisateur veut activer le bilingue
                     ET qu'il n'est pas encore activé (isEnabled = false en DB) */}
                {bilingualForm.isEnabled && !bilingualSettings?.isEnabled && (
                  <div className="p-4 bg-amber-50 border border-amber-300 rounded-lg space-y-3">
                    <h4 className="text-sm font-semibold text-amber-900 flex items-center gap-2">
                      <Shield className="w-4 h-4" />
                      Activation sécurisée par code OTP
                    </h4>
                    <p className="text-sm text-amber-800">
                      Le mode bilingue est <strong>payant</strong>. Pour l&apos;activer, vous devez
                      effectuer le paiement auprès de <strong>YEHI OR Tech</strong>, puis saisir le
                      code OTP ci-dessous. Le code est envoyé par email à YEHI OR Tech après votre demande.
                    </p>

                    {/* Bouton pour demander un OTP */}
                    <div className="flex items-center gap-3 flex-wrap">
                      <button
                        type="button"
                        onClick={async () => {
                          try {
                            setRequestingOtp(true);
                            await settingsService.requestBilingualOtp(effectiveTenantId ?? undefined);
                            showToast('success', 'Code OTP envoyé à YEHI OR Tech (s.akpovitohou@gmail.com). Contactez-les après paiement pour obtenir le code.');
                            // Recharger le statut OTP
                            const status = await settingsService.getBilingualExpiryStatus(effectiveTenantId ?? undefined);
                            setBilingualExpiryStatus(status);
                          } catch (e: any) {
                            showToast('error', e.message ?? 'Erreur lors de l\'envoi du code OTP');
                          } finally {
                            setRequestingOtp(false);
                          }
                        }}
                        disabled={requestingOtp}
                        className="flex items-center gap-2 px-4 py-2 bg-amber-600 text-white rounded-md hover:bg-amber-700 disabled:opacity-50 text-sm font-medium"
                      >
                        {requestingOtp ? <Loader2 className="w-4 h-4 animate-spin" /> : <Mail className="w-4 h-4" />}
                        Demander un code OTP
                      </button>
                      {bilingualExpiryStatus?.otpPending && (
                        <span className="text-xs text-amber-700">
                          Code OTP en attente (valable 30 min)
                        </span>
                      )}
                    </div>

                    {/* Champ pour saisir le code OTP */}
                    <div className="flex items-center gap-2">
                      <input
                        type="text"
                        inputMode="numeric"
                        maxLength={6}
                        placeholder="Code OTP (6 chiffres)"
                        value={bilingualOtpInput}
                        onChange={(e) => setBilingualOtpInput(e.target.value.replace(/\D/g, '').substring(0, 6))}
                        className="w-48 px-3 py-2 border border-amber-300 rounded-md text-center text-lg tracking-widest font-bold focus:outline-none focus:ring-2 focus:ring-amber-500"
                      />
                      <span className="text-xs text-amber-700">
                        Saisissez le code reçu de YEHI OR Tech
                      </span>
                    </div>
                  </div>
                )}

                {/* ⭐ Section expiration — affichée quand le bilingue est activé */}
                {bilingualForm.isEnabled && bilingualSettings?.isEnabled && (
                  <div className={`p-4 rounded-lg border ${
                    bilingualExpiryStatus?.isExpired
                      ? 'bg-red-50 border-red-300'
                      : (bilingualExpiryStatus?.daysUntilExpiry ?? 999) <= 30
                      ? 'bg-amber-50 border-amber-300'
                      : 'bg-emerald-50 border-emerald-200'
                  }`}>
                    <h4 className={`text-sm font-semibold mb-2 flex items-center gap-2 ${
                      bilingualExpiryStatus?.isExpired ? 'text-red-900' :
                      (bilingualExpiryStatus?.daysUntilExpiry ?? 999) <= 30 ? 'text-amber-900' : 'text-emerald-900'
                    }`}>
                      <Clock className="w-4 h-4" />
                      {bilingualExpiryStatus?.isExpired
                        ? 'Mode bilingue expiré'
                        : (bilingualExpiryStatus?.daysUntilExpiry ?? 999) <= 30
                        ? 'Expiration prochaine'
                        : 'Mode bilingue actif'}
                    </h4>
                    {bilingualExpiryStatus?.isExpired ? (
                      <p className="text-sm text-red-800">
                        Votre mode bilingue a expiré. Veuillez demander un nouveau code OTP pour le réactiver.
                      </p>
                    ) : bilingualExpiryStatus?.expiresAt ? (
                      <p className="text-sm">
                        {(() => {
                          const days = bilingualExpiryStatus?.daysUntilExpiry ?? 0;
                          const expires = new Date(bilingualExpiryStatus.expiresAt).toLocaleDateString('fr-FR');
                          if (days <= 30) {
                            return <span className="text-amber-800">Expire le <strong>{expires}</strong> (dans {days} jour{days > 1 ? 's' : ''}). Pensez à renouveler avant la rentrée scolaire.</span>;
                          }
                          return <span className="text-emerald-800">Expire le <strong>{expires}</strong> (dans {days} jours).</span>;
                        })()}
                      </p>
                    ) : null}
                  </div>
                )}
              </div>

              {/* Impact tarifaire */}
              {bilingualForm.isEnabled && bilingualBillingImpact && ((bilingualBillingImpact.monthly ?? 0) > 0 || (bilingualBillingImpact.annual ?? 0) > 0) && (
                <div className="mt-4 p-4 bg-blue-50 border border-blue-200 rounded-lg">
                  <h4 className="text-sm font-semibold text-blue-900 mb-2">Impact sur la facturation</h4>
                  <p className="text-sm text-blue-800">
                    Supplément option bilingue :{' '}
                    {(bilingualBillingImpact.monthly ?? 0) > 0 && (
                      <>
                        <strong>{Number(bilingualBillingImpact.monthly).toLocaleString('fr-FR')} F CFA / mois</strong>
                        {' de référence, ou '}
                      </>
                    )}
                    <strong>{Number(bilingualBillingImpact.annual ?? 0).toLocaleString('fr-FR')} F CFA / an</strong>
                    {(bilingualBillingImpact.monthsFree ?? 0) > 0 && (bilingualBillingImpact.monthly ?? 0) > 0 && (
                      <>
                        {' — soit '}
                        <strong>{bilingualBillingImpact.monthsFree} mois offerts</strong>
                        {' (12 × '}{Number(bilingualBillingImpact.monthly).toLocaleString('fr-FR')}{' = '}
                        {Number((bilingualBillingImpact.monthly ?? 0) * 12).toLocaleString('fr-FR')}{' F CFA)'}
                      </>
                    )}
                    .
                  </p>
                  <p className="text-xs text-blue-600 mt-1.5">
                    Tarif facturé annuellement (contrat Article 4), paramétré par YEHI OR Tech depuis le back-office.
                  </p>
                </div>
              )}

              {migrationNeeded && bilingualSettings?.migrationRequired && (
                <div className="mt-4 p-4 bg-yellow-50 border border-yellow-200 rounded-lg space-y-2">
                  <p className="text-sm text-yellow-800">
                    <AlertCircle className="w-4 h-4 inline mr-2" />
                    Une migration est requise pour activer le bilingue avec vos données existantes (matières ou notes déjà présentes).
                  </p>
                  {bilingualSettings?.migrationStatus === 'PENDING' && (
                    <button
                      type="button"
                      onClick={async () => {
                        try {
                          setSaving(true);
                          const res = await settingsService.startBilingualMigration(effectiveTenantId ?? undefined);
                          showToast('success', res?.message ?? `Migration terminée. ${res?.migrated?.subjects ?? 0} matières, ${res?.migrated?.examScores ?? 0} notes.`);
                          const [updated, impact] = await Promise.all([
                            settingsService.getBilingualSettings(effectiveTenantId ?? undefined),
                            settingsService.getBilingualBillingImpact(effectiveTenantId ?? undefined).catch(() => null),
                          ]);
                          setBilingualSettings(updated);
                          setBilingualForm(updated || {});
                          setBilingualMigrationNeeded(false);
                          if (impact) setBilingualBillingImpact(impact);
                        } catch (e: any) {
                          showToast('error', e.message ?? 'Erreur migration');
                        } finally {
                          setSaving(false);
                        }
                      }}
                      disabled={saving}
                      className="inline-flex items-center gap-1.5 px-3 py-1.5 text-sm bg-amber-600 text-white rounded-md hover:bg-amber-700 disabled:opacity-50"
                    >
                      {saving ? <Loader2 className="w-4 h-4 animate-spin" /> : null}
                      Lancer la migration (marquer les données en FR)
                    </button>
                  )}
                </div>
              )}
              <div className="mt-6 flex justify-end gap-2 flex-wrap">
                {/* ⭐ Bouton "Créer la structure EN" — visible uniquement si bilingue activé */}
                {bilingualForm.isEnabled && bilingualSettings?.isEnabled && (
                  <button
                    onClick={handleSeedEnStructure}
                    disabled={seedingEnStructure}
                    className="flex items-center gap-2 px-4 py-2 bg-emerald-600 text-white rounded-md hover:bg-emerald-700 disabled:opacity-50"
                    title="Crée automatiquement la structure pédagogique anglophone (Nursery 1/2, Primary 1-6) à partir de la structure francophone existante. Opération idempotente."
                  >
                    {seedingEnStructure ? <Loader2 className="w-4 h-4 animate-spin" /> : <RefreshCw className="w-4 h-4" />}
                    Créer la structure EN (Nursery / Primary)
                  </button>
                )}
                <button
                  onClick={handleSaveBilingual}
                  disabled={saving}
                  className="flex items-center gap-2 px-4 py-2 bg-blue-600 text-white rounded-md hover:bg-blue-700 disabled:opacity-50"
                  title="Enregistrer les paramètres bilingues"
                >
                  {saving ? <Loader2 className="w-4 h-4 animate-spin" /> : <Save className="w-4 h-4" />}
                  Enregistrer
                </button>
              </div>
            </div>
          </div>
        );

      case 'features':
        // Ordre d'affichage des modules (aligné sidebar / backend FEATURE_KEYS)
        // ⭐ Modules MASQUÉS (indisponibles pour l'instant) : codes commentés —
        //    décommenter un code (ici + dans featureLabels + le retirer de
        //    SETTINGS_HIDDEN_MODULE_CODES) pour le réafficher dans l'onglet.
        const modulesDisplayOrder = [
          'STUDENTS', 'FINANCE', 'EXAMS', 'PEDAGOGY', 'HR_PAYROLL', 'COMMUNICATION',
          // 'CMS',          // Site Institutionnel — masqué
          // 'LIBRARY',      // Bibliothèque — module non disponible pour l'instant
          // 'TRANSPORT',    // Transport — module non disponible pour l'instant
          'CANTEEN',
          // 'INFIRMARY',  // Infirmerie — masqué (pas encore fonctionnel)
          // 'QHSE',         // QHSE — masqué
          // 'EDUCAST', 'SHOP',  // EduCast — masqué (temporairement désactivé)
          'SHOP',
          // 'ORION',        // ORION — masqué
          // 'ATLAS',        // ATLAS — masqué
          // 'OFFLINE_SYNC', // Synchronisation en ligne — masquée
        ];
        const featureLabels: Record<string, string> = {
          STUDENTS: 'Élèves & Scolarité',
          FINANCE: 'Finances & Économat',
          EXAMS: 'Examens, Notes & Bulletins',
          PEDAGOGY: 'Organisation Pédagogique',
          HR_PAYROLL: 'Personnel, RH & Paie',
          COMMUNICATION: 'Helm Connect', // ⭐ renommé (anciennement « Communication »)
          // CMS: 'Site Institutionnel',      // masqué
          // LIBRARY: 'Bibliothèque',         // masqué
          // TRANSPORT: 'Transport',          // masqué
          CANTEEN: 'Cantine',
          // INFIRMARY: 'Infirmerie',  // masqué
          // QHSE: 'QHSE',                    // masqué
          // EDUCAST: 'EduCast',              // masqué
          SHOP: 'Academia Shop',
          // ORION: 'ORION',                  // masqué
          // ATLAS: 'ATLAS',                  // masqué
          // OFFLINE_SYNC: 'Sync. hors ligne', // masquée
        };
        // Modules masqués → filtrés de l'affichage (Bibliothèque, Transport,
        // QHSE, ORION, ATLAS, synchronisation en ligne, site institutionnel)
        const visibleFeatures = (features as { featureCode: string; isEnabled: boolean; premium?: boolean }[]).filter(
          (f: { featureCode: string }) => !SETTINGS_HIDDEN_MODULE_CODES.has(f.featureCode),
        );
        const sortedFeatures = [...visibleFeatures].sort((a: { featureCode: string }, b: { featureCode: string }) => {
          const ia = modulesDisplayOrder.indexOf(a.featureCode);
          const ib = modulesDisplayOrder.indexOf(b.featureCode);
          if (ia !== -1 && ib !== -1) return ia - ib;
          if (ia !== -1) return -1;
          if (ib !== -1) return 1;
          return a.featureCode.localeCompare(b.featureCode);
        });
        return (
          <div className="space-y-6">
            <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-6">
              <h3 className="text-lg font-semibold text-gray-800 mb-2">Modules & Fonctionnalités</h3>
              <p className="text-sm text-gray-600 mb-4">
                Modules activés par défaut : Élèves & Scolarité, Finances & Économat, Examens (Notes & Bulletins), Organisation Pédagogique, Personnel (RH & Paie), Helm Connect. Les autres modules listés sont désactivés par défaut.
              </p>
              {visibleFeatures.length === 0 ? (
                <div className="text-center py-8 text-gray-500">
                  <ToggleLeft className="w-12 h-12 mx-auto mb-4 text-gray-300" />
                  <p>Chargement des modules…</p>
                </div>
              ) : (
              <div className="space-y-4">
                  {/* Interrupteur global : activer/désactiver tous les modules AFFICHÉS */}
                  {(() => {
                    const allEnabled = sortedFeatures.every((f: { isEnabled: boolean }) => f.isEnabled);
                    return (
                      <div className="flex items-center justify-between p-4 border border-blue-200 rounded-lg bg-blue-50/50 mb-4">
                        <div>
                          <h4 className="font-semibold text-gray-800">Tous les modules affichés</h4>
                          <p className="text-sm text-gray-600 mt-0.5">
                            {allEnabled ? 'Tous activés' : 'Tous désactivés ou partiellement'}
                          </p>
                        </div>
                        <button
                          onClick={() => handleToggleAllModules(!allEnabled)}
                          disabled={saving}
                          className="p-2 rounded-lg hover:bg-blue-100 transition-colors"
                          title={allEnabled ? 'Désactiver tous les modules affichés' : 'Activer tous les modules affichés'}
                        >
                          {allEnabled ? (
                            <ToggleRight className="w-6 h-6 text-green-600" />
                          ) : (
                            <ToggleLeft className="w-6 h-6 text-gray-500" />
                          )}
                        </button>
                      </div>
                    );
                  })()}
                  {sortedFeatures.map((feature: { featureCode: string; isEnabled: boolean; premium?: boolean }) => (
                  <div
                    key={feature.featureCode}
                      className="flex items-center justify-between p-4 border border-gray-200 rounded-lg hover:bg-gray-50/50"
                  >
                    <div>
                    <div className="flex items-center gap-2">
                          <h4 className="font-semibold text-gray-800">
                            {featureLabels[feature.featureCode] ?? feature.featureCode}
                          </h4>
                          {feature.premium && (
                            <span className="px-2 py-0.5 text-xs font-medium bg-amber-100 text-amber-800 rounded">
                              Premium
                            </span>
                          )}
                        </div>
                        <p className="text-sm text-gray-600 mt-1">
                          Statut : <span className={feature.isEnabled ? 'text-green-600' : 'text-gray-500'}>
                            {feature.isEnabled ? 'Activé' : 'Désactivé'}
                          </span>
                        </p>
                      </div>
                      <button
                        onClick={() => handleToggleFeature(feature.featureCode, feature.isEnabled)}
                        disabled={saving}
                        className="p-2 rounded-lg hover:bg-gray-100 transition-colors"
                        title={feature.isEnabled ? 'Désactiver le module' : 'Activer le module'}
                      >
                      {feature.isEnabled ? (
                          <ToggleRight className="w-6 h-6 text-green-600" />
                        ) : (
                          <ToggleLeft className="w-6 h-6 text-gray-400" />
                        )}
                        </button>
                    </div>
                  ))}
                </div>
              )}
            </div>
          </div>
        );

      case 'roles':
        return (
          <div className="space-y-6">
            <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-6">
              <h3 className="text-lg font-semibold text-gray-800 mb-1">Utilisateurs, rôles & permissions (RBAC)</h3>
              <p className="text-sm text-gray-600 mb-6">
                Contrôle d&apos;accès multi-tenant : <strong>rôles plateforme</strong> (PLATFORM OWNER, PLATFORM ADMIN), <strong>rôles école</strong> (DIRECTEUR, COMPTABLE, ENSEIGNANT, etc.), permissions par module et action (lecture, écriture, suppression, validation). Accès ORION/ATLAS par rôle. Un enseignant ne voit que ses classes ; un parent que son enfant ; un comptable ne modifie pas les notes.
              </p>

              {/* ⭐ Sous-onglets : Rôles (gestion) | Liste des utilisateurs (attribution) */}
              <div className="border-b border-gray-200 mb-6">
                <nav className="-mb-px flex gap-6" aria-label="Sous-onglets Rôles">
                  <button
                    type="button"
                    onClick={() => setRolesSubTab('roles')}
                    className={`pb-3 px-1 text-sm font-medium border-b-2 transition-colors ${
                      rolesSubTab === 'roles'
                        ? 'border-blue-600 text-blue-700'
                        : 'border-transparent text-gray-500 hover:text-gray-700 hover:border-gray-300'
                    }`}
                  >
                    <UserCog className="inline-block w-4 h-4 mr-1.5 -mt-0.5" />
                    Rôles & Permissions
                  </button>
                  <button
                    type="button"
                    onClick={() => setRolesSubTab('users')}
                    className={`pb-3 px-1 text-sm font-medium border-b-2 transition-colors ${
                      rolesSubTab === 'users'
                        ? 'border-blue-600 text-blue-700'
                        : 'border-transparent text-gray-500 hover:text-gray-700 hover:border-gray-300'
                    }`}
                  >
                    <Users className="inline-block w-4 h-4 mr-1.5 -mt-0.5" />
                    Liste des utilisateurs
                  </button>
                </nav>
              </div>

              {/* ——— Sous-onglet "Liste des utilisateurs" ——— */}
              {rolesSubTab === 'users' && (
              <div className="mb-8">
                <h4 className="font-semibold text-gray-800 mb-2 flex items-center gap-2">
                  <Users className="w-4 h-4" />
                  Liste des utilisateurs du tenant
                </h4>
                <p className="text-sm text-gray-600 mb-3">Attribuez ou révoquez des rôles par utilisateur. Isolation stricte : chaque utilisateur n&apos;accède qu&apos;aux données de son tenant.</p>
                <div className="mb-4 p-3 rounded-md bg-blue-50 border border-blue-200 text-sm text-blue-900">
                  <strong>Attribution multi-rôles :</strong> une même personne peut cumuler plusieurs rôles (ex. <em>Enseignant</em> + <em>Directeur</em>). Les accès sont cumulés (union des permissions). Les rôles attribués sont automatiquement répercutés sur la fiche RH du personnel pour définir les identifiants de connexion à l&apos;espace dédié à chaque rôle.
                </div>
                {usersWithRoles.length === 0 ? (
                  <p className="text-gray-500 text-sm py-4">
                    {!effectiveTenantId && isPlatformOwner
                      ? 'Sélectionnez un établissement (ci-dessus) pour afficher les utilisateurs.'
                      : 'Aucun utilisateur dans cet établissement ou contexte tenant manquant.'}
                  </p>
                ) : (
                  <div className="overflow-x-auto border border-gray-200 rounded-lg">
                    <table className="w-full text-sm">
                      <thead>
                        <tr className="border-b border-gray-200 bg-gray-50 text-left">
                          <th className="py-2 px-3 font-semibold text-gray-800">Utilisateur</th>
                          <th className="py-2 px-3 font-semibold text-gray-800">Rôles attribués</th>
                          <th className="py-2 px-3 font-semibold text-gray-800 w-44">Actions</th>
                        </tr>
                      </thead>
                      <tbody>
                        {usersWithRoles.map((u: any) => {
                          const assignedRoleIds = (u.userRoles || []).map((ur: any) => ur.role?.id).filter(Boolean);
                          const isEditing = assignRoleUserId === u.id;
                          return (
                          <tr key={u.id} className="border-b border-gray-100 align-top">
                            <td className="py-2 px-3">
                              <div className="font-medium text-gray-800">{u.firstName} {u.lastName}</div>
                              <div className="text-gray-500 text-xs">{u.email}</div>
                              {u.role && (
                                <div className="mt-1 text-[11px] text-gray-400">Rôle principal : {formatRoleDisplayName(u.role)}</div>
                              )}
                            </td>
                            <td className="py-2 px-3">
                              {assignedRoleIds.length === 0 && !isEditing ? (
                                <span className="text-gray-400 italic">Aucun rôle</span>
                              ) : (
                                <span className="flex flex-wrap gap-1">
                                  {(u.userRoles || []).map((ur: any) => (
                                    <span key={ur.role?.id} className="inline-flex items-center gap-1 px-2 py-0.5 bg-blue-50 border border-blue-200 text-blue-800 rounded text-xs">
                                      {formatRoleDisplayName(ur.role?.name)}
                                      <button type="button" onClick={() => handleRevokeRole(u.id, ur.role?.id)} disabled={saving} className="text-red-600 hover:underline font-bold" title="Révoquer ce rôle">×</button>
                                    </span>
                                  ))}
                                  {isEditing && assignedRoleIds.length === 0 && (
                                    <span className="text-xs text-gray-500 italic">Sélectionnez un ou plusieurs rôles ci-dessous</span>
                                  )}
                                </span>
                              )}
                              {isEditing && (
                                <div className="mt-2 p-2 border border-gray-200 rounded bg-gray-50 max-h-44 overflow-y-auto">
                                  <div className="text-[11px] text-gray-500 mb-1 uppercase tracking-wide">Cocher les rôles à attribuer :</div>
                                  <div className="grid grid-cols-1 sm:grid-cols-2 gap-1">
                                    {roles
                                      .filter((r: any) => !assignedRoleIds.includes(r.id))
                                      .map((r: any) => (
                                        <label key={r.id} className="flex items-center gap-1.5 text-xs cursor-pointer hover:bg-white rounded px-1 py-0.5">
                                          <input
                                            type="checkbox"
                                            checked={pendingAssignRoleIds.includes(r.id)}
                                            onChange={(e) => {
                                              if (e.target.checked) setPendingAssignRoleIds((ids) => [...ids, r.id]);
                                              else setPendingAssignRoleIds((ids) => ids.filter((id) => id !== r.id));
                                            }}
                                            className="rounded"
                                          />
                                          <span className="truncate">{formatRoleDisplayName(r.name)}</span>
                                        </label>
                                      ))}
                                    {roles.filter((r: any) => !assignedRoleIds.includes(r.id)).length === 0 && (
                                      <span className="text-xs text-gray-400 italic col-span-2">Tous les rôles sont déjà attribués</span>
                                    )}
                                  </div>
                                  <div className="mt-2 flex gap-2">
                                    <button
                                      type="button"
                                      onClick={async () => {
                                        if (pendingAssignRoleIds.length === 0) { setAssignRoleUserId(null); return; }
                                        try {
                                          setSaving(true);
                                          const tid = effectiveTenantId ?? undefined;
                                          for (const rid of pendingAssignRoleIds) {
                                            await settingsService.assignRoleToUser(u.id, rid, tid);
                                          }
                                          showToast('success', `${pendingAssignRoleIds.length} rôle(s) attribué(s)`);
                                          const updated = await settingsService.getUsersWithRoles(tid);
                                          setUsersWithRoles(Array.isArray(updated) ? updated : []);
                                          setPendingAssignRoleIds([]);
                                          setAssignRoleUserId(null);
                                        } catch (error: any) {
                                          showToast('error', error.message || 'Erreur lors de l\'attribution');
                                        } finally {
                                          setSaving(false);
                                        }
                                      }}
                                      disabled={saving || pendingAssignRoleIds.length === 0}
                                      className="px-2 py-1 text-xs bg-blue-600 text-white rounded hover:bg-blue-700 disabled:opacity-50"
                                    >
                                      {saving ? 'En cours…' : `Attribuer ${pendingAssignRoleIds.length > 0 ? `(${pendingAssignRoleIds.length})` : ''}`}
                                    </button>
                                    <button type="button" onClick={() => { setAssignRoleUserId(null); setPendingAssignRoleIds([]); }} className="text-gray-500 hover:underline text-xs">Annuler</button>
                                  </div>
                                </div>
                              )}
                            </td>
                            <td className="py-2 px-3">
                              {!isEditing && (
                                <button type="button" onClick={() => { setAssignRoleUserId(u.id); setPendingAssignRoleIds([]); }} className="px-2 py-1 text-sm border border-blue-300 text-blue-600 rounded hover:bg-blue-50">
                                  {assignedRoleIds.length > 0 ? 'Ajouter des rôles' : 'Attribuer des rôles'}
                                </button>
                              )}
                            </td>
                          </tr>
                          );
                        })}
                      </tbody>
                    </table>
                  </div>
                )}
              </div>
              )} {/* fin sous-onglet "Liste des utilisateurs" */}

              {/* ——— Sous-onglet "Rôles & Permissions" ——— */}
              {rolesSubTab === 'roles' && (
              <>
              {/* ——— Section 2 : Rôles (plateforme + école) ——— */}
              <div className="mb-8">
                <h4 className="font-semibold text-gray-800 mb-3 flex items-center gap-2">
                  <UserCog className="w-4 h-4" />
                  Rôles
                </h4>

                {platformRoles.length > 0 && (
                  <div className="mb-4">
                    <p className="text-xs font-medium text-gray-500 uppercase tracking-wide mb-2">Niveau 1 — Rôles plateforme</p>
                    <div className="flex flex-wrap gap-2">
                      {platformRoles.map((role: any) => (
                        <div key={role.id} className="inline-flex items-center gap-2 px-3 py-2 bg-slate-100 border border-slate-200 rounded-lg">
                          <span className="font-medium text-gray-800">{formatRoleDisplayName(role.name)}</span>
                          <span className="text-xs text-gray-500">— {role.description || 'Rôle système'}</span>
                          {role.canAccessOrion && <span className="text-xs px-1.5 py-0.5 bg-blue-100 text-blue-700 rounded">ORION</span>}
                          {role.canAccessAtlas && <span className="text-xs px-1.5 py-0.5 bg-purple-100 text-purple-700 rounded">ATLAS</span>}
                          <button type="button" onClick={() => { setEditingPermissionsRoleId(role.id); setEditingRolePermissionIds(role.rolePermissions?.map((rp: any) => rp.permissionId) ?? []); }} className="text-xs text-blue-600 hover:underline">Permissions</button>
                  </div>
                ))}
              </div>
                  </div>
                )}

                <p className="text-xs font-medium text-gray-500 uppercase tracking-wide mb-2">Niveau 2 — Rôles école</p>
                {/* Bouton "Initialiser" visible uniquement lorsque la liste des rôles est vide */}
                {platformRoles.length === 0 && schoolRoles.length === 0 ? (
                  <div className="text-center py-6 text-gray-500 text-sm space-y-3">
                    <p>Aucun rôle. Créez un rôle personnalisé ci-dessous ou initialisez les rôles système.</p>
                    <button type="button" onClick={handleInitializeRbac} disabled={saving} className="inline-flex items-center gap-2 px-4 py-2 bg-blue-600 text-white rounded-md hover:bg-blue-700 disabled:opacity-50 text-sm">
                      {saving ? <Loader2 className="w-4 h-4 animate-spin" /> : <UserCog className="w-4 h-4" />}
                      Initialiser les rôles et permissions
                    </button>
                  </div>
                ) : (
                  <div className="space-y-2">
                    {schoolRoles.map((role: any) => (
                      <div key={role.id} className="p-4 border border-gray-200 rounded-lg">
                        {editingRole?.id === role.id ? (
                          <div className="space-y-3">
                            <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
                              <input type="text" className="px-3 py-2 border border-gray-300 rounded-md" value={editingRole.name} onChange={(e) => setEditingRole({ ...editingRole, name: e.target.value })} placeholder="Nom" />
                              <input type="text" className="px-3 py-2 border border-gray-300 rounded-md" value={editingRole.description || ''} onChange={(e) => setEditingRole({ ...editingRole, description: e.target.value })} placeholder="Description" />
                            </div>
                            <div className="flex flex-wrap gap-4">
                              <label className="flex items-center gap-2 cursor-pointer"><input type="checkbox" checked={editingRole.canAccessOrion} onChange={(e) => setEditingRole({ ...editingRole, canAccessOrion: e.target.checked })} className="rounded" /><span className="text-sm">Accès ORION</span></label>
                              <label className="flex items-center gap-2 cursor-pointer"><input type="checkbox" checked={editingRole.canAccessAtlas} onChange={(e) => setEditingRole({ ...editingRole, canAccessAtlas: e.target.checked })} className="rounded" /><span className="text-sm">Accès ATLAS</span></label>
                            </div>
                            <div className="flex gap-2">
                              <button onClick={() => handleUpdateRole(role.id)} disabled={saving} className="px-3 py-1 bg-blue-600 text-white rounded-md text-sm hover:bg-blue-700">Sauvegarder</button>
                              <button onClick={() => setEditingRole(null)} className="px-3 py-1 border border-gray-300 rounded-md text-sm hover:bg-gray-50">Annuler</button>
                            </div>
                          </div>
                        ) : (
                          <div className="flex items-center justify-between flex-wrap gap-2">
                            <div>
                              <span className="font-semibold text-gray-800">{formatRoleDisplayName(role.name)}</span>
                              {role.isSystemRole && <span className="ml-2 text-xs px-2 py-0.5 bg-gray-100 text-gray-600 rounded">Système</span>}
                              <p className="text-sm text-gray-600 mt-0.5">{role.description || '—'}</p>
                              <div className="flex gap-2 text-xs mt-1">
                                {role.canAccessOrion && <span className="px-2 py-0.5 bg-blue-100 text-blue-700 rounded">ORION</span>}
                                {role.canAccessAtlas && <span className="px-2 py-0.5 bg-purple-100 text-purple-700 rounded">ATLAS</span>}
                              </div>
                            </div>
                            <div className="flex gap-2 flex-wrap">
                              <button type="button" onClick={() => { setEditingPermissionsRoleId(role.id); setEditingRolePermissionIds(role.rolePermissions?.map((rp: any) => rp.permissionId) ?? []); }} className="px-3 py-1 text-sm border border-blue-300 text-blue-600 rounded-md hover:bg-blue-50">Permissions</button>
                              {!role.isSystemRole && (
                                <>
                                  <button onClick={() => setEditingRole({ ...role })} className="px-3 py-1 text-sm border border-gray-300 rounded-md hover:bg-gray-50">Modifier</button>
                                  <button onClick={() => handleDeleteRole(role.id)} disabled={saving} className="px-3 py-1 text-sm border border-red-300 text-red-600 rounded-md hover:bg-red-50">Supprimer</button>
                                </>
                              )}
                            </div>
                          </div>
                        )}
                      </div>
                    ))}
                  </div>
                )}
              </div>

              {/* ——— Section 3 : Créer un rôle personnalisé ——— */}
              <div className="mb-8 p-4 border border-gray-200 rounded-lg bg-gray-50">
                <h4 className="font-semibold text-gray-800 mb-3">Créer un rôle personnalisé</h4>
                <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
                  <div>
                    <label className="block text-sm font-medium text-gray-700 mb-1">Nom du rôle</label>
                    <input type="text" className="w-full px-3 py-2 border border-gray-300 rounded-md focus:outline-none focus:ring-2 focus:ring-blue-500" value={roleForm.name} onChange={(e) => setRoleForm({ ...roleForm, name: e.target.value })} placeholder="Ex: Enseignant principal" />
                  </div>
                  <div>
                    <label className="block text-sm font-medium text-gray-700 mb-1">Description</label>
                    <input type="text" className="w-full px-3 py-2 border border-gray-300 rounded-md focus:outline-none focus:ring-2 focus:ring-blue-500" value={roleForm.description} onChange={(e) => setRoleForm({ ...roleForm, description: e.target.value })} placeholder="Rôle pour les enseignants" />
                  </div>
                </div>
                <div className="mt-4 flex flex-wrap gap-4">
                  <label className="flex items-center gap-2 cursor-pointer"><input type="checkbox" checked={roleForm.canAccessOrion} onChange={(e) => setRoleForm({ ...roleForm, canAccessOrion: e.target.checked })} className="rounded" /><span className="text-sm text-gray-700">Accès ORION</span></label>
                  <label className="flex items-center gap-2 cursor-pointer"><input type="checkbox" checked={roleForm.canAccessAtlas} onChange={(e) => setRoleForm({ ...roleForm, canAccessAtlas: e.target.checked })} className="rounded" /><span className="text-sm text-gray-700">Accès ATLAS</span></label>
                </div>
                <div className="mt-4">
                  <button onClick={handleCreateRole} disabled={saving || !roleForm.name} className="flex items-center gap-2 px-4 py-2 bg-green-600 text-white rounded-md hover:bg-green-700 disabled:opacity-50">
                    {saving ? <Loader2 className="w-4 h-4 animate-spin" /> : <UserCog className="w-4 h-4" />}
                    Créer le rôle
                  </button>
                </div>
              </div>

              {/* ——— Section 4 : Matrice des permissions (vue globale) ——— */}
              <div className="mb-6">
                <h4 className="font-semibold text-gray-800 mb-2">Matrice des permissions</h4>
                <p className="text-sm text-gray-600 mb-3">Vue synthétique : module × action × rôles. Pour modifier les permissions d&apos;un rôle, utilisez le bouton « Permissions » sur le rôle.</p>
                <div className="mb-3">
                  <label className="block text-sm font-medium text-gray-700 mb-1">Filtrer par module</label>
                  <select value={matrixModuleFilter} onChange={(e) => setMatrixModuleFilter(e.target.value)} className="w-full max-w-xs px-3 py-2 border border-gray-300 rounded-md focus:outline-none focus:ring-2 focus:ring-blue-500">
                    <option value="">Tous les modules</option>
                    {Object.keys(permissionsGrouped).sort().map((res) => (
                      <option key={res} value={res}>{RESOURCE_LABELS[res] || res}</option>
                    ))}
                  </select>
                </div>
                {Object.keys(permissionsGrouped).length === 0 ? (
                  <div className="py-4 space-y-2">
                    <p className="text-sm text-gray-500">Aucune permission en base.</p>
                    <button type="button" onClick={handleInitializeRbac} disabled={saving} className="inline-flex items-center gap-2 px-3 py-1.5 bg-blue-600 text-white rounded-md hover:bg-blue-700 disabled:opacity-50 text-sm">
                      {saving ? <Loader2 className="w-4 h-4 animate-spin" /> : null}
                      Initialiser les rôles et permissions
                    </button>
                  </div>
                ) : (
                  <div className="overflow-x-auto border border-gray-200 rounded-lg">
                    <table className="w-full text-sm">
                      <thead>
                        <tr className="border-b border-gray-200 bg-gray-50 text-left">
                          <th className="py-2 px-3 font-semibold text-gray-800 sticky left-0 bg-gray-50">Module</th>
                          <th className="py-2 px-3 font-semibold text-gray-800">Action</th>
                          {roles.map((r: any) => (
                            <th key={r.id} className="py-2 px-2 font-medium text-gray-700 whitespace-nowrap min-w-[6rem]">{formatRoleDisplayName(r.name)}</th>
                          ))}
                        </tr>
                      </thead>
                      <tbody>
                        {Object.entries(permissionsGrouped)
                          .filter(([res]) => !matrixModuleFilter || res === matrixModuleFilter)
                          .flatMap(([resource, perms]) =>
                            perms.map((perm: { id: string; action: string }) => (
                              <tr key={perm.id} className="border-b border-gray-100 hover:bg-gray-50">
                                <td className="py-1.5 px-3 text-gray-700 sticky left-0 bg-white">{RESOURCE_LABELS[resource] || resource}</td>
                                <td className="py-1.5 px-3 text-gray-600">{perm.action}</td>
                                {roles.map((r: any) => (
                                  <td key={r.id} className="py-1.5 px-2 text-center">
                                    {rolePermissionSet[r.id]?.has(perm.id) ? <span className="text-green-600 font-medium">✓</span> : '—'}
                                  </td>
                                ))}
                              </tr>
                            ))
                          )}
                      </tbody>
                    </table>
                  </div>
                )}
              </div>
              </> /* fin sous-onglet "Rôles & Permissions" */
              )}
            </div>

            {/* Modal édition des permissions d'un rôle */}
            {editingPermissionsRoleId && (
              <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/50" onClick={() => setEditingPermissionsRoleId(null)}>
                <div className="bg-white rounded-lg shadow-xl max-w-4xl w-full max-h-[calc(100dvh-2rem)] overflow-hidden flex flex-col" onClick={(e) => e.stopPropagation()}>
                  <div className="p-4 border-b border-gray-200 flex items-center justify-between">
                    <h4 className="font-semibold text-gray-800">Permissions du rôle — {formatRoleDisplayName(roles.find((r: any) => r.id === editingPermissionsRoleId)?.name)}</h4>
                    <button type="button" onClick={() => setEditingPermissionsRoleId(null)} className="text-gray-500 hover:text-gray-700">✕</button>
                  </div>
                  <div className="p-4 border-b border-gray-100">
                    <label className="block text-sm font-medium text-gray-700 mb-1">Filtrer par module</label>
                    <select value={permissionFilterModule} onChange={(e) => setPermissionFilterModule(e.target.value)} className="w-full max-w-xs px-3 py-2 border border-gray-300 rounded-md focus:outline-none focus:ring-2 focus:ring-blue-500">
                      <option value="">Tous les modules</option>
                      {Object.keys(permissionsGrouped).sort().map((res) => (
                        <option key={res} value={res}>{RESOURCE_LABELS[res] || res}</option>
                      ))}
                    </select>
                  </div>
                  <div className="flex-1 overflow-auto p-4">
                    {Object.keys(permissionsGrouped).length === 0 ? (
                      <p className="text-sm text-gray-500 py-4">Aucune permission. Utilisez le bouton « Initialiser les rôles et permissions » dans la section Rôles.</p>
                    ) : (
                      <table className="w-full text-sm">
                        <thead>
                          <tr className="border-b border-gray-200 text-left">
                            <th className="py-2 font-semibold text-gray-800">Module</th>
                            <th className="py-2 font-semibold text-gray-800">Action (read / write / delete / validate)</th>
                            <th className="py-2 font-semibold text-gray-800 w-24">Autoriser</th>
                          </tr>
                        </thead>
                        <tbody>
                          {Object.entries(permissionsGrouped)
                            .filter(([res]) => !permissionFilterModule || res === permissionFilterModule)
                            .flatMap(([resource, perms]) =>
                              perms.map((perm: { id: string; action: string }) => (
                                <tr key={perm.id} className="border-b border-gray-100 hover:bg-gray-50">
                                  <td className="py-2 text-gray-700">{RESOURCE_LABELS[resource] || resource}</td>
                                  <td className="py-2 text-gray-600">{perm.action}</td>
                                  <td className="py-2">
                                    <input type="checkbox" checked={editingRolePermissionIds.includes(perm.id)} onChange={(e) => { if (e.target.checked) setEditingRolePermissionIds((ids) => [...ids, perm.id]); else setEditingRolePermissionIds((ids) => ids.filter((id) => id !== perm.id)); }} className="rounded" />
                                  </td>
                                </tr>
                              ))
                            )}
                        </tbody>
                      </table>
                    )}
                  </div>
                  <div className="p-4 border-t border-gray-200 flex justify-end gap-2">
                    <button type="button" onClick={() => setEditingPermissionsRoleId(null)} className="px-4 py-2 border border-gray-300 rounded-md hover:bg-gray-50">Annuler</button>
                    <button type="button" onClick={() => editingPermissionsRoleId && handleSaveRolePermissions(editingPermissionsRoleId)} disabled={saving} className="px-4 py-2 bg-blue-600 text-white rounded-md hover:bg-blue-700 disabled:opacity-50">{saving ? 'Enregistrement…' : 'Sauvegarder'}</button>
                  </div>
                </div>
              </div>
            )}
          </div>
        );

      case 'communication':
        return null; // Removed tab — communication géré via module Communication
      case 'email':
        // ⭐ Tâche 181 — onglet E-mail : envoi via le Gmail de chaque école
        return (
          <div className="space-y-6">
            <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-6">
              <div className="mb-4">
                <h3 className="text-lg font-semibold text-gray-800">E-mail de l&apos;école</h3>
                <p className="text-sm text-gray-600 mt-1">
                  Envoyez les e-mails de <strong>{identityProfile?.schoolName || 'votre établissement'}</strong> depuis
                  sa propre adresse Gmail, gratuitement — messagerie, bulletins, relances de scolarité, convocations,
                  communications au personnel.
                </p>
              </div>
              <SchoolEmailTab />
            </div>
          </div>
        );
      case 'whatsapp':
        // ⭐ CDC YEHI OR Tech §4 — onglet WhatsApp : plans d'abonnement, crédits,
        //    blocage par quota, envoi direct par l'API officielle de Meta.
        return (
          <div className="space-y-6">
            <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-6">
              <div className="mb-4">
                <h3 className="text-lg font-semibold text-gray-800">WhatsApp de l&apos;école</h3>
                <p className="text-sm text-gray-600 mt-1">
                  Envoyez reçus de paiement, rappels de scolarité, absences, bulletins et annonces aux parents
                  par l&apos;API officielle de WhatsApp.
                </p>
              </div>
              <WhatsappSettingsTab />
            </div>
          </div>
        );
      case 'billing':
        return (
          <div className="space-y-6">
            <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-6">
              <div className="flex items-start justify-between mb-4 flex-wrap gap-2">
                <div>
                  <h3 className="text-lg font-semibold text-gray-800">Facturation & Abonnement SaaS</h3>
                  <p className="text-sm text-gray-600 mt-1">
                    Abonnement, plan et factures de <strong>{identityProfile?.schoolName || effectiveTenantId || 'votre établissement'}</strong>.
                  </p>
                </div>
                <button
                  type="button"
                  onClick={() => {
                    setBillingLoading(true);
                    const tid = effectiveTenantId ?? undefined;
                    Promise.all([
                      settingsService.getBillingSettings(tid).catch(() => null),
                      settingsService.getBillingInvoices({ limit: 20 }, tid).catch(() => []),
                    ])
                      .then(([billing, invoicesData]) => {
                        setBillingSettings(billing);
                        setBillingForm(billing || {});
                        setInvoices((Array.isArray(invoicesData) ? invoicesData : []) as any[]);
                        showToast('success', 'Données de facturation rechargées');
                      })
                      .finally(() => setBillingLoading(false));
                  }}
                  disabled={billingLoading}
                  className="inline-flex items-center gap-2 px-3 py-1.5 text-sm border border-gray-300 rounded-md text-gray-700 hover:bg-gray-50 disabled:opacity-50"
                >
                  {billingLoading ? <Loader2 className="w-4 h-4 animate-spin" /> : <RefreshCw className="w-4 h-4" />}
                  Actualiser
                </button>
              </div>

              {billingLoading ? (
                <div className="py-12 flex flex-col items-center justify-center text-gray-500">
                  <Loader2 className="w-8 h-8 animate-spin text-blue-600 mb-3" />
                  <p className="text-sm">Chargement des données de facturation…</p>
                </div>
              ) : billingSettings ? (
                <div className="space-y-6">
                  <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
                    <div className="p-4 bg-blue-50 rounded-lg border border-blue-200">
                      <p className="text-sm text-blue-600 font-medium">Plan actuel</p>
                      <p className="text-2xl font-bold text-blue-800">{billingSettings.planDetails?.name || planDisplayName(billingSettings.plan)}</p>
                    </div>
                    <div className="p-4 bg-green-50 rounded-lg border border-green-200">
                      <p className="text-sm text-green-600 font-medium">Statut</p>
                      <p className="text-2xl font-bold text-green-800">{billingSettings.status || 'N/A'}</p>
                    </div>
                    <div className="p-4 bg-purple-50 rounded-lg border border-purple-200">
                      <p className="text-sm text-purple-600 font-medium">Montant</p>
                      <p className="text-2xl font-bold text-purple-800">
                        {formatCurrency(billingSettings.amount)}
                      </p>
                    </div>
                  </div>

                  <div className="border border-gray-200 rounded-lg p-4">
                    <h4 className="font-semibold text-gray-800 mb-4">Paramètres d'abonnement</h4>
                    <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
                      <div>
                        <label className="block text-sm font-medium text-gray-700 mb-1">Cycle de facturation</label>
                        <select
                          className="w-full px-3 py-2 border border-gray-300 rounded-md focus:outline-none focus:ring-2 focus:ring-blue-500"
                          value={billingForm.billingCycle || 'MONTHLY'}
                          onChange={(e) => setBillingForm({ ...billingForm, billingCycle: e.target.value })}
                        >
                          <option value="MONTHLY">Mensuel</option>
                          <option value="YEARLY">Annuel</option>
                        </select>
                      </div>
                      <div className="flex items-center justify-between p-4 border border-gray-200 rounded-lg">
                        <div>
                          <h5 className="font-medium text-gray-800">Renouvellement automatique</h5>
                          <p className="text-sm text-gray-600">Renouveler automatiquement l'abonnement</p>
                        </div>
                        <button
                          onClick={() => setBillingForm({ ...billingForm, autoRenew: !billingForm.autoRenew })}
                          className="p-1"
                        >
                          {billingForm.autoRenew ? (
                            <ToggleRight className="w-6 h-6 text-green-600" />
                          ) : (
                            <ToggleLeft className="w-6 h-6 text-gray-400" />
                          )}
                        </button>
                      </div>
                    </div>
                    <div className="mt-4 flex justify-end">
                      <button
                        onClick={handleSaveBilling}
                        disabled={saving}
                        className="flex items-center gap-2 px-4 py-2 bg-blue-600 text-white rounded-md hover:bg-blue-700 disabled:opacity-50"
                      >
                        {saving ? <Loader2 className="w-4 h-4 animate-spin" /> : <Save className="w-4 h-4" />}
                        Enregistrer
                      </button>
                    </div>
                  </div>

                  {availablePlans.length > 0 && (
                    <div className="border border-gray-200 rounded-lg p-4">
                      <h4 className="font-semibold text-gray-800 mb-4">Changer de plan</h4>
                      <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
                        {availablePlans.map((plan: any) => (
                          <div
                            key={plan.id}
                            className={`p-4 border rounded-lg ${
                              billingSettings.planDetails?.code === plan.code
                                ? 'border-blue-500 bg-blue-50'
                                : 'border-gray-200 hover:border-blue-300'
                            }`}
                          >
                            <h5 className="font-semibold text-gray-800">{plan.name}</h5>
                            <p className="text-2xl font-bold text-gray-900 mt-2">
                              {plan.yearlyPrice != null
                                ? `${formatCurrency(plan.yearlyPrice)}`
                                : 'Sur devis'}
                              {plan.yearlyPrice != null && <span className="text-sm font-normal"> /an</span>}
                            </p>
                            {plan.yearlyPrice != null && (
                              <p className="text-sm text-gray-600 mt-1">
                                + activation {formatCurrency(plan.initialFee ?? 500000)} (uniques)
                              </p>
                            )}
                            {planStudentRange(plan) && (
                              <p className="text-xs text-gray-500 mt-0.5">{planStudentRange(plan)}</p>
                            )}
                            <ul className="mt-3 text-sm text-gray-600 space-y-1">
                              {plan.bilingualAllowed && <li>• Option bilingue incluse (100 000 FCFA/an)</li>}
                            </ul>
                            {billingSettings.planDetails?.code !== plan.code && (
                              <button
                                onClick={() => handleChangePlan(plan.code)}
                                disabled={saving}
                                className="mt-4 w-full px-3 py-2 text-sm border border-blue-500 text-blue-600 rounded-md hover:bg-blue-50 disabled:opacity-50"
                              >
                                <RefreshCw className="w-4 h-4 inline mr-2" />
                                Choisir ce plan
                              </button>
                            )}
                          </div>
                        ))}
                      </div>
                    </div>
                  )}

                  {invoices.length > 0 ? (
                    <div className="border border-gray-200 rounded-lg p-4">
                      <h4 className="font-semibold text-gray-800 mb-4 flex items-center gap-2">
                        <Receipt className="w-5 h-5" />
                        Factures récentes ({invoices.length})
                      </h4>
                      <div className="overflow-x-auto">
                        <table className="w-full text-sm">
                          <thead>
                            <tr className="border-b border-gray-200">
                              <th className="text-left py-2 px-3 font-medium text-gray-600">N° Facture</th>
                              <th className="text-left py-2 px-3 font-medium text-gray-600">Date</th>
                              <th className="text-left py-2 px-3 font-medium text-gray-600">Montant</th>
                              <th className="text-left py-2 px-3 font-medium text-gray-600">Statut</th>
                            </tr>
                          </thead>
                          <tbody>
                            {invoices.map((invoice: any) => (
                              <tr key={invoice.id} className="border-b border-gray-100">
                                <td className="py-2 px-3">{invoice.invoiceNumber}</td>
                                <td className="py-2 px-3">
                                  {new Date(invoice.issueDate).toLocaleDateString('fr-FR')}
                                </td>
                                <td className="py-2 px-3">
                                  {invoice.amount?.toLocaleString()} {invoice.currency}
                                </td>
                                <td className="py-2 px-3">
                                  <span className={`px-2 py-0.5 rounded text-xs ${
                                    invoice.status === 'PAID' 
                                      ? 'bg-green-100 text-green-700' 
                                      : invoice.status === 'PENDING'
                                      ? 'bg-yellow-100 text-yellow-700'
                                      : 'bg-red-100 text-red-700'
                                  }`}>
                                    {invoice.status === 'PAID' ? 'Payée' : invoice.status === 'PENDING' ? 'En attente' : invoice.status}
                                  </span>
                                </td>
                              </tr>
                            ))}
                          </tbody>
                        </table>
                      </div>
                    </div>
                  ) : (
                    <div className="border border-dashed border-gray-300 rounded-lg p-6 text-center text-gray-500">
                      <Receipt className="w-8 h-8 mx-auto mb-2 text-gray-300" />
                      <p className="text-sm">Aucune facture pour le moment. Les factures générées par le système de paiement apparaîtront ici.</p>
                    </div>
                  )}
                </div>
              ) : (
                <div className="text-center py-8 text-gray-500">
                  <CreditCard className="w-12 h-12 mx-auto mb-4 text-gray-300" />
                  <p>Aucun abonnement configuré.</p>
                </div>
              )}
            </div>
          </div>
        );

      case 'payments':
        return null; // Removed tab — paiements gérés via Facturation
      case 'security':
        return (
          <div className="space-y-6">
            {/* ── Politique de mots de passe ── */}
            <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-6">
              <div className="flex items-start justify-between mb-4 flex-wrap gap-2">
                <div>
                  <h3 className="text-lg font-semibold text-gray-800">Politique de mots de passe</h3>
                  <p className="text-sm text-gray-500 mt-1">
                    Configurez les exigences de complexité et d&apos;expiration des mots de passe.
                    Ces règles sont <strong>appliquées automatiquement</strong> lors de la génération
                    d&apos;identifiants pour les enseignants et le personnel dans le module RH
                    (bouton « Régénérer les identifiants » sur la fiche personnel).
                  </p>
                </div>
                <span className="inline-flex items-center gap-1.5 px-2.5 py-1 text-xs font-medium bg-blue-50 text-blue-700 border border-blue-200 rounded-full">
                  <Shield className="w-3.5 h-3.5" />
                  Sécurité critique
                </span>
              </div>
              <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
                <div>
                  <label className="block text-sm font-medium text-gray-700 mb-1">
                    Longueur minimale du mot de passe
                    <span className="ml-1 text-xs text-gray-400">(6–20 caractères)</span>
                  </label>
                  <input
                    type="number"
                    className="w-full px-3 py-2 border border-gray-300 rounded-md focus:outline-none focus:ring-2 focus:ring-blue-500"
                    value={securityForm.passwordMinLength ?? 8}
                    onChange={(e) => setSecurityForm({ ...securityForm, passwordMinLength: Math.min(20, Math.max(6, parseInt(e.target.value) || 8)) })}
                    min={6}
                    max={20}
                  />
                </div>
                <div>
                  <label className="block text-sm font-medium text-gray-700 mb-1">
                    Expiration mot de passe (jours, 0 = jamais)
                    <span className="ml-1 text-xs text-gray-400">(0–365 jours)</span>
                  </label>
                  <input
                    type="number"
                    className="w-full px-3 py-2 border border-gray-300 rounded-md focus:outline-none focus:ring-2 focus:ring-blue-500"
                    value={securityForm.passwordExpirationDays ?? 0}
                    onChange={(e) => setSecurityForm({ ...securityForm, passwordExpirationDays: parseInt(e.target.value) || 0 })}
                    min={0}
                    max={365}
                  />
                </div>
              </div>
              <div className="mt-4 grid grid-cols-1 sm:grid-cols-2 md:grid-cols-4 gap-3">
                {[
                  { key: 'passwordRequireUppercase', label: 'Majuscule requise', hint: 'A–Z' },
                  { key: 'passwordRequireLowercase', label: 'Minuscule requise', hint: 'a–z' },
                  { key: 'passwordRequireNumbers', label: 'Chiffre requis', hint: '0–9' },
                  { key: 'passwordRequireSpecial', label: 'Caractère spécial requis', hint: '!@#$%^&*?' },
                ].map((item) => (
                  <label key={item.key} className="flex items-center gap-2 p-3 border border-gray-200 rounded-lg cursor-pointer hover:bg-gray-50">
                    <input
                      type="checkbox"
                      checked={!!securityForm[item.key]}
                      onChange={(e) => setSecurityForm({ ...securityForm, [item.key]: e.target.checked })}
                      className="h-4 w-4 text-blue-600 border-gray-300 rounded focus:ring-blue-500"
                    />
                    <div className="flex-1 min-w-0">
                      <div className="text-sm text-gray-700">{item.label}</div>
                      <div className="text-[11px] text-gray-400 font-mono">{item.hint}</div>
                    </div>
                  </label>
                ))}
              </div>

              {/* ⭐ Aperçu live d'un mot de passe généré selon la politique */}
              <div className="mt-5 p-4 bg-gradient-to-br from-blue-50 to-slate-50 border border-blue-200 rounded-lg">
                <div className="flex items-center justify-between mb-2 flex-wrap gap-2">
                  <div>
                    <h4 className="font-semibold text-gray-800 text-sm flex items-center gap-1.5">
                      <Key className="w-4 h-4 text-blue-600" />
                      Aperçu d&apos;un mot de passe généré
                    </h4>
                    <p className="text-xs text-gray-500 mt-0.5">
                      Aperçu en temps réel — Voici à quoi ressemblera le mot de passe temporaire envoyé aux enseignants et au personnel via le module RH.
                    </p>
                  </div>
                  <button
                    type="button"
                    onClick={() => setSecurityPreviewSeed((s) => s + 1)}
                    className="text-xs text-blue-600 hover:underline"
                  >
                    Régénérer l&apos;aperçu
                  </button>
                </div>
                <div className="font-mono text-base bg-white border border-gray-200 rounded-md px-3 py-2 break-all">
                  {/* eslint-disable-next-line @typescript-eslint/no-unused-expressions */}
                  {securityPreviewSeed /* trigger re-render on seed change */}
                  {generateSamplePassword(securityForm)}
                </div>
                <div className="mt-2 flex flex-wrap gap-2 text-[11px]">
                  <span className="px-2 py-0.5 bg-white border border-gray-200 rounded text-gray-600">
                    Longueur : {generateSamplePassword(securityForm).length} / {securityForm.passwordMinLength ?? 8} min
                  </span>
                  {securityForm.passwordRequireUppercase && <span className="px-2 py-0.5 bg-green-50 border border-green-200 rounded text-green-700">A–Z</span>}
                  {securityForm.passwordRequireLowercase && <span className="px-2 py-0.5 bg-green-50 border border-green-200 rounded text-green-700">a–z</span>}
                  {securityForm.passwordRequireNumbers && <span className="px-2 py-0.5 bg-green-50 border border-green-200 rounded text-green-700">0–9</span>}
                  {securityForm.passwordRequireSpecial && <span className="px-2 py-0.5 bg-green-50 border border-green-200 rounded text-green-700">!@#$</span>}
                </div>
              </div>
            </div>

            {/* ── Session et verrouillage ── */}
            <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-6">
              <h3 className="text-lg font-semibold text-gray-800 mb-1">Session et verrouillage</h3>
              <p className="text-sm text-gray-500 mb-4">
                Gérez la durée des sessions, l&apos;inactivité avant déconnexion automatique, et les règles de blocage après échecs de connexion.
                Ces règles protègent contre le piratage de session et les attaques par force brute.
              </p>
              <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
                <div>
                  <label className="block text-sm font-medium text-gray-700 mb-1">
                    Durée de session max (minutes)
                    <span className="ml-1 text-xs text-gray-400">(5–480)</span>
                  </label>
                  <input
                    type="number"
                    className="w-full px-3 py-2 border border-gray-300 rounded-md focus:outline-none focus:ring-2 focus:ring-blue-500"
                    value={securityForm.sessionTimeoutMinutes ?? 30}
                    onChange={(e) => setSecurityForm({ ...securityForm, sessionTimeoutMinutes: parseInt(e.target.value) || 30 })}
                    min={5}
                    max={480}
                  />
                  <p className="text-[11px] text-gray-500 mt-1">Durée maximale d&apos;une session avant déconnexion forcée.</p>
                </div>
                <div>
                  <label className="block text-sm font-medium text-gray-700 mb-1">
                    Inactivité avant verrouillage (minutes)
                    <span className="ml-1 text-xs text-gray-400">(1–120)</span>
                  </label>
                  <input
                    type="number"
                    className="w-full px-3 py-2 border border-gray-300 rounded-md focus:outline-none focus:ring-2 focus:ring-blue-500"
                    value={securityForm.inactivityLockMinutes ?? 15}
                    onChange={(e) => setSecurityForm({ ...securityForm, inactivityLockMinutes: Math.min(120, Math.max(1, parseInt(e.target.value) || 15)) })}
                    min={1}
                    max={120}
                  />
                  <p className="text-[11px] text-gray-500 mt-1">Verrouille l&apos;écran après inactivité prolongée (réauthentification requise).</p>
                </div>
                <div>
                  <label className="block text-sm font-medium text-gray-700 mb-1">
                    Tentatives de connexion max
                    <span className="ml-1 text-xs text-gray-400">(3–10)</span>
                  </label>
                  <input
                    type="number"
                    className="w-full px-3 py-2 border border-gray-300 rounded-md focus:outline-none focus:ring-2 focus:ring-blue-500"
                    value={securityForm.maxLoginAttempts ?? 5}
                    onChange={(e) => setSecurityForm({ ...securityForm, maxLoginAttempts: parseInt(e.target.value) || 5 })}
                    min={3}
                    max={10}
                  />
                  <p className="text-[11px] text-gray-500 mt-1">Après ce nombre d&apos;échecs, le compte est bloqué temporairement.</p>
                </div>
                <div>
                  <label className="block text-sm font-medium text-gray-700 mb-1">
                    Durée de blocage (minutes)
                    <span className="ml-1 text-xs text-gray-400">(5–60)</span>
                  </label>
                  <input
                    type="number"
                    className="w-full px-3 py-2 border border-gray-300 rounded-md focus:outline-none focus:ring-2 focus:ring-blue-500"
                    value={securityForm.lockoutDurationMinutes ?? 15}
                    onChange={(e) => setSecurityForm({ ...securityForm, lockoutDurationMinutes: parseInt(e.target.value) || 15 })}
                    min={5}
                    max={60}
                  />
                  <p className="text-[11px] text-gray-500 mt-1">Durée pendant laquelle le compte reste bloqué après échecs.</p>
                </div>
              </div>
              <div className="mt-4 p-3 bg-amber-50 border border-amber-200 rounded-md text-xs text-amber-900">
                <strong>Impact :</strong> ces paramètres sont appliqués à la connexion par le middleware d&apos;authentification.
                Une session inactive sera automatiquement fermée et l&apos;utilisateur devra se reconnecter.
              </div>
            </div>

            {/* ── Authentification avancée ── */}
            <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-6">
              <h3 className="text-lg font-semibold text-gray-800 mb-1">Authentification avancée</h3>
              <p className="text-sm text-gray-500 mb-4">
                Activez l&apos;authentification à deux facteurs, la vérification d&apos;e-mail et la reconnaissance des appareils.
                Ces protections réduisent fortement le risque d&apos;accès non autorisé même en cas de vol de mot de passe.
              </p>
              <div className="space-y-3">
                <div className="flex items-center justify-between p-4 border border-gray-200 rounded-lg">
                  <div>
                    <h4 className="font-semibold text-gray-800">Authentification à deux facteurs (2FA)</h4>
                    <p className="text-sm text-gray-600">Exiger un code temporaire (SMS ou app d&apos;authentification) lors de la connexion.</p>
                  </div>
                  <button
                    onClick={() => setSecurityForm({ ...securityForm, twoFactorEnabled: !securityForm.twoFactorEnabled })}
                    className="p-2"
                  >
                    {securityForm.twoFactorEnabled ? (
                      <ToggleRight className="w-6 h-6 text-green-600" />
                    ) : (
                      <ToggleLeft className="w-6 h-6 text-gray-400" />
                    )}
                  </button>
                </div>
                <div className="flex items-center justify-between p-4 border border-gray-200 rounded-lg">
                  <div>
                    <h4 className="font-semibold text-gray-800">Vérification d&apos;e-mail obligatoire</h4>
                    <p className="text-sm text-gray-600">Les utilisateurs doivent vérifier leur adresse e-mail avant d&apos;accéder à l&apos;application.</p>
                  </div>
                  <button
                    onClick={() => setSecurityForm({ ...securityForm, requireEmailVerification: !securityForm.requireEmailVerification })}
                    className="p-2"
                  >
                    {securityForm.requireEmailVerification ? (
                      <ToggleRight className="w-6 h-6 text-green-600" />
                    ) : (
                      <ToggleLeft className="w-6 h-6 text-gray-400" />
                    )}
                  </button>
                </div>
                <div className="flex items-center justify-between p-4 border border-gray-200 rounded-lg">
                  <div>
                    <h4 className="font-semibold text-gray-800">Reconnaissance des appareils</h4>
                    <p className="text-sm text-gray-600">
                      Le système mémorise les appareils connus de chaque utilisateur. Tout nouvel appareil déclenche une alerte admin
                      et requiert une validation manuelle avant l&apos;accès. Voir l&apos;onglet « Appareils autorisés ».
                    </p>
                  </div>
                  <button
                    onClick={() => setSecurityForm({ ...securityForm, deviceFingerprintEnabled: !securityForm.deviceFingerprintEnabled })}
                    className="p-2"
                  >
                    {securityForm.deviceFingerprintEnabled ? (
                      <ToggleRight className="w-6 h-6 text-green-600" />
                    ) : (
                      <ToggleLeft className="w-6 h-6 text-gray-400" />
                    )}
                  </button>
                </div>
                <div className="flex items-center justify-between p-4 border border-gray-200 rounded-lg">
                  <div>
                    <h4 className="font-semibold text-gray-800">Notification de nouvelle connexion</h4>
                    <p className="text-sm text-gray-600">
                      Envoie un e-mail à l&apos;utilisateur à chaque connexion depuis un nouvel appareil ou une nouvelle adresse IP,
                      avec option de révocation immédiate si l&apos;auteur n&apos;est pas reconnu.
                    </p>
                  </div>
                  <button
                    onClick={() => setSecurityForm({ ...securityForm, notifyOnNewDevice: !securityForm.notifyOnNewDevice })}
                    className="p-2"
                  >
                    {securityForm.notifyOnNewDevice ? (
                      <ToggleRight className="w-6 h-6 text-green-600" />
                    ) : (
                      <ToggleLeft className="w-6 h-6 text-gray-400" />
                    )}
                  </button>
                </div>
              </div>
            </div>

            {/* ── Conformité et rétention ── */}
            <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-6">
              <h3 className="text-lg font-semibold text-gray-800 mb-1">Conformité et rétention des données</h3>
              <p className="text-sm text-gray-500 mb-4">Gérez la conservation des données et la conformité réglementaire.</p>
              <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
                <div>
                  <label className="block text-sm font-medium text-gray-700 mb-1">
                    Rétention des logs d&#39;audit (jours)
                  </label>
                  <input
                    type="number"
                    className="w-full px-3 py-2 border border-gray-300 rounded-md focus:outline-none focus:ring-2 focus:ring-blue-500"
                    value={securityForm.auditLogRetentionDays ?? 90}
                    onChange={(e) => setSecurityForm({ ...securityForm, auditLogRetentionDays: parseInt(e.target.value) || 90 })}
                    min={30}
                    max={365}
                  />
                </div>
                <div>
                  <label className="block text-sm font-medium text-gray-700 mb-1">
                    Durée de conservation des données (années)
                  </label>
                  <input
                    type="number"
                    className="w-full px-3 py-2 border border-gray-300 rounded-md focus:outline-none focus:ring-2 focus:ring-blue-500"
                    value={securityForm.dataRetentionYears ?? 5}
                    onChange={(e) => setSecurityForm({ ...securityForm, dataRetentionYears: parseInt(e.target.value) || 5 })}
                    min={1}
                    max={20}
                  />
                </div>
              </div>
              <div className="mt-4 space-y-3">
                <div className="flex items-center justify-between p-4 border border-gray-200 rounded-lg">
                  <div>
                    <h4 className="font-semibold text-gray-800">Conformité RGPD</h4>
                    <p className="text-sm text-gray-600">Activer les fonctionnalités de conformité au Règlement Général sur la Protection des Données</p>
                  </div>
                  <button
                    onClick={() => setSecurityForm({ ...securityForm, gdprCompliant: !securityForm.gdprCompliant })}
                    className="p-2"
                  >
                    {securityForm.gdprCompliant ? (
                      <ToggleRight className="w-6 h-6 text-green-600" />
                    ) : (
                      <ToggleLeft className="w-6 h-6 text-gray-400" />
                    )}
                  </button>
                </div>
                <div className="flex items-center justify-between p-4 border border-gray-200 rounded-lg">
                  <div>
                    <h4 className="font-semibold text-gray-800">Accès inspection académique</h4>
                    <p className="text-sm text-gray-600">Autoriser l&#39;accès en lecture seule aux inspecteurs de l&#39;académie</p>
                  </div>
                  <button
                    onClick={() => setSecurityForm({ ...securityForm, allowInspectionAccess: !securityForm.allowInspectionAccess })}
                    className="p-2"
                  >
                    {securityForm.allowInspectionAccess ? (
                      <ToggleRight className="w-6 h-6 text-green-600" />
                    ) : (
                      <ToggleLeft className="w-6 h-6 text-gray-400" />
                    )}
                  </button>
                </div>
              </div>
            </div>

            {/* ── Bouton de sauvegarde ── */}
            <div className="flex justify-end">
              <button
                onClick={handleSaveSecurity}
                disabled={saving}
                className="flex items-center gap-2 px-6 py-2.5 bg-blue-600 text-white rounded-md hover:bg-blue-700 disabled:opacity-50 transition-colors"
              >
                {saving ? <Loader2 className="w-4 h-4 animate-spin" /> : <Save className="w-4 h-4" />}
                Enregistrer les paramètres de sécurité
              </button>
            </div>
          </div>
        );

      // ⭐ DOUBLE CASQUETTE PROMOTEUR-DIRECTEUR : signature du directeur —
      //    appliquée automatiquement à TOUS les bulletins de SES niveaux
      //    (même chaîne que le module Paramètres du portail directeur).
      case 'director-signature':
        return (
          <div className="bg-white rounded-xl border border-gray-200 shadow-sm overflow-hidden">
            <div className="px-6 py-4 border-b border-gray-100 bg-gray-50/60 flex items-center gap-2">
              <PenTool className="w-4 h-4 text-indigo-600" />
              <h2 className="text-sm font-bold text-gray-800">Ma signature de directeur</h2>
            </div>
            <div className="p-6">
              <DirectorSignatureSettings compact forceVisible />
            </div>
          </div>
        );

      // ⭐ case 'seals' supprimé — fusionné dans 'departments' (Administration et Cachets)
      case 'seals':
        return null;

      case 'orion':
        return null; // Removed tab — ORION accessible via widget flottant
      case 'atlas':
        return null; // Removed tab — ATLAS accessible via widget flottant
      case 'offline':
        return null; // Removed tab — sync hors-ligne gérée automatiquement
      case 'appareils':
        if (!canAccessDevices) {
          return (
            <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-6">
              <p className="text-gray-600">
                Accès réservé à la plateforme (PLATFORM_OWNER, PLATFORM_ADMIN), au promoteur et à la direction.
              </p>
            </div>
          );
        }
        return (
          <div className="space-y-6">
            <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-6">
              <div className="flex items-start justify-between mb-4 flex-wrap gap-2">
                <div>
                  <h3 className="text-lg font-semibold text-gray-800 flex items-center gap-2">
                    <Shield className="w-5 h-5 text-blue-600" />
                    Appareils autorisés
                  </h3>
                  <p className="text-sm text-gray-600 mt-1">
                    Suivez les appareils connectés à cet établissement, validez les nouveaux appareils et révoquez ceux qui sont suspects.
                  </p>
                </div>
              </div>

              {/* ⭐ Sous-onglets : Appareils connectés | Historique */}
              <div className="border-b border-gray-200 mb-5">
                <nav className="-mb-px flex gap-6" aria-label="Sous-onglets Appareils">
                  <button
                    type="button"
                    onClick={() => setDevicesSubTab('connected')}
                    className={`pb-3 px-1 text-sm font-medium border-b-2 transition-colors ${
                      devicesSubTab === 'connected'
                        ? 'border-blue-600 text-blue-700'
                        : 'border-transparent text-gray-500 hover:text-gray-700 hover:border-gray-300'
                    }`}
                  >
                    <Smartphone className="inline-block w-4 h-4 mr-1.5 -mt-0.5" />
                    Appareils connectés
                  </button>
                  <button
                    type="button"
                    onClick={() => setDevicesSubTab('history')}
                    className={`pb-3 px-1 text-sm font-medium border-b-2 transition-colors ${
                      devicesSubTab === 'history'
                        ? 'border-blue-600 text-blue-700'
                        : 'border-transparent text-gray-500 hover:text-gray-700 hover:border-gray-300'
                    }`}
                  >
                    <History className="inline-block w-4 h-4 mr-1.5 -mt-0.5" />
                    Historique de connexion
                  </button>
                </nav>
              </div>

              {/* ───── Sous-onglet : Appareils connectés ───── */}
              {devicesSubTab === 'connected' && (
                <div>
                  {/* Filtre période */}
                  <div className="mb-4 flex items-center gap-3 flex-wrap">
                    <label className="text-sm font-medium text-gray-700">Période :</label>
                    <div className="inline-flex rounded-md border border-gray-300 overflow-hidden">
                      {([['30d', '30 derniers jours'], ['month', 'Ce mois'], ['quarter', 'Ce trimestre'], ['year', 'Cette année']] as const).map(([k, label]) => (
                        <button
                          key={k}
                          type="button"
                          onClick={() => setDevicesPeriod(k)}
                          className={`px-3 py-1.5 text-xs font-medium ${
                            devicesPeriod === k ? 'bg-blue-600 text-white' : 'bg-white text-gray-700 hover:bg-gray-50'
                          }`}
                        >
                          {label}
                        </button>
                      ))}
                    </div>
                    <span className="text-xs text-gray-500">{devicesList.length} appareil(s)</span>
                  </div>

                  {devicesLoading ? (
                    <div className="flex items-center justify-center py-8">
                      <Loader2 className="w-8 h-8 animate-spin text-gray-400" />
                    </div>
                  ) : devicesList.length === 0 ? (
                    <div className="py-8 text-center text-gray-500">
                      <Smartphone className="w-12 h-12 mx-auto mb-3 text-gray-300" />
                      <p>Aucun appareil connecté sur cette période.</p>
                    </div>
                  ) : (
                    <div className="overflow-x-auto">
                      <table className="min-w-full border border-gray-200 rounded-lg">
                        <thead className="bg-gray-50">
                          <tr>
                            <th className="px-4 py-2 text-left text-sm font-medium text-gray-700 border-b">Appareil</th>
                            <th className="px-4 py-2 text-left text-sm font-medium text-gray-700 border-b">Type</th>
                            <th className="px-4 py-2 text-left text-sm font-medium text-gray-700 border-b">Utilisateur</th>
                            <th className="px-4 py-2 text-left text-sm font-medium text-gray-700 border-b">Adresse IP</th>
                            <th className="px-4 py-2 text-left text-sm font-medium text-gray-700 border-b">Dernière activité</th>
                            <th className="px-4 py-2 text-left text-sm font-medium text-gray-700 border-b">Statut</th>
                            <th className="px-4 py-2 text-right text-sm font-medium text-gray-700 border-b">Action</th>
                          </tr>
                        </thead>
                        <tbody>
                          {devicesList.map((d: any) => {
                            const isPending = d.isPendingValidation || (!d.isTrusted && !d.revokedAt);
                            return (
                              <tr key={d.id} className={`border-b border-gray-100 hover:bg-gray-50 ${isPending ? 'bg-amber-50/50' : ''}`}>
                                <td className="px-4 py-2 text-sm">
                                  <div className="font-medium text-gray-800">{d.deviceName || '—'}</div>
                                  {d.userAgent && <div className="text-[11px] text-gray-500 truncate max-w-xs">{d.userAgent}</div>}
                                </td>
                                <td className="px-4 py-2 text-sm">
                                  <DeviceTypeBadge type={d.deviceType} />
                                </td>
                                <td className="px-4 py-2 text-sm">
                                  {d.user ? (
                                    <div>
                                      <div className="font-medium text-gray-800">
                                        {`${d.user.firstName || ''} ${d.user.lastName || ''}`.trim() || d.user.email}
                                      </div>
                                      <div className="text-[11px] text-gray-500">{d.user.email}</div>
                                      {d.user.role && <div className="text-[11px] text-gray-400">{d.user.role}</div>}
                                    </div>
                                  ) : '—'}
                                </td>
                                <td className="px-4 py-2 text-sm font-mono text-gray-700">{d.ipAddress || '—'}</td>
                                <td className="px-4 py-2 text-sm text-gray-600">
                                  {d.lastUsedAt ? new Date(d.lastUsedAt).toLocaleString('fr-FR') : d.lastSyncAt ? new Date(d.lastSyncAt).toLocaleString('fr-FR') : '—'}
                                </td>
                                <td className="px-4 py-2">
                                  {isPending ? (
                                    <span className="inline-flex items-center px-2 py-0.5 rounded text-xs font-medium bg-amber-100 text-amber-800">
                                      En attente
                                    </span>
                                  ) : d.isTrusted ? (
                                    <span className="inline-flex items-center px-2 py-0.5 rounded text-xs font-medium bg-green-100 text-green-800">
                                      Approuvé
                                    </span>
                                  ) : (
                                    <span className="inline-flex items-center px-2 py-0.5 rounded text-xs font-medium bg-gray-100 text-gray-700">
                                      Inactif
                                    </span>
                                  )}
                                </td>
                                <td className="px-4 py-2 text-right whitespace-nowrap">
                                  {isPending && (
                                    <button
                                      type="button"
                                      onClick={async () => {
                                        try {
                                          const data = await settingsService.approveDevice(d.id) as any;
                                          if (data?.success) {
                                            showToast('success', data?.message || 'Appareil approuvé');
                                            setDevicesList((prev: any[]) => prev.map((x) => x.id === d.id ? { ...x, isTrusted: true, isPendingValidation: false } : x));
                                          } else {
                                            showToast('error', data?.error || 'Erreur');
                                          }
                                        } catch {
                                          showToast('error', 'Erreur lors de l\'approbation');
                                        }
                                      }}
                                      className="text-sm text-green-600 hover:text-green-800 font-medium mr-3"
                                    >
                                      Approuver
                                    </button>
                                  )}
                                  <button
                                    type="button"
                                    onClick={async () => {
                                      const ok = await confirmDialog.warning('Les sessions et la sync offline de cet appareil seront invalidées. Voulez-vous continuer ?', 'Révoquer l\'appareil');
                                      if (!ok) return;
                                      try {
                                        const data = await settingsService.revokeDevice(d.id) as any;
                                        if (data?.success || data?.message) {
                                          showToast('success', data?.message || 'Appareil révoqué avec succès');
                                          setDevicesList((prev: any[]) => prev.filter((x) => x.id !== d.id));
                                        } else {
                                          showToast('error', data?.message || data?.error || 'Erreur lors de la révocation');
                                        }
                                      } catch {
                                        showToast('error', 'Erreur lors de la révocation');
                                      }
                                    }}
                                    className="text-sm text-red-600 hover:text-red-800 font-medium"
                                  >
                                    Révoquer
                                  </button>
                                </td>
                              </tr>
                            );
                          })}
                        </tbody>
                      </table>
                    </div>
                  )}
                </div>
              )}

              {/* ───── Sous-onglet : Historique de connexion ───── */}
              {devicesSubTab === 'history' && (
                <div>
                  {/* Filtres */}
                  <div className="mb-4 flex items-center gap-3 flex-wrap">
                    <label className="text-sm font-medium text-gray-700">Action :</label>
                    <select
                      value={loginHistoryFilter.action ?? ''}
                      onChange={(e) => { setLoginHistoryFilter((f) => ({ ...f, action: e.target.value || undefined })); setLoginHistoryPage(1); }}
                      className="px-2 py-1 border border-gray-300 rounded text-sm"
                    >
                      <option value="">Toutes</option>
                      <option value="LOGIN">Connexion</option>
                      <option value="LOGOUT">Déconnexion</option>
                      <option value="LOGIN_FAILED">Échec connexion</option>
                      <option value="DEVICE_REVOKED">Appareil révoqué</option>
                      <option value="DEVICE_APPROVED">Appareil approuvé</option>
                      <option value="LOCKOUT">Verrouillage</option>
                    </select>
                    <label className="text-sm font-medium text-gray-700 ml-2">Statut :</label>
                    <select
                      value={loginHistoryFilter.status ?? ''}
                      onChange={(e) => { setLoginHistoryFilter((f) => ({ ...f, status: e.target.value || undefined })); setLoginHistoryPage(1); }}
                      className="px-2 py-1 border border-gray-300 rounded text-sm"
                    >
                      <option value="">Tous</option>
                      <option value="SUCCESS">Succès</option>
                      <option value="FAILED">Échec</option>
                    </select>
                    <span className="text-xs text-gray-500 ml-auto">{loginHistoryTotal} entrée(s) — page {loginHistoryPage}/{loginHistoryTotalPages}</span>
                  </div>

                  {loginHistoryLoading ? (
                    <div className="flex items-center justify-center py-8">
                      <Loader2 className="w-8 h-8 animate-spin text-gray-400" />
                    </div>
                  ) : loginHistory.length === 0 ? (
                    <div className="py-8 text-center text-gray-500">
                      <History className="w-12 h-12 mx-auto mb-3 text-gray-300" />
                      <p>Aucune entrée dans l&apos;historique de connexion.</p>
                    </div>
                  ) : (
                    <>
                      <div className="overflow-x-auto">
                        <table className="min-w-full border border-gray-200 rounded-lg">
                          <thead className="bg-gray-50">
                            <tr>
                              <th className="px-4 py-2 text-left text-sm font-medium text-gray-700 border-b">Date / Heure</th>
                              <th className="px-4 py-2 text-left text-sm font-medium text-gray-700 border-b">Utilisateur</th>
                              <th className="px-4 py-2 text-left text-sm font-medium text-gray-700 border-b">Action</th>
                              <th className="px-4 py-2 text-left text-sm font-medium text-gray-700 border-b">Appareil</th>
                              <th className="px-4 py-2 text-left text-sm font-medium text-gray-700 border-b">Adresse IP</th>
                              <th className="px-4 py-2 text-left text-sm font-medium text-gray-700 border-b">Statut</th>
                              <th className="px-4 py-2 text-left text-sm font-medium text-gray-700 border-b">Détail</th>
                            </tr>
                          </thead>
                          <tbody>
                            {loginHistory.map((log: any) => (
                              <tr key={log.id} className="border-b border-gray-100 hover:bg-gray-50">
                                <td className="px-4 py-2 text-sm text-gray-700 whitespace-nowrap">
                                  {new Date(log.createdAt).toLocaleString('fr-FR')}
                                </td>
                                <td className="px-4 py-2 text-sm">
                                  {log.user ? (
                                    <div>
                                      <div className="font-medium text-gray-800">
                                        {`${log.user.firstName || ''} ${log.user.lastName || ''}`.trim() || log.user.email}
                                      </div>
                                      <div className="text-[11px] text-gray-500">{log.user.email}</div>
                                    </div>
                                  ) : '—'}
                                </td>
                                <td className="px-4 py-2 text-sm">
                                  <ActionBadge action={log.action} />
                                </td>
                                <td className="px-4 py-2 text-sm">
                                  {log.device ? (
                                    <div>
                                      <div className="font-medium text-gray-800">{log.device.name || log.device.type || '—'}</div>
                                      <div className="text-[11px] text-gray-500">
                                        <DeviceTypeBadge type={log.device.type} />
                                        {log.device.ip && <span className="ml-2 font-mono">{log.device.ip}</span>}
                                      </div>
                                    </div>
                                  ) : '—'}
                                </td>
                                <td className="px-4 py-2 text-sm font-mono text-gray-700">{log.ipAddress || '—'}</td>
                                <td className="px-4 py-2">
                                  {log.status === 'SUCCESS' ? (
                                    <span className="inline-flex items-center px-2 py-0.5 rounded text-xs font-medium bg-green-100 text-green-800">Succès</span>
                                  ) : log.status === 'FAILED' ? (
                                    <span className="inline-flex items-center px-2 py-0.5 rounded text-xs font-medium bg-red-100 text-red-800">Échec</span>
                                  ) : (
                                    <span className="inline-flex items-center px-2 py-0.5 rounded text-xs font-medium bg-gray-100 text-gray-700">{log.status}</span>
                                  )}
                                </td>
                                <td className="px-4 py-2 text-xs text-gray-600 max-w-xs">
                                  {log.reason || '—'}
                                </td>
                              </tr>
                            ))}
                          </tbody>
                        </table>
                      </div>

                      {/* Pagination */}
                      {loginHistoryTotalPages > 1 && (
                        <div className="mt-4 flex items-center justify-center gap-2">
                          <button
                            type="button"
                            onClick={() => setLoginHistoryPage((p) => Math.max(1, p - 1))}
                            disabled={loginHistoryPage === 1}
                            className="px-3 py-1 text-sm border border-gray-300 rounded disabled:opacity-50 hover:bg-gray-50"
                          >
                            Précédent
                          </button>
                          <span className="text-sm text-gray-600">
                            Page {loginHistoryPage} / {loginHistoryTotalPages}
                          </span>
                          <button
                            type="button"
                            onClick={() => setLoginHistoryPage((p) => Math.min(loginHistoryTotalPages, p + 1))}
                            disabled={loginHistoryPage === loginHistoryTotalPages}
                            className="px-3 py-1 text-sm border border-gray-300 rounded disabled:opacity-50 hover:bg-gray-50"
                          >
                            Suivant
                          </button>
                        </div>
                      )}
                    </>
                  )}
                </div>
              )}
            </div>
          </div>
        );
      // ⭐ MULTI-ÉCOLES — activation d'une école annexe depuis les paramètres
      //    (promoteurs uniquement — payant par école, contrat conforme au Word)
      case 'group':
        return (
          <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-6">
            <MultiSchoolSettingsSection
              user={{
                role: user?.role,
                firstName: user?.firstName,
                lastName: user?.lastName,
                email: user?.email,
                tenantId: user?.tenantId,
              }}
              onSchoolCreated={() => {
                // L'école créée rejoint le groupe au prochain rechargement de
                // session (available-tenants / vue groupe) — rappel discret.
                showToast('success', 'École annexe ajoutée à votre groupe.');
              }}
            />
          </div>
        );

      default:
        return null;
    }
  };

  return (
    <>
    {confirmDialog.dialog}
    <div className="space-y-6 overflow-x-hidden">
      <ModuleHeader
        title="Paramètres de l'application"
        description="La plateforme de pilotage éducatif nouvelle génération. Prenez le gouvernail de votre institution. Configurez l'établissement, activez/désactivez des capacités, adaptez le comportement métier."
        icon="settings"
        kpis={[]}
        actions={[]}
      />

      {/* Toast */}
      {toast && (
        <div className={`fixed top-4 right-4 z-50 flex items-center gap-2 px-4 py-3 rounded-lg shadow-lg ${
          toast.type === 'success' ? 'bg-green-100 text-green-800' : 'bg-red-100 text-red-800'
        }`}>
          {toast.type === 'success' ? <CheckCircle className="w-5 h-5" /> : <AlertCircle className="w-5 h-5" />}
          {toast.message}
        </div>
      )}

      {/* ⭐ Modal — activation du niveau SECONDAIRE : nom différent du
          maternelle/primaire ? (écoles combinées). « Oui » bascule vers
          l'onglet Identité et met en évidence la section secondaire. */}
      {secondaryNameModalOpen && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/50"
          onClick={() => setSecondaryNameModalOpen(false)}
        >
          <div
            className="bg-white rounded-lg shadow-xl max-w-md w-full p-6"
            onClick={(e) => e.stopPropagation()}
          >
            <h3 className="text-lg font-bold text-gray-900 mb-1">Nom du niveau secondaire</h3>
            <p className="text-sm text-gray-600 mb-3">
              Le nom de votre établissement du niveau secondaire est-il différent de celui du niveau maternelle/primaire ?
            </p>
            <p className="text-xs text-gray-500 mb-4">
              Les informations du secondaire (nom, contacts, logo) remplacent celles de l&apos;établissement uniquement sur les documents du secondaire. Le site institutionnel public conserve l&apos;identité maternelle/primaire.
            </p>
            <div className="flex flex-col sm:flex-row gap-2">
              <button
                type="button"
                onClick={() => {
                  setActiveTab('identity');
                  setFocusSecondaryIdentity(true);
                  setSecondaryNameModalOpen(false);
                }}
                className="flex-1 px-4 py-2 bg-blue-600 text-white text-sm font-medium rounded-md hover:bg-blue-700"
              >
                Oui, il est différent
              </button>
              <button
                type="button"
                onClick={() => setSecondaryNameModalOpen(false)}
                className="flex-1 px-4 py-2 border border-gray-300 text-gray-700 text-sm font-medium rounded-md hover:bg-gray-50"
              >
                Non, c&apos;est le même nom
              </button>
            </div>
          </div>
        </div>
      )}

      <div className="p-6 overflow-x-hidden">
        {/* Navigation par onglets - scroll horizontal isolé */}
        <div className="bg-white rounded-lg shadow-sm border border-gray-200 mb-6 overflow-hidden">
          <div className="flex border-b border-gray-200 overflow-x-auto scrollbar-thin scrollbar-thumb-gray-300 scrollbar-track-gray-100">
            {tabs
              .filter((tab) => tab.id !== 'appareils' || canAccessDevices)
              .map((tab) => {
              const Icon = tab.icon;
              return (
                <button
                  key={tab.id}
                  onClick={() => setActiveTab(tab.id)}
                  className={`flex items-center gap-2 px-4 py-3 text-sm font-medium whitespace-nowrap transition-colors ${
                    activeTab === tab.id
                      ? 'text-blue-600 border-b-2 border-blue-600 bg-blue-50'
                      : 'text-gray-600 hover:text-gray-800 hover:bg-gray-50'
                  }`}
                >
                  <Icon className="w-4 h-4" />
                  {tab.label}
                </button>
              );
            })}
          </div>
        </div>

        {/* Contenu */}
        {loading ? (
          <div className="flex items-center justify-center py-12">
            <Loader2 className="w-8 h-8 animate-spin text-blue-600" />
            <span className="ml-2 text-gray-600">Chargement des paramètres...</span>
          </div>
        ) : (
          renderTabContent()
        )}
      </div>
    </div>
    </>
  );
}
