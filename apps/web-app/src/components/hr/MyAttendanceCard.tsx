"use client";

/**
 * ============================================================================
 * MyAttendanceCard — Carte "Ma présence du jour" pour le dashboard enseignant
 * ============================================================================
 *
 * Permet à l'enseignant de marquer SA présence depuis son téléphone/PC :
 *   - Demande la géoloc navigateur (useGeolocation hook)
 *   - Envoie coords au backend POST /api/hr/attendance/self-check-in
 *   - Le backend vérifie le rayon (100m par défaut) et refuse si hors zone
 *
 * États gérés :
 *   - Pas encore pointé → bouton "🎯 Pointer ma présence"
 *   - Pointé (check-in) → badge vert avec heure + bouton "🏁 Fin de journée"
 *   - Pointé (check-out) → badge complet avec heures travaillées
 *   - Refusé (hors rayon) → message d'erreur avec distance
 *   - Refusé (coords école non configurées) → message d'avertissement
 *   - Marqué par semainier → badge "Marqué par le semainier" (non modifiable)
 *
 * ⭐ Mutual exclusion : si présence déjà marquée par le semainier → pas de bouton.
 * ============================================================================
 */

import { useState, useEffect, useCallback } from "react";
import {
  MapPin, Loader2, CheckCircle2, XCircle, Clock, LogOut,
  AlertTriangle, UserCheck, Navigation,
} from "lucide-react";
import { toast } from "sonner";
import { useGeolocation } from "@/hooks/useGeolocation";
import { useAppSession } from "@/contexts/AppSessionContext";
// ⭐ P4-final : carte bilingue (piste EN → anglais)
import { useL } from "@/lib/i18n/bilingual";

const cn = (...c: (string | boolean | undefined)[]) => c.filter(Boolean).join(" ");

interface MyAttendanceCardProps {
  /** Date cible (YYYY-MM-DD). Défaut = aujourd'hui. */
  date?: string;
}

