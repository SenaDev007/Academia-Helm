'use client';

/**
 * ============================================================================
 * BOÎTE DE RÉCEPTION WHATSAPP — réponses des parents (Helm Connect)
 * ============================================================================
 *
 * ⭐ 2026-12-21 — Composant partagé : rendu
 *   1. dans le panneau principal du module Helm Connect (rail
 *      « Réponses WhatsApp » de WhatsAppChat.tsx, prop embedded) ;
 *   2. par la page /app/communication/whatsapp-inbox (ModuleContentArea).
 *
 * ⭐ 2026-12-22 — REFACTORISATION « espace harmonisé » (retour promoteur :
 *   le gros panneau de gauche avec la seule carte « Réponses WhatsApp »
 *   laissait du vide → pas professionnel) :
 *   - la LOGIQUE vit dans le hook `useWhatsAppInboxController` (un seul
 *     état partagé entre les différents blocs) ;
 *   - `WhatsAppInboxSidebarList` — la LISTE des conversations (filtres +
 *     compteur + rows compacts) rendue dans la BARRE LATÉRALE de Helm
 *     Connect, à la place de la carte supprimée (parité avec Discussions :
 *     recherche dans l'en-tête, liste en dessous) ;
 *   - `WhatsAppInboxThreadPane` — le FIL DE DISCUSSION plein panneau
 *     principal (en-tête parent, fenêtre 24 h, messages, zone de réponse) ;
 *   - `WhatsAppInboxPanel` — la boîte complète (en-tête sombre + grille
 *     liste|fil), conservée pour la page dédiée et pour le mobile < md.
 *
 * - Conversation par numéro de parent (parent résolu depuis le module RH :
 *   nom + élèves liés affichés dans la liste) ;
 * - fil chronologique des messages (IN = parent, OUT = école) ;
 * - badge de non-lus par conversation + compteur global dans l'en-tête ;
 * - réponse écrite directe via l'API Cloud Meta, possible UNIQUEMENT pendant
 *   la fenêtre de service de 24 h après le dernier message du parent (règle
 *   Meta) — hors fenêtre, l'école renvoie un modèle depuis le flux d'envoi
 *   normal (bandeau explicite) ;
 * - réponses des boutons rapides (« Confirmer réception »…) affichées comme
 *   telles ; réponses automatiques du numéro de l'école marquées.
 * ============================================================================
 */

import React, { useState, useEffect, useMemo, useRef } from 'react';
import {
  MessageSquare,
  Search,
  ArrowLeft,
  Send,
  RefreshCw,
  Inbox,
  Clock,
  CircleCheck,
  CircleAlert,
  User,
  GraduationCap,
  BotMessageSquare,
  Loader2,
  MousePointerClick,
} from 'lucide-react';
// ⭐ 2026-12-22 (demande promoteur) — icône WhatsApp OFFICIELLE (remplace
// l'icône de téléphone Smartphone de l'en-tête de la boîte de réception).
import { WhatsAppIcon } from '@/components/finance/OfficialIcons';
import { useAppSession } from '@/contexts/AppSessionContext';
import {
  useWhatsAppInboxConversations,
  useWhatsAppInboxMessages,
  useWhatsAppInboxStats,
  useMarkConversationRead,
  useReplyConversation,
  type WhatsAppInboxConversation,
  type WhatsAppInboxMessage,
  type WhatsAppInboxMessagesResponse,
  type WhatsAppInboxStats,
} from '@/hooks/useWhatsAppInbox';

/* ─── Helpers ───────────────────────────────────────────────────────────── */

function initials(name: string): string {
  const parts = name.trim().split(/\s+/).filter(Boolean);
  if (parts.length === 0) return '?';
  return parts.slice(0, 2).map((p) => p[0]?.toUpperCase()).join('');
}

function formatPhone(e164: string): string {
  // +2290161231487 → +229 01 61 23 14 87 (groupes de 2 après l'indicatif)
  const m = e164.match(/^(\+\d{3})(\d+)$/);
  if (!m) return e164;
  const rest = m[2].replace(/(\d{2})(?=\d)/g, '$1 ').trim();
  return `${m[1]} ${rest}`;
}

function formatTime(iso: string): string {
  try {
    return new Date(iso).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' });
  } catch { return ''; }
}

function formatDateDay(iso: string): string {
  try {
    const d = new Date(iso);
    const today = new Date();
    const yesterday = new Date(Date.now() - 86_400_000);
    if (d.toDateString() === today.toDateString()) return "Aujourd'hui";
    if (d.toDateString() === yesterday.toDateString()) return 'Hier';
    return d.toLocaleDateString('fr-FR', { day: '2-digit', month: 'long', year: 'numeric' });
  } catch { return ''; }
}

