"use client";

/**
 * Parent Portal — Documents
 * ============================================================================
 * ⭐ 2026-12-14 (demande promoteur) — CERTIFICAT DE SCOLARITÉ RÉEL :
 * quand l'école génère le certificat (module élève → Certificats de
 * Scolarité), le PDF est archivé côté serveur et le parent le reçoit ICI :
 * visualisation dans l'onglet + téléchargement PDF. Fin des cartes
 * statiques « disponible prochainement ».
 *
 * ⭐ 2026-12-14 (2ᵉ passe) — DEMANDE DE CERTIFICAT PAR LE PARENT :
 * bouton « Demander un certificat de scolarité » par enfant — l'école reçoit
 * la demande (notification + sonnerie), l'approuve, génère le certificat via
 * son flux existant, et le parent le reçoit ICI (visualiser + télécharger).
 * Suivi du statut de la demande : En attente / Approuvée / Livrée / Refusée.
 *
 * Supprimés (retour direction) : Attestation de paiement, Bulletin de
 * notes, Carnet de liaison — seuls les certificats de scolarité générés
 * par l'école apparaissent désormais.
 * ============================================================================
 */

import { useCallback, useEffect, useState } from "react";
import {
  Folder, FileText, Download, Eye, Loader2, AlertCircle, User,
  ScrollText, Send, CheckCircle2, Clock, XCircle, CheckCheck,
} from "lucide-react";
import { toast } from "sonner";
import { useParentChildren } from "@/lib/query/parent-hooks";

interface ChildDoc {
  id: string;
  fileName: string;
  fileSize?: number | null;
  createdAt?: string;
  downloadUrl?: string;
}

/** ⭐ Demande de certificat (GET /parent/certificate-requests) */
interface CertRequest {
  id: string;
  studentId: string;
  status: string; // PENDING | APPROVED | REJECTED | COMPLETED
  note: string | null;
  rejectionReason: string | null;
  documentId: string | null;
  createdAt: string;
  processedAt: string | null;
  studentName: string;
  matricule?: string | null;
  className?: string | null;
}

const STATUS_META: Record<string, { label: string; cls: string; icon: typeof Clock }> = {
  PENDING: { label: "En attente de l'école", cls: "bg-amber-50 text-amber-800 border-amber-200", icon: Clock },
  APPROVED: { label: "Approuvée — en préparation", cls: "bg-blue-50 text-blue-800 border-blue-200", icon: CheckCircle2 },
  COMPLETED: { label: "Livrée — voir ci-dessous", cls: "bg-emerald-50 text-emerald-800 border-emerald-200", icon: CheckCheck },
  REJECTED: { label: "Refusée", cls: "bg-red-50 text-red-700 border-red-200", icon: XCircle },
};

