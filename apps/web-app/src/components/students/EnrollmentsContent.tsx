'use client';

/**
 * ============================================================================
 * ENROLLMENTS CONTENT — Onglet Inscriptions & Réinscriptions
 * ============================================================================
 *
 * Conforme à MODULE ELEVES.md — Onglet 3
 *
 * Fonctionnalités :
 *   - Stats : inscrits, nouveaux, réinscrits, en attente, non réinscrits
 *   - Arborescence niveau → classe → élèves (avec infos enrichies)
 *   - Nouvelle inscription (formulaire existant)
 *   - Réinscription individuelle (proposition classe suivante)
 *   - Réinscription massive (sélection + lot)
 *   - Validation administrative (valider/rejeter)
 *   - Export CSV
 *   - Génération PDF liste de classe
 *   - Alertes ORION intégrées
 *
 * ============================================================================
 */

import { useState, useEffect, useMemo, useRef } from 'react';
import {
  Plus, Search, ChevronDown, ChevronRight, Users, Loader2,
  FileText, Download, UserCheck, GraduationCap, BookOpen, Baby,
  RotateCcw, CheckCircle, XCircle, Clock, AlertCircle, Upload,
  ShieldAlert, Info, BrainCircuit, ChevronUp, EyeOff, Eye, FileDown, Pencil, FileSpreadsheet,
  DollarSign, UserPlus, RefreshCw, Trash2, X,
} from 'lucide-react';
import { useRouter } from 'next/navigation';
import { FormModal } from '@/components/modules/blueprint';
import { useModuleContext } from '@/hooks/useModuleContext';
import { motion, AnimatePresence } from 'framer-motion';
import DocumentPreviewModal from './DocumentPreviewModal';
import StudentEnrollmentForm from '@/components/students/StudentEnrollmentForm';
import ImportElevesModal from '@/components/students/ImportElevesModal';
import BulkActionModal from '@/components/students/BulkActionModal';
// ⭐ Chaînage dynamique post-inscription : affectation → paiement (sept. 2026)
import PostEnrollmentFlow, { type PostEnrollmentFlowData } from '@/components/students/PostEnrollmentFlow';
import { studentsService } from '@/services/students.service';
import { apiFetch } from '@/lib/api/client';
import { financeService } from '@/services/finance.service';
import { toast } from '@/components/ui/toast';
import { cn } from '@/lib/utils';
import { useEnrollments, useAcademicClasses, useAcademicYears, useInvalidateStudentsData } from '@/lib/query/student-queries';
// ⭐ PERF (sept. 2026) : précharge les classes PHYSIQUES dans le cache partagé
//    React Query dès l'ouverture de l'onglet Inscriptions — le modal
//    d'affectation du flux post-inscription (PostEnrollmentFlow) consomme ce
//    même cache → affichage instantané au lieu d'un re-téléchargement de
//    /api/all-classes (30 s perçues en réseau dégradé).
import { useAllClasses } from '@/lib/query/use-all-classes';
// ⭐ FIX 2026-09-07 « vérification multi-rôles » : les actions d'écriture du
//    module Inscriptions (preRegister/admit/import/réinscription) sont
//    réservées aux rôles d'administration (MANAGEMENT_ROLES backend) — un
//    enseignant qui finalisait le wizard recevait un 403 « accès refusé ».
//    → masquage des boutons + bannière explicite côté enseignant.
import { useAppSessionOptional } from '@/contexts/AppSessionContext';

interface Enrollment {
  id: string;
  student: {
    id: string;
    firstName: string;
    lastName: string;
    matricule?: string | null;
    studentCode?: string;
    status?: string;
    isActive?: boolean;
    dateOfBirth?: string | null;
    gender?: string | null;
    nationality?: string | null;
    placeOfBirth?: string | null;
    address?: string | null;
    photoUrl?: string | null;
    npi?: string | null;
    schoolLevelId?: string;
    studentGuardians?: Array<{
      isPrimary?: boolean;
      guardian: {
        id: string;
        firstName?: string;
        lastName?: string;
        phone?: string;
        email?: string;
        relationship?: string;
      };
    }>;
  };
  class?: { id: string; name: string; schoolLevelId?: string };
  // ⭐ Classe officielle (AcademicClass) — utilisée pour le groupement dans l'onglet Inscriptions.
  // L'inscription est rattachée à la classe officielle (admission) ; l'affectation à une section
  // physique (classId) est une étape ultérieure.
  academicClass?: {
    id: string;
    name: string;
    code?: string;
    level?: { id: string; name: string };
  };
  enrollmentType: string;
  enrollmentDate: string;
  status: string;
}

interface ClassInfo {
  id: string;
  name: string;
  schoolLevelId?: string;
  schoolLevel?: { id: string; name: string; code?: string };
  // ⭐ Champs pour AcademicClass (classes officielles) — niveau pédagogique (AcademicLevel)
  // mappé vers un SchoolLevel pour l'affichage dans l'arborescence.
  levelId?: string;
  level?: { id: string; name: string; code?: string };
  code?: string;
}

interface AcademicYear {
  id: string;
  name: string;
}

// ─── Helpers ──────────────────────────────────────────────────────────────

const STATUS_META: Record<string, { label: string; color: string }> = {
  ACTIVE: { label: 'Inscrit', color: 'bg-emerald-50 text-emerald-700 border-emerald-200' },
  VALIDATED: { label: 'Validé', color: 'bg-emerald-50 text-emerald-700 border-emerald-200' },
  ADMITTED: { label: 'Admis', color: 'bg-amber-50 text-amber-700 border-amber-200' },
  PRE_REGISTERED: { label: 'Pré-inscrit', color: 'bg-blue-50 text-blue-700 border-blue-200' },
  RE_ENROLLED: { label: 'Réinscrit', color: 'bg-indigo-50 text-indigo-700 border-indigo-200' },
  PENDING: { label: 'En attente', color: 'bg-orange-50 text-orange-700 border-orange-200' },
  TRANSFERRED: { label: 'Transféré', color: 'bg-slate-50 text-slate-600 border-slate-200' },
  // ⭐ FIX 2026-11-18 : « Retiré » → « Abandon » (l'onglet abandon est réservé à
  //    ces élèves ; l'onglet Inscriptions ne les affiche plus — cf. isEnrollmentInProgress)
  WITHDRAWN: { label: 'Abandon', color: 'bg-rose-50 text-rose-700 border-rose-200' },
};

// ⭐ FIX 2026-11-18 « les élèves retirés ne doivent plus figurer dans l'onglet
//    Inscriptions » (retour promoteur) : l'onglet « Sorties & Abandons » est
//    réservé aux élèves retirés pour abandon. Miroir front des constantes
//    OFFICIAL_LIST_* du backend (cf. StudentClassListsContent) : on exclut les
//    inscriptions dont le statut est une sortie (WITHDRAWN, TRANSFERRED,
//    EXCLUDED, ARCHIVED, COMPLETED) ET la garde anti-dé-synchronisation
//    Student.status — archiveStudent() ne touche PAS l'inscription : un élève
//    ARCHIVED peut garder une inscription ACTIVE → il doit quand même
//    disparaître de l'arbre Inscriptions.
//    Les PENDING / PRE_REGISTERED restent : ce sont des dossiers en cours
//    d'inscription (pipeline de l'onglet).
const EXIT_ENROLLMENT_STATUSES = ['WITHDRAWN', 'TRANSFERRED', 'EXCLUDED', 'ARCHIVED', 'COMPLETED'];
const EXIT_STUDENT_STATUSES = ['WITHDRAWN', 'TRANSFERRED', 'EXCLUDED', 'ARCHIVED'];
const isEnrollmentInProgress = (e: Enrollment): boolean =>
  !EXIT_ENROLLMENT_STATUSES.includes(e.status) &&
  !EXIT_STUDENT_STATUSES.includes((e.student as any).status || '');

const TYPE_META: Record<string, { label: string; color: string }> = {
  NEW: { label: 'Nouveau', color: 'bg-blue-50 text-blue-700' },
  REPEAT: { label: 'Réinscription', color: 'bg-indigo-50 text-indigo-700' },
  PROMOTION: { label: 'Promu', color: 'bg-violet-50 text-violet-700' },
  DIRECT: { label: 'Direct', color: 'bg-emerald-50 text-emerald-700' },
  REINTEGRATION: { label: 'Réintégré', color: 'bg-amber-50 text-amber-700' },
};

const getLevelIcon = (name: string) => {
  const n = name.toUpperCase();
  if (n.includes('MATERNELLE')) return <Baby className="w-5 h-5 text-pink-600" />;
  if (n.includes('PRIMAIRE')) return <BookOpen className="w-5 h-5 text-blue-600" />;
  if (n.includes('SECONDAIRE')) return <GraduationCap className="w-5 h-5 text-purple-600" />;
  return <BookOpen className="w-5 h-5 text-slate-600" />;
};

const getLevelBgColor = (name: string) => {
  const n = name.toUpperCase();
  if (n.includes('MATERNELLE')) return 'bg-pink-50';
  if (n.includes('PRIMAIRE')) return 'bg-blue-50';
  if (n.includes('SECONDAIRE')) return 'bg-purple-50';
  return 'bg-slate-50';
};

// Badge couleur pour le count d'élèves (respecte la palette du niveau)
const getLevelBadgeColor = (name: string) => {
  const n = name.toUpperCase();
  if (n.includes('MATERNELLE')) return 'bg-pink-50 text-pink-700';
  if (n.includes('PRIMAIRE')) return 'bg-blue-50 text-blue-700';
  if (n.includes('SECONDAIRE')) return 'bg-purple-50 text-purple-700';
  return 'bg-slate-50 text-slate-700';
};

// Couleur de survol pour les lignes de classe (respecte la palette du niveau)
const getLevelHoverColor = (name: string) => {
  const n = name.toUpperCase();
  if (n.includes('MATERNELLE')) return 'hover:bg-pink-50/30';
  if (n.includes('PRIMAIRE')) return 'hover:bg-blue-50/30';
  if (n.includes('SECONDAIRE')) return 'hover:bg-purple-50/30';
  return 'hover:bg-slate-50';
};

// Couleur du bouton PDF selon le niveau
const getLevelButtonHover = (name: string) => {
  const n = name.toUpperCase();
  if (n.includes('MATERNELLE')) return 'hover:bg-pink-100 hover:text-pink-600';
  if (n.includes('PRIMAIRE')) return 'hover:bg-blue-100 hover:text-blue-600';
  if (n.includes('SECONDAIRE')) return 'hover:bg-purple-100 hover:text-purple-600';
  return 'hover:bg-slate-100 hover:text-slate-600';
};

// Couleur du bouton "Généré" (vert) selon le niveau
const getLevelGeneratedColor = (name: string) => {
  const n = name.toUpperCase();
  if (n.includes('MATERNELLE')) return 'text-pink-500';
  if (n.includes('PRIMAIRE')) return 'text-emerald-500';
  if (n.includes('SECONDAIRE')) return 'text-purple-500';
  return 'text-emerald-500';
};

const getLevelDisplayName = (name: string) => {
  const n = name.toUpperCase();
  if (n.includes('MATERNELLE')) return 'Niveau Maternelle';
  if (n.includes('PRIMAIRE')) return 'Niveau Primaire';
  if (n.includes('SECONDAIRE')) return 'Niveau Secondaire';
  return `Niveau ${name}`;
};

// ─── Composant principal ──────────────────────────────────────────────────