function formatRelative(iso: string): string {
  try {
    const diff = Date.now() - new Date(iso).getTime();
    if (diff < 60_000) return 'à l\u2019instant';
    if (diff < 3_600_000) return `il y a ${Math.floor(diff / 60_000)} min`;
    if (diff < 86_400_000) return `il y a ${Math.floor(diff / 3_600_000)} h`;
    return formatDateDay(iso);
  } catch { return ''; }
}

function formatRemaining(ms: number): string {
  const totalMin = Math.max(0, Math.floor(ms / 60_000));
  const h = Math.floor(totalMin / 60);
  const m = totalMin % 60;
  if (h > 0) return `${h} h ${String(m).padStart(2, '0')} min`;
  return `${m} min`;
}

/** Nom affiché d'une conversation (parent RH > profil WhatsApp > numéro). */
function displayName(conv: WhatsAppInboxConversation): string {
  return conv.guardianName || conv.contactName || formatPhone(conv.phone);
}

/* ═════════════════════════════════════════════════════════════════════════
   HOOK CONTRÔLEUR — un seul état partagé entre liste, fil et boîte complète
   ═════════════════════════════════════════════════════════════════════════ */

export interface WhatsAppInboxController {
  /* Recherche + filtres */
  search: string;
  setSearch: (v: string) => void;
  statusFilter: '' | 'OPEN' | 'ARCHIVED';
  setStatusFilter: (v: '' | 'OPEN' | 'ARCHIVED') => void;
  /* Sélection */
  selectedId: string | null;
  showThread: boolean; // vue mobile : liste ↔ fil dans la boîte complète
  setShowThread: (v: boolean) => void;
  /* Réponse */
  replyText: string;
  setReplyText: (v: string) => void;
  replyError: string | null;
  canReply: boolean;
  /* Données */
  conversations: WhatsAppInboxConversation[];
  total: number;
  unreadTotal: number;
  isLoading: boolean;
  isFetching: boolean;
  refetch: () => void;
  stats: WhatsAppInboxStats | undefined;
  thread: WhatsAppInboxMessagesResponse | undefined;
  threadLoading: boolean;
  selectedConv: WhatsAppInboxConversation | undefined;
  windowState: { open: boolean; remaining: number } | null;
  replyPending: boolean;
  /* Actions */
  openConversation: (conv: WhatsAppInboxConversation) => void;
  handleSend: () => Promise<void>;
  threadBottomRef: React.RefObject<HTMLDivElement | null>;
}

export function useWhatsAppInboxController(
  opts: { senderName?: string; enabled?: boolean } = {},
): WhatsAppInboxController {
  const { senderName, enabled = true } = opts;

  // État UI
  const [search, setSearch] = useState('');
  const [debouncedSearch, setDebouncedSearch] = useState('');
  const [statusFilter, setStatusFilter] = useState<'' | 'OPEN' | 'ARCHIVED'>('');
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [showThread, setShowThread] = useState(false); // vue mobile
  const [replyText, setReplyText] = useState('');
  const [replyError, setReplyError] = useState<string | null>(null);
  const threadBottomRef = useRef<HTMLDivElement | null>(null);

  // Debounce recherche
  useEffect(() => {
    const t = setTimeout(() => setDebouncedSearch(search.trim()), 400);
    return () => clearTimeout(t);
  }, [search]);

  // Données
  const {
    conversations, total, unreadTotal, isLoading, isFetching, refetch,
  } = useWhatsAppInboxConversations({
    search: debouncedSearch || undefined,
    status: statusFilter || undefined,
    pageSize: 25,
    enabled,
  });

  const statsQuery = useWhatsAppInboxStats({ enabled });
  const stats = statsQuery.data;

  const {
    data: thread, isLoading: threadLoading, refetch: refetchThread,
  } = useWhatsAppInboxMessages({ conversationId: selectedId, pageSize: 100, enabled: enabled && !!selectedId });

  const markRead = useMarkConversationRead();
  const replyMutation = useReplyConversation({ senderName });

  // Marquer lu à l'ouverture d'une conversation
  const openConversation = (conv: WhatsAppInboxConversation) => {
    setSelectedId(conv.id);
    setShowThread(true);
    setReplyError(null);
    if (conv.unreadCount > 0) markRead.mutate(conv.id);
  };

  // Auto-scroll vers le bas quand le fil change
  useEffect(() => {
    if (thread?.data?.length) {
      threadBottomRef.current?.scrollIntoView({ behavior: 'smooth', block: 'end' });
    }
  }, [thread?.data?.length, selectedId]);

  // Fenêtre 24 h (recalculée localement pour un affichage fluide)
  const windowState = useMemo(() => {
    const w = thread?.window;
    if (!w) return null;
    const remaining = w.open ? Math.max(0, new Date(w.expiresAt ?? 0).getTime() - Date.now()) : 0;
    return { open: w.open && remaining > 0, remaining };
  }, [thread?.window, thread?.data?.length]);

  const canReply = !!windowState?.open && replyText.trim().length > 0 && !replyMutation.isPending;

  // Envoi de la réponse
  const handleSend = async () => {
    if (!selectedId || !canReply) return;
    setReplyError(null);
    try {
      await replyMutation.mutateAsync({ conversationId: selectedId, text: replyText.trim() });
      setReplyText('');
      refetchThread();
    } catch (e: any) {
      const msg = String(e?.message || '');
      if (msg.includes('EXPIRED_WINDOW') || msg.includes('24')) {
        setReplyError('La fenêtre de 24 h est expirée : renvoyez un modèle WhatsApp depuis le flux d\u2019envoi normal.');
      } else {
        setReplyError(msg.slice(0, 200));
      }
    }
  };

  const selectedConv: WhatsAppInboxConversation | undefined =
    conversations.find((c) => c.id === selectedId) || (thread?.conversation as WhatsAppInboxConversation | undefined);

  return {
    search, setSearch,
    statusFilter, setStatusFilter,
    selectedId,
    showThread, setShowThread,
    replyText, setReplyText,
    replyError,
    canReply,
    conversations, total, unreadTotal, isLoading, isFetching, refetch,
    stats,
    thread, threadLoading,
    selectedConv,
    windowState,
    replyPending: replyMutation.isPending,
    openConversation,
    handleSend,
    threadBottomRef,
  };
}