export default function ParentDocumentsPage() {
  const { data: children, isLoading: childrenLoading } = useParentChildren(undefined);
  const [childId, setChildId] = useState<string>("");
  const [docs, setDocs] = useState<ChildDoc[]>([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  // ⭐ Demande de certificat
  const [requests, setRequests] = useState<CertRequest[]>([]);
  const [requesting, setRequesting] = useState(false);

  useEffect(() => {
    if (!childId && children && children.length > 0) {
      setChildId((children[0] as any)?.studentId || (children[0] as any)?.id || "");
    }
  }, [children, childId]);

  const loadDocs = useCallback(async (sid: string) => {
    if (!sid) return;
    setLoading(true);
    setError(null);
    try {
      const res = await fetch(
        `/api/parent/children/${sid}/documents`,
        { credentials: "include" },
      );
      if (!res.ok) throw new Error("Chargement impossible");
      const data = await res.json();
      setDocs(Array.isArray(data) ? data : data?.items || []);
    } catch (e: any) {
      setError(e?.message || "Erreur");
      setDocs([]);
    } finally {
      setLoading(false);
    }
  }, []);

  const loadRequests = useCallback(async () => {
    try {
      const res = await fetch("/api/parent/certificate-requests", {
        credentials: "include",
      });
      const data = await res.json().catch(() => null);
      setRequests(Array.isArray(data?.items) ? data.items : []);
    } catch {
      setRequests([]); // suivi non bloquant
    }
  }, []);

  useEffect(() => {
    loadDocs(childId);
  }, [childId, loadDocs]);

  useEffect(() => {
    loadRequests();
  }, [loadRequests]);

  /** ⭐ Demander un certificat de scolarité pour l'enfant sélectionné. */
  const requestCertificate = async () => {
    if (!childId) return;
    setRequesting(true);
    try {
      const res = await fetch("/api/parent/certificate-requests", {
        method: "POST",
        credentials: "include",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ studentId: childId }),
      });
      const data = await res.json().catch(() => null);
      if (!res.ok) {
        throw new Error(data?.message || `HTTP ${res.status}`);
      }
      toast.success("Demande envoyée à l'école", {
        description:
          "Vous recevrez une notification dès que le certificat sera disponible (avec le PDF à télécharger).",
      });
      await loadRequests();
    } catch (e: any) {
      toast.error("Demande impossible", { description: e.message });
    } finally {
      setRequesting(false);
    }
  };

  /** Visualiser : fetch authentifié → blob → nouvel onglet. */
  const openDoc = async (d: ChildDoc) => {
    try {
      const res = await fetch(`/api${d.downloadUrl}`, {
        credentials: "include",
      });
      if (!res.ok) throw new Error();
      const blob = await res.blob();
      const url = URL.createObjectURL(blob);
      window.open(url, "_blank");
      setTimeout(() => URL.revokeObjectURL(url), 60_000);
    } catch {
      toast.error("Erreur", { description: "Impossible d'ouvrir le certificat" });
    }
  };

  /** Télécharger : fetch authentifié → téléchargement navigateur. */
  const downloadDoc = async (d: ChildDoc) => {
    try {
      const res = await fetch(`/api${d.downloadUrl}`, {
        credentials: "include",
      });
      if (!res.ok) throw new Error();
      const blob = await res.blob();
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = d.fileName || "certificat_scolarite.pdf";
      document.body.appendChild(a);
      a.click();
      a.remove();
      setTimeout(() => URL.revokeObjectURL(url), 60_000);
      toast.success("Téléchargement lancé");
    } catch {
      toast.error("Erreur", { description: "Impossible de télécharger le certificat" });
    }
  };

  const currentChild = (children || []).find(
    (c: any) => (c.studentId || c.id) === childId,
  );

  // Demandes de l'enfant affiché, la plus récente d'abord
  const childRequests = requests.filter((r) => r.studentId === childId);
  const latest = childRequests[0] || null;
  const hasActiveRequest =
    !!latest && ["PENDING", "APPROVED"].includes(latest.status);

  return (
    <div className="space-y-4">
      <div className="flex items-center gap-2 mb-2">
        <Folder className="h-5 w-5 text-slate-600" />
        <h2 className="text-lg font-bold text-slate-900">Documents</h2>
      </div>

      {/* Sélecteur d'enfant */}
      {children && children.length > 0 && (
        <div className="flex flex-wrap items-center gap-2">
          <User className="h-4 w-4 text-slate-500" />
          {children.map((c: any) => {
            const id = c.studentId || c.id;
            return (
              <button
                key={id}
                onClick={() => setChildId(id)}
                className={`px-3 py-1.5 text-xs font-semibold rounded-full border transition ${
                  id === childId
                    ? "bg-blue-600 text-white border-blue-600"
                    : "bg-white text-slate-600 border-slate-200 hover:border-blue-300"
                }`}
              >
                {c.firstName} {c.lastName}
              </button>
            );
          })}
        </div>
      )}

      <div className="bg-white rounded-xl border border-slate-200 p-5">
        <div className="flex flex-wrap items-center gap-3 mb-1">
          <FileText className="h-8 w-8 text-blue-600" />
          <div className="min-w-0 flex-1">
            <h3 className="font-bold text-slate-900">Certificats de scolarité</h3>
            <p className="text-xs text-slate-500">
              {currentChild
                ? `Générés par l'école pour ${currentChild.firstName} — visualisables et téléchargeables ici.`
                : "Générés par l'école — visualisables et téléchargeables ici."}
            </p>
          </div>
          {/* ⭐ Demander un certificat — masqué si une demande est active */}
          {!hasActiveRequest && (
            <button
              onClick={requestCertificate}
              disabled={requesting || childrenLoading || !childId}
              className="flex items-center gap-2 px-4 py-2 text-sm font-bold text-white bg-blue-600 hover:bg-blue-700 disabled:opacity-50 rounded-lg shadow-sm"
            >
              {requesting ? (
                <Loader2 className="h-4 w-4 animate-spin" />
              ) : (
                <Send className="h-4 w-4" />
              )}
              Demander un certificat de scolarité
            </button>
          )}
        </div>

        {/* ⭐ Suivi de la demande en cours / dernière demande */}
        {latest && (
          <div
            className={`mt-3 flex flex-wrap items-center gap-2 rounded-lg border px-4 py-3 text-sm ${STATUS_META[latest.status]?.cls || "bg-slate-50 text-slate-700 border-slate-200"}`}
          >
            {(() => {
              const Icon = STATUS_META[latest.status]?.icon || Clock;
              return <Icon className="h-4 w-4 shrink-0" />;
            })()}
            <span className="font-bold">
              Demande du{" "}
              {new Date(latest.createdAt).toLocaleDateString("fr-FR", {
                day: "2-digit",
                month: "long",
                year: "numeric",
              })}
              {" — "}
              {STATUS_META[latest.status]?.label || latest.status}
            </span>
            {latest.status === "REJECTED" && latest.rejectionReason && (
              <span className="text-xs">Motif : {latest.rejectionReason}</span>
            )}
          </div>
        )}

        {childrenLoading || loading ? (
          <div className="flex items-center gap-2 text-sm text-slate-500 mt-4">
            <Loader2 className="h-4 w-4 animate-spin" /> Chargement…
          </div>
        ) : error ? (
          <div className="flex items-center gap-2 text-sm text-red-600 mt-4">
            <AlertCircle className="h-4 w-4" /> {error}
          </div>
        ) : docs.length === 0 ? (
          <p className="text-sm text-slate-500 mt-4">
            {hasActiveRequest
              ? "Votre demande est enregistrée — le certificat apparaîtra ici dès que l'école l'aura généré (avec une notification)."
              : "Aucun certificat disponible pour l'instant — demandez-le avec le bouton ci-dessus : l'école recevra votre demande et générera le certificat."}
          </p>
        ) : (
          <ul className="mt-4 space-y-3">
            {docs.map((d) => (
              <li
                key={d.id}
                className="flex flex-wrap items-center justify-between gap-3 rounded-lg border border-slate-200 px-4 py-3"
              >
                <div className="min-w-0">
                  <p className="text-sm font-semibold text-slate-900 truncate">
                    {d.fileName || "certificat_scolarite.pdf"}
                  </p>
                  <p className="text-xs text-slate-500">
                    {d.createdAt
                      ? new Date(d.createdAt).toLocaleDateString("fr-FR", {
                          day: "2-digit",
                          month: "long",
                          year: "numeric",
                        })
                      : ""}
                    {d.fileSize ? ` · ${(d.fileSize / 1024).toFixed(0)} Ko` : ""}
                  </p>
                </div>
                <div className="flex items-center gap-2">
                  <button
                    onClick={() => openDoc(d)}
                    className="flex items-center gap-1.5 px-3 py-1.5 text-sm font-semibold text-slate-700 bg-slate-50 border border-slate-200 rounded-lg hover:bg-slate-100"
                  >
                    <Eye className="h-4 w-4" /> Visualiser
                  </button>
                  <button
                    onClick={() => downloadDoc(d)}
                    className="flex items-center gap-1.5 px-3 py-1.5 text-sm font-semibold text-blue-700 bg-blue-50 border border-blue-200 rounded-lg hover:bg-blue-100"
                  >
                    <Download className="h-4 w-4" /> Télécharger PDF
                  </button>
                </div>
              </li>
            ))}
          </ul>
        )}
      </div>
    </div>
  );
}
