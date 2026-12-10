'use client';

/**
 * ============================================================================
 * MODULE EXAMENS — Demandes de déverrouillage (TABLEAU)
 * ============================================================================
 *
 * ⭐ REFAONTE 2026-12-11 (retours promoteur) — REGROUPEMENT PAR CLASSE :
 *
 *   1. LA CLASSE EST L'EN-TÊTE DU TABLEAU — plus de colonne « Classe »
 *      répétée sur chaque ligne. Chaque classe est une section : un bandeau
 *      d'en-tête (nom de la classe + nombre de demandes + actions rapides
 *      « Déverrouiller (n) » / « Rejeter (n) » limitées à cette classe) ;
 *      en DÉPLIANT la classe on voit le tableau des demandes de cette
 *      classe seule (No · Évaluation · Matière · Enseignant · Élèves ·
 *      Motif · Statut · Demandée le · Action). Boutons « Tout déplier » /
 *      « Tout replier ».
 *
 *   2. ACTIONS GLOBALES — « Tout déverrouiller » et « Tout rejeter »
 *      (toutes classes) restent disponibles dans la barre au-dessus des
 *      sections, avec le champ commentaire (optionnel à l'approbation,
 *      obligatoire au rejet ≥ 5 caractères).
 *
 *   3. TOUS LES BOUTONS DIAGNOSTIQUÉS — chaque action affiche le message
 *      d'erreur EXACT renvoyé par le serveur (statut HTTP inclus) au lieu
 *      d'un générique « Erreur » ; un traitement de masse qui échoue
 *      partiellement est signalé en erreur avec le détail par demande.
 *
 *   4. COLONNE « ENSEIGNANT » — le nom de l'enseignant À QUI LA CLASSE A ÉTÉ
 *      AFFECTÉE (teacher_class_assignments, renvoyé par le backend via
 *      assignedTeacherFirstName/LastName) et NON le user connecté.
 *
 *   5. FIN DU CLIGNOTEMENT — le tableau ne « clignote » plus :
 *      - le loader plein écran n'apparaît QU'au premier chargement ; les
 *        rechargements suivants sont silencieux (le tableau reste monté) ;
 *      - les deps de loadRequests sont des PRIMITIVES (schoolLevelUuid est
 *        une string mémoïsée, plus la référence du tableau availableLevels
 *        qui change d'identité à chaque cycle React Query → refetch en boucle
 *        → clignotement à fréquence régulière) ;
 *      - la valeur du contexte ExamScope est mémoïsée dans layout.tsx.
 * ============================================================================
 */

import { useState, useEffect, useCallback, useMemo, useRef } from 'react';
import {
  Lock, Unlock, Check, X, Clock, RefreshCw,
  Loader2, ShieldCheck, Users, BookOpen, ListChecks,
  ChevronDown, ChevronUp,
} from 'lucide-react';
import { ModuleContainer } from '@/components/modules/blueprint';
import { EXAMS_SUB_MODULES } from '../sub-modules';
import { useExamSubModules, useExamScope } from '../layout';
import { useSchoolLevel } from '@/hooks/useSchoolLevel';
import { useConfirmDialog } from '@/components/ui/confirm-dialog';
import apiClient from '@/lib/api/client';
import { toastSuccess, toastError } from '@/lib/toast/toast-helpers';
import { cn } from '@/lib/utils';
import { format } from 'date-fns';
import { fr } from 'date-fns/locale';

interface UnlockRequest {
  id: string;
  evaluationId: string;
  reason: string;
  status: 'PENDING' | 'APPROVED' | 'REJECTED';
  requestedById: string;
  // ⭐ V1 audit — le backend renvoie requestedBy*/reviewedBy* (et NON
  //    requester*/reviewer* comme avant). On accepte les deux formes.
  requesterFirstName?: string;
  requesterLastName?: string;
  requestedByFirstName?: string;
  requestedByLastName?: string;
  // ⭐ 2026-12-10 — Enseignant affecté à la classe (LATERAL join backend)
  assignedTeacherFirstName?: string;
  assignedTeacherLastName?: string;
  reviewedById?: string;
  reviewerFirstName?: string;
  reviewerLastName?: string;
  reviewedByFirstName?: string;
  reviewedByLastName?: string;
  reviewComment?: string;
  reviewedAt?: string;
  createdAt: string;
  evaluationTypeName?: string;
  className?: string;
  subjectName?: string;
  periodName?: string;
  studentIds?: string[];
  subjectIds?: string[];
  studentNames?: string;
  subjectNames?: string;
}

