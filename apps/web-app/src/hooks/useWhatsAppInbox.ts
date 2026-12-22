/**
 * ============================================================================
 * USE WHATSAPP INBOX — Boîte de réception WhatsApp (réponses parents)
 * ============================================================================
 *
 * ⭐ 2026-12-21 — Réception des réponses des parents dans Helm Connect.
 *
 * Hook React Query consommé par le sous-onglet « Boîte de réception WhatsApp »
 * (src/app/app/communication/whatsapp-inbox). Miroir de useWhatsAppLogs.ts :
 * tenantId résolu depuis le cookie x-tenant-id, requêtes via le BFF
 * /api/communication/whatsapp-inbox, polling 10 s pour les non-lus
 * (le backend diffuse aussi whatsapp:inbox:new via Socket.io).
 * ============================================================================
 */

'use client';

import { useQuery, useMutation, useQueryClient, useQuery as useRQuery } from '@tanstack/react-query';

/** tenantId depuis le cookie x-tenant-id (pattern useEmailLogs). */
function getTenantIdFromCookie(): string | null {
  if (typeof document === 'undefined') return null;
  const match = document.cookie.match(/(?:^|;\s*)x-tenant-id=([^;]+)/);
  return match ? decodeURIComponent(match[1]) : null;
}

export interface WhatsAppInboxConversation {
  id: string;
  tenantId: string;
  phone: string; // E.164
  contactName: string | null;
  guardianId: string | null;
  guardianName: string | null;
  studentsLabel: string | null;
  lastMessageAt: string;
  lastMessagePreview: string | null;
  lastMessageDirection: 'IN' | 'OUT';
  unreadCount: number;
  status: 'OPEN' | 'ARCHIVED';
  createdAt: string;
  updatedAt: string;
}

export interface WhatsAppInboxMessage {
  id: string;
  tenantId: string;
  conversationId: string;
  direction: 'IN' | 'OUT';
  type: string; // text | button | interactive | template | image | …
  body: string;
  providerId: string | null;
  templateName: string | null;
  buttonTitle: string | null;
  status: string | null; // OUT : SENT | DELIVERED | READ | FAILED
  errorMessage: string | null;
  logId: string | null;
  /** ⭐ 2026-12-22 — Citation : wamid du message auquel le parent a répondu. */
  quotedWamid: string | null;
  /** ⭐ 2026-12-22 — Contenu du message cité (corps du template rendu). */
  quotedBody: string | null;
  /** ⭐ 2026-12-22 — Date d'envoi du message cité. */
  quotedSentAt: string | null;
  isAutoReply: boolean;
  sentByName: string | null;
  createdAt: string;
}

export interface WhatsAppInboxWindow {
  open: boolean;
  expiresAt: string | null;
  remainingMs: number;
}

export interface WhatsAppInboxMessagesResponse {
  conversation: WhatsAppInboxConversation;
  data: WhatsAppInboxMessage[];
  total: number;
  page: number;
  pageSize: number;
  totalPages: number;
  window: WhatsAppInboxWindow;
}

export interface WhatsAppInboxStats {
  totalConversations: number;
  openConversations: number;
  unreadTotal: number;
  incomingLast24h: number;
  repliesLast24h: number;
}

/* ═════════════════ Liste des conversations ═════════════════ */

interface UseConversationsOptions {
  tenantId?: string;
  search?: string;
  status?: string;
  page?: number;
  pageSize?: number;
  enabled?: boolean;
  /** Polling de rafraîchissement (ms) — défaut 10 s (réponses parents). */
  refetchInterval?: number | false;
}

export function useWhatsAppInboxConversations(options: UseConversationsOptions = {}) {
  const {
    tenantId, search, status, page = 1, pageSize = 25,
    enabled = true, refetchInterval = 10_000,
  } = options;

  const effectiveTenantId = tenantId || getTenantIdFromCookie();

  const query = useRQuery<{
    data: WhatsAppInboxConversation[];
    total: number;
    page: number;
    pageSize: number;
    totalPages: number;
    unreadTotal: number;
  }>({
    queryKey: ['whatsapp-inbox-conversations', effectiveTenantId, search, status, page, pageSize],
    queryFn: async () => {
      const params = new URLSearchParams();
      if (effectiveTenantId) params.set('tenantId', effectiveTenantId);
      if (search) params.set('search', search);
      if (status) params.set('status', status);
      params.set('page', String(page));
      params.set('pageSize', String(pageSize));

      const res = await fetch(`/api/communication/whatsapp-inbox/conversations?${params.toString()}`, {
        credentials: 'include',
      });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      return res.json();
    },
    enabled: !!effectiveTenantId && enabled,
    staleTime: 10_000,
    refetchInterval,
    refetchOnWindowFocus: true,
  });

  return {
    conversations: query.data?.data ?? [],
    total: query.data?.total ?? 0,
    totalPages: query.data?.totalPages ?? 0,
    unreadTotal: query.data?.unreadTotal ?? 0,
    isLoading: query.isLoading,
    isFetching: query.isFetching,
    error: query.error,
    refetch: query.refetch,
  };
}

