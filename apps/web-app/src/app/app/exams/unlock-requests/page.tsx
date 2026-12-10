'use client';

/**
 * ============================================================================
 * MODULE EXAMENS — Demandes de déverrouillage (présentation en TABLEAU)
 * ============================================================================
 *
 * ⭐ 2026-12-10 — Refonte demandée par la direction : l'onglet déverrouillage
 * se présente désormais SOUS FORME DE TABLEAU, exactement comme la fiche
 * « Saisie des notes » (bandeau titre navy, en-têtes de colonnes bordés,
 * lignes alternées, cellules bordées).
 *
 * Le déverrouillage se fait :
 *   • PAR MATIÈRE — bouton « Déverrouiller » sur la ligne de la demande
 *     (chaque évaluation couvre une matière : approuver la ligne réouvre
 *     cette matière uniquement) ;
 *   • DE FAÇON GLOBALE — bandeaux « Déverrouillage global » au-dessus du
 *     tableau : toutes les matières en attente d'une même évaluation
 *     (même classe · type · période) sont déverrouillées en une action,
 *     de façon SÉQUENTIELLE (une demande après l'autre, comme le flux
 *     existant) ;
 *   • Rejet avec motif obligatoire (≥ 5 caractères, exigé par le backend).
 *
 * S'intègre dans le ModuleContainer (même pattern que validation/page.tsx).
 * ============================================================================
 */

import { Fragment, useState, useEffect, useCallback, useMemo, useRef } from 'react';
import {
  Lock, Unlock, Check, X, Clock, RefreshCw, User,
  AlertCircle, Loader2, MessageSquare, ShieldCheck, Zap, ChevronUp,
} from 'lucide-react';
import { ModuleContainer } from '@/components/modules/blueprint';
import { Button } from '@/components/ui/button';
import { EXAMS_SUB_MODULES } from '../sub-modules';
import { useExamSubModules, useExamScope } from '../layout';
import { useSchoolLevel } from '@/hooks/useSchoolLevel';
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
  // ⭐ V1 audit — le backend (unlock-requests.controller.ts:88-92) renvoie
  //    requestedBy*/reviewedBy* (et NON requester*/reviewer* comme avant).
  //    On accepte les deux formes pour robustesse.
  requesterFirstName?: string;
  requesterLastName?: string;
  requestedByFirstName?: string;
  requestedByLastName?: string;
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
  PENDING: { label: 'En attente', color: 'bg-amber-100 text-amber-700 border-amber-200', icon: Clock },
  APPROVED: { label: 'Approuvée', color: 'bg-emerald-100 text-emerald-700 border-emerald-200', icon: Check },
  REJECTED: { label: 'Rejetée', color: 'bg-red-100 text-red-700 border-red-200', icon: X },
};