/* ═════════════════════════════════════════════════════════════════════════
   LISTE — sidebar Helm Connect (remplace la carte « Réponses WhatsApp »)
   Parité avec la section Discussions : recherche dans l'en-tête de la
   barre latérale, filtres + compteur + liste compacte en dessous.
   ═════════════════════════════════════════════════════════════════════════ */

export function WhatsAppInboxSidebarList({ ctl }: { ctl: WhatsAppInboxController }) {
  return (
    <div className="flex flex-col h-full min-h-0">
      {/* Filtres + compteur (compact, aligné sur le style Discussions) */}
      <div className="px-3 pt-1.5 pb-2 border-b border-slate-100 flex items-center gap-1.5 flex-wrap shrink-0">
        {([
          { id: '', label: 'Toutes' },
          { id: 'OPEN', label: 'Ouvertes' },
          { id: 'ARCHIVED', label: 'Archivées' },
        ]).map((f) => (
          <button
            key={f.id}
            onClick={() => ctl.setStatusFilter(f.id as '' | 'OPEN' | 'ARCHIVED')}
            className={`h-7 px-2.5 rounded-lg text-[11px] font-semibold transition ${
              ctl.statusFilter === f.id
                ? 'bg-emerald-600 text-white'
                : 'bg-slate-100 text-slate-600 hover:bg-slate-200'
            }`}
          >
            {f.label}
          </button>
        ))}
        <span className="ml-auto text-[10px] font-semibold text-slate-400">
          {ctl.total} conversation{ctl.total > 1 ? 's' : ''}
        </span>
      </div>

      {/* Liste */}
      <div className="flex-1 overflow-y-auto">
        {ctl.isLoading ? (
          <div className="flex items-center justify-center py-12">
            <Loader2 className="w-5 h-5 animate-spin text-slate-300" />
          </div>
        ) : ctl.conversations.length === 0 ? (
          <div className="flex flex-col items-center justify-center py-12 px-6 text-center">
            <div className="w-12 h-12 rounded-2xl bg-emerald-50 flex items-center justify-center mb-3">
              <MessageSquare className="w-6 h-6 text-emerald-400" />
            </div>
            <p className="text-xs font-semibold text-slate-600">Aucune réponse pour le moment</p>
            <p className="text-[11px] text-slate-400 mt-1.5 leading-relaxed">
              Quand un parent répond à un message envoyé par l&apos;école
              (reçu, bulletin, notification…), sa réponse apparaît ici.
            </p>
          </div>
        ) : (
          ctl.conversations.map((conv) => (
            <SidebarConvRow
              key={conv.id}
              conv={conv}
              active={conv.id === ctl.selectedId}
              onClick={() => ctl.openConversation(conv)}
            />
          ))
        )}
      </div>
    </div>
  );
}