/* ═════════════════ Fil d'une conversation ═════════════════ */

interface UseMessagesOptions {
  tenantId?: string;
  conversationId: string | null;
  page?: number;
  pageSize?: number;
  enabled?: boolean;
}

export function useWhatsAppInboxMessages(options: UseMessagesOptions) {
  const { tenantId, conversationId, page = 1, pageSize = 50, enabled = true } = options;
  const effectiveTenantId = tenantId || getTenantIdFromCookie();

  return useQuery<WhatsAppInboxMessagesResponse>({
    queryKey: ['whatsapp-inbox-messages', effectiveTenantId, conversationId, page, pageSize],
    queryFn: async () => {
      const params = new URLSearchParams();
      if (effectiveTenantId) params.set('tenantId', effectiveTenantId);
      params.set('page', String(page));
      params.set('pageSize', String(pageSize));
      const res = await fetch(
        `/api/communication/whatsapp-inbox/conversations/${conversationId}/messages?${params.toString()}`,
        { credentials: 'include' },
      );
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      return res.json();
    },
    enabled: !!effectiveTenantId && !!conversationId && enabled,
    staleTime: 10_000,
    refetchInterval: 10_000,
    refetchOnWindowFocus: true,
  });
}

/* ═════════════════ Statistiques d'en-tête ═════════════════ */

export function useWhatsAppInboxStats(options: { tenantId?: string; enabled?: boolean } = {}) {
  const { tenantId, enabled = true } = options;
  const effectiveTenantId = tenantId || getTenantIdFromCookie();

  return useQuery<WhatsAppInboxStats>({
    queryKey: ['whatsapp-inbox-stats', effectiveTenantId],
    queryFn: async () => {
      const params = new URLSearchParams();
      if (effectiveTenantId) params.set('tenantId', effectiveTenantId);
      const res = await fetch(`/api/communication/whatsapp-inbox/stats?${params.toString()}`, {
        credentials: 'include',
      });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      return res.json();
    },
    enabled: !!effectiveTenantId && enabled,
    staleTime: 30_000,
    refetchInterval: 30_000,
    refetchOnWindowFocus: true,
  });
}

/* ═════════════════ Mutations (lu / réponse) ═════════════════ */

/** Marque une conversation comme lue. */
export function useMarkConversationRead(options: { tenantId?: string } = {}) {
  const qc = useQueryClient();
  const effectiveTenantId = options.tenantId || getTenantIdFromCookie();

  return useMutation({
    mutationFn: async (conversationId: string) => {
      const params = new URLSearchParams();
      if (effectiveTenantId) params.set('tenantId', effectiveTenantId);
      const res = await fetch(
        `/api/communication/whatsapp-inbox/conversations/${conversationId}/read?${params.toString()}`,
        { method: 'POST', credentials: 'include', headers: { 'Content-Type': 'application/json' } },
      );
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      return res.json();
    },
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ['whatsapp-inbox-conversations'] });
      qc.invalidateQueries({ queryKey: ['whatsapp-inbox-stats'] });
    },
  });
}

/** Réponse de l'école (message libre — fenêtre 24 h Meta). */
export function useReplyConversation(options: { tenantId?: string; senderName?: string } = {}) {
  const qc = useQueryClient();
  const effectiveTenantId = options.tenantId || getTenantIdFromCookie();

  return useMutation<
    WhatsAppInboxMessage,
    Error,
    { conversationId: string; text: string }
  >({
    mutationFn: async ({ conversationId, text }) => {
      const params = new URLSearchParams();
      if (effectiveTenantId) params.set('tenantId', effectiveTenantId);
      const res = await fetch(
        `/api/communication/whatsapp-inbox/conversations/${conversationId}/reply?${params.toString()}`,
        {
          method: 'POST',
          credentials: 'include',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ text, senderName: options.senderName || undefined }),
        },
      );
      const json = await res.json().catch(() => null);
      if (!res.ok) {
        const message = json?.error || json?.backendError?.message || `Échec de l'envoi (HTTP ${res.status})`;
        throw new Error(message);
      }
      return json;
    },
    onSuccess: (_data, variables) => {
      qc.invalidateQueries({ queryKey: ['whatsapp-inbox-messages', effectiveTenantId, variables.conversationId] });
      qc.invalidateQueries({ queryKey: ['whatsapp-inbox-conversations'] });
      qc.invalidateQueries({ queryKey: ['whatsapp-inbox-stats'] });
    },
  });
}

export default useWhatsAppInboxConversations;