export default function EnrollmentsContent() {
  const { academicYear, schoolLevel, tenantId } = useModuleContext();
  const router = useRouter();
  // ⭐ FIX 2026-09-07 : rôle courant — les enseignants n'inscrivent pas.
  const session = useAppSessionOptional();
  const currentUserRole = (session?.user?.role || '').toUpperCase();
  const isTeacherOnly =
    currentUserRole === 'ENSEIGNANT' ||
    currentUserRole === 'TEACHER' ||
    currentUserRole === 'TEACHER_RESP';
  const canWriteEnrollments = !isTeacherOnly;

  // ⭐ React Query — cache partagé entre onglets, pas de re-fetch au remontage
  const enrollmentsQuery = useEnrollments(academicYear?.id);
  const classesQuery = useAcademicClasses(academicYear?.id);
  const yearsQuery = useAcademicYears();
  // ⭐ Précharge les classes physiques (cache partagé avec PostEnrollmentFlow).
  //    Le hook est volontairement non utilisé au rendu : son seul rôle est de
  //    maintenir le cache chaud pendant que la secrétaire travaille dans
  //    l'onglet (wizard d'inscription = plusieurs minutes d'avance).
  useAllClasses({ academicYearId: academicYear?.id });

  const [enrollments, setEnrollments] = useState<Enrollment[]>([]);
  const [classes, setClasses] = useState<ClassInfo[]>([]);
  const [academicYears, setAcademicYears] = useState<AcademicYear[]>([]);
  const [isLoading, setIsLoading] = useState(true);
  const [isCreateModalOpen, setIsCreateModalOpen] = useState(false);
  const [isImportModalOpen, setIsImportModalOpen] = useState(false);
  const [editEnrollment, setEditEnrollment] = useState<Enrollment | null>(null);
  const [searchQuery, setSearchQuery] = useState('');
  const [expandedLevels, setExpandedLevels] = useState<Set<string>>(new Set());
  const [expandedClasses, setExpandedClasses] = useState<Set<string>>(new Set());

  // Modals
  const [reEnrollStudent, setReEnrollStudent] = useState<Enrollment | null>(null);
  const [bulkReEnrollOpen, setBulkReEnrollOpen] = useState(false);
  const [selectedForBulk, setSelectedForBulk] = useState<Set<string>>(new Set());
  const [bulkTargetYear, setBulkTargetYear] = useState<string>('');
  const [isProcessingBulk, setIsProcessingBulk] = useState(false);

  // ⭐ Modal personnalisé de suppression définitive d'un élève (fix 2026-09-14 —
  //    remplace les confirm()/prompt() génériques du navigateur)
  const [deleteTarget, setDeleteTarget] = useState<Enrollment | null>(null);
  const [deleteConfirmText, setDeleteConfirmText] = useState('');
  const [deleteError, setDeleteError] = useState<string | null>(null);
  const [isDeletingStudent, setIsDeletingStudent] = useState(false);

  // ⭐ Modals personnalisés pour actions multiples (remplacent confirm()/prompt())
  const [bulkModal, setBulkModal] = useState<{
    type: 'confirm' | 'danger' | 'warning';
    title: string;
    message: string;
    confirmText?: string;
    confirmLabel: string;
    action: 'old' | 'new' | 'delete';
  } | null>(null);
  // Tracking de la génération PDF par classe (pour afficher un spinner par bouton)
  const [pdfGeneratingClassId, setPdfGeneratingClassId] = useState<string | null>(null);
  // Classes qui ont déjà un PDF généré en DB (pour afficher le check ✅)
  const [pdfExistsClasses, setPdfExistsClasses] = useState<Set<string>>(new Set());
  // PDF liste de classe en cours de visualisation (blob URL + fileName)
  const [previewClassPdf, setPreviewClassPdf] = useState<{ filePath: string; fileName: string; mimeType: string } | null>(null);

  // ⭐ FLUX POST-INSCRIPTION (sept. 2026) : après la création d'une inscription,
  // chaînage automatique Modal Affectation (skippable) → Modal Paiement
  // préréglé sur l'élève — plus besoin de naviguer entre les onglets/modules.
  const [postFlow, setPostFlow] = useState<PostEnrollmentFlowData | null>(null);
  // ⭐ 2026-11-17 — ANTI-DOUBLON : conflit détecté par le serveur pendant une
  // inscription (409 DUPLICATE_STUDENT) — modal de vérification homonymes.
  const [duplicateConflict, setDuplicateConflict] = useState<{
    strong: boolean;
    message: string;
    duplicates: any[];
    data: any; // payload du wizard (pour la re-soumission confirmée)
  } | null>(null);
  const [duplicateRetryInProgress, setDuplicateRetryInProgress] = useState(false);

  // ─── ⭐ 2026-11-17 — ANTI-DOUBLON : orchestration d'inscription extraite ───
  // Réutilisable pour la soumission initiale ET pour la re-soumission après
  // confirmation explicite d'un homonyme (allowDuplicate=true).
  const runInscriptionSubmission = async (data: any, allowDuplicate: boolean): Promise<boolean> => {
    try {
    // ⭐ FIX 2026-09-07 « accès refusé à la finalisation » :
    //   Le fallback historique `schoolLevel!.id` pouvait valoir 'ALL'
    //   (option virtuelle « Tous les niveaux » auto-sélectionnée) ou
    //   un UUID education_levels (mauvaise table) → AccessScopeGuard
    //   rejetait preRegister/admit avec 403 « Accès refusé » pour les
    //   comptes à périmètre restreint (secrétaires…).
    //   → On utilise : 1) le niveau choisi dans le wizard (vrai UUID
    //     school_levels), 2) le schoolLevelId du contexte, 3) l'id du
    //     contexte SEULEMENT s'il n'est pas la sentinelle 'ALL'.
    const fallbackLevelId =
      schoolLevel?.schoolLevelId ||
      (schoolLevel?.id && schoolLevel.id !== 'ALL' ? schoolLevel.id : undefined);
    const effectiveSchoolLevelId = data.schoolLevelId || fallbackLevelId;
    if (!effectiveSchoolLevelId) {
      // Message explicite plutôt qu'un 403 opaque côté backend
      throw new Error(
        "Le niveau scolaire est manquant. Sélectionnez un niveau (et une classe) à l'étape « Classe » avant de finaliser l'inscription.",
      );
    }

    // 1. Pré-inscrire l'élève — ne PAS envoyer photoUrl dans le payload
    //    (sera uploadée via uploadPhoto séparément pour persister dans student_photos).
    //    Le backend preRegister persiste déjà npi, photoUrl, placeOfBirth, etc.
    // ⭐ FIX: data.classId est en réalité l'UUID d'un AcademicClass (CP, CE1, 6ème…)
    //    récupéré depuis /api/academic-classes. Il faut l'envoyer comme
    //    `academicClassId` (pas `classId`) sinon le backend lève une erreur
    //    P2003 FK violation car l'UUID n'existe pas dans la table `classes`
    //    (classes physiques) → HTTP 400 "Référence invalide".
    const student = await studentsService.preRegister({
      academicYearId: academicYear!.id,
      schoolLevelId: effectiveSchoolLevelId,
      firstName: data.student.firstName,
      lastName: data.student.lastName,
      // Convertir la date string (YYYY-MM-DD) en ISO pour Prisma
      dateOfBirth: data.student.dateOfBirth ? new Date(data.student.dateOfBirth).toISOString() : undefined,
      gender: data.student.gender || undefined,
      nationality: data.student.nationality || undefined,
      placeOfBirth: data.student.placeOfBirth || undefined,
      npi: data.student.npi || undefined,
      // ⭐ data.classId = UUID d'AcademicClass → envoyé comme academicClassId
      academicClassId: data.classId || undefined,
      // ⭐ enrollmentType : 'NEW' (frais INSCRIPTION) ou 'REPEAT' (frais RÉINSCRIPTION)
      enrollmentType: data.enrollmentType,
      // ⭐ 2026-12-29 — SANTÉ & SPORT (étape « Santé & Sport » du wizard) :
      //    aptitude sportive EPS (APTE/INAPTE) + données médicales transmises
      //    tels quels au backend (POST /students/pre-register) — tout
      //    optionnel, aucune valeur ne doit être perdue entre le wizard,
      //    ce handler et l'API.
      ...(data.sportAptitude !== undefined ? { sportAptitude: data.sportAptitude } : {}),
      ...(data.sportAptitudeComment !== undefined ? { sportAptitudeComment: data.sportAptitudeComment } : {}),
      ...(data.medical ? { medical: data.medical } : {}),
      // ⭐ 2026-11-17 — ANTI-DOUBLON : true UNIQUEMENT après confirmation
      //    explicite de l'opérateur sur la liste d'homonymes (modal de
      //    conflit) — le garde-fou serveur reste actif sinon.
      ...(allowDuplicate ? { allowDuplicate: true } : {}),
    });

    // 1b. Upload photo en arrière-plan (ne pas bloquer l'inscription)
    if (data.student.photoUrl && data.student.photoUrl.startsWith('data:')) {
      studentsService.uploadPhoto(student.id, data.student.photoUrl)
        .catch((e: any) => console.warn('uploadPhoto (background):', e?.message));
    }

    // 2. Admettre l'élève (génère matricule + compte financier)
    // ⭐ Ne PAS envoyer classId ici — data.classId est un AcademicClass UUID,
    // pas un Class UUID. Le preRegister a déjà assigné academicClassId.
    // admit n'a pas de paramètre academicClassId, donc on ne fait rien
    // pour la classe ici (l'enrollment a déjà academicClassId du preRegister).
    const admitted = await studentsService.admit({
      studentId: student.id,
      academicYearId: academicYear!.id,
      schoolLevelId: effectiveSchoolLevelId,
    });

    // 3. Ajouter les parents (en parallèle pour la vitesse)
    // ⭐ nov. 2026 (demande promoteur) : le wizard demande à
    //    l'étape Parents s'il faut créer en même temps le compte
    //    du parent avec ses identifiants. Si oui (défaut) : le
    //    backend crée le User parent ET envoie les informations de
    //    connexion au parent par SMS (Termii) + email + Helm Connect
    //    (pattern « modal d'encaissement » du module Finance).
    //    Si non : étape skippée — rattrapable dans l'onglet
    //    Familles → sous-onglet « Création de compte ».
    if (data.guardians?.length) {
      // ⭐ FIX 16/11/2026 (bug 4 — « élève créé sans son parent associé ») :
      //    l'échec d'ajout d'un parent était AVALÉ (catch console.warn)
      //    → l'élève était créé sans parent, sans le moindre message.
      //    Maintenant : 1 retry automatique, puis toast d'erreur
      //    EXPLICITE (nom du parent + raison + rattrapage).
      const submittedGuardians = data.guardians.filter(
        (g: any) => g.firstName?.trim() && g.lastName?.trim(),
      );
      const ignoredCount = data.guardians.length - submittedGuardians.length;
      if (ignoredCount > 0) {
        toast({
          title: 'Parent incomplet ignoré',
          description: `${ignoredCount} parent(s) saisi(s) sans prénom ET nom complets n'ont PAS été enregistrés. Complétez-les dans Élèves → Familles → Responsables.`,
          variant: 'destructive',
        });
      }
      const addOneWithRetry = async (g: any) => {
        const payload = {
          guardians: [{
            firstName: g.firstName, lastName: g.lastName,
            relationship: g.relationship || 'GUARDIAN',
            phone: g.phone || undefined, email: g.email || undefined,
            address: g.address || undefined,
            isPrimary: g.isPrimary ?? false,
          }],
          // ⭐ nov. 2026 — compte parent à l'inscription :
          // createAccount=false si l'utilisateur a décoché la case ;
          // sendCredentials=true si créés (identifiants envoyés).
          createAccount: data.createParentAccounts !== false,
          sendCredentials: data.createParentAccounts !== false,
        };
        try {
          return await studentsService.addGuardians(student.id, payload);
        } catch (e1: any) {
          // 1 retry après un court délai (réseau/API ponctuel)
          await new Promise((r) => setTimeout(r, 1500));
          try {
            return await studentsService.addGuardians(student.id, payload);
          } catch (e2: any) {
            return {
              __failed: true,
              name: `${g.firstName} ${g.lastName}`.trim(),
              message: e2?.message || e1?.message || 'erreur inconnue',
            };
          }
        }
      };
      const guardianResults = await Promise.all(
        submittedGuardians.map((g: any) => addOneWithRetry(g)),
      );

      // ⭐ Retour explicite « identifiants envoyés » (le backend
      //    renvoie parentAccount + rapport par canal sur chaque
      //    guardian créé — ⭐ déc. 2026 : canaux WhatsApp Business (API
      //    Cloud) + email de l'école ; SMS déprécié/grisé).
      if (data.createParentAccounts !== false) {
        // ⭐ FIX 16/11/2026 (bug 4) : ne pas compter les échecs comme
        // des créations ; alerter explicitement sur les échecs restants.
        const failures: any[] = [guardianResults].flat().filter((r: any) => r?.__failed);
        if (failures.length > 0) {
          toast({
            title: `Élève créé, mais ${failures.length} parent(s) NON enregistré(s)`,
            description: failures.map((f: any) => `${f.name} : ${f.message}`).join(' · ') + ' — Ajoutez-le manuellement dans Élèves & Scolarité → Familles → Responsables.',
            variant: 'destructive',
          });
        }
        const createdCount = [guardianResults].flat().filter((r: any) => r && !r?.__failed).length;
        if (createdCount > 0) {
          // Agréger les canaux réellement envoyés (sent) sur tous les parents
          const channelLabel = (ch: string) =>
            ch === 'helm_connect'
              ? 'Helm Connect'
              : ch === 'sms'
                ? 'SMS'
                : ch === 'whatsapp'
                  ? 'WhatsApp'
                  : ch === 'email'
                    ? 'email'
                    : ch;
          const sentSet = new Set<string>();
          const skippedWhatsapp = [guardianResults].flat().some(
            (r: any) => r?.parentAccount?.notification?.whatsapp?.status === 'skipped',
          );
          for (const r of [guardianResults].flat()) {
            const notif = (r as any)?.parentAccount?.notification ?? {};
            for (const [ch, rep] of Object.entries(notif)) {
              if (ch !== 'error' && (rep as any)?.status === 'sent') sentSet.add(ch);
            }
          }
          const sentList = [...sentSet].map(channelLabel);
          toast({
            title: 'Comptes parents créés',
            description: sentList.length > 0
              ? `Identifiants de connexion envoyés aux ${createdCount} parent(s) par ${sentList.join(', ')}${skippedWhatsapp ? ' (WhatsApp indisponible pour un parent sans téléphone — complétez sa fiche dans Familles → Responsables)' : ''}.`
              : `Comptes créés — identifiants envoyables depuis Familles → Création de compte.`,
            variant: 'success',
          });
        }
      }
    }

    toast({
      title: 'Inscription effectuée',
      description: `${data.student.firstName} ${data.student.lastName} a été admis(e)${admitted?.matricule ? ` (matricule: ${admitted.matricule})` : ''}.`,
      variant: 'success',
    });
    setIsCreateModalOpen(false);
    loadData();

    // ⭐ CHAÎNAGE DYNAMIQUE POST-INSCRIPTION (sept. 2026) :
    // ouvre automatiquement le modal d'affectation vers une classe
    // physique (skippable), puis le modal de paiement préréglé sur
    // l'élève — la secrétaire n'a plus à naviguer entre onglets et
    // modules pour finaliser l'accueil d'un nouvel élève.
    // NB : l'auto-affectation éventuelle de preRegister (section
    // physique unique) est pré-sélectionnée dans le modal.
    const preassigned = (admitted?.studentEnrollments ?? []).find(
      (e: any) => e.academicYearId === academicYear!.id && e.classId,
    );
    setPostFlow({
      studentId: student.id,
      firstName: data.student.firstName,
      lastName: data.student.lastName,
      matricule: admitted?.matricule ?? undefined,
      schoolLevelId: effectiveSchoolLevelId,
      academicClassId: data.classId || undefined,
      academicClassName: data.classId
        ? classes.find((c) => c.id === data.classId)?.name
        : undefined,
      preassignedPhysicalClassId: preassigned?.classId ?? null,
      preassignedPhysicalClassName: preassigned?.class?.name ?? null,
    });
    return admitted;
  } catch (e: any) {
    // ⭐ 2026-11-17 — ANTI-DOUBLON : interception du refus serveur (409
    //    DUPLICATE_STUDENT) → modal de conflit au lieu d'un toast sec.
    const status = e?.status ?? e?.response?.status;
    const body: any = e?.response?.data ?? {};
    if (status === 409 && body?.error === 'DUPLICATE_STUDENT') {
      setDuplicateConflict({
        strong: !!body.strong,
        message: body.message || 'Un élève correspondant existe déjà en base.',
        duplicates: body.duplicates || [],
        data,
      });
      // pas de re-throw : le wizard reste ouvert, le modal de conflit prend
      // la main (continuer quand même = re-soumission allowDuplicate).
      return false;
    }
    console.error('Erreur inscription:', e);
    toast({
      title: "Erreur lors de l'inscription",
      description: e?.message || 'Une erreur est survenue.',
      variant: 'error',
    });
    throw e;
  }
  return true;
  }

  // ⭐ Export Excel par classe (bouton à côté du PDF)
  const [excelGeneratingClassId, setExcelGeneratingClassId] = useState<string | null>(null);
  // ⭐ Export PDF de toutes les classes d'un niveau
  const [allPdfGeneratingLevelId, setAllPdfGeneratingLevelId] = useState<string | null>(null);
  // ⭐ Exports globaux (toutes classes confondues)
  const [isGlobalExcelExporting, setIsGlobalExcelExporting] = useState(false);
  const [isGlobalPdfExporting, setIsGlobalPdfExporting] = useState(false);

  // ─── ORION mini-panel ──────────────────────────────────────────────
  // Alertes ciblées sur les inscriptions : élèves sans matricule, cartes manquantes,
  // doublons potentiels. Priorité plus faible que l'onglet Analytics (alertes globales),
  // mais utile pour détecter les anomalies au moment de l'inscription.
  const [orionAlerts, setOrionAlerts] = useState<any[]>([]);
  const [orionKpis, setOrionKpis] = useState<any>(null);
  const [orionCollapsed, setOrionCollapsed] = useState(false);
  const [orionLoading, setOrionLoading] = useState(false);

  // ─── Synchronisation React Query → state local ─────────────────────────
  // ⭐ Au lieu de faire 5 fetch() à chaque montage, on utilise les données
  //    mises en cache par React Query. Le premier chargement fait les fetch,
  //    les montages suivants (changement d'onglet) servent le cache instantanément.
  useEffect(() => {
    // Classes officielles
    const academicClasses: ClassInfo[] = (classesQuery.data || [])
      .filter((ac: any) => ac && ac.id && ac.name)
      .map((ac: any) => ({
        id: ac.id,
        name: ac.name,
        schoolLevelId: ac.level?.id || ac.schoolLevelId || 'unknown',
        schoolLevel: ac.level ? { id: ac.level.id, name: ac.level.name, code: ac.level.code } : undefined,
        level: ac.level ? { id: ac.level.id, name: ac.level.name } : undefined,
      }));
    setClasses(academicClasses);

    // Enrollments
    setEnrollments(enrollmentsQuery.data || []);

    // Academic years
    setAcademicYears(yearsQuery.data || []);

    // Loading state
    setIsLoading(enrollmentsQuery.isLoading || classesQuery.isLoading);
  }, [enrollmentsQuery.data, classesQuery.data, yearsQuery.data, enrollmentsQuery.isLoading, classesQuery.isLoading]);

  // ⭐ loadData conservé pour les rechargements manuels (après création/modification)
  // ⭐ FIX 2026-09-23 « il faut recharger toute l'app pour voir la modification » :
  //    AVANT : on n'invalide que ['enrollments', yearId] + ['academic-classes', yearId]
  //    → (1) les autres vues du module (liste Élèves, stats…) gardaient leur
  //    cache périmé, (2) le refetch tombait sur une réponse CDN-cachée
  //    (s-maxage=60 côté BFF — corrigé par ailleurs) → l'onglet Inscription
  //    lui-même affichait l'ANCIENNE donnée après la sauvegarde, et seul un F5
  //    complet la faisait apparaître.
  //    MAINTENANT : on invalide TOUTE la famille du module Élèves (helper
  //    partagé useInvalidateStudentsData) et les routes BFF ne sont plus
  //    cachées → la modification est visible immédiatement après le toast ✅.
  const invalidateStudentsData = useInvalidateStudentsData();
  const loadData = async () => {
    invalidateStudentsData();
  };

  // ─── Vérifier quels PDFs existent déjà en DB ─────────────────────────
  // Permet d'afficher un check ✅ sur les classes qui ont déjà un PDF généré
  // ⭐ Mode 'official' car l'onglet Inscriptions travaille sur les classes officielles.
  useEffect(() => {
    if (!academicYear || classes.length === 0) return;
    const checkAll = async () => {
      const results = await Promise.all(
        classes.map(async (cls) => {
          try {
            const res = await studentsService.checkClassListPdfExists(cls.id, academicYear.id, 'official');
            return res.exists ? cls.id : null;
          } catch { return null; }
        }),
      );
      setPdfExistsClasses(new Set(results.filter(Boolean) as string[]));
    };
    checkAll();
  }, [academicYear, classes]);

  // ─── ⭐ FIX 2026-11-18 : inscriptions « en cours » uniquement ───
  // L'onglet Inscriptions ne doit plus afficher les élèves retirés pour
  // abandon (onglet dédié « Sorties & Abandons »), ni les transférés/exclus/
  // archivés. Toutes les vues de l'onglet (arborescence, élèves non affectés,
  // stats) consomment cette liste filtrée.
  const activeEnrollments = useMemo(
    () => enrollments.filter(isEnrollmentInProgress),
    [enrollments],
  );

  // ─── Arborescence niveau → classe officielle → élèves ─────────────────
  // ⭐ L'onglet Inscriptions groupe par classe OFFICIELLE (AcademicClass).
  // Les élèves sont rattachés via StudentEnrollment.academicClassId.
  const treeData = useMemo(() => {
    // ⭐ Détecter si les classes sont des AcademicClass (ont levelId/level) ou Class (ont schoolLevelId/schoolLevel)
    // const isAcademic = classes.some(c => c.levelId || c.level);

    const levelMap = new Map<string, { id: string; name: string }>();
    for (const cls of classes) {
      // ⭐ Préférer level (AcademicClass) à schoolLevel (Class physique)
      const levelId = cls.levelId || cls.schoolLevelId || '';
      if (!levelId) continue;
      if (!levelMap.has(levelId)) {
        const levelName = cls.level?.name || cls.level?.code || cls.schoolLevel?.name || cls.schoolLevel?.code || '';
        if (levelName) levelMap.set(levelId, { id: levelId, name: levelName });
      }
    }
    if (levelMap.size === 0) {
      for (const cls of classes) {
        const levelId = cls.levelId || cls.schoolLevelId || '';
        if (!levelMap.has(levelId)) {
          const clsName = (cls.name || '').toLowerCase();
          let levelName = 'Autre';
          if (clsName.includes('maternelle') || clsName.includes('m1') || clsName.includes('m2')) levelName = 'Maternelle';
          else if (['ci', 'cp', 'ce1', 'ce2', 'cm1', 'cm2'].includes(clsName)) levelName = 'Primaire';
          else if (['6e', '5e', '4e', '3e', '2nde', '1ere', 'terminale'].some(g => clsName.includes(g))) levelName = 'Secondaire';
          levelMap.set(levelId, { id: levelId, name: levelName });
        }
      }
    }

    const classesByLevel = new Map<string, ClassInfo[]>();
    for (const cls of classes) {
      const levelId = cls.levelId || cls.schoolLevelId || '';
      if (!levelId) continue;
      if (!classesByLevel.has(levelId)) classesByLevel.set(levelId, []);
      classesByLevel.get(levelId)!.push(cls);
    }

    // ⭐ Pour les inscriptions : utiliser academicClassId en priorité (classe officielle),
    // avec fallback sur classId (classe physique) pour les inscriptions legacy.
    // ⭐ FIX 2026-11-18 : on ne groupe que les inscriptions EN COURS (les
    // abandons/transferts/archivages sortent de l'onglet Inscriptions).
    const enrollmentsByClass = new Map<string, Enrollment[]>();
    for (const enr of activeEnrollments) {
      const classId = (enr as any).academicClass?.id || (enr as any).academicClassId || enr.class?.id || 'unassigned';
      if (!enrollmentsByClass.has(classId)) enrollmentsByClass.set(classId, []);
      enrollmentsByClass.get(classId)!.push(enr);
    }
    for (const [, list] of enrollmentsByClass) {
      list.sort((a, b) => `${a.student.lastName} ${a.student.firstName}`.localeCompare(
        `${b.student.lastName} ${b.student.firstName}`));
    }

    const levelOrder = (name: string) => {
      const n = name.toUpperCase();
      if (n.includes('MATERNELLE')) return 0;
      if (n.includes('PRIMAIRE')) return 1;
      if (n.includes('SECONDAIRE')) return 2;
      return 3;
    };

    return Array.from(levelMap.values())
      .sort((a, b) => levelOrder(a.name) - levelOrder(b.name))
      .map(level => {
        // Tri pédagogique des classes (CI < CP < CE1 < CE2 < CM1 < CM2 < 6e < ... < Maternelle 1 < Maternelle 2)
        // au lieu du tri alphabétique qui donne CE1, CE2, CI, CM1, CM2, CP
        const classOrder = (name: string): number => {
          const n = (name || '').trim().toUpperCase();
          // Maternelle
          if (n === 'MATERNELLE 1' || n === 'M1' || n === 'MAT1') return 0;
          if (n === 'MATERNELLE 2' || n === 'M2' || n === 'MAT2') return 1;
          // Primaire
          if (n === 'CI') return 10;
          if (n === 'CP') return 11;
          if (n === 'CE1') return 12;
          if (n === 'CE2') return 13;
          if (n === 'CM1') return 14;
          if (n === 'CM2') return 15;
          // Secondaire
          if (n === '6E' || n === '6ÈME' || n === '6EME') return 20;
          if (n === '5E' || n === '5ÈME' || n === '5EME') return 21;
          if (n === '4E' || n === '4ÈME' || n === '4EME') return 22;
          if (n === '3E' || n === '3ÈME' || n === '3EME') return 23;
          if (n === '2NDE') return 24;
          if (n === '1ERE' || n === '1ÈRE') return 25;
          if (n === 'TERMINALE' || n === 'TLE') return 26;
          // Fallback : tri alphabétique pour les classes non standard
          return 100 + name.charCodeAt(0);
        };
        const levelClasses = (classesByLevel.get(level.id) || []).sort((a, b) => classOrder(a.name) - classOrder(b.name));
        // ⭐ Pour le comptage des élèves du niveau : utiliser academicClassId (officiel)
        // avec fallback sur classId (physique) pour les inscriptions legacy.
        const levelEnrollments = activeEnrollments.filter(e => {
          const acid = (e as any).academicClass?.id || (e as any).academicClassId;
          const cls = acid ? classes.find(c => c.id === acid) : classes.find(c => c.id === e.class?.id);
          return (cls?.levelId || cls?.schoolLevelId) === level.id;
        });
        return {
          level,
          classes: levelClasses.map(cls => ({
            classInfo: cls,
            students: enrollmentsByClass.get(cls.id) || [],
          })),
          totalStudents: levelEnrollments.length,
        };
      });
  }, [classes, activeEnrollments]);

  const filteredTree = useMemo(() => {
    if (!searchQuery.trim()) return treeData;
    const q = searchQuery.toLowerCase();
    return treeData.map(node => ({
      ...node,
      classes: node.classes.map(c => ({
        ...c,
        students: c.students.filter(s =>
          `${s.student.lastName} ${s.student.firstName}`.toLowerCase().includes(q) ||
          (s.student.matricule || '').toLowerCase().includes(q)
        ),
      })),
    }));
  }, [treeData, searchQuery]);

  // ─── Élèves orphelins (sans classe officielle OU classe non chargée) ──
  // Ces élèves ont un enrollment mais :
  //   - academicClassId est null ET classId est null (admission convertie sans classe)
  //   - OU academicClassId/classId pointe vers une classe qui n'est pas dans `classes`
  //
  // Sans cette section, ces élèves sont INVISIBLES dans l'arbre (qui ne groupe que par
  // classe chargée), alors qu'ils sont comptés dans les stats → confusion pour l'admin.
  const unassignedEnrollments = useMemo(() => {
    const loadedClassIds = new Set(classes.map(c => c.id));
    const orphans = activeEnrollments.filter(e => {
      const acid = (e as any).academicClass?.id || (e as any).academicClassId;
      const classId = acid || e.class?.id;
      return !classId || !loadedClassIds.has(classId);
    });
    if (!searchQuery.trim()) return orphans;
    const q = searchQuery.toLowerCase();
    return orphans.filter(s =>
      `${s.student.lastName} ${s.student.firstName}`.toLowerCase().includes(q) ||
      (s.student.matricule || '').toLowerCase().includes(q)
    );
  }, [activeEnrollments, classes, searchQuery]);

  // ─── Orphelins groupés par niveau scolaire ──────────────────────────
  // L'élève a un schoolLevelId sur Student (résolu depuis l'admission). On groupe
  // les orphelins par ce niveau pour que l'admin voie immédiatement combien d'élèves
  // de chaque niveau sont en attente d'affectation.
  //
  // ⚠️ Student.schoolLevelId → school_levels (UUID). On n'a pas toujours le nom du
  // niveau côté frontend, donc on fait un best-effort :
  //   1. Si classes chargées contiennent une classe avec ce schoolLevelId → on prend son nom
  //   2. Sinon, on déduit le nom depuis l'UUID en cherchant dans schoolLevels (non disponible
  //      côté frontend) → on affiche "Niveau inconnu" avec l'UUID tronqué
  //   3. Fallback : on regroupe sous "Non spécifié"
  const unassignedByLevel = useMemo(() => {
    // Construire un map schoolLevelId → nom depuis les classes chargées
    const levelNameMap = new Map<string, string>();
    for (const cls of classes) {
      // ⭐ FIX 2026-11-17 (erreur TS pré-existante rendue visible par le fix du
      //    parse ImportElevesModal) : schoolLevelId peut être undefined côté type
      if (cls.schoolLevel?.name && cls.schoolLevelId && !levelNameMap.has(cls.schoolLevelId)) {
        levelNameMap.set(cls.schoolLevelId, cls.schoolLevel.name);
      }
    }

    // Grouper les orphelins
    const groups = new Map<string, { levelId: string; levelName: string; students: Enrollment[] }>();
    for (const enr of unassignedEnrollments) {
      // Student.schoolLevelId — peut être undefined pour les anciens élèves
      const studentLevelId = (enr.student as any).schoolLevelId as string | undefined;
      const levelName = studentLevelId
        ? (levelNameMap.get(studentLevelId) || `Niveau ${studentLevelId.substring(0, 8)}…`)
        : 'Non spécifié';
      const key = studentLevelId || '__unspecified__';
      if (!groups.has(key)) {
        groups.set(key, { levelId: key, levelName, students: [] });
      }
      groups.get(key)!.students.push(enr);
    }

    // Trier par ordre de niveau (Maternelle < Primaire < Secondaire < Autre)
    const levelOrder = (name: string) => {
      const n = name.toUpperCase();
      if (n.includes('MATERNELLE')) return 0;
      if (n.includes('PRIMAIRE')) return 1;
      if (n.includes('SECONDAIRE')) return 2;
      return 3;
    };
    return Array.from(groups.values()).sort((a, b) => levelOrder(a.levelName) - levelOrder(b.levelName));
  }, [unassignedEnrollments, classes]);

  // Auto-expand la section "Élèves non affectés" + le premier sous-groupe de niveau
  // si des orphelins sont détectés au premier chargement — pour que l'admin les voie
  // immédiatement sans clic.
  // ⚠️ Cet effect DOIT être placé après la déclaration de `unassignedByLevel`
  // car le dependency array est évalué pendant le render (TDZ sinon).
  const hasAutoExpandedRef = useRef(false);
  useEffect(() => {
    if (hasAutoExpandedRef.current) return;
    if (!isLoading && unassignedEnrollments.length > 0 && unassignedByLevel.length > 0) {
      hasAutoExpandedRef.current = true;
      setExpandedLevels(prev => {
        const next = new Set(prev);
        next.add('__unassigned__');
        // Auto-expand le premier sous-groupe de niveau (le plus urgent)
        const firstGroup = unassignedByLevel[0];
        if (firstGroup) next.add(`__unassigned__${firstGroup.levelId}`);
        return next;
      });
    }
  }, [isLoading, unassignedEnrollments.length, unassignedByLevel.length]);

  // ─── Stats ──────────────────────────────────────────────────────────
  const stats = useMemo(() => {
    // Inscrits = élèves dont le dossier est complet (matricule généré + classe assignée).
    // Inclut ACTIVE (élève officiellement en classe), VALIDATED (dossier validé),
    // et ADMITTED (élève admis via admission/convertToStudent — a déjà son matricule
    // et sa classe via admit()). Avant, ADMITTED était compté comme "en attente"
    // ce qui était faux : un élève ADMITTED est inscrit, pas en attente.
    // ⭐ FIX 2026-11-18 : compté sur les inscriptions EN COURS uniquement (les
    // abandons sont visibles dans l'onglet dédié « Sorties & Abandons »).
    const active = activeEnrollments.filter(e =>
      ['ACTIVE', 'VALIDATED', 'ADMITTED', 'RE_ENROLLED'].includes(e.status)
    ).length;
    const newCount = activeEnrollments.filter(e => e.enrollmentType === 'NEW').length;
    const reEnrolled = activeEnrollments.filter(e => ['REPEAT', 'PROMOTION'].includes(e.enrollmentType)).length;
    // En attente = élèves PAS encore admis (pré-inscrits sans matricule, ou en
    // attente de validation). ADMITTED est exclu car l'élève est déjà inscrit.
    const pending = activeEnrollments.filter(e =>
      ['PENDING', 'PRE_REGISTERED'].includes(e.status)
    ).length;
    return { active, newCount, reEnrolled, pending, total: activeEnrollments.length };
  }, [activeEnrollments]);

  // ─── Actions ────────────────────────────────────────────────────────
  const toggleLevel = (id: string) => {
    setExpandedLevels(prev => { const n = new Set(prev); n.has(id) ? n.delete(id) : n.add(id); return n; });
  };
  const toggleClass = (id: string) => {
    setExpandedClasses(prev => { const n = new Set(prev); n.has(id) ? n.delete(id) : n.add(id); return n; });
  };

  // Réinscription individuelle
  const handleReEnroll = async (enrollment: Enrollment) => {
    setReEnrollStudent(enrollment);
  };

  const confirmReEnroll = async (classId: string) => {
    if (!reEnrollStudent || !academicYear) return;
    try {
      await studentsService.reEnroll({
        studentId: reEnrollStudent.student.id,
        academicYearId: academicYear.id,
        // ⭐ FIX 2026-11-15 : jamais la sentinelle 'ALL' en body (403 profils restreints)
        schoolLevelId: reEnrollStudent.class?.schoolLevelId
          || (schoolLevel?.id && schoolLevel.id !== 'ALL' ? schoolLevel.id : ''),
        classId,
      });
      toast({ title: '✅ Élève réinscrit', variant: 'success' });
      setReEnrollStudent(null);
      loadData();
    } catch (e: any) {
      toast({ title: 'Erreur', description: e.message, variant: 'error' });
    }
  };

  // Validation administrative
  const handleValidate = async (studentId: string) => {
    try {
      await studentsService.batchUpdateStatus({ studentIds: [studentId], status: 'ACTIVE' });
      toast({ title: '✅ Inscription validée', variant: 'success' });
      loadData();
    } catch (e: any) {
      toast({ title: 'Erreur', description: e.message, variant: 'error' });
    }
  };

  // ⭐ Bascule "Nouvel élève / Ancien élève" — impacte les frais
  // (INSCRIPTION vs REINSCRIPTION) en recalculant le StudentAccount.
  const handleToggleEnrollmentType = async (
    enrollment: Enrollment,
    newType: 'NEW' | 'REPEAT',
  ) => {
    if (!academicYear) return;
    if (enrollment.enrollmentType === newType) return; // pas de changement
    try {
      const result = await studentsService.updateEnrollmentType({
        studentId: enrollment.student.id,
        academicYearId: academicYear.id,
        enrollmentType: newType,
      });
      toast({
        title: newType === 'NEW' ? '✅ Marqué comme nouvel élève' : '✅ Marqué comme ancien élève',
        description: result.accountRecalculated
          ? 'Compte financier recalculé automatiquement'
          : 'Type mis à jour (compte financier non recalculé)',
        variant: 'success',
      });
      loadData();
    } catch (e: any) {
      toast({ title: 'Erreur', description: e.message, variant: 'error' });
    }
  };

  // ⭐ Suppression définitive d'un élève (uniquement si PRE_REGISTERED ou ADMITTED)
  //    → ouvre un MODAL PERSONNALISÉ (confirm()/prompt() natifs remplacés,
  //      fix 2026-09-14). Le modal affiche le contexte complet de l'élève et
  //      exige la saisie de « SUPPRIMER » — le même niveau de sécurité qu'avant.
  const handleDeleteStudent = (enrollment: Enrollment) => {
    setDeleteTarget(enrollment);
    setDeleteConfirmText('');
    setDeleteError(null);
  };

  // Confirmation effective — appelée par le modal personnalisé
  const handleDeleteStudentConfirmed = async () => {
    if (!deleteTarget) return;
    setIsDeletingStudent(true);
    setDeleteError(null);
    try {
      const result = await studentsService.deleteStudent(deleteTarget.student.id);
      toast({
        title: '✅ Élève supprimé',
        description: result.message,
        variant: 'success',
      });
      setDeleteTarget(null);
      loadData();
    } catch (e: any) {
      // L'erreur est affichée DANS le modal — la secrétaire voit précisément
      // pourquoi la suppression a échoué (avant : toast furtif + impression
      // que « l'élève revient » alors que rien n'avait été supprimé).
      setDeleteError(e.message || 'La suppression a échoué. Réessayez.');
    } finally {
      setIsDeletingStudent(false);
    }
  };

  // Export CSV
  const handleExportCSV = async () => {
    if (!academicYear) return;
    try {
      await studentsService.exportEnrollmentsCSV({ academicYearId: academicYear.id });
      toast({ title: '✅ Export CSV généré', variant: 'success' });
    } catch (e: any) {
      toast({ title: 'Erreur', description: e.message, variant: 'error' });
    }
  };

  // Réinscription massive
  const handleBulkReEnroll = async () => {
    if (selectedForBulk.size === 0 || !bulkTargetYear || !academicYear) {
      toast({ title: 'Sélection requise', description: 'Sélectionnez des élèves et une année cible', variant: 'error' });
      return;
    }
    setIsProcessingBulk(true);
    try {
      const studentIds = Array.from(selectedForBulk);
      await studentsService.batchPromote({
        studentIds,
        fromAcademicYearId: academicYear.id,
        toAcademicYearId: bulkTargetYear,
        // ⭐ FIX 2026-11-15 : jamais la sentinelle 'ALL' en body (403 pour les
        // profils restreints — périmètre « Tous les niveaux » réservé aux
        // profils transverses) : niveau réel du sélecteur uniquement.
        schoolLevelId: (schoolLevel?.id && schoolLevel.id !== 'ALL') ? schoolLevel.id : '',
      });
      toast({ title: `✅ ${studentIds.length} élèves réinscrits`, variant: 'success' });
      setBulkReEnrollOpen(false);
      setSelectedForBulk(new Set());
      setBulkTargetYear('');
      loadData();
    } catch (e: any) {
      toast({ title: 'Erreur', description: e.message, variant: 'error' });
    } finally {
      setIsProcessingBulk(false);
    }
  };

  const toggleBulkSelection = (studentId: string) => {
    setSelectedForBulk(prev => { const n = new Set(prev); n.has(studentId) ? n.delete(studentId) : n.add(studentId); return n; });
  };

  /**
   * ⭐ Sélectionne / désélectionne TOUS les élèves visibles dans l'arborescence
   *    (tous niveaux + classes déployés). Utilisé par la case "select all" de la barre d'actions.
   */
  const toggleSelectAllVisible = () => {
    const allVisibleIds: string[] = [];
    // Élèves non affectés (orphelins)
    if (Array.isArray(unassignedEnrollments)) {
      unassignedEnrollments.forEach(enr => {
        if (enr?.student?.id) allVisibleIds.push(enr.student.id);
      });
    }
    // Élèves dans les classes de l'arborescence
    // ⭐ Structure : filteredTree = [{ level, classes: [{ classInfo, students }], totalStudents }]
    //    ( PAS "groups" — c'était le bug : level.groups était undefined → crash .forEach)
    if (Array.isArray(filteredTree)) {
      filteredTree.forEach(levelNode => {
        const classes = levelNode?.classes;
        if (!Array.isArray(classes)) return;
        classes.forEach(cls => {
          const students = cls?.students;
          if (!Array.isArray(students)) return;
          students.forEach(enr => {
            if (enr?.student?.id) allVisibleIds.push(enr.student.id);
          });
        });
      });
    }
    // Si tous sont déjà sélectionnés → désélectionner tout, sinon → sélectionner tous
    const allSelected = allVisibleIds.length > 0 && allVisibleIds.every(id => selectedForBulk.has(id));
    if (allSelected) {
      setSelectedForBulk(new Set());
    } else {
      setSelectedForBulk(new Set(allVisibleIds));
    }
  };

  const clearBulkSelection = () => setSelectedForBulk(new Set());

  /**
   * ⭐ Action multiple : marquer les élèves sélectionnés comme ANCIENS (REPEAT).
   *    Bascule le type d'inscription de NEW → REPEAT, ce qui recalcul le StudentAccount
   *    (frais de réinscription au lieu de frais d'inscription).
   */
  const handleBulkMarkAsOld = async () => {
    if (selectedForBulk.size === 0 || !academicYear) return;
    setIsProcessingBulk(true);
    let success = 0;
    let failed = 0;
    const errors: string[] = [];
    for (const studentId of Array.from(selectedForBulk)) {
      try {
        await studentsService.updateEnrollmentType({
          studentId,
          academicYearId: academicYear.id,
          enrollmentType: 'REPEAT',
        });
        success++;
      } catch (e: any) {
        failed++;
        errors.push(`${studentId.slice(0, 8)}: ${e.message}`);
      }
    }
    toast({
      title: '✅ Action terminée',
      description: `${success} marqué(s) ancien(s) · ${failed} échec(s)`,
      variant: failed > 0 ? 'warning' : 'success',
    });
    clearBulkSelection();
    setBulkModal(null);
    setIsProcessingBulk(false);
    loadData();
  };

  /**
   * ⭐ Action multiple : marquer les élèves sélectionnés comme NOUVEAUX (NEW).
   *    Bascule REPEAT → NEW (frais d'inscription complets).
   */
  const handleBulkMarkAsNew = async () => {
    if (selectedForBulk.size === 0 || !academicYear) return;
    setIsProcessingBulk(true);
    let success = 0;
    let failed = 0;
    for (const studentId of Array.from(selectedForBulk)) {
      try {
        await studentsService.updateEnrollmentType({
          studentId,
          academicYearId: academicYear.id,
          enrollmentType: 'NEW',
        });
        success++;
      } catch (e: any) {
        failed++;
      }
    }
    toast({
      title: '✅ Action terminée',
      description: `${success} marqué(s) nouveau(x) · ${failed} échec(s)`,
      variant: failed > 0 ? 'warning' : 'success',
    });
    clearBulkSelection();
    setBulkModal(null);
    setIsProcessingBulk(false);
    loadData();
  };

  /**
   * ⭐ Action multiple : suppression définitive des élèves sélectionnés.
   *    Double confirmation (modal danger + saisie "SUPPRIMER") pour éviter les accidents.
   *    Ne supprime que les élèves en statut PRE_REGISTERED ou ADMITTED (sans paiements).
   */
  const handleBulkDelete = async () => {
    if (selectedForBulk.size === 0) return;
    setIsProcessingBulk(true);
    let success = 0;
    let failed = 0;
    const failedIds: string[] = [];
    for (const studentId of Array.from(selectedForBulk)) {
      try {
        await studentsService.deleteStudent(studentId);
        success++;
      } catch (e: any) {
        failed++;
        failedIds.push(studentId);
      }
    }
    toast({
      title: '✅ Suppression terminée',
      description: `${success} supprimé(s) · ${failed} échec(s) (peut-être des paiements liés)`,
      variant: failed > 0 ? 'warning' : 'success',
    });
    clearBulkSelection();
    setBulkModal(null);
    setIsProcessingBulk(false);
    loadData();
  };

  // ─── Rendu ──────────────────────────────────────────────────────────
  return (
    <>
      <div className="flex flex-col h-full space-y-4 animate-in fade-in duration-500">
        {/* Stats — 5 cartes */}
        <div className="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-5 gap-3">
          <div className="bg-white p-3 rounded-xl border border-slate-200 shadow-sm flex items-center gap-2.5">
            <div className="p-2 rounded-lg bg-emerald-50"><UserCheck className="w-4 h-4 text-emerald-600" /></div>
            <div><p className="text-[10px] font-medium text-slate-500 uppercase">Inscrits</p><p className="text-base font-bold text-slate-900">{stats.active}</p></div>
          </div>
          <div className="bg-white p-3 rounded-xl border border-slate-200 shadow-sm flex items-center gap-2.5">
            <div className="p-2 rounded-lg bg-blue-50"><Plus className="w-4 h-4 text-blue-600" /></div>
            <div><p className="text-[10px] font-medium text-slate-500 uppercase">Nouveaux</p><p className="text-base font-bold text-slate-900">{stats.newCount}</p></div>
          </div>
          <div className="bg-white p-3 rounded-xl border border-slate-200 shadow-sm flex items-center gap-2.5">
            <div className="p-2 rounded-lg bg-indigo-50"><RotateCcw className="w-4 h-4 text-indigo-600" /></div>
            <div><p className="text-[10px] font-medium text-slate-500 uppercase">Réinscrits</p><p className="text-base font-bold text-slate-900">{stats.reEnrolled}</p></div>
          </div>
          <div className="bg-white p-3 rounded-xl border border-slate-200 shadow-sm flex items-center gap-2.5">
            <div className="p-2 rounded-lg bg-orange-50"><Clock className="w-4 h-4 text-orange-600" /></div>
            <div><p className="text-[10px] font-medium text-slate-500 uppercase">En attente</p><p className="text-base font-bold text-slate-900">{stats.pending}</p></div>
          </div>
          <div className="bg-white p-3 rounded-xl border border-slate-200 shadow-sm flex items-center gap-2.5">
            <div className="p-2 rounded-lg bg-slate-100"><Users className="w-4 h-4 text-slate-600" /></div>
            <div><p className="text-[10px] font-medium text-slate-500 uppercase">Total</p><p className="text-base font-bold text-slate-900">{stats.total}</p></div>
          </div>
        </div>

        {/* ─── ORION mini-panel ───
            Alertes ciblées sur les inscriptions : matricules manquants, cartes non générées,
            incohérences statut/inscription. Cliquable et repliable. L'onglet Analytics a déjà
            les alertes globales — ici on n'affiche que ce qui concerne l'inscription en cours. */}
        {(() => {
          // Filtrer pour ne garder que les alertes "inscription" : MISSING_MATRICULE,
          // MISSING_ID_CARD_FOR_EXAM, IDENTITY_INCONSISTENCY. On exclut les alertes trop
          // globales (UNSYNCHRONIZED_MATRICULE, EXPIRED_ID_CARDS, HIGH_REVOCATION_RATE)
          // qui sont déjà visibles dans l'onglet Analytics.
          const enrollmentCategories = new Set([
            'MISSING_MATRICULE',
            'MISSING_ID_CARD_FOR_EXAM',
            'IDENTITY_INCONSISTENCY',
          ]);
          const enrollmentAlerts = (orionAlerts || []).filter(a => enrollmentCategories.has(a.category));
          const criticalCount = enrollmentAlerts.filter(a => a.severity === 'CRITICAL').length;
          const highCount = enrollmentAlerts.filter(a => a.severity === 'HIGH').length;
          const hasAlerts = enrollmentAlerts.length > 0;
          const matriculeCoverage = orionKpis?.matricule?.coverageRate;
          const idCardCoverage = orionKpis?.idCard?.coverageRate;

          // Si pas d'alertes ET pas de KPIs, on masque complètement le panel
          if (!hasAlerts && matriculeCoverage === undefined && idCardCoverage === undefined && !orionLoading) {
            return null;
          }

          const severityMeta = (sev: string) => {
            if (sev === 'CRITICAL') return { label: 'Critique', color: 'bg-rose-50 text-rose-700 border-rose-200', dot: 'bg-rose-500', icon: AlertCircle };
            if (sev === 'HIGH') return { label: 'Élevée', color: 'bg-amber-50 text-amber-700 border-amber-200', dot: 'bg-amber-500', icon: AlertCircle };
            if (sev === 'MEDIUM') return { label: 'Moyenne', color: 'bg-blue-50 text-blue-700 border-blue-200', dot: 'bg-blue-500', icon: Info };
            return { label: 'Basse', color: 'bg-slate-50 text-slate-600 border-slate-200', dot: 'bg-slate-400', icon: Info };
          };

          return (
            <div className="bg-gradient-to-br from-slate-900 to-slate-800 rounded-xl border border-slate-700 shadow-lg overflow-hidden">
              {/* Header — toujours visible */}
              <button
                onClick={() => setOrionCollapsed(c => !c)}
                className="w-full flex items-center gap-3 px-4 py-3 hover:bg-slate-800/50 transition-colors text-left"
              >
                <div className="p-1.5 rounded-lg bg-blue-500/20 text-blue-300 shrink-0">
                  <BrainCircuit className="w-4 h-4" />
                </div>
                <div className="flex-1 min-w-0">
                  <div className="flex items-center gap-2">
                    <span className="text-[10px] font-bold text-blue-300 uppercase tracking-widest">ORION</span>
                    <span className="text-[10px] text-slate-500">·</span>
                    <span className="text-[10px] font-medium text-slate-400 uppercase">Alertes Inscriptions</span>
                  </div>
                  <p className="text-xs text-slate-300 mt-0.5 truncate">
                    {orionLoading
                      ? 'Analyse des données d\'inscription en cours…'
                      : hasAlerts
                        ? `${enrollmentAlerts.length} alerte(s) · ${criticalCount} critique(s) · ${highCount} élevée(s)`
                        : 'Aucune anomalie critique détectée sur les inscriptions'}
                  </p>
                </div>
                {/* Mini KPIs visibles même replié */}
                {!orionCollapsed && (
                  <div className="hidden sm:flex items-center gap-3 shrink-0">
                    {matriculeCoverage !== undefined && (
                      <div className="text-right">
                        <p className="text-[9px] text-slate-400 uppercase font-bold">Matricules</p>
                        <p className={cn('text-xs font-bold', matriculeCoverage > 75 ? 'text-emerald-400' : matriculeCoverage > 50 ? 'text-amber-400' : 'text-rose-400')}>
                          {Math.round(matriculeCoverage)}%
                        </p>
                      </div>
                    )}
                    {idCardCoverage !== undefined && (
                      <div className="text-right">
                        <p className="text-[9px] text-slate-400 uppercase font-bold">Cartes</p>
                        <p className={cn('text-xs font-bold', idCardCoverage > 75 ? 'text-emerald-400' : idCardCoverage > 50 ? 'text-amber-400' : 'text-rose-400')}>
                          {Math.round(idCardCoverage)}%
                        </p>
                      </div>
                    )}
                  </div>
                )}
                {hasAlerts && !orionCollapsed && (
                  <span className="inline-flex items-center gap-1 px-2 py-0.5 bg-rose-500/20 text-rose-300 rounded-full text-[10px] font-bold shrink-0">
                    <ShieldAlert className="w-3 h-3" />
                    {enrollmentAlerts.length}
                  </span>
                )}
                <ChevronUp className={cn('w-4 h-4 text-slate-400 shrink-0 transition-transform', orionCollapsed && 'rotate-180')} />
              </button>

              {/* Body — alertes détaillées */}
              <AnimatePresence>
                {!orionCollapsed && hasAlerts && (
                  <motion.div
                    initial={{ height: 0, opacity: 0 }}
                    animate={{ height: 'auto', opacity: 1 }}
                    exit={{ height: 0, opacity: 0 }}
                    transition={{ duration: 0.2 }}
                    className="overflow-hidden border-t border-slate-700/50"
                  >
                    <div className="bg-slate-950/30 divide-y divide-slate-800">
                      {enrollmentAlerts.map((alert, i) => {
                        const meta = severityMeta(alert.severity);
                        const Icon = meta.icon;
                        return (
                          <div key={i} className="px-4 py-3 flex items-start gap-3 hover:bg-slate-800/30 transition-colors">
                            <div className={cn('p-1.5 rounded-lg shrink-0', meta.color)}>
                              <Icon className="w-3.5 h-3.5" />
                            </div>
                            <div className="flex-1 min-w-0">
                              <div className="flex items-center gap-2 flex-wrap">
                                <p className="text-xs font-bold text-slate-100">{alert.title}</p>
                                <span className={cn('px-1.5 py-0.5 rounded text-[9px] font-bold border', meta.color)}>{meta.label}</span>
                                {typeof alert.count === 'number' && (
                                  <span className="text-[10px] text-slate-400 font-mono">{alert.count} élève(s)</span>
                                )}
                              </div>
                              <p className="text-[11px] text-slate-400 mt-1 leading-relaxed">{alert.description}</p>
                              {alert.recommendation && (
                                <p className="text-[10px] text-slate-500 mt-1 italic">
                                  <span className="font-semibold text-slate-400">→ </span>{alert.recommendation}
                                </p>
                              )}
                              {/* Liste des élèves concernés (échantillon max 5 du backend) */}
                              {Array.isArray(alert.sampleStudents) && alert.sampleStudents.length > 0 && (
                                <div className="mt-2 space-y-1">
                                  <p className="text-[9px] text-slate-500 uppercase font-bold tracking-wide">Élèves concernés (échantillon) :</p>
                                  {alert.sampleStudents.map((s: any) => (
                                    <div key={s.id} className="flex items-center gap-2 text-[10px] pl-2 py-0.5 hover:bg-slate-800/40 rounded">
                                      <div className="h-4 w-4 rounded-full bg-slate-700 flex items-center justify-center text-[8px] font-bold text-slate-300 shrink-0">
                                        {(s.name || '?').charAt(0)}
                                      </div>
                                      <span className="text-slate-200 font-medium truncate flex-1">{s.name}</span>
                                      <span className="text-slate-500 font-mono shrink-0">
                                        {s.matricule || '— pas de matricule —'}
                                      </span>
                                    </div>
                                  ))}
                                  {typeof alert.count === 'number' && alert.count > alert.sampleStudents.length && (
                                    <p className="text-[9px] text-slate-500 italic pl-2">
                                      + {alert.count - alert.sampleStudents.length} autre(s) élève(s)…
                                    </p>
                                  )}
                                </div>
                              )}
                            </div>
                          </div>
                        );
                      })}
                    </div>
                    <div className="px-4 py-2 bg-slate-950/40 border-t border-slate-800 flex items-center justify-between">
                      <p className="text-[10px] text-slate-500 italic">
                        Voir l'onglet <span className="font-semibold text-slate-400">Analytics</span> pour toutes les alertes ORION.
                      </p>
                      <button
                        onClick={() => {
                          // Recharger manuellement les données ORION
                          if (academicYear) loadData();
                        }}
                        className="text-[10px] font-bold text-blue-300 hover:text-blue-200 transition"
                      >
                        Re-calculer
                      </button>
                    </div>
                  </motion.div>
                )}
              </AnimatePresence>
            </div>
          );
        })()}

        {/* ⭐ FIX 2026-09-07 : bannière explicite pour les enseignants — la
            finalisation d'inscription est réservée à l'administration
            (secrétaire, comptable, direction, promoteur). */}
        {isTeacherOnly && (
          <div className="flex items-start gap-2.5 px-4 py-3 bg-amber-50 border border-amber-200 rounded-xl">
            <Info className="w-4 h-4 text-amber-600 mt-0.5 shrink-0" />
            <p className="text-xs text-amber-800 leading-relaxed">
              <span className="font-semibold">Mode consultation.</span> La création
              et la finalisation des inscriptions sont réservées au secrétariat, à
              la comptabilité et à la direction. Contactez l&apos;administration
              de votre établissement pour inscrire un élève.
            </p>
          </div>
        )}

        {/* Toolbar */}
        <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3 bg-white p-3 rounded-xl border border-slate-200 shadow-sm">
          <div className="relative flex-1 max-w-md">
            <Search className="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-slate-400" />
            <input
              type="text"
              value={searchQuery}
              onChange={(e) => setSearchQuery(e.target.value)}
              placeholder="Rechercher un élève ou matricule..."
              className="w-full pl-10 pr-4 py-2 bg-slate-50 border border-slate-200 rounded-lg focus:outline-none focus:ring-2 focus:ring-blue-500 text-sm"
            />
          </div>
          <div className="flex items-center gap-2 shrink-0">
            {/* ⭐ Bouton Excel global — TOUTES les classes officielles, une feuille par classe */}
            <button
              onClick={async () => {
                if (!academicYear) return;
                setIsGlobalExcelExporting(true);
                try {
                  await studentsService.exportGlobalExcel(academicYear.id);
                  toast({ title: '✅ Excel global généré', description: 'Toutes les classes', variant: 'success' });
                } catch (e: any) {
                  toast({ title: 'Erreur', description: e.message, variant: 'error' });
                } finally {
                  setIsGlobalExcelExporting(false);
                }
              }}
              disabled={isGlobalExcelExporting || isGlobalPdfExporting}
              className="inline-flex items-center gap-1.5 px-3 py-2 text-sm font-semibold text-emerald-700 bg-emerald-50 hover:bg-emerald-100 rounded-lg border border-emerald-300 transition disabled:opacity-50"
              title="Excel global — toutes les classes dans un seul fichier (une feuille par classe)"
            >
              {isGlobalExcelExporting ? <Loader2 className="w-4 h-4 animate-spin" /> : <FileSpreadsheet className="w-4 h-4" />}
              {isGlobalExcelExporting ? '...' : 'Excel global'}
            </button>
            {/* ⭐ Bouton PDF global — TOUTES les classes officielles, page-break par classe */}
            <button
              onClick={async () => {
                if (!academicYear) return;
                setIsGlobalPdfExporting(true);
                try {
                  await studentsService.exportGlobalPdf(academicYear.id);
                  toast({ title: '✅ PDF global généré', description: 'Toutes les classes', variant: 'success' });
                } catch (e: any) {
                  toast({ title: 'Erreur', description: e.message, variant: 'error' });
                } finally {
                  setIsGlobalPdfExporting(false);
                }
              }}
              disabled={isGlobalExcelExporting || isGlobalPdfExporting}
              className="inline-flex items-center gap-1.5 px-3 py-2 text-sm font-semibold text-rose-700 bg-rose-50 hover:bg-rose-100 rounded-lg border border-rose-300 transition disabled:opacity-50"
              title="PDF global — toutes les classes dans un seul PDF (page-break par classe)"
            >
              {isGlobalPdfExporting ? <Loader2 className="w-4 h-4 animate-spin" /> : <FileDown className="w-4 h-4" />}
              {isGlobalPdfExporting ? '...' : 'PDF global'}
            </button>
            {/* ⭐ FIX 2026-09-07 : actions d'écriture réservées à l'administration
                (les enseignants reçoivent 403 du backend — boutons masqués) */}
            {canWriteEnrollments && (
              <button
                onClick={() => setIsImportModalOpen(true)}
                className="inline-flex items-center gap-1.5 px-3 py-2 text-sm font-semibold text-violet-700 bg-violet-50 hover:bg-violet-100 rounded-lg border border-violet-300 transition"
                title="Importer des élèves depuis Excel"
              >
                <Upload className="w-4 h-4" /> Importer
              </button>
            )}
            {canWriteEnrollments && (
              <button
                onClick={() => setBulkReEnrollOpen(true)}
                className="inline-flex items-center gap-1.5 px-3 py-2 text-sm font-semibold text-indigo-700 bg-indigo-50 hover:bg-indigo-100 rounded-lg border border-indigo-200 transition"
                title="Réinscription massive"
              >
                <RotateCcw className="w-4 h-4" /> Réinscription lot
              </button>
            )}
            {canWriteEnrollments && (
              <button
                onClick={() => setIsCreateModalOpen(true)}
                className="inline-flex items-center gap-1.5 px-3 py-2 bg-blue-600 text-white rounded-lg hover:bg-blue-700 text-sm font-semibold shadow-md shadow-blue-200 transition-all active:scale-95"
              >
                <Plus className="w-4 h-4" /> Nouvelle
              </button>
            )}
          </div>
        </div>

        {/* ⭐ Barre d'actions multiples — s'affiche quand ≥1 élève est sélectionné */}
        {selectedForBulk.size > 0 && (
          <div className="flex items-center justify-between gap-3 px-4 py-3 bg-blue-50 border border-blue-200 rounded-xl shadow-sm animate-in fade-in slide-in-from-top-2 duration-200">
            <div className="flex items-center gap-3">
              <button
                onClick={toggleSelectAllVisible}
                className="inline-flex items-center gap-1.5 text-xs font-semibold text-blue-700 hover:text-blue-900"
                title="Sélectionner / désélectionner tous les élèves visibles"
              >
                <input
                  type="checkbox"
                  checked={(() => {
                    const allIds: string[] = [];
                    if (Array.isArray(unassignedEnrollments)) {
                      unassignedEnrollments.forEach(e => { if (e?.student?.id) allIds.push(e.student.id); });
                    }
                    if (Array.isArray(filteredTree)) {
                      filteredTree.forEach(l => {
                        if (!Array.isArray(l?.classes)) return;
                        l.classes.forEach(c => {
                          if (!Array.isArray(c?.students)) return;
                          c.students.forEach(e => { if (e?.student?.id) allIds.push(e.student.id); });
                        });
                      });
                    }
                    return allIds.length > 0 && allIds.every(id => selectedForBulk.has(id));
                  })()}
                  onChange={() => {/* handled by onClick on parent */}}
                  className="h-4 w-4 rounded border-blue-300 text-blue-600 focus:ring-blue-500 cursor-pointer"
                />
                <span className="px-2 py-0.5 bg-blue-100 text-blue-800 rounded-full text-xs font-bold">
                  {selectedForBulk.size} sélectionné{selectedForBulk.size > 1 ? 's' : ''}
                </span>
              </button>
            </div>
            <div className="flex items-center gap-2 flex-wrap">
              <button
                onClick={() => setBulkModal({
                  type: 'warning',
                  title: 'Marquer comme anciens élèves',
                  message: `Vous êtes sur le point de marquer ${selectedForBulk.size} élève(s) comme ANCIENS (frais de réinscription).\n\nLeur compte financier sera recalculé automatiquement pour appliquer les frais de réinscription au lieu des frais d'inscription complets.`,
                  confirmLabel: 'Marquer comme anciens',
                  action: 'old',
                })}
                disabled={isProcessingBulk || !academicYear}
                className="inline-flex items-center gap-1.5 px-3 py-1.5 text-xs font-bold text-amber-700 bg-amber-50 hover:bg-amber-100 rounded-md border border-amber-200 transition disabled:opacity-50"
                title="Marquer comme anciens (frais de réinscription)"
              >
                <RefreshCw className="w-3.5 h-3.5" />
                Marquer anciens
              </button>
              <button
                onClick={() => setBulkModal({
                  type: 'confirm',
                  title: 'Marquer comme nouveaux élèves',
                  message: `Vous êtes sur le point de marquer ${selectedForBulk.size} élève(s) comme NOUVEAUX (frais d'inscription complets).\n\nLeur compte financier sera recalculé automatiquement pour appliquer les frais d'inscription complets au lieu des frais de réinscription.`,
                  confirmLabel: 'Marquer comme nouveaux',
                  action: 'new',
                })}
                disabled={isProcessingBulk || !academicYear}
                className="inline-flex items-center gap-1.5 px-3 py-1.5 text-xs font-bold text-blue-700 bg-blue-50 hover:bg-blue-100 rounded-md border border-blue-200 transition disabled:opacity-50"
                title="Marquer comme nouveaux (frais d'inscription complets)"
              >
                <UserPlus className="w-3.5 h-3.5" />
                Marquer nouveaux
              </button>
              <button
                onClick={() => setBulkReEnrollOpen(true)}
                disabled={isProcessingBulk}
                className="inline-flex items-center gap-1.5 px-3 py-1.5 text-xs font-bold text-indigo-700 bg-indigo-50 hover:bg-indigo-100 rounded-md border border-indigo-200 transition disabled:opacity-50"
                title="Réinscription massive vers une autre année"
              >
                <RotateCcw className="w-3.5 h-3.5" />
                Réinscrire
              </button>
              <button
                onClick={() => setBulkModal({
                  type: 'danger',
                  title: 'Suppression définitive',
                  message: `Vous êtes sur le point de SUPPRIMER DÉFINITIVEMENT ${selectedForBulk.size} élève(s).\n\nCette action est IRRÉVERSIBLE et supprimera :\n• Les inscriptions et dossiers académiques\n• Les comptes financiers (s'il n'y a pas de paiements)\n• Les photos, responsables, et toutes les données liées`,
                  confirmText: 'SUPPRIMER',
                  confirmLabel: 'Supprimer définitivement',
                  action: 'delete',
                })}
                disabled={isProcessingBulk}
                className="inline-flex items-center gap-1.5 px-3 py-1.5 text-xs font-bold text-red-700 bg-red-50 hover:bg-red-100 rounded-md border border-red-200 transition disabled:opacity-50"
                title="Supprimer définitivement (uniquement élèves sans paiements)"
              >
                <Trash2 className="w-3.5 h-3.5" />
                Supprimer
              </button>
              <button
                onClick={clearBulkSelection}
                disabled={isProcessingBulk}
                className="inline-flex items-center gap-1 px-2 py-1.5 text-xs font-medium text-slate-600 hover:text-slate-900 transition disabled:opacity-50"
                title="Effacer la sélection"
              >
                <X className="w-3.5 h-3.5" />
              </button>
            </div>
          </div>
        )}
        {isProcessingBulk && (
          <div className="flex items-center gap-2 px-4 py-2 bg-blue-50 border border-blue-200 rounded-lg text-xs text-blue-700">
            <Loader2 className="w-4 h-4 animate-spin" />
            Traitement en cours...
          </div>
        )}

        {/* Arborescence + section orphelins */}
        <div className="bg-white rounded-xl border border-slate-200 shadow-sm overflow-hidden flex-1">
          {isLoading ? (
            <div className="flex flex-col items-center justify-center h-64 space-y-4">
              <Loader2 className="w-10 h-10 text-blue-500 animate-spin" />
              <p className="text-slate-500 font-medium">Chargement...</p>
            </div>
          ) : (filteredTree.length === 0 && unassignedEnrollments.length === 0) ? (
            <div className="flex flex-col items-center justify-center h-64 space-y-4">
              <div className="p-4 bg-slate-50 rounded-full text-slate-300"><GraduationCap className="w-8 h-8" /></div>
              <p className="text-slate-500 font-medium">Aucune classe configurée</p>
              <p className="text-xs text-slate-400 max-w-sm text-center">Créez des classes dans le module Paramétrage, ou vérifiez que votre niveau scolaire correspond à celui des élèves.</p>
            </div>
          ) : (
            <div className="divide-y divide-slate-100">
              {/* ─── SECTION : Élèves non affectés (orphelins) groupés par niveau ───
                  Affichée en premier pour que l'admin voie immédiatement les élèves
                  qui ont besoin d'une affectation manuelle. Groupés par niveau scolaire
                  (Maternelle / Primaire / Secondaire) pour faciliter l'affectation. */}
              {unassignedEnrollments.length > 0 && (
                <div>
                  <button
                    onClick={() => toggleLevel('__unassigned__')}
                    className="w-full flex items-center gap-3 px-5 py-4 hover:bg-amber-50/50 transition-colors text-left group"
                  >
                    <div className="shrink-0">
                      {expandedLevels.has('__unassigned__') ? <ChevronDown className="w-5 h-5 text-amber-500 group-hover:text-amber-600" /> : <ChevronRight className="w-5 h-5 text-amber-500 group-hover:text-amber-600" />}
                    </div>
                    <div className="p-2.5 rounded-lg shrink-0 bg-amber-50"><AlertCircle className="w-5 h-5 text-amber-600" /></div>
                    <div className="flex-1 min-w-0">
                      <p className="text-base font-bold text-amber-800">Élèves non affectés</p>
                      <p className="text-xs text-amber-600">
                        {unassignedEnrollments.length} élève(s) sans classe — groupés par niveau scolaire · à affecter via l'onglet Affectations
                      </p>
                    </div>
                    <span className="px-3 py-1 bg-amber-100 rounded-full text-sm font-bold text-amber-700 shrink-0">{unassignedEnrollments.length}</span>
                  </button>
                  <AnimatePresence>
                    {expandedLevels.has('__unassigned__') && (
                      <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: 'auto', opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: 0.2 }} className="overflow-hidden">
                        {/* Sous-groupes par niveau scolaire */}
                        {unassignedByLevel.map((group) => {
                          const groupKey = `__unassigned__${group.levelId}`;
                          const isGroupExpanded = expandedLevels.has(groupKey);
                          return (
                            <div key={group.levelId} className="border-t border-amber-100/50 first:border-t-0">
                              <button
                                onClick={() => toggleLevel(groupKey)}
                                className="w-full flex items-center gap-3 px-5 py-2.5 hover:bg-amber-50/30 transition-colors text-left group"
                              >
                                <div className="shrink-0 pl-6">
                                  {isGroupExpanded ? <ChevronDown className="w-4 h-4 text-amber-500" /> : <ChevronRight className="w-4 h-4 text-amber-500" />}
                                </div>
                                <div className={cn('p-1.5 rounded-lg shrink-0', getLevelBgColor(group.levelName))}>
                                  {getLevelIcon(group.levelName)}
                                </div>
                                <span className="flex-1 text-sm font-semibold text-amber-800">{getLevelDisplayName(group.levelName)}</span>
                                <span className="px-2 py-0.5 bg-amber-100 rounded-full text-[10px] font-bold text-amber-700 shrink-0">
                                  {group.students.length} élève{group.students.length > 1 ? 's' : ''}
                                </span>
                              </button>
                              <AnimatePresence>
                                {isGroupExpanded && (
                                  <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: 'auto', opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: 0.15 }} className="overflow-hidden">
                                    <div className="pl-14 pr-5 py-1 overflow-x-auto">
                                      {/* En-tête de colonnes */}
                                      <div className="flex items-center gap-3 py-1.5 px-3 border-b border-amber-100 whitespace-nowrap min-w-max text-[10px] font-bold text-amber-500 uppercase">
                                        <span className="w-8 text-center shrink-0">N°</span>
                                        <span className="w-8 shrink-0"></span>
                                        <span className="w-6 shrink-0 text-center">✓</span>
                                        <span className="w-56 shrink-0">Nom & Matricule</span>
                                        <span className="w-20 shrink-0">Type</span>
                                        <span className="w-24 shrink-0">Statut</span>
                                        <span className="w-24 shrink-0">Date</span>
                                        <span className="w-44 shrink-0">Actions</span>
                                      </div>
                                      {group.students.map((enr, idx) => {
                                        const statusInfo = STATUS_META[enr.status] || { label: enr.status, color: 'bg-slate-50 text-slate-600 border-slate-200' };
                                        const typeInfo = TYPE_META[enr.enrollmentType] || { label: enr.enrollmentType, color: 'bg-slate-50 text-slate-600' };
                                        const isBulkSelected = selectedForBulk.has(enr.student.id);
                                        return (
                                          <div key={enr.id} className={`flex items-center gap-3 py-2 px-3 hover:bg-amber-50/40 rounded-lg transition-colors group whitespace-nowrap min-w-max ${isBulkSelected ? 'bg-blue-50' : ''}`}>
                                            <span className="w-8 text-center text-sm font-bold text-slate-500 shrink-0">{idx + 1}</span>
                                            <div className="w-8 h-8 rounded-full bg-amber-100 border border-amber-200 flex items-center justify-center text-xs font-bold text-amber-600 group-hover:bg-amber-200 group-hover:text-amber-700 transition-colors shrink-0 overflow-hidden">
                                              {enr.student.photoUrl ? (
                                                <img src={enr.student.photoUrl} alt="" className="w-full h-full object-cover rounded-full" />
                                              ) : (
                                                <>{enr.student.lastName[0]}{enr.student.firstName[0]}</>
                                              )}
                                            </div>
                                            <div className="w-6 shrink-0 flex justify-center">
                                              <input
                                                type="checkbox"
                                                checked={isBulkSelected}
                                                onChange={() => toggleBulkSelection(enr.student.id)}
                                                className="h-4 w-4 rounded border-slate-300 text-blue-600 focus:ring-blue-500 cursor-pointer"
                                                title="Sélectionner pour action multiple"
                                              />
                                            </div>
                                            <div className="w-56 shrink-0">
                                              <p className="text-sm font-medium text-slate-800 truncate">{enr.student.lastName.toUpperCase()} {enr.student.firstName}</p>
                                              <p className="text-[10px] font-mono text-slate-400">
                                                {enr.student.matricule || enr.student.studentCode || '— matricule non généré —'}
                                              </p>
                                            </div>
                                            <div className="w-20 shrink-0 flex justify-center"><span className={cn('px-1.5 py-0.5 rounded text-[10px] font-bold inline-block', typeInfo.color)}>{typeInfo.label}</span></div>
                                            <div className="w-24 shrink-0 flex justify-center"><span className={cn('px-2 py-0.5 rounded-full text-[10px] font-bold border inline-block', statusInfo.color)}>{statusInfo.label}</span></div>
                                            <span className="w-24 text-xs text-slate-500 shrink-0">{new Date(enr.enrollmentDate).toLocaleDateString('fr-FR')}</span>
                                            <div className="flex gap-1.5 w-44 shrink-0">
                                              {enr.status === 'PENDING' || enr.status === 'PRE_REGISTERED' || enr.status === 'ADMITTED' ? (
                                                <button onClick={() => handleValidate(enr.student.id)} className="p-1.5 rounded-md border border-emerald-200/70 hover:border-emerald-300 hover:bg-emerald-100 text-emerald-600 transition-all" title="Valider"><CheckCircle className="w-5 h-5" /></button>
                                              ) : null}
                                              <button onClick={() => setEditEnrollment(enr)} className="p-1.5 rounded-md border border-amber-200/70 hover:border-amber-300 hover:bg-amber-100 text-amber-600 transition-all" title="Éditer / Compléter"><Pencil className="w-5 h-5" /></button>
                                              {/* Générer le matricule si manquant (élève converti sans classe avant le fix) */}
                                              {(!enr.student.matricule && !enr.student.studentCode) && (
                                                <button
                                                  onClick={async () => {
                                                    try {
                                                      await studentsService.generateMatricule(enr.student.id);
                                                      toast({ title: '✅ Matricule généré', variant: 'success' });
                                                      loadData();
                                                    } catch (e: any) {
                                                      toast({ title: 'Erreur génération matricule', description: e.message, variant: 'error' });
                                                    }
                                                  }}
                                                  className="p-1.5 rounded-md border border-blue-200/70 hover:border-blue-300 hover:bg-blue-100 text-blue-600 transition-all"
                                                  title="Générer le matricule"
                                                ><FileText className="w-5 h-5" /></button>
                                              )}
                                              <button onClick={() => handleReEnroll(enr)} className="p-1.5 rounded-md border border-indigo-200/70 hover:border-indigo-300 hover:bg-indigo-100 text-indigo-600 transition-all" title="Réinscrire"><RotateCcw className="w-5 h-5" /></button>
                                              {/* ⭐ Toggle Nouvel/Ancien élève — impacte les frais */}
                                              {enr.enrollmentType === 'NEW' ? (
                                                <button
                                                  onClick={() => handleToggleEnrollmentType(enr, 'REPEAT')}
                                                  className="p-1.5 rounded-md border border-amber-200/70 hover:border-amber-300 hover:bg-amber-100 text-amber-600 transition-all"
                                                  title="Marquer comme ancien élève (frais de réinscription)"
                                                ><RefreshCw className="w-5 h-5" /></button>
                                              ) : (
                                                <button
                                                  onClick={() => handleToggleEnrollmentType(enr, 'NEW')}
                                                  className="p-1.5 rounded-md border border-blue-200/70 hover:border-blue-300 hover:bg-blue-100 text-blue-600 transition-all"
                                                  title="Marquer comme nouvel élève (frais d'inscription)"
                                                ><UserPlus className="w-5 h-5" /></button>
                                              )}
                                              <button
                                                onClick={() => router.push(`/app/finance/accounts?studentId=${enr.student.id}`)}
                                                className="p-1.5 rounded-md border border-emerald-200/70 hover:border-emerald-300 hover:bg-emerald-100 text-emerald-600 transition-all"
                                                title="Régime & Finance"
                                              ><DollarSign className="w-5 h-5" /></button>
                                              {/* ⭐ Supprimer (seulement si PRE_REGISTERED ou ADMITTED) */}
                                              {(enr.status === 'PRE_REGISTERED' || enr.status === 'ADMITTED') && (
                                                <button
                                                  onClick={() => handleDeleteStudent(enr)}
                                                  className="p-1.5 rounded-md border border-red-200/70 hover:border-red-300 hover:bg-red-100 text-red-600 transition-all"
                                                  title="Supprimer définitivement"
                                                ><Trash2 className="w-5 h-5" /></button>
                                              )}
                                            </div>
                                          </div>
                                        );
                                      })}
                                    </div>
                                  </motion.div>
                                )}
                              </AnimatePresence>
                            </div>
                          );
                        })}
                      </motion.div>
                    )}
                  </AnimatePresence>
                </div>
              )}

              {/* ─── ARBORESCENCE NIVEAU → CLASSE → ÉLÈVES ─── */}
              {filteredTree.map((node) => {
                const isExpanded = expandedLevels.has(node.level.id);
                const levelName = node.level.name;
                return (
                  <div key={node.level.id}>
                    {/* NIVEAU */}
                    <div className={cn('w-full flex items-center gap-3 px-5 py-4 transition-colors text-left group', getLevelHoverColor(node.level.name))}>
                    <button
                      onClick={() => toggleLevel(node.level.id)}
                      className="flex items-center gap-3 flex-1 min-w-0 text-left"
                    >
                      <div className="shrink-0">
                        {isExpanded ? <ChevronDown className="w-5 h-5 text-slate-400 group-hover:text-blue-600" /> : <ChevronRight className="w-5 h-5 text-slate-400 group-hover:text-blue-600" />}
                      </div>
                      <div className={cn('p-2.5 rounded-lg shrink-0', getLevelBgColor(levelName))}>{getLevelIcon(levelName)}</div>
                      <div className="flex-1 min-w-0">
                        <p className="text-base font-bold text-slate-800">{getLevelDisplayName(levelName)}</p>
                        <p className="text-xs text-slate-500">{node.classes.length} classe{node.classes.length > 1 ? 's' : ''} · {node.totalStudents} élève{node.totalStudents > 1 ? 's' : ''}</p>
                      </div>
                      <span className="px-3 py-1 bg-slate-100 rounded-full text-sm font-bold text-slate-600 shrink-0">{node.totalStudents}</span>
                    </button>
                    {/* ⭐ Bouton : PDF de toutes les classes du niveau */}
                    <button
                      onClick={async () => {
                        if (!academicYear) return;
                        // Résoudre le code du niveau depuis le nom
                        const upperName = levelName.toUpperCase();
                        const levelCode = upperName.includes('MATERNELLE') ? 'MATERNELLE'
                          : upperName.includes('PRIMAIRE') ? 'PRIMAIRE'
                          : upperName.includes('SECONDAIRE') ? 'SECONDAIRE' : '';
                        if (!levelCode) {
                          toast({ title: 'Erreur', description: 'Code niveau non résolu', variant: 'error' });
                          return;
                        }
                        setAllPdfGeneratingLevelId(node.level.id);
                        try {
                          await studentsService.exportAllClassesPdf(academicYear.id, levelCode);
                          toast({ title: '✅ PDF généré', description: `Toutes les listes ${levelName}`, variant: 'success' });
                        } catch (e: any) {
                          toast({ title: 'Erreur PDF', description: e.message, variant: 'error' });
                        } finally {
                          setAllPdfGeneratingLevelId(null);
                        }
                      }}
                      disabled={allPdfGeneratingLevelId === node.level.id}
                      className={cn(
                        'p-1.5 rounded-lg transition shrink-0',
                        allPdfGeneratingLevelId === node.level.id
                          ? 'bg-blue-100 text-blue-600 cursor-wait'
                          : cn('text-slate-400', getLevelButtonHover(levelName)),
                      )}
                      title="Générer le PDF de toutes les classes de ce niveau"
                    >
                      {allPdfGeneratingLevelId === node.level.id
                        ? <Loader2 className="w-4 h-4 animate-spin" />
                        : <FileText className="w-4 h-4" />}
                    </button>
                    </div>

                    {/* CLASSES */}
                    <AnimatePresence>
                      {isExpanded && (
                        <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: 'auto', opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: 0.2 }} className="overflow-hidden">
                          {node.classes.length === 0 ? (
                            <p className="px-5 py-3 text-xs text-slate-400 italic pl-14">Aucune classe</p>
                          ) : (
                            <div className="divide-y divide-slate-50">
                              {node.classes.map(({ classInfo, students }) => {
                                const isClassExpanded = expandedClasses.has(classInfo.id);
                                const filteredStudents = searchQuery.trim()
                                  ? students.filter(s => `${s.student.lastName} ${s.student.firstName}`.toLowerCase().includes(searchQuery.toLowerCase()) || (s.student.matricule || '').toLowerCase().includes(searchQuery.toLowerCase()))
                                  : students;
                                return (
                                  <div key={classInfo.id}>
                                    <div className={cn('w-full flex items-center gap-3 px-5 py-2.5 transition-colors text-left group', getLevelHoverColor(levelName))}>
                                      <button
                                        onClick={() => toggleClass(classInfo.id)}
                                        className="flex items-center gap-3 flex-1 min-w-0 text-left"
                                        aria-label={`Basculer la classe ${classInfo.name}`}
                                      >
                                        <div className="shrink-0 pl-6">
                                          {isClassExpanded ? <ChevronDown className="w-4 h-4 text-slate-400 group-hover:text-blue-600" /> : <ChevronRight className="w-4 h-4 text-slate-400 group-hover:text-blue-600" />}
                                        </div>
                                        <div className="p-1.5 bg-slate-100 rounded-lg shrink-0"><Users className="w-4 h-4 text-slate-500" /></div>
                                        <span className="flex-1 text-sm font-semibold text-slate-700 truncate">{classInfo.name}</span>
                                        <span className={cn('px-2 py-0.5 rounded-full text-[10px] font-bold shrink-0', getLevelBadgeColor(levelName))}>{filteredStudents.length} élève{filteredStudents.length > 1 ? 's' : ''}</span>
                                      </button>
                                      <button
                                        onClick={() => {
                                          if (!academicYear) return;
                                          setPdfGeneratingClassId(classInfo.id);
                                          // ⭐ Mode 'official' : on génère le PDF par classe officielle (AcademicClass).
                                          // Toutes les sections physiques (CE1-A, CE1-B...) sont regroupées dans ce PDF.
                                          studentsService.generateAndStoreClassListPdf(classInfo.id, academicYear.id, 'official')
                                            .then(() => {
                                              // Marquer la classe comme ayant un PDF
                                              setPdfExistsClasses(prev => new Set(prev).add(classInfo.id));
                                              toast({ title: '✅ PDF généré et enregistré', description: classInfo.name, variant: 'success' });
                                            })
                                            .catch(err => toast({ title: 'Erreur PDF', description: err.message, variant: 'error' }))
                                            .finally(() => setPdfGeneratingClassId(null));
                                        }}
                                        disabled={pdfGeneratingClassId === classInfo.id}
                                        className={cn(
                                          'p-1.5 rounded-lg transition shrink-0',
                                          pdfGeneratingClassId === classInfo.id
                                            ? 'bg-blue-100 text-blue-600 cursor-wait'
                                            : cn('text-slate-400', getLevelButtonHover(levelName)),
                                        )}
                                        title="Générer la liste de classe (PDF)"
                                      >
                                        {pdfGeneratingClassId === classInfo.id
                                          ? <Loader2 className="w-3.5 h-3.5 animate-spin" />
                                          : pdfExistsClasses.has(classInfo.id)
                                            ? <FileDown className={cn('w-3.5 h-3.5', getLevelGeneratedColor(levelName))} />
                                            : <FileDown className="w-3.5 h-3.5" />}
                                      </button>
                                      {/* Bouton Visualiser — récupère le PDF stocké en DB (instantané) */}
                                      <button
                                        onClick={async () => {
                                          if (!academicYear) return;
                                          setPdfGeneratingClassId(classInfo.id);
                                          try {
                                            // ⭐ Mode 'official' : récupère le PDF officiel stocké en DB.
                                            const { url, fileName } = await studentsService.getStoredClassListPdf(classInfo.id, academicYear.id, 'official');
                                            setPreviewClassPdf({ filePath: url, fileName, mimeType: 'application/pdf' });
                                          } catch (err: any) {
                                            toast({ title: '⚠️ Aucun PDF', description: 'Générez d\'abord le document', variant: 'info' });
                                          } finally {
                                            setPdfGeneratingClassId(null);
                                          }
                                        }}
                                        disabled={pdfGeneratingClassId === classInfo.id || !pdfExistsClasses.has(classInfo.id)}
                                        className={cn(
                                          'p-1.5 rounded-lg transition shrink-0',
                                          pdfExistsClasses.has(classInfo.id)
                                            ? cn('text-slate-400', getLevelButtonHover(levelName))
                                            : 'text-slate-300 cursor-not-allowed',
                                        )}
                                        title={pdfExistsClasses.has(classInfo.id) ? 'Visualiser la liste de classe' : 'Générez d\'abord le PDF'}
                                      >
                                        {pdfGeneratingClassId === classInfo.id
                                          ? <Loader2 className="w-3.5 h-3.5 animate-spin" />
                                          : <Eye className="w-3.5 h-3.5" />}
                                      </button>
                                      {/* ⭐ Bouton Excel — génère un fichier Excel pour cette classe officielle */}
                                      <button
                                        onClick={async () => {
                                          if (!academicYear) return;
                                          setExcelGeneratingClassId(classInfo.id);
                                          try {
                                            await studentsService.exportClassExcel(academicYear.id, classInfo.id, classInfo.name);
                                            toast({ title: '✅ Excel généré', description: classInfo.name, variant: 'success' });
                                          } catch (e: any) {
                                            toast({ title: 'Erreur Excel', description: e.message, variant: 'error' });
                                          } finally {
                                            setExcelGeneratingClassId(null);
                                          }
                                        }}
                                        disabled={excelGeneratingClassId === classInfo.id}
                                        className={cn(
                                          'p-1.5 rounded-lg transition shrink-0',
                                          excelGeneratingClassId === classInfo.id
                                            ? 'bg-green-100 text-green-600 cursor-wait'
                                            : cn('text-slate-400 hover:bg-green-100 hover:text-green-600'),
                                        )}
                                        title="Générer le fichier Excel de cette classe"
                                      >
                                        {excelGeneratingClassId === classInfo.id
                                          ? <Loader2 className="w-3.5 h-3.5 animate-spin" />
                                          : <FileSpreadsheet className="w-3.5 h-3.5" />}
                                      </button>
                                    </div>

                                    {/* ÉLÈVES */}
                                    <AnimatePresence>
                                      {isClassExpanded && (
                                        <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: 'auto', opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: 0.15 }} className="overflow-hidden">
                                          {filteredStudents.length === 0 ? (
                                            <p className="px-5 py-2 text-xs text-slate-400 italic pl-16">Aucun élève</p>
                                          ) : (
                                            <div className="pl-14 pr-5 py-1 overflow-x-auto">
                                              {/* En-tête de colonnes */}
                                              <div className="flex items-center gap-3 py-1.5 px-3 border-b border-slate-100 whitespace-nowrap min-w-max text-[10px] font-bold text-slate-400 uppercase">
                                                <span className="w-8 text-center shrink-0">N°</span>
                                                <span className="w-8 shrink-0"></span>
                                                <span className="w-6 shrink-0 text-center">✓</span>
                                                <span className="w-56 shrink-0">Nom & Matricule</span>
                                                <span className="w-20 shrink-0">Type</span>
                                                <span className="w-24 shrink-0">Statut</span>
                                                <span className="w-24 shrink-0">Date</span>
                                                <span className="w-44 shrink-0">Actions</span>
                                              </div>
                                              {filteredStudents.map((enr, idx) => {
                                                const statusInfo = STATUS_META[enr.status] || { label: enr.status, color: 'bg-slate-50 text-slate-600 border-slate-200' };
                                                const typeInfo = TYPE_META[enr.enrollmentType] || { label: enr.enrollmentType, color: 'bg-slate-50 text-slate-600' };
                                                const isBulkSelected = selectedForBulk.has(enr.student.id);
                                                return (
                                                  <div key={enr.id} className={`flex items-center gap-3 py-2 px-3 hover:bg-slate-50 rounded-lg transition-colors group whitespace-nowrap min-w-max ${isBulkSelected ? 'bg-blue-50' : ''}`}>
                                                    <span className="w-8 text-center text-sm font-bold text-slate-500 shrink-0">{idx + 1}</span>
                                                    <div className="w-8 h-8 rounded-full bg-slate-100 border border-slate-200 flex items-center justify-center text-xs font-bold text-slate-500 group-hover:bg-blue-100 group-hover:text-blue-600 transition-colors shrink-0 overflow-hidden">
                                                      {enr.student.photoUrl ? (
                                                        <img src={enr.student.photoUrl} alt="" className="w-full h-full object-cover rounded-full" />
                                                      ) : (
                                                        <>{enr.student.lastName[0]}{enr.student.firstName[0]}</>
                                                      )}
                                                    </div>
                                                    <div className="w-6 shrink-0 flex justify-center">
                                                      <input
                                                        type="checkbox"
                                                        checked={isBulkSelected}
                                                        onChange={() => toggleBulkSelection(enr.student.id)}
                                                        className="h-4 w-4 rounded border-slate-300 text-blue-600 focus:ring-blue-500 cursor-pointer"
                                                        title="Sélectionner pour action multiple"
                                                      />
                                                    </div>
                                                    <div className="w-56 shrink-0">
                                                      <p className="text-sm font-medium text-slate-800 truncate">{enr.student.lastName.toUpperCase()} {enr.student.firstName}</p>
                                                      <p className="text-[10px] font-mono text-slate-400">{enr.student.matricule || enr.student.studentCode || '—'}</p>
                                                    </div>
                                                    <div className="w-20 shrink-0 flex justify-center"><span className={cn('px-1.5 py-0.5 rounded text-[10px] font-bold inline-block', typeInfo.color)}>{typeInfo.label}</span></div>
                                                    <div className="w-24 shrink-0 flex justify-center"><span className={cn('px-2 py-0.5 rounded-full text-[10px] font-bold border inline-block', statusInfo.color)}>{statusInfo.label}</span></div>
                                                    <span className="w-24 text-xs text-slate-500 shrink-0">{new Date(enr.enrollmentDate).toLocaleDateString('fr-FR')}</span>
                                                    <div className="flex gap-1.5 w-44 shrink-0">
                                                      {enr.status === 'PENDING' || enr.status === 'PRE_REGISTERED' || enr.status === 'ADMITTED' ? (
                                                        <button onClick={() => handleValidate(enr.student.id)} className="p-1.5 rounded-md border border-emerald-200/70 hover:border-emerald-300 hover:bg-emerald-100 text-emerald-600 transition-all" title="Valider"><CheckCircle className="w-5 h-5" /></button>
                                                      ) : null}
                                                      <button onClick={() => setEditEnrollment(enr)} className="p-1.5 rounded-md border border-amber-200/70 hover:border-amber-300 hover:bg-amber-100 text-amber-600 transition-all" title="Éditer / Compléter"><Pencil className="w-5 h-5" /></button>
                                                      <button onClick={() => handleReEnroll(enr)} className="p-1.5 rounded-md border border-indigo-200/70 hover:border-indigo-300 hover:bg-indigo-100 text-indigo-600 transition-all" title="Réinscrire"><RotateCcw className="w-5 h-5" /></button>
                                                      {/* ⭐ Toggle Nouvel/Ancien élève — impacte les frais */}
                                                      {enr.enrollmentType === 'NEW' ? (
                                                        <button
                                                          onClick={() => handleToggleEnrollmentType(enr, 'REPEAT')}
                                                          className="p-1.5 rounded-md border border-amber-200/70 hover:border-amber-300 hover:bg-amber-100 text-amber-600 transition-all"
                                                          title="Marquer comme ancien élève (frais de réinscription)"
                                                        ><RefreshCw className="w-5 h-5" /></button>
                                                      ) : (
                                                        <button
                                                          onClick={() => handleToggleEnrollmentType(enr, 'NEW')}
                                                          className="p-1.5 rounded-md border border-blue-200/70 hover:border-blue-300 hover:bg-blue-100 text-blue-600 transition-all"
                                                          title="Marquer comme nouvel élève (frais d'inscription)"
                                                        ><UserPlus className="w-5 h-5" /></button>
                                                      )}
                                                      <button
                                                        onClick={() => router.push(`/app/finance/accounts?studentId=${enr.student.id}`)}
                                                        className="p-1.5 rounded-md border border-emerald-200/70 hover:border-emerald-300 hover:bg-emerald-100 text-emerald-600 transition-all"
                                                        title="Régime & Finance"
                                                      ><DollarSign className="w-5 h-5" /></button>
                                                      {/* ⭐ Supprimer (seulement si PRE_REGISTERED ou ADMITTED) */}
                                                      {(enr.status === 'PRE_REGISTERED' || enr.status === 'ADMITTED') && (
                                                        <button
                                                          onClick={() => handleDeleteStudent(enr)}
                                                          className="p-1.5 rounded-md border border-red-200/70 hover:border-red-300 hover:bg-red-100 text-red-600 transition-all"
                                                          title="Supprimer définitivement"
                                                        ><Trash2 className="w-5 h-5" /></button>
                                                      )}
                                                    </div>
                                                  </div>
                                                );
                                              })}
                                            </div>
                                          )}
                                        </motion.div>
                                      )}
                                    </AnimatePresence>
                                  </div>
                                );
                              })}
                            </div>
                          )}
                        </motion.div>
                      )}
                    </AnimatePresence>
                  </div>
                );
              })}
            </div>
          )}
        </div>
      </div>

      {/* ─── MODAL : Nouvelle inscription ─── */}
      <FormModal title="Nouvelle inscription" isOpen={isCreateModalOpen} onClose={() => setIsCreateModalOpen(false)} size="xl" actions={null}>
        <StudentEnrollmentForm
          onSubmit={(data) => runInscriptionSubmission(data, false)}
          onCancel={() => setIsCreateModalOpen(false)}
        />
      </FormModal>

      {/* ─── ⭐ 2026-11-17 — MODAL : Anti-doublon (conflit d'identité détecté) ─── */}
      {duplicateConflict && (
        <div
          className="fixed inset-0 z-[220] bg-black/60 backdrop-blur-sm flex items-center justify-center p-4"
          onClick={() => {
            if (!duplicateRetryInProgress) setDuplicateConflict(null);
          }}
        >
          <div
            className="bg-white rounded-2xl shadow-2xl w-full max-w-lg max-h-[85vh] overflow-hidden flex flex-col"
            onClick={(e) => e.stopPropagation()}
          >
            <div className={`px-5 py-4 border-b ${duplicateConflict.strong ? 'border-red-100 bg-red-50' : 'border-amber-100 bg-amber-50'}`}>
              <h3 className={`text-base font-bold flex items-center gap-2 ${duplicateConflict.strong ? 'text-red-800' : 'text-amber-800'}`}>
                {duplicateConflict.strong ? '⛔ Doublon confirmé — inscription refusée' : '⚠️ Élève homonyme détecté'}
              </h3>
              <p className="text-sm mt-1 text-slate-600">{duplicateConflict.message}</p>
            </div>

            <div className="px-5 py-4 overflow-y-auto space-y-2">
              {duplicateConflict.duplicates.map((d: any) => (
                <div key={d.studentId} className="border border-slate-200 rounded-lg p-3 text-sm space-y-1">
                  <p className="font-semibold text-slate-800">
                    {d.lastName} {d.firstName}
                    {d.matricule ? <span className="text-slate-500 font-normal"> · matricule {d.matricule}</span> : null}
                  </p>
                  <p className="text-xs text-slate-600">
                    {d.dateOfBirth ? `Né(e) le ${d.dateOfBirth}` : 'Date de naissance non renseignée'}
                    {d.enrolledThisYear?.className
                      ? ` · inscrit cette année en « ${d.enrolledThisYear.className} » (${d.enrolledThisYear.enrollmentStatus})`
                      : d.lastEnrollment
                        ? ` · dernière inscription ${d.lastEnrollment.yearName ?? '—'} (${d.lastEnrollment.className ?? '—'})`
                        : ''}
                  </p>
                </div>
              ))}
              <p className="text-xs text-slate-500 pt-1">
                {duplicateConflict.strong
                  ? "L'inscription d'un élève déjà présent est bloquée : réutilisez sa fiche existante (réinscription ou changement de classe)."
                  : "Si le formulaire papier confirme qu'il s'agit bien d'un AUTRE enfant (date de naissance différente), poursuivez ; sinon annulez et retrouvez sa fiche."}
              </p>
            </div>

            <div className="px-5 py-4 bg-slate-50 border-t border-slate-100 flex justify-end gap-2">
              <button
                onClick={() => setDuplicateConflict(null)}
                disabled={duplicateRetryInProgress}
                className="px-4 py-2 text-sm font-semibold text-slate-600 hover:bg-slate-200 rounded-lg transition disabled:opacity-50"
              >
                {duplicateConflict.strong ? 'Fermer' : 'Annuler l\u2019inscription'}
              </button>
              {!duplicateConflict.strong && (
                <button
                  onClick={async () => {
                    if (!duplicateConflict?.data) return;
                    setDuplicateRetryInProgress(true);
                    try {
                      await runInscriptionSubmission(duplicateConflict.data, true);
                    } catch {
                      /* déjà géré (toast + wizard) */
                    } finally {
                      setDuplicateRetryInProgress(false);
                      setDuplicateConflict(null);
                    }
                  }}
                  disabled={duplicateRetryInProgress}
                  className="px-4 py-2 text-sm font-bold text-white bg-amber-600 hover:bg-amber-700 rounded-lg transition disabled:opacity-50"
                >
                  {duplicateRetryInProgress ? 'Inscription en cours…' : "C'est un autre enfant — poursuivre l'inscription"}
                </button>
              )}
            </div>
          </div>
        </div>
      )}

      {/* ─── MODAL : Réinscription individuelle ─── */}
      {reEnrollStudent && (
        <div className="fixed inset-0 z-50 bg-black/50 backdrop-blur-sm flex items-center justify-center p-4" onClick={() => setReEnrollStudent(null)}>
          <div className="bg-white rounded-2xl shadow-2xl w-full max-w-md overflow-hidden" onClick={e => e.stopPropagation()}>
            <div className="px-5 py-4 border-b border-slate-100">
              <h3 className="text-base font-bold text-slate-800">Réinscrire l'élève</h3>
              <p className="text-sm text-slate-500 mt-1">{reEnrollStudent.student.firstName} {reEnrollStudent.student.lastName}</p>
            </div>
            <div className="px-5 py-4 space-y-3">
              <p className="text-xs text-slate-500">Sélectionnez la classe cible pour l'année {academicYear?.name} :</p>
              <select className="w-full px-3 py-2 border border-slate-200 rounded-lg text-sm focus:outline-none focus:ring-2 focus:ring-blue-500" defaultValue={reEnrollStudent.class?.id}>
                {classes.map(cls => <option key={cls.id} value={cls.id}>{cls.name}</option>)}
              </select>
            </div>
            <div className="px-5 py-4 bg-slate-50 flex justify-end gap-2">
              <button onClick={() => setReEnrollStudent(null)} className="px-4 py-2 text-sm font-semibold text-slate-600 hover:bg-slate-200 rounded-lg transition">Annuler</button>
              <button
                onClick={(e) => {
                  const select = (e.currentTarget.closest('.bg-white')?.querySelector('select') as HTMLSelectElement);
                  if (select) confirmReEnroll(select.value);
                }}
                className="px-4 py-2 text-sm font-bold text-white bg-indigo-600 hover:bg-indigo-700 rounded-lg transition"
              >Confirmer la réinscription</button>
            </div>
          </div>
        </div>
      )}

      {/* ─── MODAL : Réinscription massive ─── */}
      {bulkReEnrollOpen && (
        <div className="fixed inset-0 z-50 bg-black/50 backdrop-blur-sm flex items-center justify-center p-4" onClick={() => setBulkReEnrollOpen(false)}>
          <div className="bg-white rounded-2xl shadow-2xl w-full max-w-2xl max-h-[80vh] overflow-hidden flex flex-col" onClick={e => e.stopPropagation()}>
            <div className="px-5 py-4 border-b border-slate-100">
              <h3 className="text-base font-bold text-slate-800">Réinscription massive</h3>
              <p className="text-sm text-slate-500">Sélectionnez les élèves à réinscrire et l'année cible</p>
            </div>
            <div className="px-5 py-4 border-b border-slate-100">
              <label className="block text-xs font-semibold text-slate-700 mb-1.5">Année cible</label>
              <select value={bulkTargetYear} onChange={e => setBulkTargetYear(e.target.value)} className="w-full px-3 py-2 border border-slate-200 rounded-lg text-sm focus:outline-none focus:ring-2 focus:ring-blue-500">
                <option value="">— Sélectionner —</option>
                {academicYears.map(y => <option key={y.id} value={y.id}>{y.name}</option>)}
              </select>
            </div>
            <div className="flex-1 overflow-y-auto px-5 py-2">
              <p className="text-xs text-slate-500 mb-2">{selectedForBulk.size} élève(s) sélectionné(s)</p>
              {/* ⭐ FIX 2026-11-18 : inscriptions EN COURS uniquement — les abandons
                  ne se réinscrivent pas ici (flux dédié « Réintégrer » dans l'onglet
                  Sorties & Abandons). */}
              {activeEnrollments.map(enr => (
                <label key={enr.id} className="flex items-center gap-3 py-1.5 px-2 hover:bg-slate-50 rounded-lg cursor-pointer">
                  <input type="checkbox" checked={selectedForBulk.has(enr.student.id)} onChange={() => toggleBulkSelection(enr.student.id)} className="w-4 h-4 rounded border-slate-300 text-blue-600 focus:ring-blue-500" />
                  <span className="text-sm text-slate-700 flex-1">{enr.student.lastName.toUpperCase()} {enr.student.firstName}</span>
                  <span className="text-[10px] text-slate-400">{enr.class?.name || '—'}</span>
                </label>
              ))}
            </div>
            <div className="px-5 py-4 bg-slate-50 flex justify-end gap-2">
              <button onClick={() => setBulkReEnrollOpen(false)} className="px-4 py-2 text-sm font-semibold text-slate-600 hover:bg-slate-200 rounded-lg transition">Annuler</button>
              <button onClick={handleBulkReEnroll} disabled={isProcessingBulk || selectedForBulk.size === 0 || !bulkTargetYear} className="px-4 py-2 text-sm font-bold text-white bg-indigo-600 hover:bg-indigo-700 rounded-lg transition disabled:opacity-50">
                {isProcessingBulk ? 'Traitement...' : `Réinscrire ${selectedForBulk.size} élève(s)`}
              </button>
            </div>
          </div>
        </div>
      )}

      {/* ─── MODAL : Visualisation PDF liste de classe ───
          Réutilise le même DocumentPreviewModal que l'onglet Admission.
          Le PDF est généré côté backend, retourné comme blob URL, et affiché
          dans une iframe. Les boutons Télécharger + Ouvrir sont intégrés au modal. */}
      {previewClassPdf && (
        <DocumentPreviewModal
          doc={previewClassPdf}
          onClose={() => setPreviewClassPdf(null)}
        />
      )}

      {/* ─── MODAL : Éditer / Compléter une inscription ─── */}
      {editEnrollment && academicYear && schoolLevel && (
        <FormModal
          title="Éditer / Compléter l'inscription"
          isOpen={!!editEnrollment}
          onClose={() => setEditEnrollment(null)}
          size="xl"
          actions={null}
        >
          <StudentEnrollmentForm
            academicYearId={academicYear.id}
            schoolLevelId={schoolLevel.schoolLevelId || (schoolLevel.id !== 'ALL' ? schoolLevel.id : undefined)}
            // ⭐ nov. 2026 — pas d'étape « comptes parents » en mode ÉDITION :
            // les comptes des responsables sans compte se créent dans l'onglet
            // Familles → sous-onglet « Création de compte ».
            showParentAccountStep={false}
            initialData={{
              // ⭐ 2026-12-29 — id de l'élève : permet au wizard de pré-remplir
              //    l'étape « Santé & Sport » via GET /students/:id/medical.
              studentId: editEnrollment.student.id,
              firstName: editEnrollment.student.firstName || '',
              lastName: editEnrollment.student.lastName || '',
              gender: (editEnrollment.student.gender as any) || '',
              dateOfBirth: editEnrollment.student.dateOfBirth || '',
              nationality: editEnrollment.student.nationality || '',
              placeOfBirth: editEnrollment.student.placeOfBirth || '',
              photoUrl: editEnrollment.student.photoUrl || '',
              npi: editEnrollment.student.npi || '',
              // ⭐ Priorité à academicClass.id (UUID AcademicClass — type attendu par le <select>)
              //    Fallback sur class.id (UUID classe physique — ancien format)
              classId: editEnrollment.academicClass?.id || editEnrollment.class?.id || '',
              // ⭐ Précharger enrollmentType (NEW/REPEAT) pour ne pas fausser l'UI
              enrollmentType: editEnrollment.enrollmentType || 'NEW',
              // Pré-remplir les guardians depuis les données existantes
              guardians: (editEnrollment.student.studentGuardians || []).map((sg: any) => ({
                id: sg.guardian?.id, // ⭐ Conserver l'ID pour détecter update vs create
                studentGuardianId: sg.id, // ⭐ ID de la junction pour PUT/DELETE
                firstName: sg.guardian?.firstName || '',
                lastName: sg.guardian?.lastName || '',
                phone: sg.guardian?.phone || '',
                email: sg.guardian?.email || '',
                address: sg.guardian?.address || '',
                relationship: sg.relationship || sg.guardian?.relationship || 'PÈRE',
                isPrimary: sg.isPrimary ?? false,
              })),
              address: editEnrollment.student.address || '',
            }}
            onSubmit={async (data) => {
              try {
                // Update des infos élève — ne PAS envoyer photoUrl (géré par uploadPhoto séparément)
                // Le backend UpdateStudentPrismaDto a forbidNonWhitelisted=true ; on n'envoie QUE
                // les champs whitelistés pour éviter tout 400 "property X should not exist".
                await studentsService.update(editEnrollment.student.id, {
                  firstName: data.student.firstName,
                  lastName: data.student.lastName,
                  dateOfBirth: data.student.dateOfBirth ? new Date(data.student.dateOfBirth).toISOString() : undefined,
                  gender: data.student.gender || undefined,
                  nationality: data.student.nationality || undefined,
                  placeOfBirth: data.student.placeOfBirth || undefined,
                  npi: data.student.npi || undefined,
                  address: data.student.address || undefined,
                  // ⚠️ PAS de photoUrl ici — la photo est uploadée via uploadPhoto (endpoint dédié)
                });
                // ⭐ 2026-12-29 — SANTÉ & SPORT (mode édition) : l'aptitude
                //    sportive EPS et les données médicales passent par le
                //    endpoint dédié PUT /students/:id/medical (même forme de
                //    payload que la création — aucune donnée perdue). En cas
                //    d'échec : erreur explicite (pas d'avalaison silencieuse).
                if (data.sportAptitude !== undefined || data.medical) {
                  try {
                    await studentsService.updateStudentMedical(editEnrollment.student.id, {
                      ...(data.sportAptitude !== undefined ? { sportAptitude: data.sportAptitude } : {}),
                      ...(data.sportAptitudeComment !== undefined ? { sportAptitudeComment: data.sportAptitudeComment } : {}),
                      ...(data.medical ? { medical: data.medical } : {}),
                    });
                  } catch (medicalErr: any) {
                    console.error('updateStudentMedical failed:', medicalErr?.message);
                    throw new Error(`Échec de l'enregistrement Santé & Sport: ${medicalErr?.message || 'Erreur inconnue'}`);
                  }
                }
                // Photo — 3 cas distincts (⭐ FIX 2026-09-23 « photo impossible à supprimer ») :
                //   1. SUPPRIMÉE par l'utilisateur (bouton ✕ du formulaire → photoUrl '')
                //      alors qu'une photo existait → DELETE côté serveur.
                //      Avant : aucun endpoint de suppression n'existait → l'ancienne
                //      photo restait en base à vie et réapparaissait sans cesse.
                //   2. NOUVELLE photo (data URL différente de l'existante) → upload.
                //      Avant : l'upload n'était jamais atteint car le PUT update
                //      plantait en 500 (TypeError « resolved » — corrigé par ailleurs).
                //   3. INCHANGÉE (photoUrl === photo d'origine) → RIEN (évite le
                //      re-upload systématique d'une data URL lourde à chaque sauvegarde).
                // ⭐ FIX (hérité) : ne pas avaler l'erreur silencieusement. Avant, le
                //    .catch() masquait les échecs et le toast affichait "succès"
                //    même si la photo n'était pas sauvegardée.
                const initialPhoto = editEnrollment.student.photoUrl || '';
                const submittedPhoto = data.student.photoUrl || '';
                if (!submittedPhoto && initialPhoto) {
                  // Cas 1 — suppression
                  try {
                    await studentsService.deletePhoto(editEnrollment.student.id);
                  } catch (photoErr: any) {
                    console.error('deletePhoto failed:', photoErr?.message);
                    throw new Error(`Échec de la suppression de la photo: ${photoErr?.message || 'Erreur inconnue'}`);
                  }
                } else if (submittedPhoto && submittedPhoto.startsWith('data:') && submittedPhoto !== initialPhoto) {
                  // Cas 2 — nouvelle photo
                  try {
                    await studentsService.uploadPhoto(editEnrollment.student.id, submittedPhoto);
                  } catch (photoErr: any) {
                    console.error('uploadPhoto failed:', photoErr?.message);
                    throw new Error(`Échec de l'upload de la photo: ${photoErr?.message || 'Erreur inconnue'}`);
                  }
                }
                // ⭐ FIX 2026-09-14 « modification ne complète pas le dossier » :
                //    L'ancien code appelait changeClass(data.classId) avec un UUID
                //    AcademicClass là où le backend attend un UUID de classe
                //    PHYSIQUE → violation FK avalée par un .catch() silencieux :
                //    la classe n'était jamais changée.
                //    Désormais on appelle l'endpoint idempotent repair-enrollment
                //    qui : met à jour la classe officielle, ré-affecte la section
                //    physique (règle « section unique »), génère le matricule
                //    manquant, passe le statut PRE_REGISTERED → ADMITTED, crée le
                //    dossier académique manquant et le compte financier avec ses
                //    imputations (cas des inscriptions interrompues par la connexion).
                const repair = await studentsService.repairEnrollment({
                  studentId: editEnrollment.student.id,
                  academicYearId: academicYear.id,
                  schoolLevelId:
                    (editEnrollment as any).schoolLevelId ||
                    schoolLevel?.schoolLevelId ||
                    (schoolLevel?.id && schoolLevel.id !== 'ALL' ? schoolLevel.id : undefined) ||
                    editEnrollment.student.schoolLevelId ||
                    undefined,
                  academicClassId: data.classId || undefined,
                  enrollmentType: data.enrollmentType,
                });
                if (repair?.repair?.actions?.length) {
                  toast({
                    title: '🔧 Inscription complétée',
                    description: repair.repair.actions.join(' · '),
                    variant: 'success',
                  });
                }
                // Guardians — distinguer nouveaux (POST) vs existants (PUT)
                // ⭐ Avant : on appelait addGuardians (POST) pour chaque guardian,
                //    y compris les existants — ce qui violait @@unique([studentId, guardianId])
                //    et échouait silencieusement. Maintenant on met à jour les existants.
                if (data.guardians?.length) {
                  // Récupérer la liste actuelle des studentGuardianIds pour détecter les suppressions
                  const existingStudentGuardianIds = (editEnrollment.student.studentGuardians || [])
                    .map((sg: any) => sg.id);
                  const keptStudentGuardianIds: string[] = [];

                  for (const g of data.guardians) {
                    if (!g.firstName?.trim() && !g.lastName?.trim()) continue;
                    if (g.id && g.studentGuardianId) {
                      // Guardian existant → PUT update
                      keptStudentGuardianIds.push(g.studentGuardianId);
                      await apiFetch(`/students/${editEnrollment.student.id}/guardians/${g.id}`, {
                        method: 'PUT',
                        body: {
                          firstName: g.firstName,
                          lastName: g.lastName,
                          phone: g.phone || null,
                          email: g.email || null,
                          address: g.address || null,
                        },
                      }).catch((e: any) => console.warn('updateGuardian:', e?.message));
                      // Update aussi la relation (relationship + isPrimary)
                      await apiFetch(`/students/${editEnrollment.student.id}/guardians/relation/${g.studentGuardianId}`, {
                        method: 'PUT',
                        body: {
                          relationship: g.relationship || 'PÈRE',
                          isPrimary: g.isPrimary ?? false,
                        },
                      }).catch((e: any) => console.warn('updateGuardianRelation:', e?.message));
                    } else {
                      // Nouveau guardian → POST
                      // ⭐ FIX : ne pas avaler l'erreur silencieusement. Avant, le
                      //    .catch() masquait les échecs (400 Bad Request) et le
                      //    toast affichait "succès" même si rien n'était sauvegardé.
                      try {
                        await studentsService.addGuardians(editEnrollment.student.id, {
                          guardians: [{
                            firstName: g.firstName, lastName: g.lastName,
                            relationship: g.relationship || 'GUARDIAN',
                            phone: g.phone || undefined, email: g.email || undefined,
                            address: g.address || undefined,
                            isPrimary: g.isPrimary ?? false,
                          }],
                        });
                      } catch (guardianErr: any) {
                        console.error('addGuardian failed:', guardianErr?.message);
                        throw new Error(`Échec de l'enregistrement du parent/tuteur: ${guardianErr?.message || 'Erreur inconnue'}`);
                      }
                    }
                  }

                  // Supprimer les guardians qui ne sont plus dans la liste
                  const toDelete = existingStudentGuardianIds.filter((id: string) => !keptStudentGuardianIds.includes(id));
                  for (const studentGuardianId of toDelete) {
                    await apiFetch(`/students/${editEnrollment.student.id}/guardians/${studentGuardianId}`, {
                      method: 'DELETE',
                    }).catch((e: any) => console.warn('deleteGuardian:', e?.message));
                  }
                }
                toast({ title: '✅ Inscription mise à jour', variant: 'success' });
                setEditEnrollment(null);
                loadData();
              } catch (e: any) {
                console.error('Erreur modification inscription:', e);
                toast({
                  title: "Erreur lors de la modification",
                  description: e?.message || 'Une erreur est survenue.',
                  variant: 'error',
                });
                throw e;
              }
            }}
            onCancel={() => setEditEnrollment(null)}
          />
        </FormModal>
      )}

      {/* ─── MODAL : Import en masse ─── */}
      <ImportElevesModal
        open={isImportModalOpen}
        onClose={() => setIsImportModalOpen(false)}
        onSuccess={() => {
          // ⭐ FIX 2026-09-23 : recharger la liste des inscriptions après import
          //    SANS window.location.reload() (qui détruisait tout l'état UI et
          //    forçait l'utilisateur à tout réouvrir). L'invalidation de la
          //    famille suffit — les listes se rafraîchissent en place.
          loadData();
        }}
      />

      {/* ─── FLUX POST-INSCRIPTION : Affectation (skippable) → Paiement ───
          Ouvert automatiquement juste après une inscription réussie. */}
      {postFlow && academicYear?.id && (
        <PostEnrollmentFlow
          flow={postFlow}
          academicYearId={academicYear.id}
          onClose={() => setPostFlow(null)}
          onRefresh={loadData}
        />
      )}

      {/* ⭐ MODAL PERSONNALISÉ — Suppression définitive d'un élève
          (fix 2026-09-14 : remplace les confirm()/prompt() génériques.
          Contexte complet de l'élève + confirmation par saisie « SUPPRIMER » +
          affichage de l'erreur DANS le modal si la suppression échoue). */}
      {deleteTarget && (
        <div
          className="fixed inset-0 z-[100] bg-black/50 backdrop-blur-sm flex items-center justify-center p-4 animate-in fade-in duration-200"
          onClick={(e) => {
            if (e.target === e.currentTarget && !isDeletingStudent) {
              setDeleteTarget(null);
              setDeleteError(null);
            }
          }}
        >
          <div
            className="bg-white rounded-2xl shadow-2xl border-2 border-red-200 w-full max-w-md overflow-hidden animate-in zoom-in-95 slide-in-from-bottom-4 duration-200 max-h-[calc(100dvh-2rem)] flex flex-col"
            role="dialog"
            aria-modal="true"
            aria-labelledby="delete-student-modal-title"
          >
            {/* Header */}
            <div className="bg-red-50 px-6 py-5 border-b border-red-200 flex items-start gap-4 shrink-0">
              <div className="shrink-0 w-12 h-12 rounded-xl bg-red-100 flex items-center justify-center">
                <ShieldAlert className="w-6 h-6 text-red-600" />
              </div>
              <div className="flex-1 min-w-0">
                <h2 id="delete-student-modal-title" className="text-lg font-bold text-slate-900 leading-tight">
                  Supprimer définitivement l'élève
                </h2>
                <p className="text-xs font-semibold text-slate-500 mt-0.5">
                  Suppression physique en base de données — irréversible
                </p>
              </div>
              {!isDeletingStudent && (
                <button
                  onClick={() => { setDeleteTarget(null); setDeleteError(null); }}
                  className="shrink-0 p-1 rounded-lg text-slate-400 hover:text-slate-600 hover:bg-white/60 transition-colors"
                  aria-label="Fermer"
                >
                  <X className="w-5 h-5" />
                </button>
              )}
            </div>

            {/* Body */}
            <div className="px-6 py-5 space-y-4 overflow-y-auto">
              {(() => {
                const s = deleteTarget.student;
                const fullName = `${s.firstName} ${s.lastName}`.trim();
                const initials = `${s.firstName?.[0] ?? ''}${s.lastName?.[0] ?? ''}`.toUpperCase() || '—';
                const statusLabel: Record<string, string> = {
                  PRE_REGISTERED: 'Pré-inscrit',
                  ADMITTED: 'Admis',
                };
                return (
                  <>
                    {/* Carte élève */}
                    <div className="rounded-xl border border-red-200 bg-red-50/50 p-4 space-y-3">
                      <div className="flex items-center gap-3">
                        <div className="w-10 h-10 rounded-full bg-blue-100 text-blue-700 flex items-center justify-center text-xs font-bold shrink-0">
                          {initials}
                        </div>
                        <div className="min-w-0">
                          <p className="font-bold text-gray-900 text-sm truncate">{fullName}</p>
                          <p className="text-xs text-gray-500 truncate">
                            {s.matricule || s.studentCode || 'sans matricule'}
                          </p>
                        </div>
                      </div>
                      <div className="grid grid-cols-2 gap-2">
                        <div className="bg-white/70 rounded-lg px-2.5 py-1.5">
                          <p className="text-[10px] font-bold text-gray-400 uppercase tracking-wide">Classe</p>
                          <p className="font-semibold text-gray-800 text-xs">
                            {deleteTarget.academicClass?.name || deleteTarget.class?.name || 'Non affectée'}
                          </p>
                        </div>
                        <div className="bg-white/70 rounded-lg px-2.5 py-1.5">
                          <p className="text-[10px] font-bold text-gray-400 uppercase tracking-wide">Statut</p>
                          <p className="font-semibold text-gray-800 text-xs">
                            {statusLabel[deleteTarget.status] || deleteTarget.status}
                          </p>
                        </div>
                      </div>
                    </div>

                    {/* Impact détaillé */}
                    <div className="bg-slate-50 rounded-lg p-3 border border-slate-200">
                      <p className="text-[10px] font-bold text-slate-500 uppercase tracking-wider mb-2">
                        Seront supprimés définitivement
                      </p>
                      <ul className="space-y-1.5 text-xs text-slate-700">
                        <li className="flex items-center gap-2"><Trash2 className="w-3.5 h-3.5 text-red-500 shrink-0" />L'inscription et le dossier académique de l'année</li>
                        <li className="flex items-center gap-2"><Trash2 className="w-3.5 h-3.5 text-red-500 shrink-0" />Le compte financier et ses imputations (aucun paiement enregistré)</li>
                        <li className="flex items-center gap-2"><Trash2 className="w-3.5 h-3.5 text-red-500 shrink-0" />Les photos, responsables (parents/tuteurs) et toutes les données liées</li>
                      </ul>
                    </div>

                    {/* Cas d'usage — inscription interrompue */}
                    <div className="flex items-start gap-2.5 rounded-lg bg-blue-50 border border-blue-200 p-3">
                      <Info className="w-4 h-4 text-blue-500 shrink-0 mt-0.5" />
                      <p className="text-xs text-blue-800 leading-relaxed">
                        Ce bouton sert notamment à <strong>reprendre une inscription interrompue</strong>
                        (connexion instable) : supprimez le dossier incomplet puis refaites
                        l'inscription. Pour un élève déjà validé, utilisez plutôt le retrait.
                      </p>
                    </div>
                  </>
                );
              })()}

              {/* Erreur — affichée dans le modal pour être lue calmement */}
              {deleteError && (
                <div className="flex items-start gap-2.5 rounded-lg bg-red-50 border border-red-300 p-3">
                  <AlertCircle className="w-4 h-4 text-red-600 shrink-0 mt-0.5" />
                  <div className="text-xs text-red-700">
                    <p className="font-bold">La suppression a échoué</p>
                    <p className="leading-relaxed mt-0.5">{deleteError}</p>
                  </div>
                </div>
              )}

              {/* Confirmation par saisie */}
              <div>
                <label className="block text-xs font-bold text-slate-700 mb-1.5 uppercase tracking-wider">
                  Pour confirmer, tapez : <span className="text-red-600">SUPPRIMER</span>
                </label>
                <input
                  type="text"
                  value={deleteConfirmText}
                  onChange={(e) => setDeleteConfirmText(e.target.value)}
                  autoFocus
                  disabled={isDeletingStudent}
                  placeholder="SUPPRIMER"
                  className={`w-full px-3 py-2 text-sm border-2 rounded-lg focus:outline-none focus:ring-2 transition-colors ${
                    deleteConfirmText.trim() === 'SUPPRIMER'
                      ? 'border-red-500 focus:ring-red-500 bg-red-50'
                      : 'border-slate-300 focus:ring-blue-500'
                  }`}
                  onKeyDown={(e) => {
                    if (e.key === 'Enter' && deleteConfirmText.trim() === 'SUPPRIMER' && !isDeletingStudent) {
                      handleDeleteStudentConfirmed();
                    }
                  }}
                />
                <p className="text-[10px] text-slate-500 mt-1">
                  Le bouton de confirmation sera activé uniquement quand vous aurez tapé le texte exact.
                </p>
              </div>

              {/* Avertissement irréversibilité */}
              <div className="bg-red-50 text-red-800 rounded-lg p-3 border border-red-200 text-xs flex items-start gap-2">
                <AlertCircle className="w-4 h-4 shrink-0 mt-0.5" />
                <div>
                  <strong>Action irréversible.</strong> Les données supprimées ne peuvent pas
                  être récupérées. La saisie du texte de confirmation est obligatoire.
                </div>
              </div>
            </div>

            {/* Footer */}
            <div className="px-6 py-4 bg-slate-50 border-t border-slate-200 flex items-center justify-end gap-2 shrink-0">
              <button
                onClick={() => { setDeleteTarget(null); setDeleteError(null); }}
                disabled={isDeletingStudent}
                className="px-4 py-2 text-sm font-semibold text-slate-700 bg-white border border-slate-300 rounded-lg hover:bg-slate-100 transition-colors disabled:opacity-50"
              >
                Annuler
              </button>
              <button
                onClick={handleDeleteStudentConfirmed}
                disabled={deleteConfirmText.trim() !== 'SUPPRIMER' || isDeletingStudent}
                className="inline-flex items-center gap-2 px-4 py-2 text-sm font-bold text-white bg-red-600 hover:bg-red-700 rounded-lg transition-all disabled:opacity-40 disabled:cursor-not-allowed shadow-sm"
              >
                {isDeletingStudent ? <Loader2 className="w-4 h-4 animate-spin" /> : <Trash2 className="w-4 h-4" />}
                {isDeletingStudent ? 'Suppression...' : 'Supprimer définitivement'}
              </button>
            </div>
          </div>
        </div>
      )}

      {/* ⭐ MODAL personnalisé pour actions multiples (remplace confirm()/prompt()) */}
      {bulkModal && (
        <BulkActionModal
          isOpen={!!bulkModal}
          type={bulkModal.type}
          title={bulkModal.title}
          message={bulkModal.message}
          confirmText={bulkModal.confirmText}
          confirmLabel={bulkModal.confirmLabel}
          cancelLabel="Annuler"
          isProcessing={isProcessingBulk}
          selectedCount={selectedForBulk.size}
          onCancel={() => {
            if (!isProcessingBulk) setBulkModal(null);
          }}
          onConfirm={async () => {
            if (bulkModal.action === 'old') {
              await handleBulkMarkAsOld();
            } else if (bulkModal.action === 'new') {
              await handleBulkMarkAsNew();
            } else if (bulkModal.action === 'delete') {
              await handleBulkDelete();
            }
          }}
        />
      )}
    </>
  );
}