const STATUS_CONFIG = {
  PENDING: {
    label: 'En attente',
    badge: 'bg-amber-100 text-amber-700 border-amber-200',
    dot: 'bg-amber-500',
  },
  APPROVED: {
    label: 'Approuvée',
    badge: 'bg-emerald-100 text-emerald-700 border-emerald-200',
    dot: 'bg-emerald-500',
  },
  REJECTED: {
    label: 'Rejetée',
    badge: 'bg-red-100 text-red-700 border-red-200',
    dot: 'bg-red-500',
  },
};

type StatusFilter = 'PENDING' | 'ALL' | 'APPROVED' | 'REJECTED';

export default function UnlockRequestsPage() {
  const scopedSubModules = useExamSubModules(EXAMS_SUB_MODULES);
  const { availableLevels } = useSchoolLevel();
  const { levelCode: scopeLevel, language: scopeLang } = useExamScope();
  const { confirm, dialog: confirmDialog } = useConfirmDialog();
  const [requests, setRequests] = useState<UnlockRequest[]>([]);
  // ⭐ Anti-clignotement : `loading` (loader plein écran) n'est VRAI qu'au
  //    tout premier chargement ; ensuite on bascule sur `refreshing`
  //    (icône qui tourne dans l'en-tête) — le tableau reste monté.
  const [loading, setLoading] = useState(true);
  const [refreshing, setRefreshing] = useState(false);
  const [filter, setFilter] = useState<StatusFilter>('PENDING');
  const [actionLoading, setActionLoading] = useState<string | null>(null);
  const [bulkLoading, setBulkLoading] = useState<'approve' | 'reject' | null>(null);
  // ⭐ Bannière d'erreur (héritage 0c33f3c) : message explicite si le
  //    chargement échoue, au lieu d'un simple tableau vide.
  const [error, setError] = useState<string | null>(null);
  // ⭐ Commentaire partagé (barre d'actions) : optionnel pour l'approbation,
  //    obligatoire pour un rejet (unitaire OU global).
  const [comment, setComment] = useState('');

  // ─── Clé de niveau en PRIMITIVE (string) ──────────────────────────────────
  //    Avant : availableLevels (référence de tableau) figurait dans les deps
  //    de loadRequests → à chaque re-création du tableau par React Query /
  //    rafraîchissement de token, loadRequests était recréé → useEffect
  //    rechargé → setLoading(true) → le tableau était remplacé par le loader
  //    → CLIGNOTEMENT à fréquence régulière. Désormais la deps est une string
  //    stable : le contenu peut se re-créer, la clé reste identique.
  const schoolLevelUuid = useMemo(() => {
    const activeLevel = (availableLevels || []).find(
      (l: any) => (l.code || '').toUpperCase() === scopeLevel && l.id !== 'ALL',
    );
    // ⭐ Jamais la sentinelle 'ALL' (option virtuelle du sélecteur global) —
    //    403 AccessScopeGuard pour les profils restreints.
    const raw = activeLevel?.schoolLevelId || activeLevel?.id;
    return raw && raw !== 'ALL' ? String(raw) : '';
  }, [availableLevels, scopeLevel]);

  const loadRequests = useCallback(
    async (opts?: { silent?: boolean }) => {
      if (opts?.silent) {
        setRefreshing(true);
      } else {
        setLoading(true);
      }
      try {
        // ⭐ V10b — Isolation par niveau + piste linguistique : les demandes
        // de l'AUTRE piste (ex. Nursery EN en vue Maternelle FR) n'apparaissent
        // pas ici. « Toutes » n'envoie PAS status=ALL (valeur inexistante côté
        // backend → liste vide garantie).
        const params = new URLSearchParams();
        if (filter !== 'ALL') params.set('status', filter);
        if (schoolLevelUuid) params.set('schoolLevelId', schoolLevelUuid);
        if (scopeLang) params.set('language', scopeLang);

        const res = await apiClient.get(
          `/institutional-exams/unlock-requests?${params.toString()}`,
        );
        const data = res.data;
        setRequests(Array.isArray(data) ? data : []);
        setError(null);
      } catch (err: any) {
        console.error('Erreur:', err);
        setError(
          err?.response?.data?.message ||
            err?.message ||
            'Impossible de charger les demandes de déverrouillage.',
        );
        setRequests([]);
      } finally {
        setLoading(false);
        setRefreshing(false);
      }
    },
    // ⭐ Toutes les deps sont des PRIMITIVES → référence stable.
    [filter, schoolLevelUuid, scopeLang],
  );

  useEffect(() => {
    loadRequests();
  }, [loadRequests]);

  // ⭐ FIX « la demande de déverrouillage est reçue plutôt tard » (héritage
  //    0c33f3c) — rafraîchissement automatique toutes les 30 s quand l'onglet
  //    est visible et qu'aucune action n'est en cours. ⭐ AMÉLIORATION
  //    CLIGNOTEMENT : le rafraîchissement est SILENCIEUX (loadRequests({
  //    silent: true })) — le tableau reste monté, seule l'icône Actualiser
  //    tourne. Avant, le timer rechargeait avec setLoading(true) → le
  //    tableau était remplacé par le loader toutes les 30 s → CLIGNOTEMENT.
  const loadRef = useRef(loadRequests);
  const actionLoadingRef = useRef(actionLoading);
  const bulkLoadingRef = useRef(bulkLoading);
  useEffect(() => { loadRef.current = loadRequests; }, [loadRequests]);
  useEffect(() => { actionLoadingRef.current = actionLoading; }, [actionLoading]);
  useEffect(() => { bulkLoadingRef.current = bulkLoading; }, [bulkLoading]);
  useEffect(() => {
    const id = setInterval(() => {
      if (
        typeof document !== 'undefined' &&
        document.visibilityState === 'visible' &&
        !actionLoadingRef.current &&
        !bulkLoadingRef.current
      ) {
        loadRef.current({ silent: true });
      }
    }, 30_000);
    return () => clearInterval(id);
  }, []);

  // ─── Actions unitaires ────────────────────────────────────────────────────

  // ⭐ 2026-12-11 — Message d'erreur EXACT du serveur (statut HTTP inclus) :
  //    chaque bouton (déverrouiller / rejeter / traitements de masse) affiche
  //    désormais la vraie cause (403 périmètre, 400 statut, 404 demande déjà
  //    traitée…) au lieu d'un générique « Erreur ».
  const apiErrorMessage = (err: any): string => {
    const raw = err?.response?.data?.message || err?.response?.data?.error;
    const msg = Array.isArray(raw) ? raw.join(' · ') : (typeof raw === 'string' && raw) || err?.message || 'Erreur inconnue';
    const status = err?.response?.status;
    return status ? `[${status}] ${msg}` : msg;
  };

  const handleApprove = async (requestId: string) => {
    setActionLoading(requestId);
    try {
      await apiClient.patch(
        `/institutional-exams/unlock-requests/${requestId}/approve`,
        { reviewComment: comment.trim() || undefined },
      );
      toastSuccess(
        'Demande approuvée',
        { description: "L'enseignant peut maintenant modifier les notes." },
      );
      loadRequests({ silent: true });
    } catch (err: any) {
      console.error('[unlock-requests] approve failed:', err?.response?.data || err);
      toastError('Déverrouillage impossible', { description: apiErrorMessage(err) });
    } finally {
      setActionLoading(null);
    }
  };

  const handleReject = async (requestId: string) => {
    if (!comment || comment.trim().length < 5) {
      toastError(
        'Motif requis',
        {
          description:
            'Saisissez un motif de rejet dans le champ commentaire (min. 5 caractères).',
        },
      );
      return;
    }
    setActionLoading(requestId);
    try {
      await apiClient.patch(
        `/institutional-exams/unlock-requests/${requestId}/reject`,
        { reviewComment: comment.trim() },
      );
      toastSuccess('Demande rejetée', { description: '' });
      loadRequests({ silent: true });
    } catch (err: any) {
      console.error('[unlock-requests] reject failed:', err?.response?.data || err);
      toastError('Rejet impossible', { description: apiErrorMessage(err) });
    } finally {
      setActionLoading(null);
    }
  };

  // ─── Actions GLOBALES (séquentielles côté backend) ────────────────────────

  const pendingRequests = useMemo(
    () => requests.filter((r) => r.status === 'PENDING'),
    [requests],
  );
  const pendingCount = pendingRequests.length;

  // ⭐ 2026-12-11 — Traitement de masse GÉNÉRALISÉ : toutes les demandes
  //    (bouton global) OU uniquement celles d'UNE classe (bouton de l'en-tête
  //    de classe). Même endpoint bulk-approve/bulk-reject séquentiel.
  const runBulk = async (
    ids: string[],
    kind: 'approve' | 'reject',
    label: string,
  ): Promise<boolean> => {
    if (ids.length === 0 || bulkLoading) return false;
    if (kind === 'reject' && (!comment || comment.trim().length < 5)) {
      toastError(
        'Motif requis',
        {
          description:
            "Saisissez un motif de rejet dans le champ commentaire (min. 5 caractères) — il sera appliqué à toutes les demandes.",
        },
      );
      return false;
    }
    const ok = await (kind === 'approve'
      ? confirm.warning(
          `Déverrouiller ${label} (${ids.length} demande${ids.length > 1 ? 's' : ''} en attente) ? ` +
            'Chaque évaluation concernée sera rouverte : les enseignants pourront corriger leurs notes.',
          'Tout déverrouiller',
        )
      : confirm.danger(
          `Rejeter ${label} (${ids.length} demande${ids.length > 1 ? 's' : ''} en attente) ? ` +
            'Les évaluations resteront verrouillées et les enseignants seront informés du motif.',
          'Tout rejeter',
        ));
    if (!ok) return false;
    setBulkLoading(kind);
    try {
      const res = await apiClient.post(
        `/institutional-exams/unlock-requests/${kind === 'approve' ? 'bulk-approve' : 'bulk-reject'}`,
        {
          ids,
          reviewComment: kind === 'reject' ? comment.trim() : (comment.trim() || undefined),
        },
      );
      const d = res.data || {};
      const doneCount = kind === 'approve' ? (d.approvedCount ?? 0) : (d.rejectedCount ?? 0);
      const failedCount = d.failedCount ?? 0;
      const skippedCount = d.skippedCount ?? 0;
      if (failedCount > 0) {
        // ⭐ Échec partiel/total — détail EXACT par demande au lieu d'un
        //    faux succès.
        const details: string[] = Array.isArray(d.failed)
          ? d.failed.slice(0, 3).map((f: any) => `${(f.id || '').slice(0, 8)}… : ${f.error || '?'}`)
          : [];
        toastError(`${label} — échec partiel`, {
          description:
            `${doneCount} traitée(s) · ${failedCount} échec(s)` +
            (skippedCount > 0 ? ` · ${skippedCount} ignorée(s)` : '') +
            (details.length ? ` — ${details.join(' | ')}` : ''),
        });
      } else {
        const parts = [`${doneCount} demande(s) ${kind === 'approve' ? 'approuvée(s)' : 'rejetée(s)'}`];
        if (skippedCount > 0) parts.push(`${skippedCount} ignorée(s)`);
        toastSuccess(
          kind === 'approve' ? 'Déverrouillage terminé' : 'Rejet terminé',
          { description: parts.join(' · ') },
        );
      }
      loadRequests({ silent: true });
      return failedCount === 0;
    } catch (err: any) {
      console.error(`[unlock-requests] bulk-${kind} failed:`, err?.response?.data || err);
      toastError('Action impossible', { description: apiErrorMessage(err) });
      return false;
    } finally {
      setBulkLoading(null);
    }
  };

  const handleBulkApprove = () => runBulk(pendingRequests.map((r) => r.id), 'approve', 'toutes les demandes');
  const handleBulkReject = () => runBulk(pendingRequests.map((r) => r.id), 'reject', 'toutes les demandes');

  const displayed = requests;

  // ─── REGROUPEMENT PAR CLASSE (2026-12-11) ─────────────────────────────────
  //    La classe est l'EN-TÊTE du tableau (plus de colonne répétée sur chaque
  //    ligne). Déplier une classe révèle le tableau des demandes de cette
  //    classe seule. Sections triées par nom de classe (locale FR).
  const classGroups = useMemo(() => {
    const map = new Map<string, UnlockRequest[]>();
    displayed.forEach((r) => {
      const key = r.className || 'Sans classe';
      if (!map.has(key)) map.set(key, []);
      map.get(key)!.push(r);
    });
    return Array.from(map.entries()).sort((a, b) =>
      a[0].localeCompare(b[0], 'fr'),
    );
  }, [displayed]);

  // Sections dépliées : une classe dépliée révèle son tableau.
  // Par défaut TOUTES les classes sont dépliées (l'information est visible
  // d'emblée) — « Tout replier » permet un aperçu compact par classe.
  const [collapsedClasses, setCollapsedClasses] = useState<Set<string>>(new Set());
  const toggleClass = (className: string) => {
    setCollapsedClasses((prev) => {
      const next = new Set(prev);
      if (next.has(className)) next.delete(className);
      else next.add(className);
      return next;
    });
  };
  const allCollapsed =
    classGroups.length > 0 && classGroups.every(([name]) => collapsedClasses.has(name));
  const expandAll = () => setCollapsedClasses(new Set());
  const collapseAll = () => setCollapsedClasses(new Set(classGroups.map(([name]) => name)));

  const teacherName = (req: UnlockRequest) => {
    const first = req.assignedTeacherFirstName || '';
    const last = req.assignedTeacherLastName || '';
    const full = `${first} ${last}`.trim();
    return full || '—';
  };

  return (
    <ModuleContainer
      subModules={{ modules: scopedSubModules, activeModuleId: 'unlock-requests' }}
      content={{
        layout: 'full',
        children: (
          <div className="space-y-4">
            {confirmDialog}

            {/* En-tête + info */}
            <div className="bg-blue-50 border border-blue-100 p-4 rounded-xl flex items-start gap-3">
              <Lock className="w-5 h-5 text-blue-600 flex-shrink-0 mt-0.5" />
              <div className="flex-1">
                <h4 className="text-sm font-bold text-blue-900">
                  Demandes de déverrouillage
                </h4>
                <p className="text-xs text-blue-700">
                  Lorsqu'un enseignant demande à modifier des notes déjà soumises, la
                  demande apparaît dans le tableau ci-dessous. Approuvez (unitairement
                  ou « Tout déverrouiller ») pour permettre la correction des notes.
                </p>
              </div>
              <button
                onClick={() => loadRequests({ silent: true })}
                disabled={refreshing || loading}
                className="flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-semibold text-blue-700 bg-white border border-blue-200 hover:bg-blue-100 transition-colors disabled:opacity-60"
              >
                <RefreshCw
                  className={cn('w-3.5 h-3.5', (refreshing || loading) && 'animate-spin')}
                />
                Actualiser
              </button>
            </div>

            {/* Filtres */}
            <div className="flex flex-wrap items-center gap-2">
              {(['PENDING', 'ALL', 'APPROVED', 'REJECTED'] as StatusFilter[]).map((f) => (
                <button
                  key={f}
                  onClick={() => setFilter(f)}
                  className={cn(
                    'px-3 py-1.5 rounded-lg text-xs font-medium transition-colors',
                    filter === f
                      ? 'bg-blue-600 text-white'
                      : 'bg-white text-gray-600 border border-gray-200 hover:bg-gray-50',
                  )}
                >
                  {f === 'PENDING'
                    ? 'En attente'
                    : f === 'ALL'
                      ? 'Toutes'
                      : f === 'APPROVED'
                        ? 'Approuvées'
                        : 'Rejetées'}
                </button>
              ))}
              {refreshing && (
                <span className="text-xs text-gray-400 flex items-center gap-1 ml-1">
                  <Loader2 className="w-3 h-3 animate-spin" />
                  Actualisation…
                </span>
              )}
            </div>

            {/* Erreur de chargement (héritage 0c33f3c) */}
            {error && !loading && (
              <div className="bg-red-50 border border-red-200 rounded-xl p-4 flex items-start gap-3">
                <ShieldCheck className="w-5 h-5 text-red-500 flex-shrink-0 mt-0.5" />
                <div className="flex-1">
                  <p className="text-sm font-bold text-red-800">
                    Impossible de charger les demandes
                  </p>
                  <p className="text-xs text-red-600 mt-0.5">{error}</p>
                </div>
                <button
                  onClick={() => loadRequests({ silent: true })}
                  className="px-3 py-1.5 rounded-lg text-xs font-semibold text-red-700 bg-white border border-red-200 hover:bg-red-100 transition-colors"
                >
                  Réessayer
                </button>
              </div>
            )}

            {/* ─── TABLEAU (style Saisie des notes) ─── */}
            {loading ? (
              <div className="flex items-center justify-center py-16">
                <Loader2 className="w-6 h-6 animate-spin text-blue-500" />
                <span className="ml-3 text-sm text-gray-500">Chargement…</span>
              </div>
            ) : displayed.length === 0 ? (
              <div className="bg-white rounded-xl border border-gray-200 shadow-sm p-10 text-center">
                <ShieldCheck className="w-12 h-12 text-gray-300 mx-auto mb-3" />
                <p className="text-gray-600 font-medium">
                  Aucune demande dans cette catégorie
                </p>
                <p className="text-sm text-gray-400 mt-1">
                  {filter === 'PENDING'
                    ? 'Les demandes de déverrouillage des enseignants apparaîtront ici.'
                    : 'Aucune demande avec ce statut.'}
                </p>
              </div>
            ) : (
              <div className="bg-white border-2 border-slate-800 rounded-xl overflow-hidden shadow-sm">
                {/* Bandeau titre du tableau (style registre Saisie des notes) */}
                <div className="bg-slate-800 text-white px-4 py-2.5 flex flex-wrap items-center justify-between gap-2">
                  <span className="font-black uppercase tracking-wider text-sm flex items-center gap-2">
                    <ListChecks className="w-4 h-4" />
                    Demandes de déverrouillage
                  </span>
                  <span className="flex items-center gap-2">
                    <span className="text-xs font-semibold text-slate-300">
                      {displayed.length} demande{displayed.length > 1 ? 's' : ''}
                      {pendingCount > 0 && ` · ${pendingCount} en attente`}
                    </span>
                    {/* ⭐ 2026-12-11 — Tout déplier / Tout replier les classes */}
                    <button
                      onClick={allCollapsed ? expandAll : collapseAll}
                      className="flex items-center gap-1 px-2.5 py-1 rounded-lg text-[11px] font-bold text-slate-800 bg-slate-100 hover:bg-white transition-colors"
                      title={allCollapsed ? 'Déplier toutes les classes' : 'Replier toutes les classes'}
                    >
                      {allCollapsed ? <ChevronDown className="w-3.5 h-3.5" /> : <ChevronUp className="w-3.5 h-3.5" />}
                      {allCollapsed ? 'Tout déplier' : 'Tout replier'}
                    </button>
                  </span>
                </div>

                {/* Barre d'actions globales : commentaire + Tout déverrouiller / Tout rejeter */}
                <div className="bg-white border-b border-slate-200 px-3 py-2.5 flex flex-col sm:flex-row gap-2">
                  <input
                    type="text"
                    value={comment}
                    onChange={(e) => setComment(e.target.value)}
                    placeholder="Commentaire — optionnel pour l'approbation, obligatoire pour un rejet (min. 5 caractères)"
                    className="flex-1 min-w-0 px-3 py-2 rounded-lg border border-slate-300 text-sm focus:outline-none focus:ring-2 focus:ring-blue-400"
                  />
                  <div className="flex gap-2 flex-shrink-0">
                    <button
                      onClick={handleBulkApprove}
                      disabled={pendingCount === 0 || bulkLoading !== null}
                      className="flex items-center justify-center gap-1.5 px-3 py-2 rounded-lg text-xs font-bold text-white bg-emerald-600 hover:bg-emerald-700 transition-colors disabled:opacity-40 disabled:cursor-not-allowed"
                    >
                      {bulkLoading === 'approve' ? (
                        <Loader2 className="w-3.5 h-3.5 animate-spin" />
                      ) : (
                        <Unlock className="w-3.5 h-3.5" />
                      )}
                      Tout déverrouiller ({pendingCount})
                    </button>
                    <button
                      onClick={handleBulkReject}
                      disabled={pendingCount === 0 || bulkLoading !== null}
                      className="flex items-center justify-center gap-1.5 px-3 py-2 rounded-lg text-xs font-bold text-white bg-red-600 hover:bg-red-700 transition-colors disabled:opacity-40 disabled:cursor-not-allowed"
                    >
                      {bulkLoading === 'reject' ? (
                        <Loader2 className="w-3.5 h-3.5 animate-spin" />
                      ) : (
                        <X className="w-3.5 h-3.5" />
                      )}
                      Tout rejeter ({pendingCount})
                    </button>
                  </div>
                </div>

                {/* ⭐ 2026-12-11 — SECTIONS PAR CLASSE : la classe est l'en-tête du
                    tableau ; en la dépliant on voit les demandes de cette classe
                    seule (plus de colonne « Classe » répétée sur chaque ligne). */}
                {classGroups.map(([className, reqs]) => {
                  const pendingInClass = reqs.filter((r) => r.status === 'PENDING');
                  const isCollapsed = collapsedClasses.has(className);
                  return (
                    <div key={className} className="border-b border-slate-200 last:border-b-0">
                      {/* ─── En-tête de classe (déplier/replier) ─── */}
                      <div
                        role="button"
                        tabIndex={0}
                        onClick={() => toggleClass(className)}
                        onKeyDown={(e) => {
                          if (e.key === 'Enter' || e.key === ' ') toggleClass(className);
                        }}
                        className="w-full flex flex-wrap items-center gap-2 px-3 py-2.5 bg-slate-100 hover:bg-slate-200/60 transition-colors cursor-pointer select-none text-left"
                      >
                        {isCollapsed ? (
                          <ChevronDown className="w-4 h-4 text-slate-500 flex-shrink-0" />
                        ) : (
                          <ChevronUp className="w-4 h-4 text-slate-500 flex-shrink-0" />
                        )}
                        <BookOpen className="w-4 h-4 text-blue-500 flex-shrink-0" />
                        <span className="font-black text-sm text-slate-800 uppercase tracking-wide">
                          {className}
                        </span>
                        <span className="text-[11px] font-semibold text-slate-500">
                          {reqs.length} demande{reqs.length > 1 ? 's' : ''}
                          {pendingInClass.length > 0 &&
                            ` · ${pendingInClass.length} en attente`}
                        </span>
                        {/* Actions rapides limitées à CETTE classe (traitement
                            séquentiel bulk côté backend) */}
                        {pendingInClass.length > 0 && (
                          <span
                            className="ml-auto flex items-center gap-1.5"
                            onClick={(e) => e.stopPropagation()}
                          >
                            <button
                              onClick={() =>
                                runBulk(
                                  pendingInClass.map((r) => r.id),
                                  'approve',
                                  `la classe ${className}`,
                                )
                              }
                              disabled={bulkLoading !== null}
                              className="flex items-center gap-1 px-2.5 py-1.5 rounded-lg text-[11px] font-bold text-white bg-emerald-600 hover:bg-emerald-700 transition-colors disabled:opacity-50 disabled:cursor-not-allowed"
                            >
                              {bulkLoading === 'approve' ? (
                                <Loader2 className="w-3 h-3 animate-spin" />
                              ) : (
                                <Unlock className="w-3 h-3" />
                              )}
                              Déverrouiller ({pendingInClass.length})
                            </button>
                            <button
                              onClick={() =>
                                runBulk(
                                  pendingInClass.map((r) => r.id),
                                  'reject',
                                  `la classe ${className}`,
                                )
                              }
                              disabled={bulkLoading !== null}
                              title="Motif requis dans le champ commentaire (min. 5 caractères)"
                              className="flex items-center gap-1 px-2.5 py-1.5 rounded-lg text-[11px] font-bold text-white bg-red-600 hover:bg-red-700 transition-colors disabled:opacity-50 disabled:cursor-not-allowed"
                            >
                              {bulkLoading === 'reject' ? (
                                <Loader2 className="w-3 h-3 animate-spin" />
                              ) : (
                                <X className="w-3 h-3" />
                              )}
                              Rejeter ({pendingInClass.length})
                            </button>
                          </span>
                        )}
                      </div>

                      {/* ─── Tableau des demandes de CETTE classe (déplié) ─── */}
                      {!isCollapsed && (
                        <div className="overflow-x-auto">
                          <table className="w-full border-collapse text-xs min-w-[980px]">
                            <thead>
                              <tr className="bg-slate-50 text-slate-700">
                                <th className="border border-slate-300 px-2 py-2 font-bold uppercase w-12 text-center">
                                  No
                                </th>
                                <th className="border border-slate-300 px-2 py-2 font-bold uppercase min-w-[130px]">
                                  Évaluation
                                </th>
                                <th className="border border-slate-300 px-2 py-2 font-bold uppercase min-w-[110px]">
                                  Matière
                                </th>
                                <th className="border border-slate-300 px-2 py-2 font-bold uppercase min-w-[150px] bg-blue-50">
                                  Enseignant
                                </th>
                                <th className="border border-slate-300 px-2 py-2 font-bold uppercase min-w-[150px]">
                                  Élèves concernés
                                </th>
                                <th className="border border-slate-300 px-2 py-2 font-bold uppercase min-w-[200px]">
                                  Motif
                                </th>
                                <th className="border border-slate-300 px-2 py-2 font-bold uppercase w-24 text-center">
                                  Statut
                                </th>
                                <th className="border border-slate-300 px-2 py-2 font-bold uppercase min-w-[120px]">
                                  Demandée le
                                </th>
                                <th className="border border-slate-300 px-2 py-2 font-bold uppercase min-w-[110px] text-center">
                                  Action
                                </th>
                              </tr>
                            </thead>
                            <tbody>
                              {reqs.map((req, idx) => {
                                const statusCfg = STATUS_CONFIG[req.status];
                                const isPending = req.status === 'PENDING';
                                return (
                                  <tr
                                    key={req.id}
                                    className={cn(
                                      'hover:bg-blue-50/40 transition-colors',
                                      idx % 2 === 1 && 'bg-slate-50/60',
                                    )}
                                  >
                                    {/* No */}
                                    <td className="border border-slate-200 px-2 py-2 text-center font-bold text-slate-500">
                                      {idx + 1}
                                    </td>
                                    {/* Évaluation (+ période) */}
                                    <td className="border border-slate-200 px-2 py-2 text-slate-700">
                                      {req.evaluationTypeName || 'Évaluation'}
                                      {req.periodName && (
                                        <span className="block text-[10px] text-slate-400 mt-0.5">
                                          {req.periodName}
                                        </span>
                                      )}
                                    </td>
                                    {/* Matière */}
                                    <td className="border border-slate-200 px-2 py-2">
                                      {req.subjectName ? (
                                        <span className="inline-flex px-2 py-0.5 rounded bg-purple-50 text-purple-700 font-medium">
                                          {req.subjectName}
                                        </span>
                                      ) : (
                                        <span className="text-slate-400">Toutes les matières</span>
                                      )}
                                    </td>
                                    {/* ⭐ ENSEIGNANT — affecté à la classe (pas le user connecté) */}
                                    <td className="border border-slate-200 px-2 py-2">
                                      <span className="inline-flex items-center gap-1 font-semibold text-slate-900">
                                        <Users className="w-3 h-3 text-blue-500 flex-shrink-0" />
                                        {teacherName(req)}
                                      </span>
                                    </td>
                                    {/* Élèves concernés */}
                                    <td className="border border-slate-200 px-2 py-2 text-slate-700">
                                      <span className="line-clamp-2" title={req.studentNames || undefined}>
                                        {req.studentNames || 'Tous les élèves'}
                                      </span>
                                    </td>
                                    {/* Motif (+ réponse de l'administration si traitée) */}
                                    <td className="border border-slate-200 px-2 py-2 text-slate-700">
                                      <span
                                        className="line-clamp-3"
                                        title={req.reason}
                                      >
                                        {req.reason}
                                      </span>
                                      {req.reviewComment && !isPending && (
                                        <span
                                          className="mt-1 block text-[10px] italic text-slate-500 line-clamp-2"
                                          title={req.reviewComment}
                                        >
                                          Réponse : {req.reviewComment}
                                        </span>
                                      )}
                                    </td>
                                    {/* Statut */}
                                    <td className="border border-slate-200 px-2 py-2 text-center">
                                      <span
                                        className={cn(
                                          'inline-flex items-center gap-1 px-2 py-0.5 rounded border font-bold',
                                          statusCfg.badge,
                                        )}
                                      >
                                        <span
                                          className={cn('w-1.5 h-1.5 rounded-full', statusCfg.dot)}
                                        />
                                        {statusCfg.label}
                                      </span>
                                    </td>
                                    {/* Date */}
                                    <td className="border border-slate-200 px-2 py-2 text-slate-600 whitespace-nowrap">
                                      {format(new Date(req.createdAt), 'dd/MM/yyyy', { locale: fr })}
                                      <span className="text-slate-400 ml-1">
                                        {format(new Date(req.createdAt), 'HH:mm')}
                                      </span>
                                    </td>
                                    {/* Action */}
                                    <td className="border border-slate-200 px-2 py-2">
                                      {isPending ? (
                                        <div className="flex items-center justify-center gap-1.5">
                                          <button
                                            onClick={() => handleApprove(req.id)}
                                            disabled={actionLoading === req.id || bulkLoading !== null}
                                            title="Approuver & déverrouiller cette demande"
                                            className="flex items-center gap-1 px-2.5 py-1.5 rounded-lg text-[11px] font-bold text-white bg-emerald-600 hover:bg-emerald-700 transition-colors disabled:opacity-50"
                                          >
                                            {actionLoading === req.id ? (
                                              <Loader2 className="w-3 h-3 animate-spin" />
                                            ) : (
                                              <Unlock className="w-3 h-3" />
                                            )}
                                            Déverrouiller
                                          </button>
                                          <button
                                            onClick={() => handleReject(req.id)}
                                            disabled={actionLoading === req.id || bulkLoading !== null}
                                            title="Rejeter cette demande (motif requis dans le champ commentaire)"
                                            className="flex items-center gap-1 px-2.5 py-1.5 rounded-lg text-[11px] font-bold text-white bg-red-600 hover:bg-red-700 transition-colors disabled:opacity-50"
                                          >
                                            <X className="w-3 h-3" />
                                            Rejeter
                                          </button>
                                        </div>
                                      ) : (
                                        <span className="block text-center text-[10px] text-slate-400">
                                          {req.status === 'APPROVED' ? (
                                            <>
                                              <Check className="w-3 h-3 inline mr-1 text-emerald-500" />
                                              Traitée
                                            </>
                                          ) : (
                                            <>
                                              <Clock className="w-3 h-3 inline mr-1 text-red-400" />
                                              Traitée
                                            </>
                                          )}
                                          {req.reviewedAt && (
                                            <span className="block mt-0.5">
                                              {format(new Date(req.reviewedAt), 'dd/MM HH:mm')}
                                            </span>
                                          )}
                                        </span>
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
                  );
                })}

                {/* Pied du tableau */}
                <div className="bg-slate-50 border-t border-slate-200 px-4 py-2 flex flex-wrap items-center justify-between gap-2">
                  <span className="text-[10px] text-slate-400">
                    Demandes regroupées par classe — dépliez une classe pour voir ses
                    demandes. Traitement séquentiel : chaque demande est traitée une par
                    une, dans l'ordre.
                  </span>
                  <span className="text-[10px] text-slate-400 font-semibold uppercase tracking-wide">
                    {pendingCount} en attente ·{' '}
                    {displayed.filter((r) => r.status === 'APPROVED').length} approuvée(s) ·{' '}
                    {displayed.filter((r) => r.status === 'REJECTED').length} rejetée(s)
                  </span>
                </div>
              </div>
            )}
          </div>
        ),
      }}
    />
  );
}