/** Row compacte pour la barre latérale (parité Discussions). */
function SidebarConvRow({
  conv, active, onClick,
}: {
  conv: WhatsAppInboxConversation;
  active: boolean;
  onClick: () => void;
}) {
  const isIn = conv.lastMessageDirection === 'IN';
  return (
    <button
      onClick={onClick}
      className={`w-full text-left px-3 py-2.5 border-b border-slate-50 transition ${
        active ? 'bg-emerald-50/80' : 'hover:bg-slate-50'
      }`}
    >
      <div className="flex items-start gap-2.5">
        <div className={`w-9 h-9 rounded-full flex items-center justify-center text-[11px] font-bold shrink-0 ${
          isIn ? 'bg-emerald-600 text-white' : 'bg-slate-300 text-slate-600'
        }`}>
          {initials(displayName(conv))}
        </div>
        <div className="min-w-0 flex-1">
          <div className="flex items-baseline justify-between gap-2">
            <p className={`text-[13px] truncate ${conv.unreadCount > 0 ? 'font-bold text-slate-800' : 'font-semibold text-slate-700'}`}>
              {displayName(conv)}
            </p>
            <span className="text-[10px] text-slate-400 shrink-0">{formatRelative(conv.lastMessageAt)}</span>
          </div>
          {conv.studentsLabel && (
            <p className="text-[10px] text-slate-400 truncate mt-0.5">{conv.studentsLabel}</p>
          )}
          <div className="flex items-center justify-between gap-2 mt-0.5">
            <p className={`text-[11px] truncate ${conv.unreadCount > 0 ? 'text-slate-700 font-medium' : 'text-slate-400'}`}>
              <span className="mr-1">{isIn ? '' : 'Vous :'}</span>
              {conv.lastMessagePreview || '—'}
            </p>
            {conv.unreadCount > 0 && (
              <span className="shrink-0 min-w-[18px] h-[18px] px-1.5 rounded-full bg-emerald-600 text-white text-[10px] font-bold flex items-center justify-center">
                {conv.unreadCount}
              </span>
            )}
          </div>
        </div>
      </div>
    </button>
  );
}

/* ═════════════════════════════════════════════════════════════════════════
   FIL — panneau principal de Helm Connect (plein espace, desktop)
   ═════════════════════════════════════════════════════════════════════════ */

export function WhatsAppInboxThreadPane({ ctl, senderName }: { ctl: WhatsAppInboxController; senderName?: string }) {
  return (
    <div className="flex flex-col h-full min-h-0 bg-white">
      <ThreadBody ctl={ctl} senderName={senderName} />
    </div>
  );
}