export default function UnlockRequestsPage() {
  const scopedSubModules = useExamSubModules(EXAMS_SUB_MODULES);
  const { availableLevels } = useSchoolLevel();
  const { levelCode: scopeLevel, language: scopeLang } = useExamScope();
  const [requests, setRequests] = useState<UnlockRequest[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [filter, setFilter] = useState<'PENDING' | 'ALL' | 'APPROVED' | 'REJECTED'>('PENDING');
  const [actionLoading, setActionLoading] = useState<string | null>(null);
  const [reviewComment, setReviewComment] = useState<Record<string, string>>({});
  // Lignes dont le champ commentaire est déplié (mode tableau : une ligne
  // extensible sous la demande, comme les lignes MARKS du tableau de saisie).
  const [expandedRows, setExpandedRows] = useState<Set<string>>(new Set());
  // Déverrouillage global en cours (clé du groupe classe·type·période).
  const [globalBusy, setGlobalBusy] = useState<string | null>(null);

  const loadRequests = useCallback(async () => {
    setLoading(true);
    try {
      // ✅ Send schoolLevelId to filter by current level (maternelle/primaire/secondaire)
      const activeLevel = (availableLevels || []).find(
        (l: any) => (l.code || '').toUpperCase() === scopeLevel && l.id !== 'ALL'
      );
      // ⭐ FIX 2026-11-15 : jamais la sentinelle 'ALL' (option virtuelle du
      //    sélecteur global) — 403 AccessScopeGuard pour les profils restreints.
      const rawLevelUuid = activeLevel?.schoolLevelId || activeLevel?.id;
      const schoolLevelUuid = rawLevelUuid && rawLevelUuid !== 'ALL' ? rawLevelUuid : '';

      // ⭐ V1 audit — « Toutes » ne doit PAS envoyer status=ALL au backend :
      //    le controller filtre alors ur.status='ALL' (valeur inexistante)
      //    → liste vide garantie. On n'envoie le filtre que s'il est réel.
      const params = new URLSearchParams();
      if (filter !== 'ALL') params.set('status', filter);
      if (schoolLevelUuid) params.set('schoolLevelId', schoolLevelUuid);
      // ⭐ V10b — Isolation par piste linguistique : les demandes de
      // déverrouillage des évaluations de l'AUTRE piste (ex. Nursery EN
      // en vue Maternelle FR) ne doivent pas apparaître ici.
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
    }
  }, [filter, scopeLevel, scopeLang, availableLevels]);

  useEffect(() => {
    loadRequests();
  }, [loadRequests]);

  // ⭐ FIX 2026-12-10 — « La demande de déverrouillage est reçue plutôt tard » :
  //    rafraîchissement automatique toutes les 30 s (uniquement quand l'onglet
  //    est visible et qu'aucune action n'est en cours) pour que les nouvelles
  //    demandes des enseignants apparaissent SANS manipulation manuelle.
  const loadRef = useRef(loadRequests);
  const actionLoadingRef = useRef(actionLoading);
  const globalBusyRef = useRef(globalBusy);
  useEffect(() => { loadRef.current = loadRequests; }, [loadRequests]);
  useEffect(() => { actionLoadingRef.current = actionLoading; }, [actionLoading]);
  useEffect(() => { globalBusyRef.current = globalBusy; }, [globalBusy]);
  useEffect(() => {
    const id = setInterval(() => {
      if (typeof document !== 'undefined' && document.visibilityState === 'visible'
        && !actionLoadingRef.current && !globalBusyRef.current) {
        loadRef.current();
      }
    }, 30_000);
    return () => clearInterval(id);
  }, []);

  const requesterName = (req: UnlockRequest) => {
    const f = req.requesterFirstName || req.requestedByFirstName || '';
    const l = req.requesterLastName || req.requestedByLastName || '';
    const n = `${f} ${l}`.trim();
    return n || 'Enseignant';
  };

  const reviewerName = (req: UnlockRequest) => {
    const f = req.reviewerFirstName || req.reviewedByFirstName || '';
    const l = req.reviewerLastName || req.reviewedByLastName || '';
    const n = `${f} ${l}`.trim();
    return n || 'Administration';
  };

  const subjectLabel = (req: UnlockRequest) =>
    req.subjectName || req.subjectNames || 'Toutes les matières';

  const studentsLabel = (req: UnlockRequest) => {
    if (req.studentNames && req.studentNames.trim()) {
      return req.studentNames;
    }
    return 'Tous les élèves';
  };

  const handleApprove = async (requestId: string) => {
    setActionLoading(requestId);
    try {
      const comment = reviewComment[requestId];
      await apiClient.patch(
        `/institutional-exams/unlock-requests/${requestId}/approve`,
        { reviewComment: comment || undefined },
      );
      toastSuccess('Demande approuvée', {
        description: 'L\'enseignant peut maintenant modifier les notes de cette matière.',
      });
      setReviewComment({ ...reviewComment, [requestId]: '' });
      setExpandedRows((prev) => { const n = new Set(prev); n.delete(requestId); return n; });
      loadRequests();
    } catch (err: any) {
      toastError('Erreur', err.response?.data?.message || err.message);
    } finally {
      setActionLoading(null);
    }
  };

  const handleReject = async (requestId: string) => {
    const comment = reviewComment[requestId];
    if (!comment || comment.trim().length < 5) {
      // Déplier la ligne pour saisir le motif (obligatoire pour un rejet).
      setExpandedRows((prev) => new Set(prev).add(requestId));
      toastError('Motif requis', {
        description: 'Saisissez le motif du rejet dans la ligne dépliée (5 caractères minimum).',
      });
      return;
    }
    setActionLoading(requestId);
    try {
      await apiClient.patch(
        `/institutional-exams/unlock-requests/${requestId}/reject`,
        { reviewComment: comment },
      );
      toastSuccess('Demande rejetée', {
        description: 'L\'enseignant sera notifié avec votre motif.',
      });
      setReviewComment({ ...reviewComment, [requestId]: '' });
      setExpandedRows((prev) => { const n = new Set(prev); n.delete(requestId); return n; });
      loadRequests();
    } catch (err: any) {
      toastError('Erreur', {
        description: err.response?.data?.message || err.message,
      });
    } finally {
      setActionLoading(null);
    }
  };

  // ── Déverrouillage GLOBAL (séquentiel, comme le flux existant) ──────────────
  // Toutes les matières en attente d'une même évaluation (classe·type·période)
  // sont approuvées l'une après l'autre — chaque PATCH attend le précédent.
  const handleApproveGroup = async (groupKey: string, groupReqs: UnlockRequest[]) => {
    setGlobalBusy(groupKey);
    let ok = 0;
    let fail = 0;
    for (const req of groupReqs) {
      try {
        await apiClient.patch(
          `/institutional-exams/unlock-requests/${req.id}/approve`,
          { reviewComment: reviewComment[req.id] || undefined },
        );
        ok++;
      } catch {
        fail++;
      }
    }
    setGlobalBusy(null);
    if (fail === 0) {
      toastSuccess('Déverrouillage global effectué', {
        description: `${ok} matière(s) déverrouillée(s) — l'enseignant peut corriger toutes ses notes.`,
      });
    } else if (ok > 0) {
      toastError('Déverrouillage partiel', {
        description: `${ok} matière(s) déverrouillée(s), ${fail} échec(s) — réessayez pour le reste.`,
      });
    } else {
      toastError('Erreur', {
        description: 'Aucune matière déverrouillée — vérifiez votre connexion.',
      });
    }
    loadRequests();
  };

  const pendingCount = requests.filter(r => r.status === 'PENDING').length;

  // ── Groupes « Déverrouillage global » (classe · type · période) ─────────────
  // Une même évaluation multi-matières génère UNE demande PAR matière ;
  // le directeur peut soit traiter matière par matière (tableau), soit tout
  // déverrouiller d'un coup via ces groupes.
  const globalGroups = useMemo(() => {
    if (filter !== 'PENDING' && filter !== 'ALL') return [];
    const groups: Record<string, UnlockRequest[]> = {};
    for (const req of requests) {
      if (req.status !== 'PENDING') continue;
      const key = [
        req.className || 'Sans classe',
        req.evaluationTypeName || 'Évaluation',
        req.periodName || '—',
      ].join('|');
      if (!groups[key]) groups[key] = [];
      groups[key].push(req);
    }
    return Object.entries(groups)
      .filter(([, reqs]) => reqs.length >= 2)
      .sort(([a], [b]) => a.localeCompare(b));
  }, [requests, filter]);

  const toggleExpanded = (id: string) => {
    setExpandedRows((prev) => {
      const n = new Set(prev);
      if (n.has(id)) n.delete(id);
      else n.add(id);
      return n;
    });
  };

  const filterLabel = filter === 'PENDING' ? 'En attente'
    : filter === 'ALL' ? 'Toutes'
    : filter === 'APPROVED' ? 'Approuvées' : 'Rejetées';

  return (
    <ModuleContainer
      subModules={{ modules: scopedSubModules, activeModuleId: 'unlock-requests' }}
      content={{
        layout: 'full',
        children: (
          <div className="space-y-4">
            {/* En-tête + info */}
            <div className="bg-blue-50 border border-blue-100 p-4 rounded-xl flex items-start gap-3">
              <Lock className="w-5 h-5 text-blue-600 flex-shrink-0 mt-0.5" />
              <div className="flex-1">
                <h4 className="text-sm font-bold text-blue-900">Demandes de déverrouillage</h4>
                <p className="text-xs text-blue-700">
                  Tableau des demandes envoyées par les enseignants — même présentation que la fiche de saisie des notes.
                  Déverrouillez <span className="font-semibold">par matière</span> (bouton sur la ligne) ou{' '}
                  <span className="font-semibold">de façon globale</span> (bandeau de groupe, traitement séquentiel).
                </p>
              </div>
              <Button variant="ghost" size="sm" onClick={loadRequests} disabled={loading}>
                <RefreshCw className={cn('w-4 h-4 mr-1', loading && 'animate-spin')} />
                Actualiser
              </Button>
            </div>

            {/* Filtres */}
            <div className="flex gap-2">
              {(['PENDING', 'ALL', 'APPROVED', 'REJECTED'] as const).map((f) => (
                <button
                  key={f}
                  onClick={() => setFilter(f)}
                  className={cn(
                    'px-3 py-1.5 rounded-lg text-xs font-medium transition-colors',
                    filter === f
                      ? 'bg-blue-600 text-white'
                      : 'bg-white text-gray-600 border border-gray-200 hover:bg-gray-50'
                  )}
                >
                  {f === 'PENDING' ? 'En attente' :
                   f === 'ALL' ? 'Toutes' :
                   f === 'APPROVED' ? 'Approuvées' : 'Rejetées'}
                </button>
              ))}
            </div>

            {/* Bandeaux « Déverrouillage global » — groupes ≥ 2 matières en attente */}
            {globalGroups.length > 0 && (
              <div className="space-y-2">
                <p className="text-[10px] font-black uppercase tracking-widest text-slate-500 flex items-center gap-1.5">
                  <Zap className="w-3.5 h-3.5 text-amber-500" />
                  Déverrouillage global — toutes les matières d'une même évaluation (traitement séquentiel)
                </p>
                {globalGroups.map(([key, groupReqs]) => {
                  const [cls, evType, period] = key.split('|');
                  const busy = globalBusy === key;
                  return (
                    <div
                      key={key}
                      className="flex flex-wrap items-center justify-between gap-2 px-4 py-2.5 bg-amber-50 border border-amber-200 rounded-xl"
                    >
                      <div className="flex items-center gap-2 min-w-0">
                        <div className="w-8 h-8 rounded-lg bg-amber-100 text-amber-700 flex items-center justify-center flex-shrink-0">
                          <Unlock className="w-4 h-4" />
                        </div>
                        <div className="min-w-0">
                          <p className="text-sm font-bold text-amber-900 truncate">
                            {cls} · {evType} · {period}
                          </p>
                          <p className="text-[10px] text-amber-700">
                            {groupReqs.length} matières en attente — {groupReqs.map(subjectLabel).join(', ')}
                          </p>
                        </div>
                      </div>
                      <button
                        onClick={() => handleApproveGroup(key, groupReqs)}
                        disabled={busy || actionLoading !== null}
                        className="flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-bold text-white bg-amber-600 hover:bg-amber-700 disabled:opacity-50 flex-shrink-0"
                      >
                        {busy ? (
                          <>
                            <Loader2 className="w-3.5 h-3.5 animate-spin" />
                            Déverrouillage séquentiel…
                          </>
                        ) : (
                          <>
                            <Zap className="w-3.5 h-3.5" />
                            Déverrouiller tout ({groupReqs.length} matières)
                          </>
                        )}
                      </button>
                    </div>
                  );
                })}
              </div>
            )}

            {/* ── TABLEAU (style Saisie des notes) ── */}
            {loading ? (
              <div className="flex items-center justify-center py-16">
                <Loader2 className="w-6 h-6 animate-spin text-blue-500" />
                <span className="ml-3 text-sm text-gray-500">Chargement…</span>
              </div>
            ) : error ? (
              <div className="bg-white rounded-xl border border-red-200 shadow-sm p-8 text-center">
                <AlertCircle className="w-10 h-10 text-red-400 mx-auto mb-3" />
                <p className="text-gray-800 font-semibold">Erreur de chargement</p>
                <p className="text-sm text-gray-500 mt-1">{error}</p>
                <button
                  onClick={loadRequests}
                  className="mt-4 px-4 py-2 text-sm font-semibold text-white bg-blue-600 hover:bg-blue-700 rounded-lg inline-flex items-center gap-2"
                >
                  <RefreshCw className="w-4 h-4" />
                  Réessayer
                </button>
              </div>
            ) : requests.length === 0 ? (
              <div className="bg-white rounded-xl border border-gray-200 shadow-sm p-10 text-center">
                <ShieldCheck className="w-12 h-12 text-gray-300 mx-auto mb-3" />
                <p className="text-gray-600 font-medium">Aucune demande dans cette catégorie</p>
                <p className="text-sm text-gray-400 mt-1">
                  {filter === 'PENDING'
                    ? 'Les demandes de déverrouillage des enseignants apparaîtront ici.'
                    : 'Aucune demande avec ce statut.'}
                </p>
              </div>
            ) : (
              <div className="overflow-x-auto">
                <table className="w-full border-collapse text-xs">
                  <thead>
                    {/* Bandeau titre — identique au bandeau « Examination Results » de la saisie */}
                    <tr className="bg-slate-800 text-white">
                      <th
                        colSpan={11}
                        className="border border-slate-700 px-3 py-2 text-center font-black uppercase tracking-wider text-sm"
                      >
                        {'Demandes de Déverrouillage — ' + filterLabel}
                        <span className="ml-2 px-2 py-0.5 rounded-full bg-white/15 text-[10px] font-bold normal-case tracking-normal">
                          {requests.length} demande{requests.length > 1 ? 's' : ''}
                          {filter === 'PENDING' && pendingCount > 0 ? ` · ${pendingCount} en attente` : ''}
                        </span>
                      </th>
                    </tr>
                    {/* En-têtes de colonnes — bordés, uppercase, comme la saisie */}
                    <tr className="bg-slate-100">
                      <th className="border border-slate-300 px-2 py-2 font-bold text-slate-700 uppercase w-10 text-center">No</th>
                      <th className="border border-slate-300 px-2 py-2 font-bold text-slate-700 uppercase min-w-[140px]">Enseignant</th>
                      <th className="border border-slate-300 px-2 py-2 font-bold text-slate-700 uppercase min-w-[90px]">Classe</th>
                      <th className="border border-slate-300 px-2 py-2 font-bold text-slate-700 uppercase min-w-[100px]">Période</th>
                      <th className="border border-slate-300 px-2 py-2 font-bold text-slate-700 uppercase min-w-[110px]">Évaluation</th>
                      <th className="border border-slate-300 px-2 py-2 font-bold text-slate-700 uppercase min-w-[110px] bg-purple-50">Matière</th>
                      <th className="border border-slate-300 px-2 py-2 font-bold text-slate-700 uppercase min-w-[140px]">Élèves</th>
                      <th className="border border-slate-300 px-2 py-2 font-bold text-slate-700 uppercase min-w-[160px]">Motif</th>
                      <th className="border border-slate-300 px-2 py-2 font-bold text-slate-700 uppercase w-24 text-center">Statut</th>
                      <th className="border border-slate-300 px-2 py-2 font-bold text-slate-700 uppercase w-28 text-center">Reçue le</th>
                      <th className="border border-slate-300 px-2 py-2 font-bold text-slate-700 uppercase w-40 text-center bg-blue-50">Actions</th>
                    </tr>
                  </thead>
                  <tbody>
                    {requests.map((req, idx) => {
                      const statusCfg = STATUS_CONFIG[req.status];
                      const StatusIcon = statusCfg.icon;
                      const expanded = expandedRows.has(req.id);
                      const busy = actionLoading === req.id || globalBusy !== null;
                      return (
                        <Fragment
                          key={req.id}
                        >
                          <tr
                            className={cn(
                              'hover:bg-slate-50 transition-colors',
                              idx % 2 === 1 && 'bg-slate-50/50',
                            )}
                          >
                            <td className="border border-slate-300 px-2 py-1 text-center font-semibold text-slate-600">{idx + 1}</td>
                            <td className="border border-slate-300 px-2 py-1 font-medium text-slate-900 whitespace-nowrap">
                              <span className="inline-flex items-center gap-1.5">
                                <User className="w-3 h-3 text-slate-400" />
                                {requesterName(req)}
                              </span>
                            </td>
                            <td className="border border-slate-300 px-2 py-1 text-slate-700">{req.className || '—'}</td>
                            <td className="border border-slate-300 px-2 py-1 text-slate-700">{req.periodName || '—'}</td>
                            <td className="border border-slate-300 px-2 py-1 text-slate-700">{req.evaluationTypeName || 'Évaluation'}</td>
                            <td className="border border-slate-300 px-2 py-1 text-purple-700 font-semibold">
                              {subjectLabel(req)}
                            </td>
                            <td className="border border-slate-300 px-2 py-1 text-slate-700">
                              <span className="line-clamp-2">
                                {studentsLabel(req)}
                                {req.studentIds && req.studentIds.length > 0 && (
                                  <span className="text-slate-400"> ({req.studentIds.length})</span>
                                )}
                              </span>
                            </td>
                            <td className="border border-slate-300 px-2 py-1 text-slate-600 italic">
                              <span className="line-clamp-2">{req.reason}</span>
                            </td>
                            <td className="border border-slate-300 px-2 py-1 text-center">
                              <span className={cn('inline-flex items-center gap-1 text-[10px] px-2 py-0.5 rounded border font-semibold', statusCfg.color)}>
                                <StatusIcon className="w-3 h-3" />
                                {statusCfg.label}
                              </span>
                            </td>
                            <td className="border border-slate-300 px-2 py-1 text-center text-slate-600 whitespace-nowrap">
                              {format(new Date(req.createdAt), 'dd/MM/yyyy HH:mm', { locale: fr })}
                            </td>
                            <td className="border border-slate-300 px-2 py-1 text-center">
                              {req.status === 'PENDING' ? (
                                <div className="flex items-center justify-center gap-1">
                                  <button
                                    onClick={() => handleApprove(req.id)}
                                    disabled={busy}
                                    title="Déverrouiller cette matière"
                                    className="inline-flex items-center gap-1 px-2 py-1 rounded-lg text-[11px] font-bold text-white bg-emerald-600 hover:bg-emerald-700 disabled:opacity-50"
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
                                    disabled={busy}
                                    title="Rejeter (motif obligatoire)"
                                    className="inline-flex items-center gap-1 px-2 py-1 rounded-lg text-[11px] font-bold text-white bg-red-600 hover:bg-red-700 disabled:opacity-50"
                                  >
                                    <X className="w-3 h-3" />
                                    Rejeter
                                  </button>
                                  <button
                                    onClick={() => toggleExpanded(req.id)}
                                    title="Commentaire / détails"
                                    className={cn(
                                      'inline-flex items-center justify-center w-6 h-6 rounded-lg border',
                                      expanded
                                        ? 'bg-blue-600 text-white border-blue-600'
                                        : 'bg-white text-slate-500 border-slate-300 hover:bg-slate-50',
                                    )}
                                  >
                                    {expanded ? <ChevronUp className="w-3 h-3" /> : <MessageSquare className="w-3 h-3" />}
                                  </button>
                                </div>
                              ) : (
                                <div className="text-[10px] text-slate-500 leading-tight">
                                  <p className="font-semibold text-slate-600">{reviewerName(req)}</p>
                                  {req.reviewedAt && (
                                    <p>{format(new Date(req.reviewedAt), 'dd/MM/yyyy HH:mm', { locale: fr })}</p>
                                  )}
                                  {req.reviewComment && (
                                    <p className="italic line-clamp-2 mt-0.5">« {req.reviewComment} »</p>
                                  )}
                                </div>
                              )}
                            </td>
                          </tr>
                          {/* Ligne dépliée — commentaire (obligatoire au rejet) + rappel de la portée */}
                          {expanded && req.status === 'PENDING' && (
                            <tr className="bg-blue-50/60">
                              <td colSpan={11} className="border border-slate-300 px-3 py-2">
                                <div className="flex flex-col sm:flex-row items-start sm:items-center gap-2">
                                  <span className="text-[10px] font-black uppercase tracking-widest text-blue-700 flex items-center gap-1 flex-shrink-0">
                                    <MessageSquare className="w-3 h-3" />
                                    Commentaire à l'enseignant
                                  </span>
                                  <input
                                    type="text"
                                    value={reviewComment[req.id] || ''}
                                    onChange={(e) => setReviewComment({ ...reviewComment, [req.id]: e.target.value })}
                                    placeholder="Optionnel pour l'approbation · obligatoire pour le rejet (min. 5 caractères)"
                                    className="flex-1 w-full px-3 py-1.5 rounded-lg border border-slate-300 text-xs focus:outline-none focus:ring-2 focus:ring-blue-300 bg-white"
                                  />
                                  <span className="text-[10px] text-slate-500 flex-shrink-0">
                                    Déverrouillage : {subjectLabel(req)} · {req.className || '—'}
                                  </span>
                                </div>
                              </td>
                            </tr>
                          )}
                        </Fragment>
                      );
                    })}
                  </tbody>
                </table>
              </div>
            )}
          </div>
        ),
      }}
    />
  );
}