export function MyAttendanceCard({ date }: MyAttendanceCardProps) {
  const { user } = useAppSession();
  const targetDate = date || new Date().toISOString().split('T')[0];
  // ⭐ P4-final : libellés dans la langue du profil (piste EN → anglais)
  const L = useL();

  const [attendance, setAttendance] = useState<any>(null);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  // ⭐ 2026-12-12 — heure d'arrivée DÉCLARÉE (optionnelle — sinon maintenant) :
  //    le promoteur exige que l'enseignant renseigne SON heure d'arrivée du
  //    jour ; la présence n'est enregistrée QUE par ce pointage volontaire.
  const [declaredTime, setDeclaredTime] = useState<string>("");

  const { position, loading: geoLoading, error: geoError, getPosition } = useGeolocation();

  // === Charger la présence du jour ===
  const loadAttendance = useCallback(async () => {
    setLoading(true);
    try {
      const res = await fetch(`/api/hr/attendance/my-today?date=${targetDate}`, { credentials: "include" });
      if (res.ok) {
        const data = await res.json();
        setAttendance(data);
      } else {
        setAttendance(null);
      }
    } catch {
      setAttendance(null);
    } finally {
      setLoading(false);
    }
  }, [targetDate]);

  useEffect(() => { loadAttendance(); }, [loadAttendance]);

  // === Action : Pointer ma présence ===
  // ⭐ 2026-09-15 : statut paramétrable — PRESENT (par défaut) ou LATE
  //    (« Je suis en retard ») — le DTO SelfCheckInDto accepte les deux.
  const handleCheckIn = async (status: "PRESENT" | "LATE" = "PRESENT") => {
    setSaving(true);
    try {
      // 1. Demander la position GPS
      const pos = await getPosition();
      toast.info("📍 Position GPS obtenue", {
        description: `Précision: ${pos.accuracy.toFixed(0)}m — vérification en cours...`,
      });

      // 2. Envoyer au backend
      const res = await fetch("/api/hr/attendance/self-check-in", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        credentials: "include",
        body: JSON.stringify({
          date: targetDate,
          status,
          // ⭐ heure d'arrivée déclarée (validée côté service : même jour, pas futur)
          ...(declaredTime ? { checkIn: `${targetDate}T${declaredTime}:00` } : {}),
          latitude: pos.latitude,
          longitude: pos.longitude,
          accuracy: pos.accuracy,
          deviceInfo: navigator.userAgent.substring(0, 200),
        }),
      });

      const data = await res.json();
      if (!res.ok) {
        // Erreur géo ou mutual exclusion
        const reason = data.reason || data.message || "Erreur inconnue";
        const details = data.details || data.message;
        if (reason === 'HORS_RAYON') {
          toast.error("🚫 Pointage refusé", {
            description: `Vous êtes à ${data.distance?.toFixed(0)}m de l'école (rayon autorisé: ${data.allowedRadius}m). Rapprochez-vous pour pointer.`,
          });
        } else if (reason === 'COORDS_ECOLE_NON_CONFIGUREES') {
          toast.error("🏫 École non géolocalisée", {
            description: "Le directeur doit configurer les coordonnées GPS de l'école dans Paramètres → Établissement.",
          });
        } else {
          toast.error("Pointage refusé", { description: details || reason });
        }
        return;
      }

      toast.success(status === 'LATE'
        ? "⏰ Retard enregistré"
        : "✅ Présence enregistrée", {
        description: `Pointé à ${new Date(data.checkIn).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' })} • Distance école: ${data.geoDistance?.toFixed(0)}m`,
      });
      loadAttendance();
    } catch (e: any) {
      // Erreur géoloc
      toast.error("📍 Géolocalisation impossible", {
        description: e?.userMessage || e?.message || "Erreur inconnue",
      });
    } finally {
      setSaving(false);
    }
  };

  // === Action : Fin de journée (check-out) ===
  const handleCheckOut = async () => {
    if (!confirm("Confirmer la fin de journée ? Vos heures travaillées seront calculées.")) return;
    setSaving(true);
    try {
      const res = await fetch("/api/hr/attendance/self-check-out", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        credentials: "include",
        body: JSON.stringify({ date: targetDate }),
      });
      const data = await res.json();
      if (!res.ok) {
        toast.error("Dépointage impossible", { description: data.message });
        return;
      }
      toast.success("🏁 Fin de journée enregistrée", {
        description: `Heures travaillées: ${data.hoursWorked}h`,
      });
      loadAttendance();
    } catch (e: any) {
      toast.error("Erreur", { description: e.message });
    } finally {
      setSaving(false);
    }
  };

  // === Render ===
  if (loading) {
    return (
      <div className="bg-white rounded-xl border border-slate-200 p-5">
        <div className="flex items-center gap-2 text-slate-500">
          <Loader2 className="h-4 w-4 animate-spin" /> {L("Chargement de ma présence...", "Loading my attendance...")}
        </div>
      </div>
    );
  }

  const isMarkedBySemainier = attendance?.markedByRole === 'SEMINARIER';
  const isMarkedBySelf = attendance?.markedByRole === 'SELF';
  const hasCheckOut = attendance?.checkOut != null;

  return (
    <div className={cn(
      "bg-white rounded-xl border-2 p-5 shadow-sm",
      isMarkedBySemainier ? "border-purple-300" :
      isMarkedBySelf ? "border-emerald-300" : "border-slate-200"
    )}>
      <div className="flex items-start justify-between mb-3">
        <div>
          <h3 className="text-base font-bold text-slate-900 flex items-center gap-2">
            <MapPin className="h-4 w-4 text-blue-600" />
            {L("Ma présence du jour", "My attendance today")}
          </h3>
          <p className="text-xs text-slate-500 mt-0.5">
            {new Date(targetDate).toLocaleDateString(L("fr-FR", "en-GB"), { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' })}
          </p>
        </div>

        {/* Badge statut */}
        {attendance && (
          <span className={cn(
            "px-2.5 py-1 rounded-full text-xs font-bold",
            isMarkedBySelf ? "bg-emerald-100 text-emerald-700" :
            isMarkedBySemainier ? "bg-purple-100 text-purple-700" :
            "bg-slate-100 text-slate-700"
          )}>
            {isMarkedBySelf ? L("AUTO-POINTÉ", "SELF CHECK-IN") :
             isMarkedBySemainier ? L("PAR SEMAINIER", "BY WEEKLY MONITOR") :
             L("MARQUÉ", "MARKED")}
          </span>
        )}
      </div>

      {/* Cas 1 : Pas encore pointé */}
      {!attendance && (
        <div className="space-y-3">
          <div className="bg-amber-50 border border-amber-200 rounded-lg p-3 text-sm text-amber-900">
            <p className="font-semibold mb-0.5">{L("Vous n'avez pas encore pointé votre présence aujourd'hui.", "You haven't checked in yet today.")}</p>
            <p className="text-xs">{L("Cliquez sur le bouton ci-dessous en arrivant à l'école. La vérification GPS est automatique.", "Tap the button below when you arrive at school. GPS verification is automatic.")}</p>
          </div>
          {/* ⭐ 2026-12-12 — heure d'arrivée déclarée (optionnelle) */}
          <div className="flex items-center gap-2 bg-slate-50 border border-slate-200 rounded-lg px-3 py-2">
            <Clock className="h-4 w-4 text-slate-500 flex-shrink-0" />
            <label className="text-xs text-slate-600 flex-1">
              {L("Heure d'arrivée (optionnel — sinon l'heure du pointage)", "Arrival time (optional — otherwise check-in time)")}
            </label>
            <input
              type="time"
              value={declaredTime}
              onChange={(e) => setDeclaredTime(e.target.value)}
              className="border border-slate-300 rounded-md px-2 py-1 text-sm bg-white"
            />
          </div>
          <div className="grid grid-cols-1 sm:grid-cols-[2fr_1fr] gap-2">
            <button
              onClick={() => handleCheckIn("PRESENT")}
              disabled={saving || geoLoading}
              className="w-full flex items-center justify-center gap-2 px-4 py-3 bg-blue-600 text-white rounded-lg text-sm font-bold hover:bg-blue-700 disabled:opacity-50 transition"
            >
              {saving || geoLoading ? (
                <><Loader2 className="h-5 w-5 animate-spin" /> {L("Vérification GPS en cours...", "GPS verification in progress...")}</>
              ) : (
                <><MapPin className="h-5 w-5" /> 🎯 {L("Pointer ma présence", "Check in my attendance")}</>
              )}
            </button>
            {/* ⭐ 2026-09-15 : déclaration de retard au pointage (statut LATE) */}
            <button
              onClick={() => handleCheckIn("LATE")}
              disabled={saving || geoLoading}
              className="w-full flex items-center justify-center gap-2 px-4 py-3 bg-amber-500 text-white rounded-lg text-sm font-bold hover:bg-amber-600 disabled:opacity-50 transition"
              title={L("Vous arrivez en retard — la présence sera enregistrée avec le statut « Retard »", "You are arriving late — attendance will be recorded as \"Late\"")}
            >
              <Clock className="h-5 w-5" /> {L("En retard", "Late")}
            </button>
          </div>
          {geoError && (
            <div className="bg-rose-50 border border-rose-200 rounded-lg p-2 text-xs text-rose-700 flex items-start gap-2">
              <AlertTriangle className="h-4 w-4 flex-shrink-0 mt-0.5" />
              <span>{geoError.userMessage}</span>
            </div>
          )}
          <p className="text-xs text-slate-400 text-center">
            {L("ℹ️ Vous devez activer la localisation sur votre appareil et être dans l'enceinte de l'école.", "ℹ️ You need to enable location on your device and be within the school premises.")}
          </p>
        </div>
      )}

      {/* Cas 2 : Pointé par soi-même */}
      {attendance && isMarkedBySelf && (
        <div className="space-y-3">
          <div className="bg-emerald-50 border border-emerald-200 rounded-lg p-3">
            <div className="flex items-center gap-2 text-emerald-700 font-bold text-sm mb-1">
              <CheckCircle2 className="h-4 w-4" />
              {attendance.status === 'LATE'
                ? L("Retard pointé à", "Late check-in at")
                : L("Présence pointée à", "Attendance checked in at")} {attendance.checkIn ? new Date(attendance.checkIn).toLocaleTimeString(L("fr-FR", "en-GB"), { hour: '2-digit', minute: '2-digit' }) : '—'}
            </div>
            {attendance.geoDistance != null && (
              <p className="text-xs text-emerald-600">
                {L("📍 Distance de l'école:", "📍 Distance from school:")} {attendance.geoDistance.toFixed(0)}m {L("(vérifié GPS)", "(GPS verified)")}
              </p>
            )}
            {hasCheckOut && (
              <div className="mt-2 pt-2 border-t border-emerald-200 text-xs text-emerald-700">
                <div className="flex items-center gap-1.5">
                  <LogOut className="h-3 w-3" />
                  {L("Fin de journée:", "End of day:")} {new Date(attendance.checkOut).toLocaleTimeString(L("fr-FR", "en-GB"), { hour: '2-digit', minute: '2-digit' })}
                </div>
                <div className="mt-0.5 font-bold">
                  {L("⏱️ Heures travaillées:", "⏱️ Hours worked:")} {attendance.hoursWorked}h
                </div>
              </div>
            )}
          </div>

          {!hasCheckOut && (
            <button
              onClick={handleCheckOut}
              disabled={saving}
              className="w-full flex items-center justify-center gap-2 px-4 py-2.5 bg-slate-700 text-white rounded-lg text-sm font-semibold hover:bg-slate-800 disabled:opacity-50"
            >
              {saving ? <Loader2 className="h-4 w-4 animate-spin" /> : <LogOut className="h-4 w-4" />}
              🏁 {L("Fin de journée", "End of day")}
            </button>
          )}
        </div>
      )}

      {/* Cas 3 : Marqué par le semainier (non modifiable) */}
      {attendance && isMarkedBySemainier && (
        <div className="bg-purple-50 border border-purple-200 rounded-lg p-3">
          <div className="flex items-center gap-2 text-purple-700 font-bold text-sm mb-1">
            <UserCheck className="h-4 w-4" />
            {L("Présence marquée par le semainier", "Attendance marked by the weekly monitor")}
          </div>
          <p className="text-xs text-purple-600">
            {L("Statut:", "Status:")} <strong>{attendance.status}</strong>
            {attendance.checkIn && ` • ${L("Arrivée:", "Arrival:")} ${new Date(attendance.checkIn).toLocaleTimeString(L("fr-FR", "en-GB"), { hour: '2-digit', minute: '2-digit' })}`}
          </p>
          {attendance.notes && (
            <p className="text-xs text-purple-600 mt-1 italic">{L("Note:", "Note:")} {attendance.notes}</p>
          )}
          <p className="text-xs text-purple-500 mt-2">
            {L("ℹ️ Vous ne pouvez pas modifier une présence marquée par le semainier.", "ℹ️ You cannot modify an attendance marked by the weekly monitor.")}
          </p>
        </div>
      )}
    </div>
  );
}