/** Contenu du fil : empty state / en-tête + fenêtre 24 h + messages + composer. */
function ThreadBody({ ctl, senderName }: { ctl: WhatsAppInboxController; senderName?: string }) {
  const { selectedId, selectedConv, thread, threadLoading, windowState, replyText, setReplyText, replyError, canReply, replyPending, handleSend, threadBottomRef, setShowThread } = ctl;

  if (!selectedId || !selectedConv) {
    return (
      <div className="flex flex-col items-center justify-center flex-1 px-8 text-center">
        <div className="w-16 h-16 rounded-3xl bg-emerald-50 flex items-center justify-center mb-5">
          <MessageSquare className="w-8 h-8 text-emerald-400" />
        </div>
        <p className="text-base font-semibold text-slate-700">Sélectionnez une conversation</p>
        <p className="text-sm text-slate-400 mt-2 max-w-sm leading-relaxed">
          Choisissez dans la liste de gauche la réponse d&apos;un parent à laquelle vous
          souhaitez répondre. Vous pouvez répondre directement pendant 24 h après son dernier message.
        </p>
      </div>
    );
  }

  return (
    <>
      {/* En-tête du fil */}
      <div className="flex items-center gap-3 p-4 border-b border-slate-100 bg-slate-50/60 shrink-0">
        <button
          onClick={() => setShowThread(false)}
          className="lg:hidden w-9 h-9 rounded-xl bg-white border border-slate-200 flex items-center justify-center text-slate-500"
          title="Retour à la liste"
        >
          <ArrowLeft className="w-4 h-4" />
        </button>
        <div className="w-10 h-10 rounded-full bg-emerald-600 text-white flex items-center justify-center text-sm font-bold shrink-0">
          {initials(displayName(selectedConv))}
        </div>
        <div className="min-w-0 flex-1">
          <p className="text-sm font-bold text-slate-800 truncate">{displayName(selectedConv)}</p>
          <div className="flex items-center gap-1.5 text-xs text-slate-500 flex-wrap">
            <span>{formatPhone(selectedConv.phone)}</span>
            {selectedConv.studentsLabel && (
              <>
                <span className="text-slate-300">•</span>
                <GraduationCap className="w-3 h-3" />
                <span className="truncate">{selectedConv.studentsLabel}</span>
              </>
            )}
          </div>
        </div>
        {thread?.conversation?.status === 'ARCHIVED' && (
          <span className="text-[10px] font-bold bg-slate-200 text-slate-600 px-2 py-1 rounded-lg">Archivée</span>
        )}
      </div>

      {/* Fenêtre 24 h */}
      <div className={`px-4 py-2 text-xs flex items-center gap-2 shrink-0 ${
        windowState?.open
          ? 'bg-emerald-50 text-emerald-700'
          : 'bg-amber-50 text-amber-700'
      }`}>
        {windowState?.open ? (
          <>
            <CircleCheck className="w-3.5 h-3.5" />
            Réponse libre possible encore {formatRemaining(windowState.remaining)} (fenêtre de 24 h après le dernier message du parent)
          </>
        ) : (
          <>
            <CircleAlert className="w-3.5 h-3.5" />
            Fenêtre de 24 h expirée — pour recontacter ce parent, renvoyez un modèle WhatsApp approuvé depuis le flux d&apos;envoi normal.
          </>
        )}
      </div>

      {/* Messages */}
      <div className="flex-1 overflow-y-auto px-4 py-4 bg-slate-50/40">
        {threadLoading ? (
          <div className="flex items-center justify-center py-16">
            <Loader2 className="w-6 h-6 animate-spin text-slate-300" />
          </div>
        ) : (thread?.data?.length ?? 0) === 0 ? (
          <p className="text-center text-xs text-slate-400 py-10">Aucun message dans ce fil.</p>
        ) : (
          <div className="space-y-1">
            {groupMessages(thread!.data).map((group) => (
              <div key={group.key}>
                <div className="flex justify-center my-3">
                  <span className="text-[10px] font-semibold text-slate-400 bg-white border border-slate-200 px-3 py-1 rounded-full">
                    {group.label}
                  </span>
                </div>
                {group.messages.map((m) => (
                  <MessageBubble key={m.id} msg={m} />
                ))}
              </div>
            ))}
            <div ref={threadBottomRef} />
          </div>
        )}
      </div>

      {/* Zone de réponse */}
      <div className="border-t border-slate-100 p-3 md:p-4 shrink-0">
        {replyError && (
          <div className="mb-3 text-xs text-red-600 bg-red-50 border border-red-200 rounded-xl px-3 py-2 flex items-start gap-2">
            <CircleAlert className="w-4 h-4 shrink-0 mt-0.5" />
            <span>{replyError}</span>
          </div>
        )}
        <div className="flex items-end gap-2">
          <textarea
            value={replyText}
            onChange={(e) => setReplyText(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === 'Enter' && !e.shiftKey) {
                e.preventDefault();
                handleSend();
              }
            }}
            disabled={!windowState?.open}
            rows={2}
            maxLength={4000}
            placeholder={
              windowState?.open
                ? 'Votre réponse au parent… (Entrée pour envoyer)'
                : 'Fenêtre de 24 h expirée — renvoyez un modèle approuvé.'
            }
            className="flex-1 resize-none rounded-xl border border-slate-200 bg-slate-50 px-3 py-2.5 text-sm text-slate-700 placeholder:text-slate-400 focus:outline-none focus:ring-2 focus:ring-emerald-500/30 focus:border-emerald-400 disabled:bg-slate-100 disabled:text-slate-400"
          />
          <button
            onClick={handleSend}
            disabled={!canReply}
            className="h-10 w-12 shrink-0 rounded-xl bg-emerald-600 hover:bg-emerald-700 disabled:bg-slate-200 disabled:text-slate-400 text-white flex items-center justify-center transition"
            title={windowState?.open ? 'Envoyer la réponse' : 'Fenêtre de 24 h expirée'}
          >
            {replyPending ? (
              <Loader2 className="w-4 h-4 animate-spin" />
            ) : (
              <Send className="w-4 h-4" />
            )}
          </button>
        </div>
        {senderName && (
          <p className="mt-2 text-[10px] text-slate-400 text-right">
            La réponse sera signée « {senderName} », envoyée depuis le numéro WhatsApp de l&apos;école.
          </p>
        )}
      </div>
    </>
  );
}

/* ═════════════════════════════════════════════════════════════════════════
   BOÎTE COMPLÈTE — page dédiée + vue mobile < md (en-tête sombre + grille)
   ═════════════════════════════════════════════════════════════════════════ */

