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
 * Supprimés (retour direction) : Attestation de paiement, Bulletin de
 * notes, Carnet de liaison — seuls les certificats de scolarité générés
 * par l'école apparaissent désormais.
 * ============================================================================
 */

import { useCallback, useEffect, useState } from "react";
import { Folder, FileText, Download, Eye, Loader2, AlertCircle, User } from "lucide-react";
import { toast } from "sonner";
import { useParentChildren } from "@/lib/query/parent-hooks";

interface ChildDoc {
  id: string;
  fileName: string;
  fileSize?: number | null;
  createdAt?: string;
  downloadUrl?: string;
}

export default function ParentDocumentsPage() {
  const { data: children, isLoading: childrenLoading } = useParentChildren(undefined);
  const [childId, setChildId] = useState<string>("");
  const [docs, setDocs] = useState<ChildDoc[]>([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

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

  useEffect(() => {
    loadDocs(childId);
  }, [childId, loadDocs]);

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
        <div className="flex items-center gap-3 mb-1">
          <FileText className="h-8 w-8 text-blue-600" />
          <div>
            <h3 className="font-bold text-slate-900">Certificats de scolarité</h3>
            <p className="text-xs text-slate-500">
              {currentChild
                ? `Générés par l'école pour ${currentChild.firstName} — visualisables et téléchargeables ici.`
                : "Générés par l'école — visualisables et téléchargeables ici."}
            </p>
          </div>
        </div>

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
            Aucun certificat disponible pour l'instant — dès que l'école
            génère le certificat de scolarité de votre enfant, il apparaîtra
            ici automatiquement (avec une notification).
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
