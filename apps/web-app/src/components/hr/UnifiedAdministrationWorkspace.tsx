'use client';

/**
 * ============================================================================
 * UNIFIED ADMINISTRATION WORKSPACE
 * ============================================================================
 *
 * Point d'entrée UNIQUE et centralisé pour gérer tout le personnel de
 * l'établissement par niveau scolaire (et par piste linguistique si bilingue).
 *
 * Fonctionnalités :
 *   1. Sélecteur de niveau scolaire en haut (Maternelle / Primaire / Secondaire).
 *      Les unités proviennent de /api/admin-structure/groups (mode SEPARATE
 *      ou FUSED_MATERNELLE_PRIMAIRE géré automatiquement).
 *
 *   2. Sélecteur de piste linguistique (FR / EN) si l'option bilingue est activée
 *      dans les paramètres. Permet de définir séparément l'équipe francophone
 *      et l'équipe anglophone pour chaque niveau.
 *
 *   3. Section "Équipe administrative" : tableau des affectations existantes
 *      (poste, titulaire, période, signature, actions) + bouton "Affecter un
 *      poste" qui ouvre un modal complet (poste, staff, functionLabel,
 *      période, signature upload/canvas, envoi identifiants).
 *
 *   4. Section "Équipe enseignante" : liste des enseignants du niveau+track
 *      sélectionné, avec :
 *      - Bouton « Modifier » par enseignant → modal (niveau, poste, langues)
 *      - Bouton « Retirer » par enseignant → désaffectation immédiate (confirm)
 *        ⭐ Même pattern que l'équipe administrative (Modifier + Supprimer)
 *      - Bouton « Affecter » pour les enseignants non affectés (affectation 1 clic)
 *      - Toggle FR/EN par enseignant (si bilingue) pour marquer les langues
 *        qu'il enseigne dans ce niveau
 *      - Recherche par nom/matricule/poste
 *
 * Endpoints utilisés :
 *   GET    /api/admin-structure/groups                 → unités admin + mode
 *   GET    /api/school-levels                          → niveaux scolaires actifs
 *   GET    /api/hr/staff?status=ACTIVE                 → liste du personnel
 *   GET    /api/staff-admin-assignments                → affectations admin existantes
 *   POST   /api/staff-admin-assignments                → créer une affectation admin
 *   DELETE /api/staff-admin-assignments/:id            → supprimer une affectation admin
 *   PUT    /api/hr/staff/batch-assign-level            → affecter enseignants à un niveau
 *   PUT    /api/hr/staff/:staffId                      → mettre à jour un staff
 *                                                        (schoolLevelId, assignedLanguages)
 *   POST   /api/hr/staff/:staffId/generate-credentials → envoyer identifiants
 *   POST   /api/settings/stamps/generate               → générer cachets par niveau
 *   POST   /api/settings/signature/generate            → générer signature officielle
 *
 * Remplace :
 *   - DirectorsWorkspace.tsx (rôles directeur déjà couverts par ROLES_BY_LEVEL)
 *   - TeacherLevelAssignment.tsx comme sous-tab de Collaborateurs
 * ============================================================================
 */

import { useState, useEffect, useCallback, useMemo } from 'react';
import {
  Loader2, AlertCircle, CheckCircle2, Trash2, Upload, Pen, School,
  Stamp, Plus, Mail, UserCheck, Eraser, FileSignature, X, Globe,
  ShieldCheck, Calendar, Send, GraduationCap, Search, Filter,
  Baby, BookOpen, Users, Edit3, Info, RefreshCw, UserMinus,
} from 'lucide-react';
import { useBilingual, type LanguageTrack } from '@/contexts/BilingualContext';
import { useModuleContext } from '@/hooks/useModuleContext';
import { useAppSession } from '@/contexts/AppSessionContext';
import { getClientAuthorizationHeader } from '@/lib/auth/client-access-token';
import { SignatureCanvas } from '@/components/ui/SignatureCanvas';
import {
  Dialog, DialogContent, DialogHeader, DialogTitle, DialogFooter, DialogDescription,
} from '@/components/ui/dialog';
import { Button } from '@/components/ui/button';
import { Card } from '@/components/ui/card';
import {
  Table, TableHeader, TableBody, TableHead, TableRow, TableCell,
} from '@/components/ui/table';
import { cn } from '@/lib/utils';
import { toast } from '@/components/ui/toast';
import {
  ADMIN_ROLE_LABELS, ROLES_BY_UNIT, ADMIN_UNIT_LABELS, LEVEL_CODE_TO_UNIT,
  adminRoleLabelFor,
  type AdminRole,
} from '@/lib/constants/admin-roles';
// ⭐ 2026-11-23 — postes « Professeur de <matière> » dérivés des matières
//    suggérées du catalogue Pédagogie → Matières & programmes (secondaire).
import {
  teachingPostesForLevel,
  OTHER_POSTE_VALUE,
} from '@/lib/pedagogy/subject-catalogue';

// ── Palette Academia Helm ───────────────────────────────────────────────────
const PRIMARY = '#1A2BA6'; // Royal Blue

// ── Types ───────────────────────────────────────────────────────────────────
interface SchoolLevel {
  id: string;
  code: string; // 'MATERNELLE' | 'PRIMAIRE' | 'SECONDAIRE' (codes français)
  name: string;
  isActive: boolean;
}

interface AdminGroup {
  unit: 'MAT' | 'PRI' | 'SEC' | 'MAT_PRI' | 'ALL';
  label: string;
  levelIds: string[];
  levelCodes: string[];
}

interface StaffOption {
  id: string;
  firstName: string;
  lastName: string;
  email: string | null;
  phone: string | null;
  position: string | null;
  status: string;
  roleType?: string | null;
  category?: string | null;
  employeeNumber?: string | null;
  // ⭐ LOT 225 — sexe du membre du personnel (renvoyé par GET /hr/staff) :
  //    pilote le fléchage « Directrice » quand une femme est affectée au
  //    poste de directeur (exigence promoteur).
  gender?: string | null;
  schoolLevelId?: string | null;
  schoolLevel?: { id: string; code: string; name?: string } | null;
  assignedLanguages?: string[] | null;
  // ⭐ 2026-11-23 — « a déjà un compte utilisateur » (exposé par GET /hr/staff
  //    via une requête batch email→User) : badge « Sans identifiants » +
  //    cible de l'envoi d'identifiants EN MASSE (exigence promoteur).
  hasUserAccount?: boolean;
}

interface AdminAssignment {
  id: string;
  staffId: string;
  schoolLevelCode: string;
  adminRole: AdminRole | string;
  /// ⭐ Piste linguistique du poste (Filtre Rôles × Pistes × Niveaux) :
  ///    UUID AcademicTrack | null = les deux pistes (D1)
  academicTrackId?: string | null;
  academicTrack?: { id: string; code: string; name?: string } | null;
  academicYearId: string | null;
  startDate: string;
  endDate: string | null;
  isActive: boolean;
  staff?: {
    id: string;
    firstName: string;
    lastName: string;
    email: string | null;
    phone: string | null;
    employeeNumber?: string | null;
  } | null;
}

interface AssignmentFormState {
  adminRole: string;
  staffId: string;
  functionLabel: string;
  startDate: string;
  endDate: string;
  language: 'FR' | 'EN' | 'NONE';
  signatureDataUrl: string | null;
  signatureUploadedUrl: string | null;
  sendCredentials: boolean;
}

/** Réponse de POST /api/hr/staff/:id/generate-credentials.
 *  ⚆ emailSent=false → identifiants créés mais email NON parti (ex: quota
 *  d'envoi du fournisseur) : il faut l'afficher à l'utilisateur au lieu d'un
 *  faux « Identifiants envoyés ».
 *  ⭐ LOT 223 — loginVerified : le backend a SIMULÉ les chemins de connexion
 *  réels avec le mot de passe généré (portail école email, portail enseignant
 *  matricule, espace enseignant autonome) — le système qui génère le mot de
 *  passe ne peut plus déclarer ensuite qu'il est « incorrect » sans
 *  contradiction détectée à la génération même.
 */
interface CredentialResponse {
  success?: boolean;
  message?: string;
  userId?: string;
  username?: string;
  email?: string;
  emailSent?: boolean;
  emailError?: string;
  hasTeacherProfile?: boolean;
  teacherMatricule?: string;
  loginVerified?: boolean;
  verification?: string[];
}

/** ⭐ LOT 223 — Réponse de GET /api/hr/staff/:id/credentials-status
 *  (diagnostic de connexion lecture seule — « pourquoi il ne peut pas se
 *  connecter ? » en un clic, sans deviner). */
interface CredentialsStatusResponse {
  staff: {
    id: string;
    name: string;
    email: string | null;
    matricule: string | null;
    status: string | null;
    roleType?: string | null;
    position?: string | null;
  };
  teacherProfile: { id: string; email: string | null; status: string | null; matricule: string | null } | null;
  emailDrift: boolean;
  candidateEmails: string[];
  accounts: Array<{
    email: string;
    exists: boolean;
    detail?: string;
    status?: string;
    role?: string;
    tenantMatched?: boolean;
    accountTenantId?: string | null;
    lastLogin?: string | null;
    lastCredentialEmailAt?: string | null;
    lastEmailPasswordUsable?: boolean | null;
    hasTeacherRealm?: boolean;
    realmAligned?: boolean | null;
  }>;
  verdict: 'ready' | 'blocked' | 'incomplete';
  summary: string;
}

const EMPTY_FORM: AssignmentFormState = {
  adminRole: '',
  staffId: '',
  functionLabel: '',
  startDate: new Date().toISOString().slice(0, 10),
  endDate: '',
  language: 'NONE',
  signatureDataUrl: null,
  signatureUploadedUrl: null,
  sendCredentials: true,
};

// ── ⭐ 2026-11-23 — Sélecteur « Poste / Matière enseignée » ──────────────────
//    Avant : simple champ texte libre (« Ex: Instituteur(trice) du Primaire,
//    Professeur d'Anglais… »). Désormais : un SÉLECTEUR COMPLET alimenté par
//    les matières suggérées au niveau du module Pédagogie → Matières &
//    programmes (secondaire : Professeur de Français, Professeur d'Anglais,
//    Professeur de Mathématiques…), + un repli « Autre (saisie libre) » et la
//    conservation de la valeur courante si elle n'est pas dans la liste.
//    Le titre choisi est ensuite visible devant le nom de l'enseignant dans
//    Pédagogie → Enseignants & Affectations (modals d'affectation).
function TeachingPosteSelect({
  value,
  onChange,
  levelName,
  selectId,
}: {
  value: string;
  onChange: (v: string) => void;
  levelName?: string | null;
  selectId?: string;
}) {
  const options = useMemo(() => teachingPostesForLevel(levelName), [levelName]);
  const isKnown = !value || options.includes(value);
  const [customMode, setCustomMode] = useState(!isKnown);
  const selectValue = customMode ? OTHER_POSTE_VALUE : (value || '');
  return (
    <div className="space-y-2">
      <select
        id={selectId}
        value={selectValue}
        onChange={(e) => {
          if (e.target.value === OTHER_POSTE_VALUE) {
            setCustomMode(true);
          } else {
            setCustomMode(false);
            onChange(e.target.value);
          }
        }}
        className="w-full text-sm border border-slate-300 rounded-lg px-3 py-2.5 focus:ring-2 focus:ring-blue-500 focus:border-blue-500 bg-white"
      >
        <option value="">— Sélectionner le poste / la matière enseignée —</option>
        {/* Valeur courante conservée si elle n'est pas dans la liste proposée
            (ex: ancien poste « Professeur » générique, poste métier…) */}
        {!customMode && value && !options.includes(value) && (
          <option value={value}>{value}</option>
        )}
        {options.map((p) => (
          <option key={p} value={p}>{p}</option>
        ))}
        <option value={OTHER_POSTE_VALUE}>Autre (saisie libre)</option>
      </select>
      {customMode && (
        <input
          type="text"
          value={value}
          onChange={(e) => onChange(e.target.value)}
          placeholder="Précisez le poste (ex: Professeur d'Espagnol, Instituteur bilingue…)"
          className="w-full text-sm border border-slate-300 rounded-lg px-3 py-2.5 focus:ring-2 focus:ring-blue-500 focus:border-blue-500"
        />
      )}
    </div>
  );
}

// ── Helpers ─────────────────────────────────────────────────────────────────
async function authedFetch<T>(
  path: string,
  options?: { method?: string; body?: any },
): Promise<T> {
  const method = options?.method ?? 'GET';
  let url = path;
  if (method === 'GET') {
    const sep = url.includes('?') ? '&' : '?';
    url = `${url}${sep}_t=${Date.now()}`;
  }
  const res = await fetch(url, {
    method,
    headers: {
      'Content-Type': 'application/json',
      ...getClientAuthorizationHeader(),
    },
    credentials: 'include',
    cache: 'no-store',
    ...(options?.body && { body: JSON.stringify(options.body) }),
  });
  const text = await res.text();
  if (!res.ok) {
    let msg = res.statusText || 'Erreur réseau';
    if (text.trim()) {
      try {
        const j = JSON.parse(text);
        msg = j.message || j.error || msg;
      } catch { /* keep default */ }
    }
    throw new Error(msg);
  }
  if (!text.trim()) return null as T;
  try { return JSON.parse(text) as T; } catch {
    throw new Error('Réponse invalide du serveur');
  }
}

function formatDate(iso?: string | null): string {
  if (!iso) return '—';
  try {
    const d = new Date(iso);
    if (isNaN(d.getTime())) return '—';
    return d.toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit', year: 'numeric' });
  } catch { return '—'; }
}

function getUnitColor(unit: string): { bg: string; text: string; border: string } {
  switch (unit) {
    case 'MAT': return { bg: '#FEE2E2', text: '#B91C1C', border: '#FCA5A5' };
    case 'PRI': return { bg: '#DBEAFE', text: '#1E40AF', border: '#93C5FD' };
    case 'SEC': return { bg: '#D1FAE5', text: '#065F46', border: '#6EE7B7' };
    case 'MAT_PRI': return { bg: '#FEF3C7', text: '#92400E', border: '#FCD34D' };
    default: return { bg: '#F3F4F6', text: '#374151', border: '#D1D5DB' };
  }
}

// ── Icônes par niveau (pour le sélecteur) ────────────────────────────────────
const LEVEL_ICONS: Record<string, React.ComponentType<{ className?: string }>> = {
  MAT: Baby,
  PRI: BookOpen,
  SEC: School,
  MAT_PRI: School,
};

// ============================================================================
//  COMPOSANT PRINCIPAL
// ============================================================================