export default function WhatsAppInboxPanel({
  embedded = false,
  ctl,
}: {
  embedded?: boolean;
  /** Contrôleur partagé (vue intégrée Helm Connect) — sinon un état interne. */
  ctl?: WhatsAppInboxController;
}) {
  const { user } = useAppSession();
  const senderName = [user?.firstName, user?.lastName].filter(Boolean).join(' ').trim() || undefined;
  const fallback = useWhatsAppInboxController({ senderName, enabled: !ctl });
  const c = ctl ?? fallback;
  const replySignerName = senderName;

  return (
    <div className={embedded
      ? 'p-3 md:p-4 space-y-3 h-full flex flex-col'
      : 'p-4 md:p-6 space-y-5 h-[calc(100vh-64px)] flex flex-col'}>
      {/* ── En-tête sombre (parité du module) ── */}
      <div className="flex flex-wrap items-center justify-between gap-4 bg-slate-900 p-5 md:p-6 rounded-[2rem] text-white shadow-2xl shadow-slate-200 shrink-0">
        <div className="flex items-center gap-4 md:gap-6">
          <div className="w-12 h-12 md:w-14 md:h-14 rounded-2xl bg-emerald-500/20 flex items-center justify-center">
            {/* ⭐ 2026-12-22 (demande promoteur) — icône WhatsApp OFFICIELLE */}
            <WhatsAppIcon className="w-7 h-7" />
          </div>
          <div>
            <div className="flex items-center gap-2 flex-wrap">
              <h1 className="text-lg md:text-2xl font-bold">Boîte de réception WhatsApp</h1>
              {c.unreadTotal > 0 && (
                <span className="bg-emerald-500 text-white text-[11px] font-bold px-2 py-0.5 rounded-full">
                  {c.unreadTotal} non lu{c.unreadTotal > 1 ? 's' : ''}
                </span>
              )}
            </div>
            <p className="text-slate-300 text-xs md:text-sm mt-1">
              Les réponses des parents aux messages de l&apos;école arrivent ici.
            </p>
          </div>
        </div>
        <div className="flex items-center gap-2 md:gap-3">
          <HeaderChip icon={Inbox} label="Conversations" value={c.stats?.totalConversations ?? c.total} />
          <HeaderChip icon={Clock} label="Reçues 24 h" value={c.stats?.incomingLast24h ?? 0} />
          <HeaderChip icon={Send} label="Réponses 24 h" value={c.stats?.repliesLast24h ?? 0} />
          <button
            onClick={() => c.refetch()}
            className="h-9 px-3 rounded-xl bg-white/10 hover:bg-white/20 text-white text-xs font-semibold flex items-center gap-2 transition"
            title="Actualiser"
          >
            <RefreshCw className={`w-4 h-4 ${c.isFetching ? 'animate-spin' : ''}`} />
            Actualiser
          </button>
        </div>
      </div>

      {/* ── Zone principale : liste + fil ── */}
      <div className="flex-1 min-h-0 grid grid-cols-1 lg:grid-cols-[380px_1fr] gap-4">
        {/* Liste des conversations */}
        <div className={`${c.showThread ? 'hidden lg:flex' : 'flex'} flex-col min-h-0 bg-white border border-slate-200 rounded-3xl shadow-sm overflow-hidden`}>
          <div className="p-4 border-b border-slate-100 space-y-3 shrink-0">
            <div className="relative">
              <Search className="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-slate-400" />
              <input
                value={c.search}
                onChange={(e) => c.setSearch(e.target.value)}
                placeholder="Rechercher un parent, un élève, un numéro…"
                className="w-full h-10 pl-9 pr-3 rounded-xl bg-slate-50 border border-slate-200 text-sm text-slate-700 placeholder:text-slate-400 focus:outline-none focus:ring-2 focus:ring-emerald-500/30 focus:border-emerald-400"
              />
            </div>
            <div className="flex items-center gap-2">
              {([
                { id: '', label: 'Toutes' },
                { id: 'OPEN', label: 'Ouvertes' },
                { id: 'ARCHIVED', label: 'Archivées' },
              ]).map((f) => (
                <button
                  key={f.id}
                  onClick={() => c.setStatusFilter(f.id as '' | 'OPEN' | 'ARCHIVED')}
                  className={`h-8 px-3 rounded-lg text-xs font-semibold transition ${
                    c.statusFilter === f.id
                      ? 'bg-slate-900 text-white'
                      : 'bg-slate-100 text-slate-600 hover:bg-slate-200'
                  }`}
                >
                  {f.label}
                </button>
              ))}
            </div>
          </div>

          <div className="flex-1 overflow-y-auto">
            {c.isLoading ? (
              <div className="flex items-center justify-center py-16">
                <Loader2 className="w-6 h-6 animate-spin text-slate-300" />
              </div>
            ) : c.conversations.length === 0 ? (
              <div className="flex flex-col items-center justify-center py-16 px-6 text-center">
                <div className="w-14 h-14 rounded-2xl bg-emerald-50 flex items-center justify-center mb-4">
                  <MessageSquare className="w-7 h-7 text-emerald-400" />
                </div>
                <p className="text-sm font-semibold text-slate-700">Aucune réponse pour le moment</p>
                <p className="text-xs text-slate-400 mt-1 leading-relaxed">
                  Quand un parent répond à un message envoyé par l&apos;école
                  (reçu, bulletin, notification…), sa réponse apparaît ici.
                </p>
              </div>
            ) : (
              c.conversations.map((conv) => (
                <ConversationRow
                  key={conv.id}
                  conv={conv}
                  active={conv.id === c.selectedId}
                  onClick={() => c.openConversation(conv)}
                />
              ))
            )}
          </div>
        </div>

        {/* Fil de discussion */}
        <div className={`${c.showThread ? 'flex' : 'hidden lg:flex'} flex-col min-h-0 bg-white border border-slate-200 rounded-3xl shadow-sm overflow-hidden`}>
          {c.selectedId && c.selectedConv ? (
            <ThreadBody
              ctl={c}
              senderName={replySignerName}
            />
          ) : (
            <div className="flex flex-col items-center justify-center flex-1 px-8 text-center">
              <div className="w-16 h-16 rounded-3xl bg-emerald-50 flex items-center justify-center mb-5">
                <MessageSquare className="w-8 h-8 text-emerald-400" />
              </div>
              <p className="text-base font-semibold text-slate-700">Sélectionnez une conversation</p>
              <p className="text-sm text-slate-400 mt-2 max-w-sm leading-relaxed">
                Choisissez dans la liste la réponse d&apos;un parent à laquelle vous souhaitez
                répondre. Vous pouvez répondre directement pendant 24 h après son dernier message.
              </p>
            </div>
          )}
        </div>
      </div>
    </div>
  );
}

/* ─── Sous-composants ───────────────────────────────────────────────────── */

function HeaderChip({ icon: Icon, label, value }: { icon: any; label: string; value: number }) {
  return (
    <div className="hidden md:flex flex-col items-start px-3 py-1.5 rounded-xl bg-white/10">
      <span className="text-[10px] text-slate-300 flex items-center gap-1">
        <Icon className="w-3 h-3" /> {label}
      </span>
      <span className="text-sm font-bold text-white">{value}</span>
    </div>
  );
}

function ConversationRow({
  conv, active, onClick,
}: {
  conv: WhatsAppInboxConversation;
  active: boolean;
  onClick: () => void;
}) {
  const isIn = conv.lastMessageDirection === 'IN';
  return (
    <button
      onClick={onClick}
      className={`w-full text-left px-4 py-3.5 border-b border-slate-100 transition flex items-start gap-3 ${
        active ? 'bg-emerald-50/70' : 'hover:bg-slate-50'
      }`}
    >
      <div className={`w-10 h-10 rounded-full flex items-center justify-center text-xs font-bold shrink-0 ${
        isIn ? 'bg-emerald-600 text-white' : 'bg-slate-300 text-slate-600'
      }`}>
        {initials(displayName(conv))}
      </div>
      <div className="min-w-0 flex-1">
        <div className="flex items-center justify-between gap-2">
          <p className={`text-sm truncate ${conv.unreadCount > 0 ? 'font-bold text-slate-800' : 'font-semibold text-slate-700'}`}>
            {displayName(conv)}
          </p>
          <span className="text-[10px] text-slate-400 shrink-0">{formatRelative(conv.lastMessageAt)}</span>
        </div>
        {conv.studentsLabel && (
          <p className="text-[10px] text-slate-400 truncate mt-0.5">{conv.studentsLabel}</p>
        )}
        <div className="flex items-center justify-between gap-2 mt-1">
          <p className={`text-xs truncate ${conv.unreadCount > 0 ? 'text-slate-700 font-medium' : 'text-slate-400'}`}>
            <span className="mr-1">{isIn ? '' : 'Vous :'}</span>
            {conv.lastMessagePreview || '—'}
          </p>
          {conv.unreadCount > 0 && (
            <span className="shrink-0 min-w-5 h-5 px-1.5 rounded-full bg-emerald-600 text-white text-[10px] font-bold flex items-center justify-center">
              {conv.unreadCount}
            </span>
          )}
        </div>
      </div>
    </button>
  );
}