export default function UnifiedAdministrationWorkspace() {
  const moduleCtx = useModuleContext();
  const { isEnabled: isBilingual, currentTrack, setCurrentTrack } = useBilingual();

  const currentTenant = moduleCtx?.tenant;
  const currentAcademicYear = moduleCtx?.academicYear;
  const tenantId = moduleCtx?.tenantId;
  const academicYearId = currentAcademicYear?.id;
  // ⭐ Session pour accéder au promoteur (génération de cachet)
  const { user: sessionUser } = useAppSession();

  // ── États UI ──────────────────────────────────────────────────────────────
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [deleting, setDeleting] = useState<string | null>(null);
  const [sendingCredentials, setSendingCredentials] = useState<string | null>(null);
  const [generatingStamp, setGeneratingStamp] = useState<string | null>(null);
  // ⭐ Stamp version: incremented after each generation to force StampPreviewCard to refetch
  const [stampVersion, setStampVersion] = useState(Date.now());
  const [generatingSignature, setGeneratingSignature] = useState(false);
  const [generatingRowSignature, setGeneratingRowSignature] = useState<string | null>(null);
  // ⭐ Resetting signature: per-assignment id being reset to null
  const [resettingSignature, setResettingSignature] = useState<string | null>(null);
  // ⭐ Signatures list loaded from /api/settings/signatures — used to
  //    determine if a signature already exists for a given (role + level),
  //    and to display the existing signature image instead of the
  //    "Lien signature" button.
  const [signatures, setSignatures] = useState<any[]>([]);
  // ⭐ Stamp modal state — opened when user clicks "Cachet" on a row.
  //    Stores the staff info + the URLs of the generated circular and
  //    rectangular nominative stamps so they can be displayed in a modal.
  const [stampModal, setStampModal] = useState<{
    open: boolean;
    staffName: string;
    holderRole: string;
    circularUrl: string | null;
    rectangularUrl: string | null;
    loading: boolean;
  }>({ open: false, staffName: '', holderRole: '', circularUrl: null, rectangularUrl: null, loading: false });
  // ⭐ État pour le modal d'affectation enseignant (permet d'affecter
  //    un poste enseignant à n'importe quel staff, même un admin/comptable)
  const [teacherAssignModalOpen, setTeacherAssignModalOpen] = useState(false);
  const [teacherAssignForm, setTeacherAssignForm] = useState({
    staffId: '',
    position: '',
  });
  const [savingTeacherAssign, setSavingTeacherAssign] = useState(false);
  // ⭐ État pour le modal de modification d'une affectation enseignant
  //    (niveau scolaire + poste + langues) — même pattern que l'édition admin
  const [teacherEditModalOpen, setTeacherEditModalOpen] = useState(false);
  const [teacherEditForm, setTeacherEditForm] = useState<{
    staffId: string;
    staffName: string;
    schoolLevelId: string;
    position: string;
    languages: string[];
  }>({ staffId: '', staffName: '', schoolLevelId: '', position: '', languages: [] });
  const [savingTeacherEdit, setSavingTeacherEdit] = useState(false);
  // ⭐ État pour le retrait immédiat d'une affectation enseignant (bouton Retirer)
  const [removingTeacherId, setRemovingTeacherId] = useState<string | null>(null);
  // ⭐ Modals de confirmation personnalisés — remplacent les confirm() génériques
  //    du navigateur (visuels pauvres, bloquants, non stylés) :
  //    - Supprimer une affectation de l'équipe administrative
  //    - Retirer un enseignant de l'équipe enseignante
  const [deleteAssignmentConfirm, setDeleteAssignmentConfirm] = useState<AdminAssignment | null>(null);
  const [removeTeacherConfirm, setRemoveTeacherConfirm] = useState<{ staff: StaffOption; groupLabel: string } | null>(null);
  // ⭐ État pour l'édition d'une affectation admin existante
  const [editingAssignment, setEditingAssignment] = useState<AdminAssignment | null>(null);
  const [sendingTeacherCredentials, setSendingTeacherCredentials] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [success, setSuccess] = useState<string | null>(null);

  // ── ⭐ 2026-09-16 — ACCRÉDITATIONS (promoteur → modules supplémentaires) ──
  //    Le promoteur peut donner à N'IMPORTE QUEL staff l'accès à des modules
  //    qu'il ne voit pas normalement (ex: Finance à un Directeur). Persisté
  //    dans staff_accreditations, exposé au staff via my-context.extraModules.
  const [accredOverview, setAccredOverview] = useState<
    Array<{
      module: string;
      staffId: string;
      firstName?: string;
      lastName?: string;
      position?: string | null;
      grantedAt?: string;
    }>
  >([]);
  const [accredLoading, setAccredLoading] = useState(false);
  const [accredStaffId, setAccredStaffId] = useState<string>('');
  const [accredSaving, setAccredSaving] = useState<string | null>(null); // `${staffId}:${module}`

  const isPromoterLike =
    !!sessionUser &&
    ['PROMOTEUR', 'PROMOTER', 'SCHOOL_OWNER', 'SCHOOL_ADMIN', 'SUPER_ADMIN', 'PLATFORM_OWNER', 'SUPER_DIRECTOR'].includes(
      sessionUser.role as string,
    );

  // ── États données ─────────────────────────────────────────────────────────
  const [adminGroups, setAdminGroups] = useState<AdminGroup[]>([]);
  const [adminMode, setAdminMode] = useState<'SEPARATE' | 'FUSED_MATERNELLE_PRIMAIRE'>('SEPARATE');
  const [schoolLevels, setSchoolLevels] = useState<SchoolLevel[]>([]);
  const [staffList, setStaffList] = useState<StaffOption[]>([]);
  const [assignments, setAssignments] = useState<AdminAssignment[]>([]);

  // ── États sélection ───────────────────────────────────────────────────────
  const [selectedUnit, setSelectedUnit] = useState<string | null>(null);

  // ── États modal admin ────────────────────────────────────────────────────
  const [modalOpen, setModalOpen] = useState(false);
  const [modalUnit, setModalUnit] = useState<string | null>(null);
  const [form, setForm] = useState<AssignmentFormState>(EMPTY_FORM);
  const [signatureMode, setSignatureMode] = useState<'upload' | 'canvas' | 'none'>('none');

  // ── États section enseignants ─────────────────────────────────────────────
  const [searchQuery, setSearchQuery] = useState('');
  const [pendingTeacherChanges, setPendingTeacherChanges] = useState<
    Record<string, { levelId: string | null; languages?: string[] }>
  >({});

  // ── Dismiss auto du success ───────────────────────────────────────────────
  useEffect(() => {
    if (!success) return;
    const t = setTimeout(() => setSuccess(null), 4000);
    return () => clearTimeout(t);
  }, [success]);

  // ── Chargement initial ────────────────────────────────────────────────────
  const loadData = useCallback(async () => {
    if (!tenantId) return;
    setLoading(true);
    setError(null);
    try {
      // 1. Niveaux scolaires actifs
      const levelsData = await authedFetch<SchoolLevel[] | { items?: SchoolLevel[] }>('/api/school-levels');
      const levels = Array.isArray(levelsData) ? levelsData : (levelsData?.items ?? []);
      const activeLevels = levels.filter((l) => l.id !== 'ALL' && l.isActive);
      setSchoolLevels(activeLevels);

      // 2. Structure administrative (mode + groups)
      try {
        const groupsData = await authedFetch<{ mode: string; groups: AdminGroup[] }>(
          '/api/admin-structure/groups',
        );
        if (groupsData?.mode) {
          setAdminMode(groupsData.mode as 'SEPARATE' | 'FUSED_MATERNELLE_PRIMAIRE');
        }
        if (Array.isArray(groupsData?.groups)) {
          const groups = groupsData.groups.filter((g) => g.unit !== 'ALL');
          setAdminGroups(groups);
          // Auto-sélection du premier groupe s'il n'y en a pas déjà un sélectionné
          if (groups.length > 0) {
            setSelectedUnit((prev) => prev ?? groups[0].unit);
          }
        }
      } catch (err) {
        console.warn('admin-structure/groups unavailable, falling back:', err);
        const fallbackGroups: AdminGroup[] = activeLevels.map((l) => ({
          unit: (LEVEL_CODE_TO_UNIT[l.code] || 'MAT') as AdminGroup['unit'],
          label: l.name,
          levelIds: [l.id],
          levelCodes: [l.code],
        }));
        setAdminGroups(fallbackGroups);
        setAdminMode('SEPARATE');
        if (fallbackGroups.length > 0) {
          setSelectedUnit((prev) => prev ?? fallbackGroups[0].unit);
        }
      }

      // 3. Liste du personnel actif + en cours d'embauche
      //    On inclut ACTIVE (en poste), PENDING_SIGNATURE (contrat pas encore signé)
      //    et PENDING_HIRE (embauche initiée mais pas finalisée) pour permettre à
      //    l'utilisateur de les affecter à un niveau dès la phase d'embauche.
      //    ⚠️ Sans PENDING_HIRE, les enseignants anglophones fraîchement recrutés
      //    via le flux public n'apparaissent pas dans l'onglet Administration.
      try {
        // On récupère TOUT le staff (pas de filtre status) et on filtre côté frontend
        // car l'API /api/hr/staff accepte un seul paramètre status à la fois.
        // ⭐ LOT 225 — includePromoter=true : le PROMOTEUR de l'école figure
        //    désormais dans la liste des membres du personnel (il peut être
        //    affecté directeur d'un niveau — exigence promoteur). Le backend
        //    crée automatiquement la fiche Staff du promoteur si elle manque.
        const staffData = await authedFetch<StaffOption[] | { items?: StaffOption[]; data?: StaffOption[] }>(
          `/api/hr/staff?limit=500&includePromoter=true`,
        );
        const allStaff = Array.isArray(staffData)
          ? staffData
          : (staffData?.items ?? staffData?.data ?? []);
        // Filtrer côté frontend : ne garder que les statuts exploitables
        const VALID_STATUSES = new Set(['ACTIVE', 'PENDING_SIGNATURE', 'PENDING_HIRE', 'active']);
        setStaffList(allStaff.filter((s) => !s.status || VALID_STATUSES.has(s.status)));
      } catch (err) {
        console.warn('Failed to load staff list:', err);
        setStaffList([]);
      }

      // 4. Affectations admin existantes
      //    ⭐ FIX 2026-09-09 (« bascule d'année globale ») : on passe
      //    academicYearId (année du CONTEXTE — sélecteur global du header) :
      //    l'onglet Administration du module RH affiche les affectations de
      //    l'année sélectionnée (+ les affectations sans année, héritées).
      //    Avant : liste globale sans année, jamais rechargée au switch.
      try {
        const assignmentsUrl = academicYearId
          ? `/api/staff-admin-assignments?academicYearId=${encodeURIComponent(academicYearId)}`
          : '/api/staff-admin-assignments';
        const assignmentsData = await authedFetch<AdminAssignment[] | { items?: AdminAssignment[] }>(
          assignmentsUrl,
        );
        const all = Array.isArray(assignmentsData) ? assignmentsData : (assignmentsData?.items ?? []);
        setAssignments(all);
      } catch (err) {
        console.warn('Failed to load admin assignments:', err);
        setAssignments([]);
      }

      // 5. Signatures existantes (tenant_signatures) — pour masquer le
      //    bouton "Lien signature" si la signature est déjà présente, et
      //    afficher la signature image + bouton "Réinitialiser".
      //    On récupère TOUTES les signatures (sans filtre education_level_id)
      //    pour pouvoir les retrouver par rôle quel que soit le niveau.
      try {
        const sigsData = await authedFetch<any[] | { items?: any[] }>('/api/settings/signatures');
        const sigs = Array.isArray(sigsData) ? sigsData : (sigsData?.items ?? []);
        setSignatures(sigs);
      } catch (err) {
        console.warn('Failed to load signatures:', err);
        setSignatures([]);
      }
    } catch (err: any) {
      setError(err.message || 'Erreur lors du chargement');
    } finally {
      setLoading(false);
    }
  }, [tenantId, academicYearId]);

  useEffect(() => { loadData(); }, [loadData]);

  // ── ⭐ 2026-09-16 — ACCRÉDITATIONS : chargement + toggle ──────────────────
  const loadAccreditations = useCallback(async () => {
    if (!tenantId || !isPromoterLike) return;
    setAccredLoading(true);
    try {
      const rows = await authedFetch<any[]>(
        '/api/staff-admin-assignments/accreditations/overview',
      );
      setAccredOverview(Array.isArray(rows) ? rows : []);
    } catch {
      setAccredOverview([]);
    } finally {
      setAccredLoading(false);
    }
  }, [tenantId, isPromoterLike]);

  useEffect(() => { loadAccreditations(); }, [loadAccreditations]);

  /** Accorde / retire une accréditation de module à un staff. */
  const toggleAccreditation = useCallback(
    async (staffId: string, module: string, currentlyGranted: boolean) => {
      const staff = staffList.find((s) => s.id === staffId);
      const staffLabel = staff ? `${staff.firstName || ''} ${staff.lastName || ''}`.trim() : 'ce membre';
      setAccredSaving(`${staffId}:${module}`);
      setError(null);
      try {
        if (currentlyGranted) {
          await authedFetch(
            `/api/staff-admin-assignments/${staffId}/accreditations/${module}`,
            { method: 'DELETE' },
          );
          toast({ variant: 'success', title: `Accréditation retirée`, description: `${staffLabel} ne verra plus ce module dans son interface.` });
        } else {
          await authedFetch(
            `/api/staff-admin-assignments/${staffId}/accreditations`,
            { method: 'POST', body: { module } },
          );
          toast({ variant: 'success', title: `Accréditation accordée`, description: `${staffLabel} verra désormais ce module dans son interface (au prochain rechargement de sa session).` });
        }
        await loadAccreditations();
      } catch (e: any) {
        toast({ variant: 'error', title: 'Erreur', description: e.message || 'Opération impossible' });
      } finally {
        setAccredSaving(null);
      }
    },
    [staffList, loadAccreditations],
  );

  // ── Affectations admin filtrées par unité + piste linguistique ────────────
  const getAssignmentsForUnit = useCallback(
    (unit: string): AdminAssignment[] => {
      let list = assignments.filter((a) => a.schoolLevelCode === unit && a.isActive);
      // ⭐ Si bilingue, filtrer par piste linguistique courante.
      //    On détermine la piste d'une affectation en regardant le staff associé :
      //    - staff.assignedLanguages contient les langues enseignées
      //    - si le staff a 'FR' dans assignedLanguages → piste FR
      //    - si le staff a 'EN' dans assignedLanguages → piste EN
      //    - si le staff a les deux ou null → visible dans les deux pistes
      //    Cela permet d'avoir des directeurs/admins différents pour chaque piste.
      if (isBilingual) {
        list = list.filter((a) => {
          const staff = staffList.find((s) => s.id === a.staffId);
          if (!staff) return true; // staff introuvable → on garde (sera filtré ailleurs)
          const langs = staff.assignedLanguages ?? ['FR', 'EN'];
          // Si le staff enseigne dans la piste courante → on l'affiche
          // Si le staff n'enseigne PAS dans la piste courante → on le cache
          // (un directeur FR ne doit pas apparaître dans la piste EN)
          return langs.includes(currentTrack);
        });
      }
      return list;
    },
    [assignments, isBilingual, currentTrack, staffList],
  );

  // ── Enseignants filtrés pour le niveau sélectionné ────────────────────────
  const levelIdForSelectedUnit = useMemo<string | null>(() => {
    if (!selectedUnit) return null;
    const group = adminGroups.find((g) => g.unit === selectedUnit);
    if (!group || group.levelIds.length === 0) return null;
    // Pour MAT_PRI, on prend le premier levelId (Maternelle par convention)
    // mais on garde aussi le second (Primaire) pour filtrer les staff.
    return group.levelIds[0];
  }, [selectedUnit, adminGroups]);

  const allLevelIdsForSelectedUnit = useMemo<string[]>(() => {
    if (!selectedUnit) return [];
    const group = adminGroups.find((g) => g.unit === selectedUnit);
    return group?.levelIds ?? [];
  }, [selectedUnit, adminGroups]);

  // Filtrage enseignants : ⭐ uniquement roleType=TEACHER (exclut ADMIN, DIRECTOR,
  //    PROMOTEUR, etc.). Le promoteur et le personnel administratif ne doivent
  //    pas apparaître dans l'équipe enseignante — ils appartiennent à l'équipe
  //    administrative. Un staff avec roleType=TEACHER qui a aussi une affectation
  //    admin apparaîtra dans les DEUX sections (enseignant + admin), ce qui est
  //    correct car il a un double rôle.
  const teachersForSelectedLevel = useMemo(() => {
    let result = staffList.filter((s) => s.roleType === 'TEACHER');

    if (isBilingual) {
      // Filtrer par piste linguistique courante (FR ou EN)
      result = result.filter((s) => {
        const langs = s.assignedLanguages ?? ['FR', 'EN'];
        return langs.includes(currentTrack);
      });
    }

    // Filtrer par niveau (un des levelIds du groupe)
    result = result.filter((s) => {
      const effectiveLevelId = pendingTeacherChanges[s.id]?.levelId ?? s.schoolLevelId;
      // Inclure si :
      //   - l'enseignant est déjà affecté à un des levels du groupe, OU
      //   - il n'est affecté à aucun niveau (pour qu'on puisse l'ajouter)
      if (!effectiveLevelId) return true;
      return allLevelIdsForSelectedUnit.includes(effectiveLevelId);
    });

    // Recherche textuelle
    if (searchQuery.trim()) {
      const q = searchQuery.toLowerCase().trim();
      result = result.filter((s) =>
        `${s.firstName} ${s.lastName}`.toLowerCase().includes(q) ||
        s.employeeNumber?.toLowerCase().includes(q) ||
        s.position?.toLowerCase().includes(q)
      );
    }

    return result;
  }, [staffList, allLevelIdsForSelectedUnit, isBilingual, currentTrack, searchQuery, pendingTeacherChanges]);

  // Tous les enseignants non affectés (pour permettre affectation rapide)
  const unassignedTeachersCount = useMemo(() => {
    return staffList.filter((s) => {
      if (s.roleType !== 'TEACHER') return false;
      const effectiveLevelId = pendingTeacherChanges[s.id]?.levelId ?? s.schoolLevelId;
      return !effectiveLevelId;
    }).length;
  }, [staffList, pendingTeacherChanges]);

  // ── Ouvrir le modal d'affectation admin ──────────────────────────────────
  const openAssignModal = useCallback((unit: string) => {
    setModalUnit(unit);
    setForm({
      ...EMPTY_FORM,
      // Pré-remplir la piste linguistique selon la track courante si bilingue
      language: isBilingual ? currentTrack : 'NONE',
      startDate: new Date().toISOString().slice(0, 10),
    });
    setSignatureMode('none');
    setModalOpen(true);
    setError(null);
    setSuccess(null);
  }, [isBilingual, currentTrack]);

  // ── Soumission du formulaire d'affectation admin ──────────────────────────
  const handleAssign = async () => {
    if (!modalUnit) return;
    if (!form.staffId) { setError('Veuillez sélectionner un membre du personnel.'); return; }
    if (!form.adminRole) { setError('Veuillez sélectionner un poste.'); return; }
    setSaving(true);
    setError(null);
    setSuccess(null);
    try {
      // 1. functionLabel final (avec suffixe langue si bilingue)
      let finalFunctionLabel = form.functionLabel.trim();
      if (!finalFunctionLabel) {
        // ⭐ LOT 225 — fléchage directeur/directrice selon le sexe du titulaire
        const selStaff = staffList.find((s) => s.id === form.staffId);
        finalFunctionLabel = adminRoleLabelFor(String(form.adminRole), selStaff?.gender);
      }
      if (isBilingual && form.language !== 'NONE') {
        const langSuffix = form.language === 'FR' ? ' (Francophone)' : ' (Anglophone)';
        if (!finalFunctionLabel.toLowerCase().includes('francophone') &&
            !finalFunctionLabel.toLowerCase().includes('anglophone')) {
          finalFunctionLabel = `${finalFunctionLabel}${langSuffix}`;
        }
      }

      // 2. Créer l'affectation
      //    ⭐ Piste linguistique (Filtre Rôles × Pistes × Niveaux) : la piste du
      //    poste est envoyée au backend (code 'FR'/'EN', null = les deux pistes).
      //    Un directeur piste FR ne verra que la piste francophone (UI FR),
      //    piste EN → données anglophones + UI EN (décision D1).
      const payload: any = {
        staffId: form.staffId,
        schoolLevelCode: modalUnit,
        adminRole: form.adminRole,
        academicTrackCode: isBilingual && form.language !== 'NONE' ? form.language : null,
        academicYearId: academicYearId || undefined,
        startDate: form.startDate || undefined,
        endDate: form.endDate || undefined,
      };
      const created = await authedFetch<AdminAssignment>('/api/staff-admin-assignments', {
        method: 'POST',
        body: payload,
      });

      // 3. Signature officielle (optionnelle)
      const selectedStaff = staffList.find((s) => s.id === form.staffId);
      const shouldGenerateSignature = !!selectedStaff && modalUnit !== 'ALL';
      if (shouldGenerateSignature) {
        try {
          let educationLevelId: string | null = null;
          if (modalUnit !== 'MAT_PRI') {
            const unitLevelCode = Object.entries(LEVEL_CODE_TO_UNIT)
              .find(([, u]) => u === modalUnit)?.[0];
            const level = schoolLevels.find((l) => l.code === unitLevelCode);
            educationLevelId = level?.id ?? null;
          }
          await authedFetch('/api/settings/signature/generate', {
            method: 'POST',
            body: {
              role: finalFunctionLabel,
              holderFirstName: selectedStaff.firstName,
              holderLastName: selectedStaff.lastName,
              educationLevelId,
            },
          });
        } catch (err: any) {
          console.warn('Signature generation failed (non-blocking):', err.message);
        }
      }

      // 4. Envoyer identifiants si demandé
      let credentialsSent = false;
      let credentialsError: string | null = null;
      if (form.sendCredentials && selectedStaff?.email) {
        try {
          // ⚆ Vérifier emailSent — l'email peut échouer (quota fournisseur)
          //    alors que les identifiants sont bien créés.
          const credRes = await authedFetch<CredentialResponse>(`/api/hr/staff/${form.staffId}/generate-credentials`, { method: 'POST' });
          if (credRes?.emailSent === false) {
            credentialsError = credRes?.emailError || credRes?.message || 'cause inconnue';
          } else {
            credentialsSent = true;
          }
        } catch (err: any) {
          credentialsError = err?.message || 'erreur inconnue';
          console.warn('Credentials sending failed (non-blocking):', err.message);
        }
      }

      // 5. Succès
      const staffName = selectedStaff ? `${selectedStaff.firstName} ${selectedStaff.lastName}`.trim() : 'Staff';
      // ⭐ LOT 225 — fléchage selon le sexe (directrice pour une femme)
      const roleLabel = adminRoleLabelFor(String(form.adminRole), selectedStaff?.gender);
      const credInfo = credentialsSent
        ? ' · Identifiants envoyés par email'
        : (form.sendCredentials
          ? ` · ⚠ Email identifiants NON envoyé (${credentialsError}) — réessayez depuis le tableau`
          : '');
      setSuccess(`${roleLabel} affecté(e) à ${staffName} pour ${ADMIN_UNIT_LABELS[modalUnit] || modalUnit}${credInfo}`);
      if (credentialsError) {
        toast({
          variant: 'error',
          title: 'Email identifiants non envoyé',
          description: `Cause : ${credentialsError}. Les identifiants ont été générés — réessayez l'envoi plus tard (le fournisseur d'emails a peut-être atteint son quota quotidien d'envoi).`,
        });
      }

      setModalOpen(false);
      setForm(EMPTY_FORM);
      setSignatureMode('none');
      setModalUnit(null);
      loadData();
    } catch (err: any) {
      const msg = err.message || 'Erreur lors de l\'affectation';
      setError(msg);
      toast({ variant: 'error', title: 'Échec de l\'affectation', description: msg });
    } finally {
      setSaving(false);
    }
  };

  // ── Supprimer une affectation admin ───────────────────────────────────────
  //    ⭐ Confirm() générique remplacé par un modal personnalisé : le clic ouvre
  //    deleteAssignmentConfirm (avec le contexte complet du poste), et la
  //    validation dans le modal déclenche handleDeleteConfirmed.
  const handleDelete = (assignmentId: string) => {
    const a = assignments.find((x) => x.id === assignmentId);
    if (!a) return;
    setDeleteAssignmentConfirm(a);
  };

  const handleDeleteConfirmed = async () => {
    if (!deleteAssignmentConfirm) return;
    const assignmentId = deleteAssignmentConfirm.id;
    setDeleteAssignmentConfirm(null);
    setDeleting(assignmentId);
    setError(null);
    setSuccess(null);
    try {
      await authedFetch(`/api/staff-admin-assignments/${assignmentId}`, { method: 'DELETE' });
      setSuccess('Affectation supprimée');
      loadData();
    } catch (err: any) {
      setError(err.message || 'Erreur lors de la suppression');
    } finally {
      setDeleting(null);
    }
  };

  // ── Envoyer identifiants ──────────────────────────────────────────────────
  const handleSendCredentials = async (assignment: AdminAssignment) => {
    if (!assignment.staffId) { setError('Aucun staff lié à cette affectation.'); return; }
    // ⭐ LOT 220 — AVERTISSEMENT AVANT RENVOI : si le personnel a DÉJÀ un
    //    compte, le renvoi génère un NOUVEAU mot de passe qui invalide
    //    l'ancien (source des « mot de passe incorrect » répétés quand la
    //    direction renvoie plusieurs fois et que l'utilisateur copie un
    //    ancien email). On fait réfléchir avant de cliquer.
    const name = assignment.staff
      ? `${assignment.staff.firstName} ${assignment.staff.lastName}`.trim()
      : 'du staff';
    const hasAccount = !!staffList.find((s) => s.id === assignment.staffId)?.hasUserAccount;
    if (hasAccount) {
      if (!window.confirm(
        `⚠️ ${name} a DÉJÀ des identifiants.\n\n` +
        `Un NOUVEAU mot de passe va être généré : l'ancien cessera immédiatement de fonctionner. ` +
        `${name} devra utiliser le mot de passe du DERNIER email reçu (objet « 🔑 NOUVEAU mot de passe »).\n\n` +
        `Continuer ?`,
      )) {
        return;
      }
    }
    setSendingCredentials(assignment.id);
    setError(null);
    setSuccess(null);
    try {
      // ⭐ Vérifier emailSent dans la réponse : l'API renvoie success=true même
      //    quand l'email échoue (identifiants créés, mail non parti — ex: quota
      //    d'envoi quotidien du fournisseur atteint). On informe honnêtement.
      const res = await authedFetch<CredentialResponse>(`/api/hr/staff/${assignment.staffId}/generate-credentials`, { method: 'POST' });
      if (res?.emailSent === false) {
        const cause = res?.emailError || res?.message || 'cause inconnue';
        setError(`Email NON envoyé à ${name}. Cause : ${cause}. Les identifiants ont bien été générés — réessayez l'envoi plus tard.`);
        toast({
          variant: 'error',
          title: 'Email non envoyé',
          description: `Cause : ${cause}. Réessayez plus tard (le fournisseur d'emails a peut-être atteint son quota quotidien d'envoi).`,
        });
      } else if (res?.loginVerified === false) {
        // ⭐ LOT 223 — vérification pré-vol : une anomalie de connexion a été
        //    détectée par le backend AVANT que la personne n'essaie (realm
        //    obsolète, dérive résiduelle, profil enseignant absent…). On
        //    affiche le détail au lieu d'un succès aveugle.
        const detail = (res?.verification || []).filter((v) => v.startsWith('✗')).join('\n');
        setSuccess(res.message || 'Identifiants envoyés — vérification de connexion à revoir');
        toast({
          variant: 'warning',
          title: 'Identifiants envoyés — mais connexion À VÉRIFIER',
          description: detail || res.message || 'Le backend a détecté un chemin de connexion non fonctionnel.',
        });
      } else {
        setSuccess(res.message || `Identifiants envoyés à ${name}. Un email avec identifiant + mot de passe temporaire a été envoyé.`);
        toast({
          variant: 'success',
          title: 'Identifiants envoyés — connexion VÉRIFIÉE',
          description: (res?.verification || []).join(' · ') || `Le mot de passe du dernier email fonctionne sur tous les portails de ${name}.`,
        });
      }
    } catch (err: any) {
      setError(err.message || 'Erreur lors de l\'envoi des identifiants');
      toast({ variant: 'error', title: 'Échec envoi identifiants', description: err?.message });
    } finally {
      setSendingCredentials(null);
    }
  };

  // ── Envoyer identifiants à un enseignant ──────────────────────────────────
  const handleSendTeacherCredentials = async (staffId: string, staffName: string) => {
    // ⭐ LOT 220 — même avertissement que l'équipe administrative avant un
    //    renvoi qui fait tourner le mot de passe.
    const hasAccount = !!staffList.find((s) => s.id === staffId)?.hasUserAccount;
    if (hasAccount) {
      if (!window.confirm(
        `⚠️ ${staffName} a DÉJÀ des identifiants.\n\n` +
        `Un NOUVEAU mot de passe va être généré : l'ancien cessera immédiatement de fonctionner. ` +
        `${staffName} devra utiliser le mot de passe du DERNIER email reçu (objet « 🔑 NOUVEAU mot de passe »).\n\n` +
        `Continuer ?`,
      )) {
        return;
      }
    }
    setSendingTeacherCredentials(staffId);
    setError(null);
    setSuccess(null);
    try {
      // ⭐ Même vérification emailSent (voir handleSendCredentials)
      const res = await authedFetch<CredentialResponse>(`/api/hr/staff/${staffId}/generate-credentials`, { method: 'POST' });
      if (res?.emailSent === false) {
        const cause = res?.emailError || res?.message || 'cause inconnue';
        setError(`Email NON envoyé à ${staffName}. Cause : ${cause}. Les identifiants ont bien été générés — réessayez l'envoi plus tard.`);
        toast({
          variant: 'error',
          title: 'Email non envoyé',
          description: `Cause : ${cause}. Réessayez plus tard (le fournisseur d'emails a peut-être atteint son quota quotidien d'envoi).`,
        });
      } else if (res?.loginVerified === false) {
        // ⭐ LOT 223 — vérification pré-vol (voir handleSendCredentials)
        const detail = (res?.verification || []).filter((v) => v.startsWith('✗')).join('\n');
        setSuccess(res.message || 'Identifiants envoyés — vérification de connexion à revoir');
        toast({
          variant: 'warning',
          title: 'Identifiants envoyés — mais connexion À VÉRIFIER',
          description: detail || res.message || 'Le backend a détecté un chemin de connexion non fonctionnel.',
        });
      } else {
        setSuccess(res.message || `Identifiants envoyés à ${staffName}.`);
        toast({
          variant: 'success',
          title: 'Identifiants envoyés — connexion VÉRIFIÉE',
          description: (res?.verification || []).join(' · ') || `Le mot de passe du dernier email fonctionne sur tous les portails de ${staffName}.`,
        });
      }
    } catch (err: any) {
      setError(err.message || 'Erreur lors de l\'envoi des identifiants');
      toast({ variant: 'error', title: 'Échec envoi identifiants', description: err?.message });
    } finally {
      setSendingTeacherCredentials(null);
    }
  };

  // ── ⭐ LOT 223 — DIAGNOSTIC DE CONNEXION (« Vérifier connexion ») ────────
  //    Un clic répond à « pourquoi X n'arrive pas à se connecter ? » :
  //    état de chaque chemin de connexion réel, dérive d'email RH ↔
  //    Pédagogie, dernier email d'identifiants envoyé et preuve que son mot
  //    de passe est actif. Lecture seule — ne change RIEN au compte.
  const [checkingCredentials, setCheckingCredentials] = useState<string | null>(null);
  const handleCheckCredentials = async (staffId: string, staffName: string) => {
    setCheckingCredentials(staffId);
    try {
      const res = await authedFetch<CredentialsStatusResponse>(`/api/hr/staff/${staffId}/credentials-status`);
      if (!res) throw new Error('réponse vide');
      const lines: string[] = [];
      res.accounts.forEach((a) => {
        if (!a.exists) {
          lines.push(`✗ ${a.email} — ${a.detail || 'aucun compte'}`);
          return;
        }
        if (!a.tenantMatched) {
          lines.push(`⚠ ${a.email} — compte actif dans un AUTRE établissement`);
          return;
        }
        const realmPart = a.hasTeacherRealm
          ? (a.realmAligned === false ? ' · realm enseignant obsolète (resynchronisé à la 1re connexion)' : ' · realm enseignant aligné')
          : '';
        const emailPart = a.lastCredentialEmailAt
          ? ` · dernier email d'identifiants : ${new Date(a.lastCredentialEmailAt).toLocaleDateString('fr-FR')} ${new Date(a.lastCredentialEmailAt).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' })}`
          : '';
        const loginPart = a.lastLogin
          ? ' · DÉJÀ CONNECTÉ ✓'
          : (a.lastEmailPasswordUsable === true ? ' · mot de passe du dernier email ACTIF ✓' : '');
        lines.push(`✓ ${a.email} (${a.status || '?'})${loginPart}${emailPart}${realmPart}`);
      });
      if (res.emailDrift) lines.push('⚠ Dérive d\'email RH ↔ Pédagogie détectée — un ré-envoi d\'identifiants la resynchronise');
      if (res.teacherProfile && res.teacherProfile.status !== 'active') lines.push('⚠ Profil enseignant pédagogique INACTIF — le portail enseignant refusera le matricule');
      const title =
        res.verdict === 'ready' ? `Connexion OK — ${staffName}`
          : res.verdict === 'incomplete' ? `Connexion À COMPLÉTER — ${staffName}`
            : `Connexion BLOQUÉE — ${staffName}`;
      toast({
        variant: res.verdict === 'ready' ? 'success' : 'warning',
        title,
        description: `${res.summary}${lines.length ? '\n' + lines.join('\n') : ''}`,
        autoClose: false,
      });
    } catch (err: any) {
      toast({ variant: 'error', title: 'Diagnostic impossible', description: err?.message || 'Erreur inconnue' });
    } finally {
      setCheckingCredentials(null);
    }
  };

  // ── ⭐ 2026-11-23 — ENVOI D'IDENTIFIANTS EN MASSE ─────────────────────────
  //    Exigence promoteur : au lieu d'appuyer individuellement sur
  //    « Identifiants » fiche par fiche (onglet Administration — maternelle-
  //    primaire, secondaire, affectations), envoyer en UN SEUL CLIC :
  //    - soit à TOUT le personnel du niveau affiché ;
  //    - soit uniquement à ceux qui n'ont PAS ENCORE d'identifiants
  //      (résolution par email — badge « Sans identifiants »).
  //    Backend : POST /hr/staff/bulk-generate-credentials (pool de concurrence 3,
  //    même service d'envoi que le bouton unitaire).
  const [bulkSending, setBulkSending] = useState<'without' | 'all' | null>(null);
  const hasAccountMap = useMemo(() => {
    const m = new Map<string, boolean>();
    staffList.forEach((s) => m.set(s.id, !!s.hasUserAccount));
    return m;
  }, [staffList]);

  // Cibles du niveau courant (indépendantes de la recherche textuelle —
  // « tout le personnel » veut dire tout le personnel) : enseignants affectés
  // au niveau (piste courante si bilingue) + titulaires des affectations
  // administratives du niveau — dédupliqués.
  const bulkTargets = useMemo(() => {
    if (!selectedUnit) return { all: [] as StaffOption[], without: [] as StaffOption[] };
    const group = adminGroups.find((g) => g.unit === selectedUnit);
    let teachers = staffList.filter((s) => s.roleType === 'TEACHER');
    if (isBilingual) {
      teachers = teachers.filter((s) => {
        const langs = s.assignedLanguages ?? ['FR', 'EN'];
        return langs.includes(currentTrack);
      });
    }
    // Seulement les enseignants réellement affectés à ce niveau
    teachers = teachers.filter((s) => {
      const effectiveLevelId = pendingTeacherChanges[s.id]?.levelId ?? s.schoolLevelId;
      if (!effectiveLevelId) return false;
      return allLevelIdsForSelectedUnit.includes(effectiveLevelId);
    });
    const adminStaffIds = new Set(
      (group ? getAssignmentsForUnit(group.unit) : [])
        .map((a) => a.staffId)
        .filter((id): id is string => !!id),
    );
    const byId = new Map<string, StaffOption>();
    teachers.forEach((s) => byId.set(s.id, s));
    adminStaffIds.forEach((id) => {
      const s = staffList.find((x) => x.id === id);
      if (s) byId.set(id, s);
    });
    const all = Array.from(byId.values());
    const without = all.filter((s) => !s.hasUserAccount);
    return { all, without };
  }, [selectedUnit, adminGroups, staffList, isBilingual, currentTrack, allLevelIdsForSelectedUnit, pendingTeacherChanges, getAssignmentsForUnit]);

  const handleBulkCredentials = async (mode: 'without' | 'all') => {
    const targets = mode === 'without' ? bulkTargets.without : bulkTargets.all;
    if (targets.length === 0) return;
    const label = mode === 'without'
      ? `${targets.length} membre(s) du personnel SANS identifiants`
      : `tout le personnel du niveau (${targets.length} membre(s))`;
    if (!window.confirm(
      `Envoyer les identifiants de connexion par email à ${label} ?\n\n` +
      `Chaque membre recevra un email professionnel avec ses identifiants (nom d'utilisateur + mot de passe temporaire).` +
      (mode === 'all'
        ? `\n\n⚠️ Les membres qui ont DÉJÀ des identifiants recevront un NOUVEAU mot de passe qui remplacera l'ancien — prévenez-les d'utiliser le mot de passe du DERNIER email reçu.`
        : ''),
    )) {
      return;
    }
    setBulkSending(mode);
    setError(null);
    setSuccess(null);
    try {
      const res = await authedFetch<any>('/api/hr/staff/bulk-generate-credentials', {
        method: 'POST',
        body: { staffIds: targets.map((s) => s.id) },
      });
      const summary = res?.summary || {};
      // ⭐ Même honnêteté que l'envoi unitaire : distinguer les envois réels
      //    des échecs d'email (identifiants générés malgré tout).
      const parts = [
        `${summary.sent ?? 0} envoi(s) effectué(s)`,
        summary.failed ? `${summary.failed} échec(s)` : null,
        summary.emailsFailed ? `${summary.emailsFailed} email(s) NON parti(s) (identifiants générés — réessayez plus tard)` : null,
      ].filter(Boolean).join(' · ');
      setSuccess(`Identifiants envoyés en masse — ${parts}.`);
      toast({
        variant: (summary.failed || summary.emailsFailed) ? 'error' : 'success',
        title: 'Envoi des identifiants en masse',
        description: parts,
      });
      loadData(); // rafraîchit les badges « Sans identifiants »
    } catch (err: any) {
      setError(err.message || 'Erreur lors de l\'envoi en masse des identifiants');
      toast({ variant: 'error', title: 'Échec de l\'envoi en masse', description: err?.message });
    } finally {
      setBulkSending(null);
    }
  };

  // ── Modifier une affectation admin existante ──────────────────────────────
  const handleEditAssignment = async (assignment: AdminAssignment) => {
    setSaving(true);
    setError(null);
    setSuccess(null);
    try {
      await authedFetch(`/api/staff-admin-assignments/${assignment.id}`, {
        method: 'PUT',
        body: {
          adminRole: form.adminRole,
          // ⭐ Piste : code 'FR'/'EN' résolu serveur ; null = les deux pistes (D1)
          academicTrackCode: isBilingual && form.language !== 'NONE' ? form.language : null,
          startDate: form.startDate || undefined,
          endDate: form.endDate || undefined,
        },
      });
      setSuccess('Affectation modifiée avec succès');
      setEditingAssignment(null);
      setForm(EMPTY_FORM);
      setSignatureMode('none');
      setModalUnit(null);
      loadData();
    } catch (err: any) {
      setError(err.message || 'Erreur lors de la modification');
      toast({ variant: 'error', title: 'Échec de la modification', description: err?.message });
    } finally {
      setSaving(false);
    }
  };

  // ── Ouvrir le modal d'édition ──────────────────────────────────────────────
  const openEditModal = useCallback((assignment: AdminAssignment) => {
    setEditingAssignment(assignment);
    setModalUnit(assignment.schoolLevelCode);
    // ⭐ Édition : la piste affichée = piste RÉELLE de l'affectation
    //    (null = les deux pistes), pas la piste courante de l'utilisateur.
    setForm({
      ...EMPTY_FORM,
      adminRole: assignment.adminRole,
      staffId: assignment.staffId,
      startDate: assignment.startDate ? assignment.startDate.slice(0, 10) : '',
      endDate: assignment.endDate ? assignment.endDate.slice(0, 10) : '',
      language: (assignment.academicTrack?.code as 'FR' | 'EN') || 'NONE',
    });
    setSignatureMode('none');
    setModalOpen(true);
    setError(null);
    setSuccess(null);
  }, []);

  // ── Affecter un poste enseignant à un staff ───────────────────────────────
  //    Permet d'affecter un rôle d'enseignant à n'importe quel staff, même
  //    s'il a été recruté comme comptable ou secrétaire. Le promoteur peut
  //    décider qu'un comptable enseigne aussi une matière.
  const handleTeacherAssign = async () => {
    if (!teacherAssignForm.staffId) {
      setError('Veuillez sélectionner un membre du personnel.');
      return;
    }
    setSavingTeacherAssign(true);
    setError(null);
    setSuccess(null);
    try {
      // 1. Mettre à jour le staff : schoolLevelId + roleType=TEACHER (conserver
      //    l'ancien roleType si c'était déjà TEACHER, sinon passer à TEACHER
      //    pour qu'il apparaisse dans l'équipe enseignante)
      const targetLevelId = levelIdForSelectedUnit;
      const staff = staffList.find((s) => s.id === teacherAssignForm.staffId);
      if (!staff) throw new Error('Staff introuvable');

      // ⭐ Si le staff n'est pas TEACHER, on met à jour son roleType à TEACHER
      //    + on met à jour son schoolLevelId pour ce niveau + assignedLanguages
      const updateBody: any = {
        schoolLevelId: targetLevelId,
      };
      if (staff.roleType !== 'TEACHER') {
        updateBody.roleType = 'TEACHER';
      }
      if (isBilingual) {
        // Assigner la piste linguistique courante
        const currentLangs = staff.assignedLanguages ?? [];
        if (!currentLangs.includes(currentTrack)) {
          updateBody.assignedLanguages = [...currentLangs, currentTrack];
        }
      }
      if (teacherAssignForm.position) {
        updateBody.position = teacherAssignForm.position;
      }

      await authedFetch(`/api/hr/staff/${teacherAssignForm.staffId}`, {
        method: 'PUT',
        body: updateBody,
      });

      const staffName = `${staff.firstName} ${staff.lastName}`.trim();
      setSuccess(`${staffName} a été affecté(e) à l'équipe enseignante de ${ADMIN_UNIT_LABELS[selectedUnit || ''] || selectedUnit || 'ce niveau'}.`);
      setTeacherAssignModalOpen(false);
      setTeacherAssignForm({ staffId: '', position: '' });
      loadData();
    } catch (err: any) {
      setError(err.message || 'Erreur lors de l\'affectation');
      toast({ variant: 'error', title: 'Échec de l\'affectation', description: err?.message });
    } finally {
      setSavingTeacherAssign(false);
    }
  };

  // ── Générer cachets pour une unité ────────────────────────────────────────
  // ⭐ Génère: (1) les cachets institutionnels (circulaire/rectangulaire/ovale)
  //    + (2) les cachets nominatifs pour CHAQUE personne assignée à cette unité
  //    (directeur, secrétaire-comptable, comptable, etc.) + le promoteur.
  //    Le cachet nominatif est un tampon rectangulaire avec le nom + le rôle,
  //    utilisant le moteur de rendu professionnel (effet encre SVG).
  const handleGenerateStamp = async (unit: string) => {
    setGeneratingStamp(unit);
    setError(null);
    setSuccess(null);
    try {
      let educationLevelId: string | null = null;
      if (unit !== 'MAT_PRI') {
        const unitLevelCode = Object.entries(LEVEL_CODE_TO_UNIT).find(([, u]) => u === unit)?.[0];
        const level = schoolLevels.find((l) => l.code === unitLevelCode);
        educationLevelId = level?.id ?? null;
      }

      // 1. Générer les cachets institutionnels (circulaire/rectangulaire/ovale)
      await authedFetch('/api/settings/stamps/generate', {
        method: 'POST',
        body: { formats: ['circular', 'rectangular', 'oval'], educationLevelId },
      });

      // 2. Générer les cachets nominatifs pour chaque personne assignée à cette unité
      const unitAssignments = assignments.filter((a) => a.adminUnit === unit && a.staff);
      const roleLabelMap: Record<string, string> = {
        DIRECTEUR: 'DIRECTEUR',
        DIRECTEUR_ADJOINT: 'DIRECTEUR ADJOINT',
        SECRETAIRE: 'SECRÉTAIRE',
        SECRETAIRE_COMPTABLE: 'SECRÉTAIRE-COMPTABLE',
        COMPTABLE: 'COMPTABLE',
        ECONOME: 'ÉCONOME',
        INTENDANT: 'INTENDANT',
        CENSEUR: 'CENSEUR',
        SURVEILLANT: 'SURVEILLANT',
        RESP_SCOLARITE: 'RESPONSABLE SCOLARITÉ',
        PROMOTEUR: 'PROMOTEUR',
        AUTRE: 'PERSONNEL ADMINISTRATIF',
      };

      let nominativeCount = 0;
      for (const assignment of unitAssignments) {
        if (!assignment.staff) continue;
        const holderName = `${assignment.staff.firstName || ''} ${assignment.staff.lastName || ''}`.trim();
        if (!holderName) continue;
        const holderRole = roleLabelMap[assignment.adminRole] || assignment.adminRole;
        try {
          await authedFetch('/api/settings/stamps/generate-nominative', {
            method: 'POST',
            body: { holderName, holderRole, educationLevelId },
          });
          nominativeCount++;
        } catch (e: any) {
          // Continue even if one fails
          console.error(`Cachet nominatif échoué pour ${holderName}:`, e.message);
        }
      }

      // 3. Générer le cachet du promoteur (si l'utilisateur connecté est promoteur)
      if (sessionUser && (sessionUser.role === 'PROMOTEUR' || sessionUser.role === 'PROMOTER')) {
        const promoterName = `${sessionUser.firstName || ''} ${sessionUser.lastName || ''}`.trim();
        if (promoterName) {
          try {
            await authedFetch('/api/settings/stamps/generate-nominative', {
              method: 'POST',
              body: { holderName: promoterName, holderRole: 'PROMOTEUR', educationLevelId },
            });
            nominativeCount++;
          } catch (e: any) {
            console.error(`Cachet promoteur échoué:`, e.message);
          }
        }
      }

      const unitLabel = ADMIN_UNIT_LABELS[unit] || unit;
      setSuccess(`Cachets générés pour ${unitLabel}: ${nominativeCount > 0 ? `${nominativeCount} cachet(s) nominatif(s) + ` : ''}cachets institutionnels prêts.`);
      // ⭐ Force stamp preview cards to refetch the newly generated PNGs
      setStampVersion(Date.now());
    } catch (err: any) {
      setError(err.message || 'Erreur lors de la génération des cachets');
    } finally {
      setGeneratingStamp(null);
    }
  };

  // ── Générer cachet NOMINATIF pour un titulaire de poste ──────────────────
  // ⭐ NOUVELLE STRATÉGIE (sept 2026) : le bouton « Cachet » génère les DEUX
  //    cachets pour le staff et ouvre un MODAL qui les affiche côte à côte :
  //      1. Cachet CIRCULAIRE nominatif — acronyme école en haut + adresse
  //         en bas + RÔLE du titulaire au centre (au lieu du logo)
  //      2. Cachet RECTANGULAIRE nominatif — nom du titulaire (grand) +
  //         rôle en dessous
  //    Les deux PNGs sont persistés dans uploads/tenant-stamps/<tenantId>/
  //    <level>/nominative/ et récupérés via le endpoint
  //    /api/settings/stamps/asset?type=nominative_circular&signature_id=...
  //    (et nominative_rectangular pour le rectangulaire).
  const handleGenerateNominativeStamp = async (staffId: string, adminRole: string, unit: string) => {
    if (!staffId || !adminRole) {
      setError('Staff et rôle requis pour générer les cachets.');
      return;
    }
    setGeneratingStamp(`nominative-${staffId}`);
    setError(null);
    // Ouvrir le modal immédiatement en mode "loading" pour feedback user
    const staff = staffList.find((s) => s.id === staffId);
    const staffNamePreview = staff ? `${staff.firstName || ''} ${staff.lastName || ''}`.trim() : '—';

    // Convertir le code de rôle admin en libellé français lisible
    const roleLabelMap: Record<string, string> = {
      DIRECTEUR: 'DIRECTEUR',
      DIRECTEUR_ADJOINT: 'DIRECTEUR ADJOINT',
      SECRETAIRE: 'SECRÉTAIRE',
      SECRETAIRE_COMPTABLE: 'SECRÉTAIRE-COMPTABLE',
      COMPTABLE: 'COMPTABLE',
      ECONOME: 'ÉCONOME',
      INTENDANT: 'INTENDANT',
      CENSEUR: 'CENSEUR',
      SURVEILLANT: 'SURVEILLANT',
      RESP_SCOLARITE: 'RESPONSABLE SCOLARITÉ',
      AUTRE: 'PERSONNEL ADMINISTRATIF',
    };
    const holderRole = roleLabelMap[adminRole] || adminRole;

    setStampModal({
      open: true,
      staffName: staffNamePreview,
      holderRole,
      circularUrl: null,
      rectangularUrl: null,
      loading: true,
    });

    try {
      if (!staff) throw new Error('Staff introuvable');
      const holderName = `${staff.firstName || ''} ${staff.lastName || ''}`.trim();
      if (!holderName) throw new Error('Nom du titulaire introuvable');

      let educationLevelId: string | null = null;
      if (unit !== 'MAT_PRI') {
        const unitLevelCode = Object.entries(LEVEL_CODE_TO_UNIT).find(([, u]) => u === unit)?.[0];
        const level = schoolLevels.find((l) => l.code === unitLevelCode);
        educationLevelId = level?.id ?? null;
      }

      // ⭐ Appelle le nouveau endpoint qui génère les 2 cachets en une fois
      const data = await authedFetch<{
        circularStampUrl: string;
        rectangularStampUrl: string;
        generatedAt: string;
      }>('/api/settings/stamps/generate-for-staff', {
        method: 'POST',
        body: { holderName, holderRole, educationLevelId },
      });

      // ⭐ Construire les URLs d'asset pour afficher les PNGs dans le modal.
      //    On utilise le endpoint /api/settings/stamps/asset avec type
      //    nominative_circular / nominative_rectangular + signature_id
      //    formaté comme "nominative_<levelFolder>_<roleSlug>".
      const levelFolder = educationLevelId ?? 'global';
      const roleSlug = (holderRole || 'role')
        .toLowerCase()
        .normalize('NFD')
        .replace(/[\u0300-\u036f]/g, '')
        .replace(/[^a-z0-9]+/g, '-')
        .replace(/^-+|-+$/g, '');
      const signatureId = `nominative_${levelFolder}_${roleSlug}`;
      // ⭐ Cache-bust via _t=Date.now() pour forcer le navigateur à
      //    re-fetch le PNG (sinon il sert une version stale)
      const cb = Date.now();
      const circularUrl = `/api/settings/stamps/asset?type=nominative_circular&signature_id=${signatureId}&_t=${cb}`;
      const rectangularUrl = `/api/settings/stamps/asset?type=nominative_rectangular&signature_id=${signatureId}&_t=${cb}`;

      setStampModal({
        open: true,
        staffName: holderName,
        holderRole,
        circularUrl,
        rectangularUrl,
        loading: false,
      });
      setSuccess(`Cachets générés pour ${holderName} (${holderRole}).`);
      // ⭐ Force stamp preview cards to refetch
      setStampVersion(Date.now());
    } catch (err: any) {
      setError(err.message || 'Erreur lors de la génération des cachets');
      setStampModal((prev) => ({ ...prev, loading: false }));
    } finally {
      setGeneratingStamp(null);
    }
  };

  // ── Réinitialiser la signature d'un staff (remet signatureUrl à null) ──
  // ⭐ Appelé par le bouton "Réinitialiser" qui apparaît à côté de la
  //    signature déjà uploadée. Permet au staff de re-signer (le bouton
  //    "Lien signature" réapparaît après reset).
  const handleResetSignature = async (assignment: AdminAssignment, unit: string) => {
    if (!assignment.staff) return;
    setResettingSignature(assignment.id);
    setError(null);
    setSuccess(null);
    try {
      let educationLevelId: string | null = null;
      if (unit !== 'MAT_PRI') {
        const unitLevelCode = Object.entries(LEVEL_CODE_TO_UNIT).find(([, u]) => u === unit)?.[0];
        const level = schoolLevels.find((l) => l.code === unitLevelCode);
        educationLevelId = level?.id ?? null;
      }
      // ⭐ LOT 225 — fléchage selon le sexe du titulaire de l'affectation
      const roleLabel = adminRoleLabelFor(String(assignment.adminRole), assignment.staff?.gender ?? null);
      // ⭐ On appelle l'endpoint generate avec un holderFirstName/LastName
      //    vide → le backend va créer/mettre à jour la ligne en
      //    signatureUrl=null, ce qui masquera la signature existante.
      //    Alternative plus propre : un endpoint DELETE dédié, mais pour
      //    rester minimal on réutilise le PATCH existant.
      // ⭐ En réalité, la signature est stockée par (tenantId, role, level),
      //    pas par staffId. Le "reset" efface donc la signature pour ce
      //    rôle+level — c'est ce qu'on veut (le staff qui occupe ce poste
      //    devra re-signer).
      // ⭐ Approche : on appelle PATCH /api/settings/signatures/reset avec
      //    role + level. Comme l'endpoint n'existe pas encore, on utilise
      //    un POST /api/settings/signature/reset (à créer côté backend).
      await authedFetch('/api/settings/signature/reset', {
        method: 'POST',
        body: { role: roleLabel, educationLevelId },
      });
      // ⭐ Recharge les signatures pour mettre à jour l'UI
      const sigsData = await authedFetch<any[]>('/api/settings/signatures');
      const sigs = Array.isArray(sigsData) ? sigsData : (sigsData?.items ?? []);
      setSignatures(sigs);
      const staffName = `${assignment.staff.firstName || ''} ${assignment.staff.lastName || ''}`.trim();
      setSuccess(`Signature réinitialisée pour ${staffName}. Le bouton "Lien signature" est de nouveau visible.`);
    } catch (err: any) {
      setError(err.message || 'Erreur lors de la réinitialisation de la signature');
    } finally {
      setResettingSignature(null);
    }
  };

  // ── Générer signature officielle (modal) ──────────────────────────────────
  const handleGenerateOfficialSignature = async () => {
    if (!form.staffId || !form.adminRole || !modalUnit) {
      setError('Sélectionnez d\'abord un staff et un poste.');
      return;
    }
    setGeneratingSignature(true);
    setError(null);
    try {
      const selectedStaff = staffList.find((s) => s.id === form.staffId);
      if (!selectedStaff) throw new Error('Staff introuvable');
      let educationLevelId: string | null = null;
      if (modalUnit !== 'MAT_PRI') {
        const unitLevelCode = Object.entries(LEVEL_CODE_TO_UNIT).find(([, u]) => u === modalUnit)?.[0];
        const level = schoolLevels.find((l) => l.code === unitLevelCode);
        educationLevelId = level?.id ?? null;
      }
      // ⭐ LOT 225 — fléchage selon le sexe du titulaire sélectionné
      const roleLabel = form.functionLabel.trim()
        || adminRoleLabelFor(String(form.adminRole), staffList.find((s) => s.id === form.staffId)?.gender);
      await authedFetch('/api/settings/signature/generate', {
        method: 'POST',
        body: {
          role: roleLabel,
          holderFirstName: selectedStaff.firstName,
          holderLastName: selectedStaff.lastName,
          educationLevelId,
        },
      });
      setSuccess(`Signature officielle générée pour ${selectedStaff.firstName} ${selectedStaff.lastName} (${roleLabel}).`);
    } catch (err: any) {
      setError(err.message || 'Erreur lors de la génération de la signature');
    } finally {
      setGeneratingSignature(false);
    }
  };

  // ── Générer signature pour ligne existante ────────────────────────────────
  // ── Envoyer un lien de signature par email (au lieu de générer un texte cursif) ──
  // ⭐ Nouveau flux : envoie un email au staff avec un lien vers une page canvas
  //    où il dessine/upload sa signature manuscrite. La signature est ensuite
  //    automatiquement appliquée partout où elle est nécessaire.
  const handleGenerateSignatureForRow = async (assignment: AdminAssignment, unit: string) => {
    if (!assignment.staff) { setError('Staff introuvable pour cette affectation.'); return; }
    if (!assignment.staff.email) { setError('Cet employé n\'a pas d\'email enregistré — impossible d\'envoyer le lien.'); return; }
    setGeneratingRowSignature(assignment.id);
    setError(null);
    setSuccess(null);
    try {
      let educationLevelId: string | null = null;
      if (unit !== 'MAT_PRI') {
        const unitLevelCode = Object.entries(LEVEL_CODE_TO_UNIT).find(([, u]) => u === unit)?.[0];
        const level = schoolLevels.find((l) => l.code === unitLevelCode);
        educationLevelId = level?.id ?? null;
      }
      // ⭐ LOT 225 — fléchage selon le sexe du titulaire de l'affectation
      const roleLabel = adminRoleLabelFor(String(assignment.adminRole), assignment.staff?.gender ?? null);
      const data = await authedFetch<{ success: boolean; signatureUrl: string }>('/api/settings/signature/request-canva-link', {
        method: 'POST',
        body: {
          staffId: assignment.staffId,
          role: roleLabel,
          holderFirstName: assignment.staff.firstName,
          holderLastName: assignment.staff.lastName,
          email: assignment.staff.email,
          educationLevelId,
        },
      });
      const staffName = `${assignment.staff.firstName} ${assignment.staff.lastName}`.trim();
      if (data.success) {
        setSuccess(`Lien de signature envoyé par email à ${staffName} (${assignment.staff.email}). Le staff doit cliquer sur le lien pour dessiner sa signature.`);
      } else {
        setSuccess(`Lien de signature généré pour ${staffName}: ${data.signatureUrl}`);
      }
    } catch (err: any) {
      setError(err.message || 'Erreur lors de l\'envoi du lien de signature');
    } finally {
      setGeneratingRowSignature(null);
    }
  };

  // ── Upload fichier signature ──────────────────────────────────────────────
  const handleFileUpload = (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    if (!file) return;
    const reader = new FileReader();
    reader.onload = () => {
      const dataUrl = reader.result as string;
      setForm((prev) => ({ ...prev, signatureUploadedUrl: dataUrl, signatureDataUrl: null }));
    };
    reader.readAsDataURL(file);
  };

  // ── Sélection staff → auto-remplit functionLabel ──────────────────────────
  const handleStaffSelect = (staffId: string) => {
    const staff = staffList.find((s) => s.id === staffId);
    if (!staff) { setForm((prev) => ({ ...prev, staffId: '' })); return; }
    setForm((prev) => ({
      ...prev,
      staffId: staff.id,
      functionLabel: prev.functionLabel || staff.position || '',
    }));
  };

  // ── Rôles disponibles pour l'unité courante du modal ──────────────────────
  const availableRoles = useMemo<AdminRole[]>(() => {
    if (!modalUnit) return [];
    return ROLES_BY_UNIT[modalUnit] ?? ROLES_BY_UNIT.ALL;
  }, [modalUnit]);

  // ── Modifier l'affectation d'un enseignant (modal) ────────────────────────
  //    Même pattern que l'équipe administrative : bouton « Modifier » qui
  //    ouvre un modal pour changer niveau / poste / langues de l'enseignant.
  const handleOpenTeacherEdit = (staff: StaffOption) => {
    const pending = pendingTeacherChanges[staff.id];
    setTeacherEditForm({
      staffId: staff.id,
      staffName: `${staff.firstName} ${staff.lastName}`.trim(),
      schoolLevelId: (pending?.levelId ?? staff.schoolLevelId) ?? '',
      position: staff.position ?? '',
      languages: (pending?.languages ?? staff.assignedLanguages ?? (isBilingual ? ['FR'] : ['FR', 'EN'])) as string[],
    });
    setTeacherEditModalOpen(true);
  };

  const handleTeacherEditSave = async () => {
    if (!teacherEditForm.staffId) return;
    if (!teacherEditForm.schoolLevelId) {
      setError('Veuillez sélectionner un niveau scolaire, ou utilisez « Retirer » pour désaffecter l\'enseignant.');
      return;
    }
    setSavingTeacherEdit(true);
    setError(null);
    setSuccess(null);
    try {
      const updateBody: any = {
        schoolLevelId: teacherEditForm.schoolLevelId,
      };
      if (teacherEditForm.position !== undefined) {
        updateBody.position = teacherEditForm.position;
      }
      if (isBilingual && teacherEditForm.languages.length > 0) {
        updateBody.assignedLanguages = teacherEditForm.languages;
      }
      await authedFetch(`/api/hr/staff/${teacherEditForm.staffId}`, {
        method: 'PUT',
        body: updateBody,
      });
      setSuccess(`L'affectation de ${teacherEditForm.staffName} a été modifiée avec succès.`);
      setTeacherEditModalOpen(false);
      // Annuler tout pending change obsolète pour ce staff (déjà sauvegardé)
      setPendingTeacherChanges((prev) => {
        const next = { ...prev };
        delete next[teacherEditForm.staffId];
        return next;
      });
      await loadData();
    } catch (err: any) {
      setError(err.message || 'Erreur lors de la modification de l\'affectation.');
      toast({ variant: 'error', title: 'Échec de la modification', description: err?.message });
    } finally {
      setSavingTeacherEdit(false);
    }
  };

  // ── Retirer l'affectation d'un enseignant (immédiat, avec confirmation) ───
  //    Même pattern que « Supprimer » dans l'équipe administrative :
  //    confirmation → PUT schoolLevelId=null → rechargement.
  //    ⭐ Confirm() générique remplacé par un modal personnalisé : le clic ouvre
  //    removeTeacherConfirm (avec le contexte enseignant + niveau), et la
  //    validation dans le modal déclenche handleRemoveTeacherConfirmed.
  //    Toujours PUT schoolLevelId=null → rechargement.
  const handleRemoveTeacherAssignment = (staff: StaffOption, groupLabel: string) => {
    setRemoveTeacherConfirm({ staff, groupLabel });
  };

  const handleRemoveTeacherConfirmed = async () => {
    if (!removeTeacherConfirm) return;
    const staff = removeTeacherConfirm.staff;
    const staffName = `${staff.firstName} ${staff.lastName}`.trim();
    setRemoveTeacherConfirm(null);
    setRemovingTeacherId(staff.id);
    setError(null);
    setSuccess(null);
    try {
      await authedFetch(`/api/hr/staff/${staff.id}`, {
        method: 'PUT',
        body: { schoolLevelId: null },
      });
      setSuccess(`${staffName} a été retiré(e) de l'équipe enseignante.`);
      // Annuler tout pending change obsolète pour ce staff (déjà sauvegardé)
      setPendingTeacherChanges((prev) => {
        const next = { ...prev };
        delete next[staff.id];
        return next;
      });
      await loadData();
    } catch (err: any) {
      setError(err.message || 'Erreur lors du retrait de l\'affectation.');
      toast({ variant: 'error', title: 'Échec du retrait', description: err?.message });
    } finally {
      setRemovingTeacherId(null);
    }
  };

  // ── Toggle niveau pour enseignant (affectation rapide) ────────────────────
  const handleToggleTeacherLevel = (staffId: string) => {
    const staff = staffList.find((s) => s.id === staffId);
    const currentLevelId = staff?.schoolLevelId ?? null;
    const targetLevelId = levelIdForSelectedUnit;
    if (!targetLevelId) return;

    setPendingTeacherChanges((prev) => {
      const next = { ...prev };
      // Si déjà affecté à ce niveau → on retire ; sinon on affecte
      if (currentLevelId === targetLevelId) {
        next[staffId] = { levelId: null };
      } else {
        next[staffId] = { levelId: targetLevelId };
      }
      return next;
    });
  };

  // ── Toggle langue pour enseignant (bilingue) ─────────────────────────────
  const handleToggleTeacherLanguage = (staffId: string, lang: 'FR' | 'EN') => {
    const staff = staffList.find((s) => s.id === staffId);
    if (!staff) return;
    const pending = pendingTeacherChanges[staffId];
    const currentLangs = pending?.languages ?? staff.assignedLanguages ?? ['FR', 'EN'];
    const newLangs = currentLangs.includes(lang)
      ? currentLangs.filter((l) => l !== lang)
      : [...currentLangs, lang];
    const finalLangs = newLangs.length === 0 ? ['FR'] : newLangs;
    setPendingTeacherChanges((prev) => {
      const next = { ...prev };
      const currentLevelId = staff.schoolLevelId ?? null;
      const pendingLevel = next[staffId]?.levelId ?? currentLevelId;
      next[staffId] = { levelId: pendingLevel, languages: finalLangs };
      return next;
    });
  };

  // ── Sauvegarder les changements enseignants ───────────────────────────────
  const handleSaveTeacherChanges = async () => {
    const entries = Object.entries(pendingTeacherChanges);
    if (entries.length === 0) return;
    setSaving(true);
    setError(null);
    setSuccess(null);
    try {
      for (const [staffId, change] of entries) {
        if (!change.levelId) {
          // Désaffecter : schoolLevelId = null
          await authedFetch(`/api/hr/staff/${staffId}`, {
            method: 'PUT',
            body: {
              schoolLevelId: null,
              ...(change.languages !== undefined ? { assignedLanguages: change.languages } : {}),
            },
          });
        } else {
          // Affecter : batch-assign-level
          await authedFetch('/api/hr/staff/batch-assign-level', {
            method: 'PUT',
            body: {
              staffIds: [staffId],
              schoolLevelId: change.levelId,
              ...(change.languages !== undefined ? { languages: change.languages } : {}),
            },
          });
        }
      }
      setSuccess(`${entries.length} affectation(s) enseignant(s) enregistrée(s) avec succès.`);
      setPendingTeacherChanges({});
      await loadData();
    } catch (err: any) {
      setError(err.message || 'Erreur lors de la sauvegarde');
    } finally {
      setSaving(false);
    }
  };

  // ── Loading state ─────────────────────────────────────────────────────────
  if (loading) {
    return (
      <div className="flex items-center justify-center py-16">
        <Loader2 className="w-6 h-6 animate-spin" style={{ color: PRIMARY }} />
        <span className="ml-2 text-gray-600 text-sm">Chargement du personnel…</span>
      </div>
    );
  }

  // ── Rendu principal ───────────────────────────────────────────────────────
  return (
    <div className="max-w-6xl mx-auto p-4 md:p-6 space-y-6">
      {/* Header */}
      <div className="flex flex-col md:flex-row md:items-center gap-3">
        <div
          className="w-12 h-12 rounded-xl flex items-center justify-center shrink-0"
          style={{ background: `${PRIMARY}10` }}
        >
          <UserCheck className="w-6 h-6" style={{ color: PRIMARY }} />
        </div>
        <div className="flex-1 min-w-0">
          <h2 className="text-xl font-bold text-gray-900">
            Personnel par Niveau
          </h2>
          <p className="text-sm text-gray-500 mt-0.5">
            Centralisez l'équipe administrative et enseignante par niveau scolaire. Affectez directeurs, secrétaires, comptables, surveillants, et enseignants.
            {adminMode === 'FUSED_MATERNELLE_PRIMAIRE' && (
              <span className="ml-1 inline-flex items-center gap-1 px-2 py-0.5 rounded-full bg-amber-50 text-[10px] font-bold text-amber-700 border border-amber-200">
                <Globe className="w-3 h-3" /> Maternelle + Primaire fusionnés
              </span>
            )}
            {isBilingual && (
              <span className="ml-1 inline-flex items-center gap-1 px-2 py-0.5 rounded-full bg-blue-50 text-[10px] font-bold text-blue-700 border border-blue-200">
                <Globe className="w-3 h-3" /> Bilingue FR/EN
              </span>
            )}
          </p>
        </div>
        {currentAcademicYear && (
          <div className="text-xs text-gray-500 flex items-center gap-1 shrink-0">
            <Calendar className="w-3 h-3" />
            Année : <strong className="text-gray-700">{currentAcademicYear.label}</strong>
          </div>
        )}
      </div>

      {/* Messages */}
      {error && (
        <div className="bg-red-50 border border-red-200 rounded-xl p-4 text-sm text-red-700 flex items-start gap-2">
          <AlertCircle className="w-4 h-4 mt-0.5 flex-shrink-0" />
          <span className="flex-1">{error}</span>
          <button type="button" onClick={() => setError(null)} className="text-red-400 hover:text-red-600" aria-label="Fermer">
            <X className="w-4 h-4" />
          </button>
        </div>
      )}
      {success && (
        <div className="bg-emerald-50 border border-emerald-200 rounded-xl p-4 text-sm text-emerald-700 flex items-start gap-2">
          <CheckCircle2 className="w-4 h-4 mt-0.5 flex-shrink-0" />
          <span className="flex-1">{success}</span>
          <button type="button" onClick={() => setSuccess(null)} className="text-emerald-400 hover:text-emerald-600" aria-label="Fermer">
            <X className="w-4 h-4" />
          </button>
        </div>
      )}

      {/* ── Sélecteur de niveau scolaire ──────────────────────────────────── */}
      {adminGroups.length === 0 ? (
        <Card className="p-8 text-center">
          <School className="w-10 h-10 mx-auto text-gray-300 mb-2" />
          <p className="text-sm text-gray-500">
            Aucune unité administrative configurée. Activez au moins un niveau scolaire
            dans <strong>Paramètres &gt; Structure pédagogique</strong>.
          </p>
        </Card>
      ) : (
        <>
          {/* Segmented control pour les niveaux */}
          <div className="flex flex-wrap gap-2 p-2 bg-slate-50 rounded-xl border border-slate-200">
            {adminGroups.map((group) => {
              const colors = getUnitColor(group.unit);
              const Icon = LEVEL_ICONS[group.unit] ?? School;
              const isActive = selectedUnit === group.unit;
              return (
                <button
                  key={group.unit}
                  type="button"
                  onClick={() => setSelectedUnit(group.unit)}
                  className={cn(
                    'flex-1 min-w-[140px] flex items-center gap-2 px-4 py-2.5 rounded-lg text-sm font-bold transition-all',
                    isActive
                      ? 'text-white shadow-sm'
                      : 'bg-white text-slate-600 hover:bg-slate-100 border border-slate-200'
                  )}
                  style={isActive ? { background: PRIMARY } : {}}
                >
                  <Icon className="w-4 h-4" />
                  <span className="flex-1 text-left">{group.label}</span>
                  <span
                    className={cn(
                      'text-[10px] px-1.5 py-0.5 rounded-full font-bold',
                      isActive ? 'bg-white/20' : ''
                    )}
                    style={!isActive ? { background: colors.bg, color: colors.text } : {}}
                  >
                    {getAssignmentsForUnit(group.unit).length}
                  </span>
                </button>
              );
            })}
          </div>

          {/* Sélecteur de piste linguistique (si bilingue) */}
          {isBilingual && (
            <div className="flex items-center gap-2 bg-blue-50/50 border border-blue-100 rounded-xl p-2">
              <span className="text-xs font-bold text-slate-600 uppercase tracking-wider px-2 flex items-center gap-1">
                <Globe className="w-3.5 h-3.5" /> Piste :
              </span>
              <div className="flex gap-1">
                {(['FR', 'EN'] as LanguageTrack[]).map((track) => (
                  <button
                    key={track}
                    type="button"
                    onClick={() => setCurrentTrack(track)}
                    className={cn(
                      'px-4 py-1.5 rounded-lg text-sm font-bold transition-all',
                      currentTrack === track
                        ? 'bg-white text-blue-700 shadow-sm border border-blue-200'
                        : 'text-slate-500 hover:bg-white/50'
                    )}
                  >
                    {track === 'FR' ? 'Francophone (FR)' : 'Anglophone (EN)'}
                  </button>
                ))}
              </div>
              <span className="text-[11px] text-slate-500 italic ml-auto">
                Définissez séparément l'équipe francophone et l'équipe anglophone.
              </span>
            </div>
          )}

          {/* ⭐ 2026-11-23 — ENVOI D'IDENTIFIANTS EN MASSE (exigence promoteur) :
              UN SEUL CLIC pour tout le personnel du niveau affiché, ou
              uniquement pour ceux qui n'ont pas encore d'identifiants — plus
              besoin d'appuyer fiche par fiche. */}
          {selectedUnit && (
            <div className="rounded-xl border border-blue-100 bg-blue-50/60 px-4 py-3 flex flex-col md:flex-row md:items-center gap-3">
              <div className="flex items-center gap-2.5 min-w-0">
                <div className="w-9 h-9 rounded-lg bg-blue-600 flex items-center justify-center shrink-0">
                  <Mail className="w-4 h-4 text-white" />
                </div>
                <div className="min-w-0">
                  <h4 className="text-sm font-bold text-slate-900">Identifiants de connexion — envoi en masse</h4>
                  <p className="text-xs text-slate-500">
                    {bulkTargets.all.length === 0
                      ? 'Aucun membre du personnel pour ce niveau.'
                      : bulkTargets.without.length > 0
                        ? `${bulkTargets.without.length} membre(s) du niveau n'ont PAS ENCORE d'identifiants · ${bulkTargets.all.length} membre(s) au total.`
                        : `Tout le personnel du niveau (${bulkTargets.all.length}) a déjà des identifiants — un envoi les régénère (nouveaux mots de passe temporaires).`}
                  </p>
                </div>
              </div>
              <div className="flex flex-wrap items-center gap-2 md:ml-auto">
                <Button
                  type="button"
                  size="sm"
                  disabled={bulkSending !== null || bulkTargets.without.length === 0}
                  onClick={() => handleBulkCredentials('without')}
                  className="text-xs bg-emerald-600 hover:bg-emerald-700 text-white"
                  title="Envoyer les identifiants en un clic à tous les membres du niveau qui n'ont pas encore d'identifiants"
                >
                  {bulkSending === 'without' ? <Loader2 className="w-3 h-3 animate-spin" /> : <Mail className="w-3 h-3" />}
                  Envoyer aux {bulkTargets.without.length} sans identifiants
                </Button>
                <Button
                  type="button"
                  variant="outline"
                  size="sm"
                  disabled={bulkSending !== null || bulkTargets.all.length === 0}
                  onClick={() => handleBulkCredentials('all')}
                  className="text-xs"
                  title="Envoyer les identifiants en un clic à tout le personnel du niveau"
                >
                  {bulkSending === 'all' ? <Loader2 className="w-3 h-3 animate-spin" /> : <Users className="w-3 h-3" />}
                  Tout le personnel du niveau ({bulkTargets.all.length})
                </Button>
              </div>
            </div>
          )}

          {/* Contenu du niveau sélectionné */}
          {selectedUnit && (() => {
            const group = adminGroups.find((g) => g.unit === selectedUnit);
            if (!group) return null;
            const unitAssignments = getAssignmentsForUnit(group.unit);
            const colors = getUnitColor(group.unit);
            return (
              <div className="space-y-5">
                {/* ══════════════════════════════════════════════════════════════
                    SECTION 1 : ÉQUIPE ADMINISTRATIVE
                    ═══════════════════════════════════════════════════════════ */}
                <Card className="overflow-hidden">
                  <div
                    className="px-5 py-4 flex flex-col md:flex-row md:items-center gap-3"
                    style={{ background: `${colors.bg}40`, borderBottom: `2px solid ${colors.border}` }}
                  >
                    <div
                      className="w-10 h-10 rounded-lg flex items-center justify-center shrink-0"
                      style={{ background: colors.text }}
                    >
                      <ShieldCheck className="w-5 h-5 text-white" />
                    </div>
                    <div className="flex-1 min-w-0">
                      <h3 className="text-sm font-bold text-gray-900">
                        Équipe administrative
                        {isBilingual && (
                          <span className="ml-2 text-[10px] font-bold text-blue-700">
                            · Piste {currentTrack === 'FR' ? 'Francophone' : 'Anglophone'}
                          </span>
                        )}
                      </h3>
                      <p className="text-xs text-gray-500">
                        {unitAssignments.length} affectation{unitAssignments.length > 1 ? 's' : ''} active{unitAssignments.length > 1 ? 's' : ''}
                      </p>
                    </div>
                    <div className="flex flex-wrap items-center gap-2">
                      <Button
                        type="button"
                        variant="outline"
                        size="sm"
                        onClick={() => handleGenerateStamp(group.unit)}
                        disabled={generatingStamp === group.unit}
                        className="text-xs"
                      >
                        {generatingStamp === group.unit ? (
                          <Loader2 className="w-3 h-3 animate-spin" />
                        ) : (
                          <Stamp className="w-3 h-3" />
                        )}
                        Générer le cachet
                      </Button>
                      <Button
                        type="button"
                        size="sm"
                        onClick={() => openAssignModal(group.unit)}
                        className="text-xs"
                        style={{ background: PRIMARY, color: 'white' }}
                      >
                        <Plus className="w-3 h-3" />
                        Affecter un poste
                      </Button>
                    </div>
                  </div>

                  <div className="p-4">
                    {unitAssignments.length === 0 ? (
                      <div className="text-center py-8 text-sm text-gray-400">
                        <UserCheck className="w-8 h-8 mx-auto mb-2 opacity-40" />
                        Aucun poste administratif affecté pour {group.label}
                        {isBilingual && ` (piste ${currentTrack === 'FR' ? 'FR' : 'EN'})`}.
                        <br />
                        Cliquez sur « Affecter un poste » pour commencer.
                      </div>
                    ) : (
                      <div className="rounded-lg border border-gray-200 overflow-hidden">
                        <Table>
                          <TableHeader>
                            <TableRow className="bg-gray-50">
                              <TableHead className="text-xs font-bold uppercase text-gray-600">Poste</TableHead>
                              <TableHead className="text-xs font-bold uppercase text-gray-600">Titulaire</TableHead>
                              <TableHead className="text-xs font-bold uppercase text-gray-600">Période</TableHead>
                              <TableHead className="text-xs font-bold uppercase text-gray-600">Signature</TableHead>
                              <TableHead className="text-xs font-bold uppercase text-gray-600 text-right">Actions</TableHead>
                            </TableRow>
                          </TableHeader>
                          <TableBody>
                            {unitAssignments.map((a) => {
                              // ⭐ LOT 225 — libellé fléché selon le sexe du titulaire
                              //    (« Directrice » si femme, « Directeur » sinon) ;
                              //    le sexe vient du staff de l'affectation, en
                              //    secours de la liste chargée du personnel.
                              const aGender = a.staff?.gender
                                ?? staffList.find((s) => s.id === a.staffId)?.gender
                                ?? null;
                              const roleLabel = adminRoleLabelFor(String(a.adminRole), aGender);
                              const staffName = a.staff
                                ? `${a.staff.firstName} ${a.staff.lastName}`.trim()
                                : '—';
                              const staffEmail = a.staff?.email || null;
                              return (
                                <TableRow key={a.id}>
                                  <TableCell>
                                    <div className="flex flex-col">
                                      <span className="font-semibold text-gray-900 text-xs md:text-sm">
                                        {roleLabel}
                                      </span>
                                      <div className="flex items-center gap-1.5 mt-0.5 flex-wrap">
                                        <span
                                          className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[10px] font-bold w-fit"
                                          style={{ background: colors.bg, color: colors.text }}
                                        >
                                          <ShieldCheck className="w-2.5 h-2.5" />
                                          {ADMIN_UNIT_LABELS[group.unit] || group.unit}
                                        </span>
                                        {isBilingual && (
                                          <span
                                            className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[10px] font-bold w-fit border"
                                            style={
                                              a.academicTrack?.code === 'EN'
                                                ? { background: '#EDE9FE', color: '#5B21B6', borderColor: '#C4B5FD' }
                                                : a.academicTrack?.code === 'FR'
                                                  ? { background: '#FEF9C3', color: '#854D0E', borderColor: '#FDE047' }
                                                  : { background: '#F1F5F9', color: '#475569', borderColor: '#CBD5E1' }
                                            }
                                            title="Piste linguistique du poste (null = les deux pistes)"
                                          >
                                            <Globe className="w-2.5 h-2.5" />
                                            {a.academicTrack?.code === 'EN' ? 'EN' : a.academicTrack?.code === 'FR' ? 'FR' : 'FR+EN'}
                                          </span>
                                        )}
                                      </div>
                                    </div>
                                  </TableCell>
                                  <TableCell>
                                    <div className="flex flex-col">
                                      <span className="text-xs md:text-sm font-medium text-gray-900">{staffName}</span>
                                      {staffEmail && (
                                        <span className="text-[10px] text-gray-500">{staffEmail}</span>
                                      )}
                                      {/* ⭐ 2026-11-23 — Badge « Sans identifiants » :
                                          le titulaire n'a pas encore de compte
                                          utilisateur (cible de l'envoi en masse). */}
                                      {a.staffId && hasAccountMap.get(a.staffId) === false && (
                                        <span className="mt-0.5 inline-flex items-center gap-1 px-1.5 py-0.5 rounded-md bg-amber-100 text-amber-700 text-[10px] font-bold w-fit">
                                          Sans identifiants
                                        </span>
                                      )}
                                    </div>
                                  </TableCell>
                                  <TableCell>
                                    <div className="text-[10px] md:text-xs text-gray-600">
                                      <div>Du <strong>{formatDate(a.startDate)}</strong></div>
                                      {a.endDate ? (
                                        <div>Au <strong>{formatDate(a.endDate)}</strong></div>
                                      ) : (
                                        <div className="text-emerald-600 font-medium">En cours</div>
                                      )}
                                    </div>
                                  </TableCell>
                                  <TableCell>
                                    {(() => {
                                      // ⭐ Cherche la signature existante pour ce staff.
                                      //    La signature est identifiée par (role, educationLevelId)
                                      //    — on compare avec le roleLabel français + le niveau de
                                      //    l'unité courante.
                                      let educationLevelId: string | null = null;
                                      if (group.unit !== 'MAT_PRI') {
                                        const unitLevelCode = Object.entries(LEVEL_CODE_TO_UNIT).find(([, u]) => u === group.unit)?.[0];
                                        const level = schoolLevels.find((l) => l.code === unitLevelCode);
                                        educationLevelId = level?.id ?? null;
                                      }
                                      const roleLabel = adminRoleLabelFor(String(a.adminRole), a.staff?.gender ?? null);
                                      // ⭐ Matching flexible de la signature : on accepte
                                      //    plusieurs formulations du rôle car la DB peut
                                      //    contenir "Promoteur" (sans suffixe) alors que
                                      //    ADMIN_ROLE_LABELS affiche "Promoteur / Fondateur".
                                      //    On compare avec le code (PROMOTEUR), le libellé
                                      //    français (Promoteur / Fondateur), et le premier
                                      //    mot du libellé (Promoteur).
                                      const roleCode = a.adminRole;
                                      const roleLabelFirstWord = roleLabel.split(/[\/\s]/)[0].trim();
                                      const existingSig = signatures.find((s: any) => {
                                        // Match par code (PROMOTEUR == PROMOTEUR)
                                        const sRoleUpper = String(s.role || '').toUpperCase();
                                        if (sRoleUpper === roleCode) {
                                          if (educationLevelId) return s.educationLevelId === educationLevelId;
                                          return s.educationLevelId === null || s.educationLevelId === undefined;
                                        }
                                        // Match par libellé exact ("Promoteur / Fondateur")
                                        if (s.role === roleLabel) {
                                          if (educationLevelId) return s.educationLevelId === educationLevelId;
                                          return s.educationLevelId === null || s.educationLevelId === undefined;
                                        }
                                        // Match par premier mot ("Promoteur")
                                        if (s.role === roleLabelFirstWord) {
                                          if (educationLevelId) return s.educationLevelId === educationLevelId;
                                          return s.educationLevelId === null || s.educationLevelId === undefined;
                                        }
                                        return false;
                                      });
                                      const hasSignature = !!(existingSig?.signatureUrl);

                                      if (hasSignature) {
                                        // ⭐ Signature déjà uploadée : on affiche la signature
                                        //    image + un bouton "Réinitialiser" pour permettre
                                        //    au staff de re-signer.
                                        const sigId = existingSig.id;
                                        const sigUrl = `/api/settings/stamps/asset?type=signature&signature_id=${sigId}&_t=${stampVersion}`;
                                        return (
                                          <div className="flex flex-col gap-1">
                                            <img
                                              src={sigUrl}
                                              alt={`Signature de ${staffName}`}
                                              className="max-h-12 max-w-[120px] object-contain border border-slate-100 rounded p-0.5 bg-white"
                                              onError={(e) => {
                                                // Masquer l'image si elle ne charge pas
                                                (e.target as HTMLImageElement).style.display = 'none';
                                              }}
                                            />
                                            <button
                                              type="button"
                                              onClick={() => handleResetSignature(a, group.unit)}
                                              disabled={resettingSignature === a.id}
                                              className="inline-flex items-center gap-1 text-[10px] md:text-xs text-amber-600 hover:text-amber-800 hover:bg-amber-50 px-2 py-1 rounded disabled:opacity-40 disabled:cursor-not-allowed w-fit"
                                              title="Réinitialiser la signature — le bouton 'Lien signature' réapparaîtra"
                                            >
                                              {resettingSignature === a.id ? (
                                                <Loader2 className="w-3 h-3 animate-spin" />
                                              ) : (
                                                <RefreshCw className="w-3 h-3" />
                                              )}
                                              <span className="hidden md:inline">Réinitialiser</span>
                                            </button>
                                          </div>
                                        );
                                      }

                                      // ⭐ Pas de signature : on affiche le bouton "Lien signature"
                                      //    classique qui envoie l'email avec le lien canvas.
                                      return (
                                        <button
                                          type="button"
                                          onClick={() => handleGenerateSignatureForRow(a, group.unit)}
                                          disabled={generatingRowSignature === a.id || !a.staff}
                                          className="inline-flex items-center gap-1 text-[10px] md:text-xs text-amber-600 hover:text-amber-800 hover:bg-amber-50 px-2 py-1 rounded disabled:opacity-40 disabled:cursor-not-allowed"
                                          title="Envoyer un lien par email au titulaire pour qu'il dessine sa signature manuscrite"
                                        >
                                          {generatingRowSignature === a.id ? (
                                            <Loader2 className="w-3 h-3 animate-spin" />
                                          ) : (
                                            <FileSignature className="w-3 h-3" />
                                          )}
                                          <span className="hidden md:inline">Lien signature</span>
                                        </button>
                                      );
                                    })()}
                                    {/* ⭐ Bouton Cachet — ouvre un modal qui affiche les
                                        2 cachets générés (circulaire avec rôle au centre +
                                        rectangulaire avec nom + rôle). */}
                                    <button
                                      type="button"
                                      onClick={() => handleGenerateNominativeStamp(a.staffId, a.adminRole, group.unit)}
                                      disabled={generatingStamp === `nominative-${a.staffId}` || !a.staff}
                                      className="inline-flex items-center gap-1 text-[10px] md:text-xs text-red-600 hover:text-red-800 hover:bg-red-50 px-2 py-1 rounded disabled:opacity-40 disabled:cursor-not-allowed mt-1"
                                      title="Générer / régénérer les cachets (circulaire + nominatif) pour ce titulaire"
                                    >
                                      {generatingStamp === `nominative-${a.staffId}` ? (
                                        <Loader2 className="w-3 h-3 animate-spin" />
                                      ) : (
                                        <Stamp className="w-3 h-3" />
                                      )}
                                      <span className="hidden md:inline">Cachet</span>
                                    </button>
                                  </TableCell>
                                  <TableCell className="text-right">
                                    <div className="flex items-center justify-end gap-1">
                                      <button
                                        type="button"
                                        onClick={() => openEditModal(a)}
                                        className="text-[10px] md:text-xs text-slate-600 hover:text-slate-800 hover:bg-slate-100 px-2 py-1 rounded flex items-center gap-1"
                                        title="Modifier l'affectation (poste, dates)"
                                      >
                                        <Edit3 className="w-3 h-3" />
                                        <span className="hidden md:inline">Modifier</span>
                                      </button>
                                      <button
                                        type="button"
                                        onClick={() => handleSendCredentials(a)}
                                        disabled={sendingCredentials === a.id || !a.staffId}
                                        className="text-[10px] md:text-xs text-blue-600 hover:text-blue-800 hover:bg-blue-50 px-2 py-1 rounded flex items-center gap-1 disabled:opacity-40 disabled:cursor-not-allowed"
                                        title="Envoyer les identifiants de connexion par email"
                                      >
                                        {sendingCredentials === a.id ? (
                                          <Loader2 className="w-3 h-3 animate-spin" />
                                        ) : (
                                          <Mail className="w-3 h-3" />
                                        )}
                                        <span className="hidden md:inline">Identifiants</span>
                                      </button>
                                      {/* ⭐ LOT 223 — diagnostic de connexion (lecture seule) :
                                          répond à « pourquoi ce titulaire n'arrive pas à se
                                          connecter ? » sans deviner ni régénérer le mot de passe. */}
                                      <button
                                        type="button"
                                        onClick={() => handleCheckCredentials(a.staffId, staffName)}
                                        disabled={!a.staffId || checkingCredentials === a.staffId}
                                        className="text-[10px] md:text-xs text-emerald-600 hover:text-emerald-800 hover:bg-emerald-50 px-2 py-1 rounded flex items-center gap-1 disabled:opacity-40 disabled:cursor-not-allowed"
                                        title="Diagnostiquer la connexion de ce titulaire (état des comptes, dérive d'email, dernier email d'identifiants) — lecture seule"
                                      >
                                        {checkingCredentials === a.staffId ? (
                                          <Loader2 className="w-3 h-3 animate-spin" />
                                        ) : (
                                          <CheckCircle2 className="w-3 h-3" />
                                        )}
                                        <span className="hidden md:inline">Vérifier connexion</span>
                                      </button>
                                      <button
                                        type="button"
                                        onClick={() => handleDelete(a.id)}
                                        disabled={deleting === a.id}
                                        className="text-[10px] md:text-xs text-red-500 hover:text-red-700 hover:bg-red-50 px-2 py-1 rounded flex items-center gap-1 disabled:opacity-40"
                                        title="Supprimer l'affectation"
                                      >
                                        {deleting === a.id ? (
                                          <Loader2 className="w-3 h-3 animate-spin" />
                                        ) : (
                                          <Trash2 className="w-3 h-3" />
                                        )}
                                      </button>
                                    </div>
                                  </TableCell>
                                </TableRow>
                              );
                            })}
                          </TableBody>
                        </Table>
                      </div>
                    )}
                  </div>
                </Card>

                {/* ══════════════════════════════════════════════════════════════
                    SECTION 2 : ÉQUIPE ENSEIGNANTE
                    ═══════════════════════════════════════════════════════════ */}
                <Card className="overflow-hidden">
                  <div
                    className="px-5 py-4 flex flex-col md:flex-row md:items-center gap-3"
                    style={{ background: `${colors.bg}20`, borderBottom: `2px solid ${colors.border}` }}
                  >
                    <div
                      className="w-10 h-10 rounded-lg flex items-center justify-center shrink-0"
                      style={{ background: colors.text }}
                    >
                      <GraduationCap className="w-5 h-5 text-white" />
                    </div>
                    <div className="flex-1 min-w-0">
                      <h3 className="text-sm font-bold text-gray-900">
                        Équipe enseignante — {group.label}
                        {isBilingual && (
                          <span className="ml-2 text-[10px] font-bold text-blue-700">
                            · Piste {currentTrack === 'FR' ? 'Francophone' : 'Anglophone'}
                          </span>
                        )}
                      </h3>
                      <p className="text-xs text-gray-500">
                        {teachersForSelectedLevel.length} enseignant(s) pour ce niveau
                        {unassignedTeachersCount > 0 && (
                          <span className="ml-2 text-amber-600">
                            · {unassignedTeachersCount} non affecté(s) au total
                          </span>
                        )}
                      </p>
                    </div>
                    <div className="flex items-center gap-2">
                      {Object.keys(pendingTeacherChanges).length > 0 && (
                        <Button
                          type="button"
                          size="sm"
                          onClick={handleSaveTeacherChanges}
                          disabled={saving}
                          className="text-xs"
                          style={{ background: PRIMARY, color: 'white' }}
                        >
                          {saving ? (
                            <Loader2 className="w-3 h-3 animate-spin" />
                          ) : (
                            <Send className="w-3 h-3" />
                          )}
                          Enregistrer ({Object.keys(pendingTeacherChanges).length})
                        </Button>
                      )}
                      {/* ⭐ Bouton "Affecter un enseignant" — ouvre un modal pour
                          sélectionner un staff et lui affecter un poste enseignant */}
                      <Button
                        type="button"
                        variant="outline"
                        size="sm"
                        onClick={() => {
                          setTeacherAssignForm({ staffId: '', position: '' });
                          setTeacherAssignModalOpen(true);
                        }}
                        className="text-xs"
                      >
                        <Plus className="w-3 h-3" />
                        Affecter un enseignant
                      </Button>
                    </div>
                  </div>

                  <div className="p-4 space-y-3">
                    {/* Barre de recherche */}
                    <div className="flex flex-col sm:flex-row gap-2">
                      <div className="relative flex-1">
                        <Search className="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-gray-400" />
                        <input
                          type="text"
                          placeholder="Rechercher un enseignant par nom, matricule ou poste..."
                          value={searchQuery}
                          onChange={(e) => setSearchQuery(e.target.value)}
                          className="w-full pl-10 pr-4 py-2 bg-white border border-gray-200 rounded-lg text-sm text-gray-900 placeholder-gray-400 focus:outline-none focus:ring-2 focus:ring-blue-500/20 focus:border-blue-400"
                        />
                        {searchQuery && (
                          <button
                            onClick={() => setSearchQuery('')}
                            className="absolute right-3 top-1/2 -translate-y-1/2 text-gray-400 hover:text-gray-600"
                          >
                            <X className="w-4 h-4" />
                          </button>
                        )}
                      </div>
                      <button
                        type="button"
                        onClick={() => setSearchQuery('')}
                        className={cn(
                          'flex items-center gap-1.5 px-3 py-2 rounded-lg border text-xs font-medium transition-all',
                          !searchQuery
                            ? 'bg-blue-50 border-blue-200 text-blue-700'
                            : 'bg-white border-gray-200 text-gray-600 hover:bg-gray-50'
                        )}
                      >
                        <Filter className="w-3.5 h-3.5" />
                        <span>Tous</span>
                      </button>
                    </div>

                    {/* Liste des enseignants */}
                    {teachersForSelectedLevel.length === 0 ? (
                      <div className="text-center py-8 bg-gray-50 rounded-lg border border-gray-100">
                        <Users className="w-8 h-8 mx-auto text-gray-300 mb-2" />
                        <p className="text-sm font-semibold text-gray-600">
                          Aucun enseignant pour ce niveau
                          {isBilingual && ` (piste ${currentTrack})`}
                        </p>
                        <p className="text-xs text-gray-400 mt-1">
                          Les enseignants non encore affectés à un niveau apparaissent ici.
                          Cliquez sur « Affecter » à côté de leur nom pour les affecter à ce niveau.
                          Embauchez d'abord du personnel depuis le module Recrutement ou l'onboarding interne.
                        </p>
                      </div>
                    ) : (
                      <div className="space-y-2">
                        {teachersForSelectedLevel.map((staff) => {
                          const isAssignedHere = allLevelIdsForSelectedUnit.includes(
                            pendingTeacherChanges[staff.id]?.levelId ?? staff.schoolLevelId ?? ''
                          );
                          const hasPending = pendingTeacherChanges[staff.id] !== undefined;
                          const initials = `${staff.firstName?.[0] ?? ''}${staff.lastName?.[0] ?? ''}`;

                          return (
                            <div
                              key={staff.id}
                              className={cn(
                                'bg-white rounded-lg border transition-all',
                                hasPending
                                  ? 'border-amber-300 shadow-sm ring-1 ring-amber-200/50'
                                  : isAssignedHere
                                    ? 'border-emerald-200 bg-emerald-50/30'
                                    : 'border-gray-200 hover:border-gray-300'
                              )}
                            >
                              <div className="flex items-center gap-3 px-3 py-2.5">
                                {/* Avatar */}
                                <div
                                  className={cn(
                                    'w-9 h-9 rounded-lg flex items-center justify-center text-[11px] font-bold flex-shrink-0',
                                    isAssignedHere ? 'bg-emerald-100 text-emerald-700' : 'bg-gray-100 text-gray-500'
                                  )}
                                >
                                  {initials}
                                </div>

                                {/* Info */}
                                <div className="min-w-0 flex-1">
                                  <div className="flex items-center gap-2">
                                    <p className="font-semibold text-gray-900 text-sm truncate">
                                      {staff.firstName} {staff.lastName}
                                    </p>
                                    {hasPending && (
                                      <span className="flex-shrink-0 px-1.5 py-0.5 bg-amber-100 text-amber-700 text-[10px] font-bold rounded-md uppercase">
                                        Modifié
                                      </span>
                                    )}
                                  </div>
                                  <p className="text-xs text-gray-500 truncate mt-0.5">
                                    {staff.position || 'Enseignant'}
                                    {staff.employeeNumber && ` · ${staff.employeeNumber}`}
                                    {staff.email && ` · ${staff.email}`}
                                  </p>
                                  {/* ⭐ 2026-11-23 — Badge « Sans identifiants » :
                                      l'enseignant n'a pas encore de compte
                                      utilisateur (cible de l'envoi en masse). */}
                                  {!staff.hasUserAccount && (
                                    <span className="mt-0.5 inline-flex items-center gap-1 px-1.5 py-0.5 rounded-md bg-amber-100 text-amber-700 text-[10px] font-bold w-fit">
                                      Sans identifiants
                                    </span>
                                  )}
                                </div>

                                {/* Boutons : Identifiants + (Modifier / Retirer si affecté,
                                    Affecter sinon) — même pattern que l'équipe
                                    administrative (Modifier + Supprimer) */}
                                <div className="flex items-center gap-1.5 flex-shrink-0">
                                  <button
                                    type="button"
                                    onClick={() => handleSendTeacherCredentials(staff.id, `${staff.firstName} ${staff.lastName}`)}
                                    disabled={sendingTeacherCredentials === staff.id}
                                    className="flex items-center gap-1 px-2.5 py-1.5 rounded-lg text-xs font-bold text-blue-600 hover:bg-blue-50 border border-blue-200 transition-all disabled:opacity-40"
                                    title="Envoyer les identifiants de connexion par email"
                                  >
                                    {sendingTeacherCredentials === staff.id ? (
                                      <Loader2 className="w-3.5 h-3.5 animate-spin" />
                                    ) : (
                                      <Mail className="w-3.5 h-3.5" />
                                    )}
                                  </button>
                                  {/* ⭐ LOT 223 — diagnostic de connexion (lecture seule) :
                                      « pourquoi cet enseignant n'arrive pas à se connecter ? »
                                      en un clic — état des comptes, dérive d'email RH ↔
                                      Pédagogie, dernier email d'identifiants, realm enseignant. */}
                                  <button
                                    type="button"
                                    onClick={() => handleCheckCredentials(staff.id, `${staff.firstName} ${staff.lastName}`)}
                                    disabled={checkingCredentials === staff.id}
                                    className="flex items-center gap-1 px-2.5 py-1.5 rounded-lg text-xs font-bold text-emerald-600 hover:bg-emerald-50 border border-emerald-200 transition-all disabled:opacity-40"
                                    title="Diagnostiquer la connexion de cet enseignant (lecture seule)"
                                  >
                                    {checkingCredentials === staff.id ? (
                                      <Loader2 className="w-3.5 h-3.5 animate-spin" />
                                    ) : (
                                      <CheckCircle2 className="w-3.5 h-3.5" />
                                    )}
                                  </button>
                                  {isAssignedHere ? (
                                    <>
                                      {/* ⭐ Modifier — ouvre le modal d'édition de
                                          l'affectation (niveau, poste, langues),
                                          comme « Modifier » dans l'équipe admin */}
                                      <button
                                        type="button"
                                        onClick={() => handleOpenTeacherEdit(staff)}
                                        className="flex items-center gap-1 px-3 py-1.5 rounded-lg text-xs font-bold text-slate-600 hover:text-slate-800 hover:bg-slate-100 border border-slate-200 transition-all"
                                        title="Modifier l'affectation (niveau, poste, langues)"
                                      >
                                        <Edit3 className="w-3.5 h-3.5" />
                                        <span className="hidden sm:inline">Modifier</span>
                                      </button>
                                      {/* ⭐ Retirer — désaffecte l'enseignant de ce
                                          niveau via le modal de confirmation
                                          personnalisé (comme « Supprimer »
                                          dans l'équipe administrative) */}
                                      <button
                                        type="button"
                                        onClick={() => handleRemoveTeacherAssignment(staff, group.label)}
                                        disabled={removingTeacherId === staff.id}
                                        className="flex items-center gap-1 px-3 py-1.5 rounded-lg text-xs font-bold text-red-600 hover:text-red-700 hover:bg-red-50 border border-red-200 transition-all disabled:opacity-40"
                                        title="Retirer l'affectation — l'enseignant ne sera plus affecté à ce niveau"
                                      >
                                        {removingTeacherId === staff.id ? (
                                          <Loader2 className="w-3.5 h-3.5 animate-spin" />
                                        ) : (
                                          <Trash2 className="w-3.5 h-3.5" />
                                        )}
                                        <span className="hidden sm:inline">Retirer</span>
                                      </button>
                                    </>
                                  ) : (
                                    <button
                                      type="button"
                                      onClick={() => handleToggleTeacherLevel(staff.id)}
                                      className="flex items-center gap-1 px-3 py-1.5 rounded-lg text-xs font-bold bg-blue-600 text-white hover:bg-blue-700 transition-all"
                                      title={`Affecter à ${group.label}`}
                                    >
                                      <Plus className="w-3.5 h-3.5" />
                                      <span className="hidden sm:inline">Affecter</span>
                                    </button>
                                  )}
                                </div>
                              </div>

                              {/* Langues (si bilingue) */}
                              {isBilingual && (
                                <div className="flex items-center gap-2 px-3 py-1.5 bg-blue-50/40 border-t border-blue-100/50 rounded-b-lg">
                                  <span className="text-[10px] font-bold text-blue-700 uppercase tracking-wider">
                                    Langue :
                                  </span>
                                  {(['FR', 'EN'] as const).map((lang) => {
                                    const pending = pendingTeacherChanges[staff.id];
                                    const currentLangs = pending?.languages ?? staff.assignedLanguages ?? ['FR', 'EN'];
                                    const isLangActive = currentLangs.includes(lang);
                                    return (
                                      <button
                                        key={lang}
                                        type="button"
                                        onClick={() => handleToggleTeacherLanguage(staff.id, lang)}
                                        className={cn(
                                          'px-2 py-0.5 rounded text-[10px] font-bold transition-all',
                                          isLangActive
                                            ? 'bg-blue-600 text-white shadow-sm'
                                            : 'bg-white text-blue-400 border border-blue-200 hover:bg-blue-50'
                                        )}
                                        title={isLangActive ? `Désactiver ${lang}` : `Activer ${lang}`}
                                      >
                                        {lang}
                                      </button>
                                    );
                                  })}
                                  <span className="text-[10px] text-slate-500 italic ml-1">
                                    Cochez les langues enseignées par ce personnel dans ce niveau.
                                  </span>
                                </div>
                              )}
                            </div>
                          );
                        })}
                      </div>
                    )}
                  </div>
                </Card>
              </div>
            );
          })()}
        </>
      )}

      {/* ═══════════════════════════════════════════════════════════════════════
          ⭐ 2026-09-16 — SECTION : Accréditations & périmètres supplémentaires
          Le promoteur donne à N'IMPORTE QUEL membre du personnel l'accès à des
          modules qu'il ne voit pas normalement dans son interface (ex: Finance
          à un Directeur). Le module apparaît dans la sidebar du staff accrédité
          (my-context.extraModules) — son périmètre de niveau scolaire reste
          appliqué côté données (AccessScopeGuard).
          ═══════════════════════════════════════════════════════════════════ */}
      {isPromoterLike && (() => {
        const ACCREDITATION_MODULES: Array<{ key: string; label: string }> = [
          { key: 'finance', label: 'Finances & Économat' },
          { key: 'hr', label: 'Personnel RH' },
          { key: 'pedagogy', label: 'Organisation Pédagogique' },
          { key: 'exams', label: 'Examens & Bulletins' },
          { key: 'students', label: 'Élèves' },
          { key: 'communication', label: 'Helm Connect' },
          { key: 'discipline', label: 'Vie Scolaire' },
          { key: 'censeur', label: 'Espace Censeur' },
          { key: 'director', label: 'Espace Directeur' },
          { key: 'settings', label: 'Paramètres' },
        ];
        // Modules déjà accordés au staff sélectionné
        const selectedAccreds = accredOverview.filter((r) => r.staffId === accredStaffId);
        const grantedForSelected = new Set(selectedAccreds.map((r) => r.module));
        // Vue groupée : staffId → modules (pour la liste récapitulative)
        const grouped = new Map<string, { label: string; modules: string[]; position?: string | null }>();
        for (const row of accredOverview) {
          const label = `${row.firstName || ''} ${row.lastName || ''}`.trim() || '—';
          const entry = grouped.get(row.staffId) || { label, modules: [], position: row.position };
          if (!entry.modules.includes(row.module)) entry.modules.push(row.module);
          grouped.set(row.staffId, entry);
        }
        const selectedStaff = staffList.find((s) => s.id === accredStaffId);

        return (
          <Card className="p-5 border-t-4" style={{ borderTopColor: '#7C3AED' }}>
            <div className="flex items-start justify-between gap-3 mb-1">
              <div className="flex items-center gap-2">
                <ShieldCheck className="w-5 h-5 text-violet-600" />
                <h3 className="text-sm font-bold text-gray-900">
                  Accréditations & périmètres supplémentaires
                </h3>
              </div>
              <button
                onClick={() => loadAccreditations()}
                className="p-1.5 hover:bg-gray-100 rounded-lg"
                title="Recharger"
              >
                <RefreshCw className={cn('w-4 h-4 text-gray-400', accredLoading && 'animate-spin')} />
              </button>
            </div>
            <p className="text-xs text-gray-500 mb-4">
              Accordez à un membre du personnel l'accès à des modules qu'il ne voit pas dans son interface.
              Le module apparaît dans son menu après rechargement de sa session — son périmètre de niveau scolaire reste appliqué aux données.
            </p>

            <div className="grid grid-cols-1 md:grid-cols-[minmax(0,320px)_1fr] gap-5">
              {/* Sélecteur de staff */}
              <div>
                <label className="block text-[10px] font-bold uppercase tracking-wider text-gray-400 mb-1">
                  Membre du personnel
                </label>
                <select
                  value={accredStaffId}
                  onChange={(e) => setAccredStaffId(e.target.value)}
                  className="w-full rounded-xl border border-gray-200 bg-white px-3 py-2.5 text-sm focus:outline-none focus:border-violet-400 focus:ring-2 focus:ring-violet-100"
                >
                  <option value="">Sélectionner un membre…</option>
                  {staffList.map((s) => (
                    <option key={s.id} value={s.id}>
                      {`${s.firstName || ''} ${s.lastName || ''}`.trim()} {s.position ? `— ${s.position}` : ''}
                    </option>
                  ))}
                </select>
                {selectedStaff && (
                  <div className="mt-3 p-3 rounded-xl bg-violet-50 border border-violet-100 text-xs text-violet-700 space-y-1">
                    <p className="font-semibold">
                      {grantedForSelected.size > 0
                        ? `${grantedForSelected.size} module(s) accordé(s)`
                        : 'Aucun module supplémentaire accordé'}
                    </p>
                    <p className="text-[11px] text-violet-500">
                      Cochez les modules à débloquer pour {`${selectedStaff.firstName || ''} ${selectedStaff.lastName || ''}`.trim()}.
                    </p>
                  </div>
                )}
              </div>

              {/* Chips des modules */}
              <div>
                <label className="block text-[10px] font-bold uppercase tracking-wider text-gray-400 mb-2">
                  Modules à débloquer
                </label>
                <div className="flex flex-wrap gap-2">
                  {ACCREDITATION_MODULES.map((m) => {
                    const granted = grantedForSelected.has(m.key);
                    const busy = accredSaving === `${accredStaffId}:${m.key}`;
                    return (
                      <button
                        key={m.key}
                        onClick={() => accredStaffId && toggleAccreditation(accredStaffId, m.key, granted)}
                        disabled={!accredStaffId || busy}
                        title={granted ? `Retirer l'accès à « ${m.label} »` : `Donner accès à « ${m.label} »`}
                        className={cn(
                          'inline-flex items-center gap-1.5 px-3 py-2 rounded-xl text-xs font-bold border transition-all',
                          granted
                            ? 'bg-violet-600 text-white border-violet-600 shadow-sm'
                            : 'bg-white text-gray-600 border-gray-200 hover:border-violet-300 hover:text-violet-700',
                          (!accredStaffId || busy) && 'opacity-50 cursor-not-allowed',
                        )}
                      >
                        {busy ? (
                          <Loader2 className="w-3.5 h-3.5 animate-spin" />
                        ) : granted ? (
                          <CheckCircle2 className="w-3.5 h-3.5" />
                        ) : (
                          <Plus className="w-3.5 h-3.5" />
                        )}
                        {m.label}
                      </button>
                    );
                  })}
                </div>
                {!accredStaffId && (
                  <p className="text-[11px] text-gray-400 mt-2 italic">
                    Sélectionnez d'abord un membre du personnel.
                  </p>
                )}
              </div>
            </div>

            {/* Récapitulatif des accréditations actives */}
            {grouped.size > 0 && (
              <div className="mt-5 pt-4 border-t border-gray-100">
                <h4 className="text-[10px] font-bold uppercase tracking-wider text-gray-400 mb-2">
                  Accréditations actives ({accredOverview.length})
                </h4>
                <div className="space-y-1.5">
                  {[...grouped.entries()].map(([sid, info]) => (
                    <div key={sid} className="flex flex-wrap items-center gap-2 text-xs">
                      <button
                        onClick={() => setAccredStaffId(sid)}
                        className="font-semibold text-gray-700 hover:text-violet-700 underline decoration-dotted underline-offset-2"
                      >
                        {info.label}
                      </button>
                      <span className="text-gray-300">→</span>
                      {info.modules.map((mod) => (
                        <span
                          key={mod}
                          className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full bg-violet-50 text-violet-700 border border-violet-100 font-semibold"
                        >
                          {ACCREDITATION_MODULES.find((m) => m.key === mod)?.label || mod}
                          <button
                            onClick={() => toggleAccreditation(sid, mod, true)}
                            disabled={accredSaving === `${sid}:${mod}`}
                            className="text-violet-400 hover:text-rose-600 transition-colors"
                            title="Retirer"
                          >
                            {accredSaving === `${sid}:${mod}` ? (
                              <Loader2 className="w-3 h-3 animate-spin" />
                            ) : (
                              <Trash2 className="w-3 h-3" />
                            )}
                          </button>
                        </span>
                      ))}
                    </div>
                  ))}
                </div>
              </div>
            )}
          </Card>
        );
      })()}

      {/* ═══════════════════════════════════════════════════════════════════════
          ⭐ SECTION : Cachets & Tampons générés
          Affiche les cachets institutionnels (circulaire) + nominatifs générés
          pour le niveau sélectionné. Permet de visualiser le rendu.
          ═══════════════════════════════════════════════════════════════════ */}
      {selectedUnit && (() => {
        // Construire l'URL de l'asset cachet pour le niveau sélectionné
        let educationLevelId: string | null = null;
        if (selectedUnit !== 'MAT_PRI') {
          const unitLevelCode = Object.entries(LEVEL_CODE_TO_UNIT).find(([, u]) => u === selectedUnit)?.[0];
          const level = schoolLevels.find((l) => l.code === unitLevelCode);
          educationLevelId = level?.id ?? null;
        }
        const levelFolder = educationLevelId ?? 'global';
        const stampBase = `/api/settings/stamps/asset?type=`;
        const stampParams = educationLevelId ? `&education_level_id=${educationLevelId}` : '';
        const circularUrl = `${stampBase}circular${stampParams}`;
        const rectangularUrl = `${stampBase}rectangular${stampParams}`;
        const ovalUrl = `${stampBase}oval${stampParams}`;

        // Cachets nominatifs : un par poste assigné
        const unitAssignmentsForStamps = assignments.filter((a) => a.adminUnit === selectedUnit && a.staff);
        const roleLabelMap: Record<string, string> = {
          PROMOTEUR: 'PROMOTEUR',
          DIRECTEUR: 'DIRECTEUR',
          DIRECTEUR_ADJOINT: 'DIRECTEUR ADJOINT',
          SECRETAIRE: 'SECRETAIRE',
          SECRETAIRE_COMPTABLE: 'SECRETAIRE-COMPTABLE',
          COMPTABLE: 'COMPTABLE',
          ECONOME: 'ECONOME',
          INTENDANT: 'INTENDANT',
          CENSEUR: 'CENSEUR',
          SURVEILLANT: 'SURVEILLANT',
          RESP_SCOLARITE: 'RESPONSABLE SCOLARITE',
          AUTRE: 'PERSONNEL ADMINISTRATIF',
        };

        return (
          <div className="space-y-4">
            <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-6">
              <div className="flex items-center gap-2 mb-4">
                <Stamp className="w-5 h-5 text-red-600" />
                <h3 className="text-sm font-bold text-gray-900">
                  Cachets & Tampons — {ADMIN_UNIT_LABELS[selectedUnit] || selectedUnit}
                </h3>
              </div>
              <p className="text-xs text-gray-500 mb-4">
                Cachets institutionnels et nominatifs générés pour ce niveau. Cliquez sur « Générer le cachet » ci-dessus pour (re)générer.
              </p>

              {/* Cachets institutionnels */}
              <div className="grid grid-cols-1 md:grid-cols-3 gap-4 mb-6">
                <StampPreviewCard
                  title="Cachet circulaire"
                  url={circularUrl}
                  description="Cachet officiel de l'établissement (effet encre rouge)"
                  stampVersion={stampVersion}
                />
                <StampPreviewCard
                  title="Cachet rectangulaire"
                  url={rectangularUrl}
                  description="Tampon rectangulaire avec acronyme"
                  stampVersion={stampVersion}
                />
                {/* ⭐ Cachet ovale supprimé à la demande de l'utilisateur */}
              </div>

              {/* Cachets nominatifs */}
              {unitAssignmentsForStamps.length > 0 && (
                <div>
                  <h4 className="text-xs font-bold text-gray-600 uppercase tracking-wider mb-3">
                    Cachets nominatifs (par titulaire de poste)
                  </h4>
                  <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-4">
                    {unitAssignmentsForStamps.map((a) => {
                      const holderName = a.staff
                        ? `${a.staff.firstName || ''} ${a.staff.lastName || ''}`.trim()
                        : '—';
                      const holderRole = roleLabelMap[a.adminRole] || a.adminRole;
                      // ⭐ 2026-09-16 — FIX : slug identique au backend (NFD, accents
                      //    retirés) + type=nominative_rectangular (avant : type=signature
                      //    → l'asset route cherchait dans uploads/tenant-signatures au
                      //    lieu de uploads/tenant-stamps/<level>/nominative/ → 404).
                      const roleSlug = (holderRole || 'role')
                        .toLowerCase()
                        .normalize('NFD')
                        .replace(/[\u0300-\u036f]/g, '')
                        .replace(/[^a-z0-9]+/g, '-')
                        .replace(/^-+|-+$/g, '');
                      const nominativeUrl = `/api/settings/stamps/asset?type=nominative_rectangular&signature_id=nominative_${levelFolder}_${roleSlug}&_t=${stampVersion}`;
                      return (
                        <StampPreviewCard
                          key={a.id}
                          title={`${holderName}`}
                          subtitle={holderRole}
                          url={nominativeUrl}
                          description="Cachet nominatif (nom + rôle)"
                          stampVersion={stampVersion}
                        />
                      );
                    })}
                    {/* Cachet du promoteur */}
                    {sessionUser && (sessionUser.role === 'PROMOTEUR' || sessionUser.role === 'PROMOTER') && (
                      <StampPreviewCard
                        title={`${sessionUser.firstName || ''} ${sessionUser.lastName || ''}`}
                        subtitle="PROMOTEUR"
                        url={`/api/settings/stamps/asset?type=nominative_rectangular&signature_id=nominative_${levelFolder}_promoteur&_t=${stampVersion}`}
                        description="Cachet nominatif du promoteur"
                        stampVersion={stampVersion}
                      />
                    )}
                  </div>
                </div>
              )}
            </div>
          </div>
        );
      })()}

      {/* ═══════════════════════════════════════════════════════════════════════
          MODAL : Affecter un poste administratif
          ═══════════════════════════════════════════════════════════════════ */}
      <Dialog open={modalOpen} onOpenChange={(open) => {
        setModalOpen(open);
        if (!open) {
          setModalUnit(null);
          setForm(EMPTY_FORM);
          setSignatureMode('none');
          setEditingAssignment(null);
        }
      }}>
        <DialogContent className="sm:max-w-3xl max-h-[92vh] overflow-y-auto">
          <DialogHeader>
            <DialogTitle className="flex items-center gap-2 text-base">
              <UserCheck className="w-4 h-4" style={{ color: PRIMARY }} />
              {editingAssignment ? 'Modifier le poste administratif' : 'Affecter un poste administratif'}
              {modalUnit && (
                <span
                  className="ml-1 inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[10px] font-bold"
                  style={{
                    background: getUnitColor(modalUnit).bg,
                    color: getUnitColor(modalUnit).text,
                  }}
                >
                  {ADMIN_UNIT_LABELS[modalUnit] || modalUnit}
                </span>
              )}
            </DialogTitle>
            <DialogDescription>
              {editingAssignment
                ? 'Modifiez le poste ou les dates de cette affectation. Les identifiants seront régénérés si demandé.'
                : 'Sélectionnez un poste, un membre du personnel et configurez la signature. Les identifiants de connexion seront envoyés si demandé.'}
            </DialogDescription>
          </DialogHeader>

          <div className="space-y-6 py-4">
            {/* Poste */}
            <div>
              <label className="block text-xs font-bold text-slate-500 uppercase mb-2 flex items-center gap-1">
                <ShieldCheck className="w-3.5 h-3.5" /> Poste administratif *
              </label>
              <select
                value={form.adminRole}
                onChange={(e) => setForm((prev) => ({ ...prev, adminRole: e.target.value }))}
                className="w-full text-sm border border-slate-300 rounded-lg px-3 py-2 focus:ring-2 focus:ring-blue-500 focus:border-blue-500 bg-white"
              >
                <option value="">— Sélectionner un poste —</option>
                {availableRoles.map((role) => (
                  <option key={role} value={role}>
                    {ADMIN_ROLE_LABELS[role]}
                  </option>
                ))}
              </select>
              {availableRoles.length === 0 && (
                <p className="text-[10px] text-amber-600 mt-1 flex items-center gap-1">
                  <AlertCircle className="w-3 h-3" />
                  Aucun poste disponible pour cette unité.
                </p>
              )}
            </div>

            {/* Staff */}
            <div>
              <label className="block text-xs font-bold text-slate-500 uppercase mb-2 flex items-center gap-1">
                <UserCheck className="w-3.5 h-3.5" /> Membre du personnel *
              </label>
              <select
                value={form.staffId}
                onChange={(e) => handleStaffSelect(e.target.value)}
                className="w-full text-sm border border-slate-300 rounded-lg px-3 py-2 focus:ring-2 focus:ring-blue-500 focus:border-blue-500 bg-white"
              >
                <option value="">— Sélectionner dans le staff —</option>
                {staffList.filter((s) => s.email).map((s) => (
                  <option key={s.id} value={s.id}>
                    {s.firstName} {s.lastName}
                    {s.position ? ` (${s.position})` : ''}
                    {s.email ? ` — ${s.email}` : ''}
                  </option>
                ))}
              </select>
              {staffList.filter((s) => s.email).length === 0 && (
                <p className="text-[10px] text-amber-600 mt-1 flex items-center gap-1">
                  <AlertCircle className="w-3 h-3" />
                  Aucun staff éligible (email requis). Embauchez d'abord du personnel avec un email valide.
                </p>
              )}
              {form.staffId && (
                <p className="text-[10px] text-emerald-600 mt-1 flex items-center gap-1">
                  <CheckCircle2 className="w-3 h-3" />
                  Staff sélectionné — ses coordonnées seront utilisées pour l'envoi des identifiants.
                </p>
              )}
            </div>

            {/* functionLabel + langue (si bilingue) */}
            <div className={cn('grid gap-3', isBilingual ? 'md:grid-cols-3' : 'md:grid-cols-1')}>
              <div className={isBilingual ? 'md:col-span-2' : ''}>
                <label className="block text-xs font-bold text-slate-500 uppercase mb-2">
                  Fonction (libellé personnalisé)
                </label>
                <input
                  type="text"
                  value={form.functionLabel}
                  onChange={(e) => setForm((prev) => ({ ...prev, functionLabel: e.target.value }))}
                  placeholder="Laisser vide pour utiliser le libellé par défaut"
                  className="w-full text-sm border border-slate-300 rounded-lg px-3 py-2 focus:ring-2 focus:ring-blue-500 focus:border-blue-500"
                />
              </div>
              {isBilingual && (
                <div>
                  <label className="block text-xs font-bold text-slate-500 uppercase mb-2 flex items-center gap-1">
                    <Globe className="w-3.5 h-3.5" /> Piste linguistique
                  </label>
                  <select
                    value={form.language}
                    onChange={(e) => setForm((prev) => ({ ...prev, language: e.target.value as any }))}
                    className="w-full text-sm border border-slate-300 rounded-lg px-3 py-2 focus:ring-2 focus:ring-blue-500 focus:border-blue-500 bg-white"
                  >
                    <option value="NONE">Les deux pistes (bi-piste)</option>
                    <option value="FR">Francophone (FR)</option>
                    <option value="EN">Anglophone (EN)</option>
                  </select>
                  <p className="text-[10px] text-slate-400 mt-1 leading-snug">
                    Verrouille le périmètre du poste : un titulaire piste FR ne voit que les
                    données francophones (UI en français), piste EN que l'anglophone (UI en anglais).
                  </p>
                </div>
              )}
            </div>

            {/* Période */}
            <div className="grid grid-cols-2 gap-3">
              <div>
                <label className="block text-xs font-bold text-slate-500 uppercase mb-2">Date de début</label>
                <input
                  type="date"
                  value={form.startDate}
                  onChange={(e) => setForm((prev) => ({ ...prev, startDate: e.target.value }))}
                  className="w-full text-sm border border-slate-300 rounded-lg px-3 py-2 focus:ring-2 focus:ring-blue-500 focus:border-blue-500"
                />
              </div>
              <div>
                <label className="block text-xs font-bold text-slate-500 uppercase mb-2">Date de fin (optionnel)</label>
                <input
                  type="date"
                  value={form.endDate}
                  onChange={(e) => setForm((prev) => ({ ...prev, endDate: e.target.value }))}
                  className="w-full text-sm border border-slate-300 rounded-lg px-3 py-2 focus:ring-2 focus:ring-blue-500 focus:border-blue-500"
                />
              </div>
            </div>

            {/* Signature */}
            <div className="border-t border-slate-100 pt-5">
              <div className="flex items-center justify-between mb-3">
                <label className="block text-xs font-bold text-slate-500 uppercase flex items-center gap-1">
                  <FileSignature className="w-3.5 h-3.5" /> Signature
                </label>
                <button
                  type="button"
                  onClick={handleGenerateOfficialSignature}
                  disabled={generatingSignature || !form.staffId || !form.adminRole}
                  className="text-[10px] text-blue-600 hover:text-blue-800 hover:bg-blue-50 px-2 py-1 rounded flex items-center gap-1 disabled:opacity-40 disabled:cursor-not-allowed"
                  title="Générer une signature officielle (texte) persistée dans tenant_signatures"
                >
                  {generatingSignature ? (
                    <Loader2 className="w-3 h-3 animate-spin" />
                  ) : (
                    <Stamp className="w-3 h-3" />
                  )}
                  Générer signature officielle
                </button>
              </div>

              <div className="flex items-center gap-2 mb-3">
                <button
                  type="button"
                  onClick={() => setSignatureMode('upload')}
                  className={cn(
                    'flex items-center gap-1 px-3 py-1.5 rounded-lg text-xs font-bold transition-colors',
                    signatureMode === 'upload' ? 'text-white' : 'bg-slate-100 text-slate-600 hover:bg-slate-200',
                  )}
                  style={signatureMode === 'upload' ? { background: PRIMARY } : {}}
                >
                  <Upload className="w-3 h-3" /> Téléverser PNG
                </button>
                <button
                  type="button"
                  onClick={() => setSignatureMode('canvas')}
                  className={cn(
                    'flex items-center gap-1 px-3 py-1.5 rounded-lg text-xs font-bold transition-colors',
                    signatureMode === 'canvas' ? 'text-white' : 'bg-slate-100 text-slate-600 hover:bg-slate-200',
                  )}
                  style={signatureMode === 'canvas' ? { background: PRIMARY } : {}}
                >
                  <Pen className="w-3 h-3" /> Signature électronique
                </button>
              </div>

              {signatureMode === 'upload' && (
                <div className="space-y-2">
                  <input
                    type="file"
                    accept="image/png,image/jpeg"
                    onChange={handleFileUpload}
                    className="text-xs"
                  />
                  {form.signatureUploadedUrl && (
                    <div className="border border-slate-200 rounded-lg p-2 bg-slate-50 flex items-center gap-2">
                      <img src={form.signatureUploadedUrl} alt="Signature uploadée" className="max-h-20" />
                      <button
                        type="button"
                        onClick={() => setForm((prev) => ({ ...prev, signatureUploadedUrl: null }))}
                        className="text-xs text-red-500 hover:text-red-700 flex items-center gap-1"
                      >
                        <Eraser className="w-3 h-3" /> Effacer
                      </button>
                    </div>
                  )}
                </div>
              )}

              {signatureMode === 'canvas' && (
                <div className="space-y-2">
                  {form.signatureDataUrl ? (
                    <div className="space-y-2">
                      <div className="border border-emerald-300 rounded-lg p-2 bg-emerald-50/30 flex items-center gap-2">
                        <img src={form.signatureDataUrl} alt="Signature capturée" className="max-h-24" />
                        <button
                          type="button"
                          onClick={() => setForm((prev) => ({ ...prev, signatureDataUrl: null }))}
                          className="text-xs text-red-500 hover:text-red-700 flex items-center gap-1"
                        >
                          <Eraser className="w-3 h-3" /> Modifier
                        </button>
                      </div>
                      <p className="text-[10px] text-emerald-600 flex items-center gap-1">
                        <CheckCircle2 className="w-3 h-3" /> Signature capturée
                      </p>
                    </div>
                  ) : (
                    <div className="border border-slate-300 rounded-lg p-1 bg-slate-50/50">
                      <SignatureCanvas
                        width={400}
                        height={120}
                        onSignatureChange={(data) =>
                          setForm((prev) => ({ ...prev, signatureDataUrl: data }))
                        }
                      />
                    </div>
                  )}
                </div>
              )}

              {signatureMode === 'none' && (
                <p className="text-[10px] text-gray-400 italic">
                  Optionnel — vous pouvez générer une signature officielle (bouton ci-dessus) ou uploader/dessiner une signature.
                </p>
              )}
            </div>

            {/* Checkbox envoi identifiants */}
            <div
              className={cn(
                'rounded-lg p-4 border flex items-start gap-3',
                form.sendCredentials
                  ? 'bg-blue-50/50 border-blue-200'
                  : 'bg-slate-50 border-slate-200',
              )}
            >
              <input
                type="checkbox"
                id="send-credentials"
                checked={form.sendCredentials}
                onChange={(e) => setForm((prev) => ({ ...prev, sendCredentials: e.target.checked }))}
                className="mt-0.5 w-4 h-4 accent-blue-600"
              />
              <label htmlFor="send-credentials" className="text-xs text-slate-700 cursor-pointer flex-1">
                <strong className="flex items-center gap-1 text-slate-900">
                  <Send className="w-3 h-3" /> Envoyer les identifiants de connexion
                </strong>
                Crée un compte User avec un mot de passe temporaire et envoie un email au titulaire
                (identifiant + mot de passe + lien du portail école). Le titulaire pourra modifier son mot de passe après connexion.
              </label>
            </div>
          </div>

          <DialogFooter className="pt-4 border-t border-slate-100 mt-4">
            <Button
              variant="outline"
              onClick={() => {
                setModalOpen(false);
                setModalUnit(null);
                setForm(EMPTY_FORM);
                setSignatureMode('none');
                setEditingAssignment(null);
              }}
              disabled={saving}
            >
              Annuler
            </Button>
            <Button
              onClick={() => {
                if (editingAssignment) {
                  handleEditAssignment(editingAssignment);
                } else {
                  handleAssign();
                }
              }}
              disabled={saving || !form.adminRole || (!editingAssignment && !form.staffId)}
              style={{ background: PRIMARY, color: 'white' }}
            >
              {saving ? (
                <Loader2 className="w-4 h-4 animate-spin" />
              ) : editingAssignment ? (
                <Edit3 className="w-4 h-4" />
              ) : (
                <UserCheck className="w-4 h-4" />
              )}
              {editingAssignment ? 'Modifier le poste' : 'Affecter le poste'}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      {/* ═══════════════════════════════════════════════════════════════════════
          MODAL : Affecter un poste enseignant
          Permet d'affecter un rôle d'enseignant à n'importe quel staff,
          même s'il a été recruté comme comptable ou secrétaire.
          ═══════════════════════════════════════════════════════════════════ */}
      <Dialog open={teacherAssignModalOpen} onOpenChange={(open) => {
        setTeacherAssignModalOpen(open);
        if (!open) {
          setTeacherAssignForm({ staffId: '', position: '' });
        }
      }}>
        <DialogContent className="sm:max-w-2xl max-h-[calc(100dvh-2rem)] overflow-y-auto">
          <DialogHeader>
            <DialogTitle className="flex items-center gap-2 text-base">
              <GraduationCap className="w-4 h-4" style={{ color: PRIMARY }} />
              Affecter un enseignant
              {selectedUnit && (
                <span
                  className="ml-1 inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[10px] font-bold"
                  style={{
                    background: getUnitColor(selectedUnit).bg,
                    color: getUnitColor(selectedUnit).text,
                  }}
                >
                  {ADMIN_UNIT_LABELS[selectedUnit] || selectedUnit}
                </span>
              )}
            </DialogTitle>
            <DialogDescription>
              Sélectionnez un membre du personnel à affecter à l'équipe enseignante de ce niveau.
              Vous pouvez affecter un enseignant ou un personnel administratif qui enseigne aussi.
            </DialogDescription>
          </DialogHeader>

          <div className="space-y-5 py-3">
            {/* Staff — tous les staff, pas seulement TEACHER */}
            <div>
              <label className="block text-xs font-bold text-slate-500 uppercase mb-2 flex items-center gap-1">
                <UserCheck className="w-3.5 h-3.5" /> Membre du personnel *
              </label>
              <select
                value={teacherAssignForm.staffId}
                onChange={(e) => setTeacherAssignForm((prev) => ({ ...prev, staffId: e.target.value }))}
                className="w-full text-sm border border-slate-300 rounded-lg px-3 py-2.5 focus:ring-2 focus:ring-blue-500 focus:border-blue-500 bg-white"
              >
                <option value="">— Sélectionner dans le staff —</option>
                {staffList.map((s) => (
                  <option key={s.id} value={s.id}>
                    {s.firstName} {s.lastName}
                    {s.position ? ` (${s.position})` : ''}
                    {s.roleType ? ` [${s.roleType}]` : ''}
                  </option>
                ))}
              </select>
              {staffList.length === 0 && (
                <p className="text-[10px] text-amber-600 mt-1 flex items-center gap-1">
                  <AlertCircle className="w-3 h-3" />
                  Aucun staff disponible. Embauchez d'abord du personnel.
                </p>
              )}
            </div>

            {/* Poste enseignant (optionnel) — ⭐ 2026-11-23 : SÉLECTEUR
                alimenté par les matières suggérées du catalogue Pédagogie
                (Matières & programmes, niveau de l'onglet courant) */}
            <div>
              <label className="block text-xs font-bold text-slate-500 uppercase mb-2">
                Poste / Matière enseignée (optionnel)
              </label>
              <TeachingPosteSelect
                key={`assign-${teacherAssignForm.staffId || 'new'}`}
                value={teacherAssignForm.position}
                onChange={(v) => setTeacherAssignForm((prev) => ({ ...prev, position: v }))}
                levelName={
                  adminGroups.find((g) => g.unit === selectedUnit)?.levelCodes?.join(' ')
                  || ADMIN_UNIT_LABELS[selectedUnit || '']
                  || ''
                }
                selectId="teacher-assign-poste"
              />
              <p className="text-[10px] text-slate-400 mt-1">
                Sélecteur complet : les matières suggérées du module Pédagogie → « Matières &amp; programmes »
                y sont listées (Professeur de Français, d'Anglais, de Mathématiques…). « Autre » permet
                une saisie libre. Si le staff a déjà un poste administratif (ex: Comptable), ce champ
                précise sa matière d'enseignement.
              </p>
            </div>

            {/* Info sur l'affectation */}
            <div className="p-3 bg-blue-50/50 border border-blue-100 rounded-xl text-xs text-blue-700 flex gap-2">
              <Info className="w-4 h-4 shrink-0 mt-0.5 text-blue-500" />
              <div>
                <p className="font-bold mb-1">Affectation enseignant</p>
                <p>
                  Le personnel sélectionné sera ajouté à l'équipe enseignante du niveau{' '}
                  <strong>{selectedUnit ? (ADMIN_UNIT_LABELS[selectedUnit] || selectedUnit) : 'sélectionné'}</strong>
                  {isBilingual && ` (piste ${currentTrack === 'FR' ? 'Francophone' : 'Anglophone'})`}.
                  Si son rôle n'était pas « Enseignant », il sera mis à jour pour qu'il apparaisse dans cette équipe.
                </p>
              </div>
            </div>
          </div>

          <DialogFooter className="pt-4 border-t border-slate-100 mt-4">
            <Button
              variant="outline"
              onClick={() => {
                setTeacherAssignModalOpen(false);
                setTeacherAssignForm({ staffId: '', position: '' });
              }}
              disabled={savingTeacherAssign}
            >
              Annuler
            </Button>
            <Button
              onClick={handleTeacherAssign}
              disabled={savingTeacherAssign || !teacherAssignForm.staffId}
              style={{ background: PRIMARY, color: 'white' }}
            >
              {savingTeacherAssign ? (
                <Loader2 className="w-4 h-4 animate-spin" />
              ) : (
                <GraduationCap className="w-4 h-4" />
              )}
              Affecter à l'équipe enseignante
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      {/* ═══════════════════════════════════════════════════════════════════════
          ⭐ MODAL : Modifier une affectation enseignant
          Permet de changer le niveau scolaire, le poste/matière enseignée et
          les langues (si bilingue) — même pattern que l'édition d'une
          affectation administrative (bouton « Modifier » de l'équipe admin).
          ═══════════════════════════════════════════════════════════════════ */}
      <Dialog open={teacherEditModalOpen} onOpenChange={(open) => {
        setTeacherEditModalOpen(open);
        if (!open) {
          setTeacherEditForm({ staffId: '', staffName: '', schoolLevelId: '', position: '', languages: [] });
        }
      }}>
        <DialogContent className="sm:max-w-2xl max-h-[calc(100dvh-2rem)] overflow-y-auto">
          <DialogHeader>
            <DialogTitle className="flex items-center gap-2 text-base">
              <Edit3 className="w-4 h-4" style={{ color: PRIMARY }} />
              Modifier l'affectation — {teacherEditForm.staffName}
            </DialogTitle>
            <DialogDescription>
              Modifiez le niveau scolaire, le poste et les langues enseignées.
              Pour désaffecter complètement l'enseignant de ce niveau, utilisez le bouton « Retirer ».
            </DialogDescription>
          </DialogHeader>

          <div className="space-y-5 py-3">
            {/* Niveau scolaire */}
            <div>
              <label className="block text-xs font-bold text-slate-500 uppercase mb-2 flex items-center gap-1">
                <School className="w-3.5 h-3.5" /> Niveau scolaire *
              </label>
              <select
                value={teacherEditForm.schoolLevelId}
                onChange={(e) => setTeacherEditForm((prev) => ({ ...prev, schoolLevelId: e.target.value }))}
                className="w-full text-sm border border-slate-300 rounded-lg px-3 py-2.5 focus:ring-2 focus:ring-blue-500 focus:border-blue-500 bg-white"
              >
                <option value="">— Sélectionner un niveau —</option>
                {schoolLevels.map((l) => (
                  <option key={l.id} value={l.id}>
                    {l.name || l.code}
                  </option>
                ))}
              </select>
              <p className="text-[10px] text-slate-400 mt-1">
                Changez le niveau pour réaffecter l'enseignant à un autre niveau scolaire.
              </p>
            </div>

            {/* Poste / matière enseignée — ⭐ 2026-11-23 : SÉLECTEUR (suit le
                niveau sélectionné ci-dessus) alimenté par les matières suggérées
                du catalogue Pédagogie → Matières & programmes */}
            <div>
              <label className="block text-xs font-bold text-slate-500 uppercase mb-2">
                Poste / Matière enseignée
              </label>
              <TeachingPosteSelect
                key={`edit-${teacherEditForm.staffId || 'edit'}`}
                value={teacherEditForm.position}
                onChange={(v) => setTeacherEditForm((prev) => ({ ...prev, position: v }))}
                levelName={(() => {
                  const lvl = schoolLevels.find((l) => l.id === teacherEditForm.schoolLevelId);
                  return (lvl as any)?.name || (lvl as any)?.code || '';
                })()}
                selectId="teacher-edit-poste"
              />
              <p className="text-[10px] text-slate-400 mt-1">
                Le sélecteur s'adapte au niveau choisi ci-dessus — au secondaire, chaque matière suggérée
                du catalogue « Matières &amp; programmes » devient un poste (Professeur de Français,
                d'Anglais, de Mathématiques…). Le titre s'affiche ensuite devant le nom de
                l'enseignant dans Pédagogie → Enseignants &amp; Affectations.
              </p>
            </div>

            {/* Langues (si bilingue) */}
            {isBilingual && (
              <div>
                <label className="block text-xs font-bold text-slate-500 uppercase mb-2 flex items-center gap-1">
                  <Globe className="w-3.5 h-3.5" /> Langues enseignées
                </label>
                <div className="flex items-center gap-2">
                  {(['FR', 'EN'] as const).map((lang) => {
                    const isActive = teacherEditForm.languages.includes(lang);
                    return (
                      <button
                        key={lang}
                        type="button"
                        onClick={() => setTeacherEditForm((prev) => ({
                          ...prev,
                          languages: isActive
                            ? prev.languages.filter((l) => l !== lang)
                            : [...prev.languages, lang],
                        }))}
                        className={cn(
                          'px-3 py-1.5 rounded-lg text-xs font-bold transition-all border',
                          isActive
                            ? 'bg-blue-600 text-white border-blue-600 shadow-sm'
                            : 'bg-white text-blue-500 border-blue-200 hover:bg-blue-50'
                        )}
                      >
                        {lang === 'FR' ? 'Français (FR)' : 'Anglais (EN)'}
                      </button>
                    );
                  })}
                </div>
                <p className="text-[10px] text-slate-400 mt-1">
                  Cochez les pistes linguistiques dans lesquelles cet enseignant enseigne.
                </p>
              </div>
            )}

            {/* Info */}
            <div className="p-3 bg-blue-50/50 border border-blue-100 rounded-xl text-xs text-blue-700 flex gap-2">
              <Info className="w-4 h-4 shrink-0 mt-0.5 text-blue-500" />
              <div>
                <p className="font-bold mb-1">Modification immédiate</p>
                <p>
                  Les changements sont enregistrés dès que vous cliquez sur « Enregistrer les modifications ».
                  L'enseignant apparaîtra dans l'équipe enseignante du niveau sélectionné.
                </p>
              </div>
            </div>
          </div>

          <DialogFooter className="pt-4 border-t border-slate-100 mt-4">
            <Button
              variant="outline"
              onClick={() => {
                setTeacherEditModalOpen(false);
                setTeacherEditForm({ staffId: '', staffName: '', schoolLevelId: '', position: '', languages: [] });
              }}
              disabled={savingTeacherEdit}
            >
              Annuler
            </Button>
            <Button
              onClick={handleTeacherEditSave}
              disabled={savingTeacherEdit || !teacherEditForm.schoolLevelId}
              style={{ background: PRIMARY, color: 'white' }}
            >
              {savingTeacherEdit ? (
                <Loader2 className="w-4 h-4 animate-spin" />
              ) : (
                <Edit3 className="w-4 h-4" />
              )}
              Enregistrer les modifications
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      {/* ═══════════════════════════════════════════════════════════════════════
          MODAL : Cachets générés pour un staff
          Affiche les 2 cachets générés (circulaire nominatif + rectangulaire
          nominatif) côte à côte, avec bouton de téléchargement pour chacun.
          ═══════════════════════════════════════════════════════════════════ */}
      <Dialog open={stampModal.open} onOpenChange={(open) => {
        if (!open) {
          setStampModal((prev) => ({ ...prev, open: false }));
        }
      }}>
        <DialogContent className="sm:max-w-3xl max-h-[92vh] overflow-y-auto">
          <DialogHeader>
            <DialogTitle className="flex items-center gap-2 text-base">
              <Stamp className="w-4 h-4 text-red-600" />
              Cachets générés — {stampModal.staffName}
            </DialogTitle>
          </DialogHeader>
          <div className="py-2">
            {stampModal.loading ? (
              <div className="flex flex-col items-center justify-center py-12 gap-3">
                <Loader2 className="w-8 h-8 animate-spin text-red-600" />
                <p className="text-sm text-gray-500">
                  Génération des cachets en cours pour {stampModal.staffName}...
                </p>
              </div>
            ) : (
              <div className="space-y-6">
                {/* Cachet circulaire nominatif */}
                <div>
                  <h4 className="text-xs font-bold text-gray-700 uppercase tracking-wider mb-2 flex items-center gap-2">
                    <span className="inline-block w-1.5 h-1.5 rounded-full bg-red-600" />
                    Cachet circulaire
                  </h4>
                  <p className="text-[11px] text-gray-500 mb-3">
                    Acronyme école + adresse + <strong>{stampModal.holderRole}</strong> au centre
                  </p>
                  <div className="flex items-center justify-center bg-slate-50 rounded-lg p-6 min-h-[280px]">
                    {stampModal.circularUrl && (
                      <img
                        src={stampModal.circularUrl}
                        alt={`Cachet circulaire de ${stampModal.staffName}`}
                        className="max-w-full max-h-72 object-contain"
                      />
                    )}
                  </div>
                </div>

                {/* Cachet rectangulaire nominatif */}
                <div>
                  <h4 className="text-xs font-bold text-gray-700 uppercase tracking-wider mb-2 flex items-center gap-2">
                    <span className="inline-block w-1.5 h-1.5 rounded-full bg-red-600" />
                    Cachet rectangulaire nominatif
                  </h4>
                  <p className="text-[11px] text-gray-500 mb-3">
                    <strong>{stampModal.staffName}</strong> (nom) + <strong>{stampModal.holderRole}</strong> (poste en dessous)
                  </p>
                  <div className="flex items-center justify-center bg-slate-50 rounded-lg p-6 min-h-[180px]">
                    {stampModal.rectangularUrl && (
                      <img
                        src={stampModal.rectangularUrl}
                        alt={`Cachet nominatif de ${stampModal.staffName}`}
                        className="max-w-full max-h-40 object-contain"
                      />
                    )}
                  </div>
                </div>
              </div>
            )}
          </div>
          <DialogFooter>
            <Button
              variant="outline"
              onClick={() => setStampModal((prev) => ({ ...prev, open: false }))}
            >
              Fermer
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      {/* ════════════════════════════════════════════════════════════════════════
          MODAL DE CONFIRMATION PERSONNALISÉ — Supprimer une affectation admin
          (remplace le confirm() générique du navigateur)
          ════════════════════════════════════════════════════════════════════════ */}
      <Dialog open={!!deleteAssignmentConfirm} onOpenChange={(open) => { if (!open) setDeleteAssignmentConfirm(null); }}>
        <DialogContent className="sm:max-w-md">
          <DialogHeader>
            <DialogTitle className="flex items-center gap-2 text-base">
              <Trash2 className="w-5 h-5 text-red-600" />
              Supprimer l'affectation administrative
            </DialogTitle>
            <DialogDescription>
              Confirmez la suppression du poste administratif ci-dessous.
            </DialogDescription>
          </DialogHeader>

          {deleteAssignmentConfirm && (() => {
            const a = deleteAssignmentConfirm;
            const staffName = a.staff ? `${a.staff.firstName} ${a.staff.lastName}`.trim() : 'Membre du personnel';
            // ⭐ LOT 225 — fléchage selon le sexe du titulaire
            const roleLabel = adminRoleLabelFor(String(a.adminRole), a.staff?.gender ?? null);
            const unitLabel = ADMIN_UNIT_LABELS[LEVEL_CODE_TO_UNIT[a.schoolLevelCode] || 'ALL'] || a.schoolLevelCode || 'Tous les niveaux';
            const initials = `${a.staff?.firstName?.[0] ?? ''}${a.staff?.lastName?.[0] ?? ''}`.toUpperCase() || '—';
            const formatDate = (d: string) => {
              try { return new Date(d).toLocaleDateString('fr-FR'); } catch { return d; }
            };
            return (
              <div className="space-y-4">
                {/* Carte du poste concerné */}
                <div className="rounded-xl border border-red-200 bg-red-50/50 p-4 space-y-3">
                  <div className="flex items-center gap-3">
                    <div className="w-10 h-10 rounded-full bg-red-100 text-red-600 flex items-center justify-center text-xs font-bold shrink-0">
                      {initials}
                    </div>
                    <div className="min-w-0">
                      <p className="font-bold text-gray-900 text-sm truncate">{staffName}</p>
                      {a.staff?.email && (
                        <p className="text-xs text-gray-500 truncate">{a.staff.email}</p>
                      )}
                    </div>
                  </div>
                  <div className="grid grid-cols-2 gap-2 text-xs">
                    <div className="bg-white/70 rounded-lg px-2.5 py-1.5">
                      <p className="text-[10px] font-bold text-gray-400 uppercase tracking-wide">Poste</p>
                      <p className="font-semibold text-gray-800">{roleLabel}</p>
                    </div>
                    <div className="bg-white/70 rounded-lg px-2.5 py-1.5">
                      <p className="text-[10px] font-bold text-gray-400 uppercase tracking-wide">Niveau</p>
                      <p className="font-semibold text-gray-800">{unitLabel}</p>
                    </div>
                    <div className="col-span-2 bg-white/70 rounded-lg px-2.5 py-1.5">
                      <p className="text-[10px] font-bold text-gray-400 uppercase tracking-wide">Période</p>
                      <p className="font-semibold text-gray-800">
                        Du {formatDate(a.startDate)}
                        {a.endDate ? ` au ${formatDate(a.endDate)}` : ' — en cours'}
                      </p>
                    </div>
                  </div>
                </div>
                {/* Impact */}
                <div className="flex items-start gap-2.5 rounded-lg bg-gray-50 border border-gray-200 p-3">
                  <AlertCircle className="w-4 h-4 text-gray-400 shrink-0 mt-0.5" />
                  <p className="text-xs text-gray-600 leading-relaxed">
                    Le staff perdra ce poste administratif (rôle, niveau et signature associés).
                    Son compte personnel et son dossier RH ne sont pas supprimés — l'affectation
                    pourra être recréée à tout moment.
                  </p>
                </div>
              </div>
            );
          })()}

          <DialogFooter>
            <Button
              variant="outline"
              onClick={() => setDeleteAssignmentConfirm(null)}
            >
              Annuler
            </Button>
            <Button
              onClick={handleDeleteConfirmed}
              className="bg-red-600 text-white hover:bg-red-700"
            >
              <Trash2 className="w-4 h-4" />
              Supprimer l'affectation
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      {/* ════════════════════════════════════════════════════════════════════════
          MODAL DE CONFIRMATION PERSONNALISÉ — Retirer un enseignant de l'équipe
          (remplace le confirm() générique du navigateur)
          ════════════════════════════════════════════════════════════════════════ */}
      <Dialog open={!!removeTeacherConfirm} onOpenChange={(open) => { if (!open) setRemoveTeacherConfirm(null); }}>
        <DialogContent className="sm:max-w-md">
          <DialogHeader>
            <DialogTitle className="flex items-center gap-2 text-base">
              <UserMinus className="w-5 h-5 text-red-600" />
              Retirer l'enseignant de l'équipe
            </DialogTitle>
            <DialogDescription>
              Confirmez le retrait de l'affectation de niveau ci-dessous.
            </DialogDescription>
          </DialogHeader>

          {removeTeacherConfirm && (() => {
            const { staff, groupLabel } = removeTeacherConfirm;
            const staffName = `${staff.firstName} ${staff.lastName}`.trim();
            const initials = `${staff.firstName?.[0] ?? ''}${staff.lastName?.[0] ?? ''}`.toUpperCase() || '—';
            return (
              <div className="space-y-4">
                {/* Carte de l'enseignant concerné */}
                <div className="rounded-xl border border-red-200 bg-red-50/50 p-4 space-y-3">
                  <div className="flex items-center gap-3">
                    <div className="w-10 h-10 rounded-full bg-emerald-100 text-emerald-700 flex items-center justify-center text-xs font-bold shrink-0">
                      {initials}
                    </div>
                    <div className="min-w-0">
                      <p className="font-bold text-gray-900 text-sm truncate">{staffName}</p>
                      <p className="text-xs text-gray-500 truncate">
                        {staff.position || 'Enseignant'}
                        {staff.employeeNumber ? ` · ${staff.employeeNumber}` : ''}
                      </p>
                    </div>
                  </div>
                  <div className="bg-white/70 rounded-lg px-2.5 py-1.5 text-xs">
                    <p className="text-[10px] font-bold text-gray-400 uppercase tracking-wide">Équipe concernée</p>
                    <p className="font-semibold text-gray-800">Équipe enseignante — {groupLabel}</p>
                  </div>
                </div>
                {/* Impact */}
                <div className="flex items-start gap-2.5 rounded-lg bg-gray-50 border border-gray-200 p-3">
                  <AlertCircle className="w-4 h-4 text-gray-400 shrink-0 mt-0.5" />
                  <p className="text-xs text-gray-600 leading-relaxed">
                    L'enseignant ne sera plus affecté au niveau <strong>{groupLabel}</strong>.
                    Il conservera son compte personnel, son dossier RH et ses qualifications —
                    il pourra être réaffecté à tout moment via le bouton « Affecter ».
                  </p>
                </div>
              </div>
            );
          })()}

          <DialogFooter>
            <Button
              variant="outline"
              onClick={() => setRemoveTeacherConfirm(null)}
            >
              Annuler
            </Button>
            <Button
              onClick={handleRemoveTeacherConfirmed}
              className="bg-red-600 text-white hover:bg-red-700"
            >
              <UserMinus className="w-4 h-4" />
              Retirer de l'équipe
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </div>
  );
}

// ⭐ Stamp Preview Card — affiche un cachet généré (PNG) avec titre + description
// ⭐ stampVersion: un timestamp qui change après chaque génération pour forcer le rechargement de l'image
function StampPreviewCard({ title, subtitle, url, description, stampVersion }: {
  title: string;
  subtitle?: string;
  url: string;
  description?: string;
  stampVersion?: number;
}) {
  const [loaded, setLoaded] = useState(false);
  const [error, setError] = useState(false);

  // ⭐ Reset loaded/error when stampVersion changes (after regeneration)
  useEffect(() => {
    setLoaded(false);
    setError(false);
  }, [stampVersion]);

  // ⭐ Cache-bust: append timestamp to URL to force browser to re-fetch
  const cacheBustUrl = stampVersion ? `${url}&_t=${stampVersion}` : url;

  return (
    <div className="border border-gray-200 rounded-lg p-4 bg-white hover:shadow-sm transition-shadow">
      <div className="mb-2">
        <h4 className="text-xs font-bold text-gray-900 truncate">{title}</h4>
        {subtitle && <p className="text-[10px] text-gray-500 font-medium">{subtitle}</p>}
      </div>
      <div className="flex items-center justify-center bg-slate-50 rounded-lg p-4 min-h-[120px]">
        {!loaded && !error && (
          <div className="flex items-center justify-center">
            <Loader2 className="w-5 h-5 animate-spin text-gray-300" />
          </div>
        )}
        {error ? (
          <div className="text-center">
            <Stamp className="w-8 h-8 text-gray-200 mx-auto mb-1" />
            <p className="text-[10px] text-gray-400">Non généré</p>
          </div>
        ) : (
          <img
            src={cacheBustUrl}
            alt={title}
            className="max-w-full max-h-32 object-contain"
            style={{ display: loaded ? 'block' : 'none' }}
            onLoad={() => setLoaded(true)}
            onError={() => { setError(true); setLoaded(true); }}
          />
        )}
      </div>
      {description && <p className="text-[10px] text-gray-400 mt-2">{description}</p>}
    </div>
  );
}