function MessageBubble({ msg }: { msg: WhatsAppInboxMessage }) {
  const isOut = msg.direction === 'OUT';
  const isMediaOrMeta = msg.body.startsWith('[média')
    || msg.body.startsWith('[position')
    || msg.body.startsWith('[contact')
    || msg.body.startsWith('[réaction')
    || msg.body.startsWith('[message ')
    || msg.body.startsWith('[template]');
  // ⭐ 2026-12-22 — Citation façon WhatsApp natif : quand le parent a répondu
  //  à un message précis de l'école (bulletin API, réponse, auto-réponse),
  //  le message sortant cité est affiché EN HAUT DE SA BULLE (bloc compact
  //  bordure gauche) — le secrétariat voit immédiatement de quoi le parent
  //  parle. La bulle est résolue côté backend (quotedBody/quotedSentAt).
  const hasQuote = !!msg.quotedBody;
  return (
    <div className={`flex ${isOut ? 'justify-end' : 'justify-start'} my-1`}>
      <div
        className={`max-w-[85%] md:max-w-[70%] rounded-2xl px-3.5 py-2.5 shadow-sm ${
          isOut ? 'bg-emerald-600 text-white rounded-br-sm' : 'bg-white border border-slate-200 text-slate-800 rounded-bl-sm'
        }`}
      >
        {/* ⭐ 2026-12-22 — Bulle citée (message de l'école auquel le parent a répondu) */}
        {hasQuote && (
          <div
            className={`rounded-lg border-l-[3px] px-2.5 py-1.5 mb-2 ${
              isOut
                ? 'bg-emerald-700/40 border-emerald-200'
                : 'bg-slate-100 border-emerald-500'
            }`}
          >
            <p className={`text-[10px] font-bold ${isOut ? 'text-emerald-100' : 'text-emerald-700'}`}>
              L&apos;école · {msg.quotedSentAt ? formatTime(msg.quotedSentAt) : ''}
            </p>
            <p className={`text-xs line-clamp-3 whitespace-pre-wrap break-words ${isOut ? 'text-emerald-50' : 'text-slate-600'}`}>
              {msg.quotedBody}
            </p>
          </div>
        )}
        {/* Type : réponse de bouton rapide / interactif */}
        {!isOut && msg.type === 'button' && (
          <div className="flex items-center gap-1.5 text-[10px] font-bold text-emerald-700 bg-emerald-50 border border-emerald-200 rounded-lg px-2 py-1 mb-1.5 w-fit">
            <MousePointerClick className="w-3 h-3" />
            Réponse au bouton
          </div>
        )}
        {!isOut && msg.type === 'interactive' && (
          <div className="flex items-center gap-1.5 text-[10px] font-bold text-sky-700 bg-sky-50 border border-sky-200 rounded-lg px-2 py-1 mb-1.5 w-fit">
            <MousePointerClick className="w-3 h-3" />
            Réponse interactive
          </div>
        )}
        {isMediaOrMeta ? (
          <p className="text-xs italic opacity-90">{msg.body}</p>
        ) : (
          <p className="text-sm whitespace-pre-wrap break-words leading-relaxed">{msg.body}</p>
        )}

        <div className={`flex items-center gap-1.5 mt-1 ${isOut ? 'justify-end' : 'justify-start'}`}>
          {isOut && msg.isAutoReply && (
            <span className="flex items-center gap-1 text-[10px] font-semibold bg-white/20 rounded px-1.5 py-0.5">
              <BotMessageSquare className="w-3 h-3" /> auto
            </span>
          )}
          {isOut && msg.sentByName && !msg.isAutoReply && (
            <span className="flex items-center gap-1 text-[10px] font-semibold bg-white/20 rounded px-1.5 py-0.5">
              <User className="w-3 h-3" /> {msg.sentByName}
            </span>
          )}
          <span className={`text-[10px] ${isOut ? 'text-emerald-100' : 'text-slate-400'}`}>
            {formatTime(msg.createdAt)}
          </span>
          {isOut && msg.status === 'FAILED' && (
            <CircleAlert className="w-3 h-3 text-red-300" />
          )}
        </div>
      </div>
    </div>
  );
}

/** Regroupe les messages par jour pour l'affichage du fil. */
function groupMessages(messages: WhatsAppInboxMessage[]) {
  const groups: Array<{ key: string; label: string; messages: WhatsAppInboxMessage[] }> = [];
  let current: { key: string; label: string; messages: WhatsAppInboxMessage[] } | null = null;
  for (const m of messages) {
    const key = new Date(m.createdAt).toDateString();
    if (!current || current.key !== key) {
      current = { key, label: formatDateDay(m.createdAt), messages: [] };
      groups.push(current);
    }
    current.messages.push(m);
  }
  return groups;
}
