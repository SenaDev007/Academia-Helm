'use client';

import { useState, useEffect } from 'react';
import { Plus, Search, Calendar, UserCheck, UserX, Clock, ChevronRight, Check, X, AlertCircle, CheckCircle2, XCircle } from 'lucide-react';
import { useModuleContext } from '@/hooks/useModuleContext';
import { hrFetch, hrUrl } from '@/lib/hr/hr-client';
import {
  LevelSectionHeader,
  splitByLevel,
  staffLevelCategory,
  useSecondaryLevelEnabled,
} from '../level-separation';
import { motion } from 'framer-motion';
import { cn } from '@/lib/utils';
import { toast } from '@/components/ui/toast';

const PRIMARY = '#1A2BA6';

export function AttendanceWorkspace() {
  const { tenant, academicYear } = useModuleContext();
  const [staffList, setStaffList] = useState<any[]>([]);
  const [loading, setLoading] = useState(true);
  const [searchQuery, setSearchQuery] = useState('');
  const [selectedStaff, setSelectedStaff] = useState<any>(null);
  const [attendances, setAttendances] = useState<any[]>([]);
  const [overtimes, setOvertimes] = useState<any[]>([]);
  const [stats, setStats] = useState<any>({ present: 0, absent: 0, attendanceRate: 0 });

  // States for forms
  const [attendanceDate, setAttendanceDate] = useState(new Date().toISOString().split('T')[0]);
  const [attendanceStatus, setAttendanceStatus] = useState('PRESENT');
  // ⭐ 2026-12-12 — heure d'arrivée RÉELLE au pointage direction (fini les
  //    pointages sans heure / à 08:00 fictif) — vide = heure actuelle.
  const [arrivalTime, setArrivalTime] = useState('');
  const [notes, setNotes] = useState('');
  const [hoursWorked, setHoursWorked] = useState('8');

  const [overtimeDate, setOvertimeDate] = useState(new Date().toISOString().split('T')[0]);
  const [overtimeHours, setOvertimeHours] = useState('2');
  const [overtimeReason, setOvertimeReason] = useState('');

  const [savingAttendance, setSavingAttendance] = useState(false);
  const [savingOvertime, setSavingOvertime] = useState(false);
  const [processingOvertime, setProcessingOvertime] = useState<string | null>(null);

  useEffect(() => {
    async function loadInitialData() {
      if (!tenant?.id) return;
      try {
        setLoading(true);
        // Load staff to choose from (PROMOTEUR excluded by backend)
        const staffData = await hrFetch<any[]>(hrUrl('staff', { tenantId: tenant.id }));
        setStaffList(staffData);
        if (staffData.length > 0) {
          setSelectedStaff(staffData[0]);
        }
      } catch (err) {
        console.error('Error loading initial data:', err);
        toast({ variant: 'error', title: 'Erreur: chargement des données du personnel' });
      } finally {
        setLoading(false);
      }
    }
    loadInitialData();
  }, [tenant?.id]);

  useEffect(() => {
    async function loadStaffStatsAndHistory() {
      if (!tenant?.id || !selectedStaff?.id) return;
      try {
        const params: Record<string, string> = { tenantId: tenant.id };
        if (academicYear?.id) params.academicYearId = academicYear.id;

        // Load attendance history for selected staff
        const attHistory = await hrFetch<any[]>(hrUrl(`attendance/staff/${selectedStaff.id}`, params));
        setAttendances(attHistory);

        // Load overtime history for selected staff
        const otHistory = await hrFetch<any[]>(hrUrl(`attendance/overtime/staff/${selectedStaff.id}`, params));
        setOvertimes(otHistory);

        // Load stats
        const statData = await hrFetch<any>(hrUrl('attendance/statistics', { ...params, staffId: selectedStaff.id }));
        setStats(statData);
      } catch (err) {
        console.error('Error loading staff details:', err);
        toast({ variant: 'error', title: 'Erreur: chargement des détails du collaborateur' });
      }
    }
    loadStaffStatsAndHistory();
  }, [tenant?.id, selectedStaff?.id, academicYear?.id]);

  async function handleRecordAttendance(e: React.FormEvent) {
    e.preventDefault();
    if (!tenant?.id || !selectedStaff?.id) return;
    try {
      setSavingAttendance(true);
      await hrFetch(hrUrl('attendance', { tenantId: tenant.id }), {
        method: 'POST',
        body: {
          ...(academicYear?.id ? { academicYearId: academicYear.id } : {}),
          staffId: selectedStaff.id,
          date: new Date(attendanceDate).toISOString(),
          status: attendanceStatus,
          // ⭐ 2026-12-12 — heure d'arrivée réelle (champ du formulaire) ou
          //    heure de l'enregistrement ; jamais de 08:00 inventé.
          checkIn: arrivalTime
            ? `${new Date(attendanceDate).toISOString().split('T')[0]}T${arrivalTime}:00`
            : new Date().toISOString(),
          hoursWorked: parseFloat(hoursWorked),
          notes,
        },
      });
      // Refresh
      const params: Record<string, string> = { tenantId: tenant.id };
      if (academicYear?.id) params.academicYearId = academicYear.id;
      const attHistory = await hrFetch<any[]>(hrUrl(`attendance/staff/${selectedStaff.id}`, params));
      setAttendances(attHistory);
      const statData = await hrFetch<any>(hrUrl('attendance/statistics', { ...params, staffId: selectedStaff.id }));
      setStats(statData);
      setNotes('');
      toast({ variant: 'success', title: 'Présence enregistrée avec succès' });
    } catch (err) {
      console.error('Error recording attendance:', err);
      toast({ variant: 'error', title: 'Erreur: enregistrement de la présence' });
    } finally {
      setSavingAttendance(false);
    }
  }

  async function handleRecordOvertime(e: React.FormEvent) {
    e.preventDefault();
    if (!tenant?.id || !selectedStaff?.id) return;
    try {
      setSavingOvertime(true);
      await hrFetch(hrUrl('attendance/overtime', { tenantId: tenant.id }), {
        method: 'POST',
        body: {
          ...(academicYear?.id ? { academicYearId: academicYear.id } : {}),
          staffId: selectedStaff.id,
          date: new Date(overtimeDate).toISOString(),
          hours: parseFloat(overtimeHours),
          reason: overtimeReason,
        },
      });
      // Refresh
      const params: Record<string, string> = { tenantId: tenant.id };
      if (academicYear?.id) params.academicYearId = academicYear.id;
      const otHistory = await hrFetch<any[]>(hrUrl(`attendance/overtime/staff/${selectedStaff.id}`, params));
      setOvertimes(otHistory);
      setOvertimeReason('');
      toast({ variant: 'success', title: 'Heures supplémentaires enregistrées avec succès' });
    } catch (err) {
      console.error('Error recording overtime:', err);
      toast({ variant: 'error', title: 'Erreur: enregistrement des heures supplémentaires' });
    } finally {
      setSavingOvertime(false);
    }
  }

  async function handleProcessOvertime(overtimeId: string, action: 'VALIDATE' | 'REJECT') {
    if (!tenant?.id) return;
    try {
      setProcessingOvertime(overtimeId);
      await hrFetch(hrUrl(`attendance/overtime/${overtimeId}/process`, { tenantId: tenant.id }), {
        method: 'PUT',
        body: { action },
      });
      toast({ variant: 'success', title: action === 'VALIDATE' ? 'Heures supplémentaires validées' : 'Heures supplémentaires rejetées' });
      // Refresh
      const params: Record<string, string> = { tenantId: tenant.id };
      if (academicYear?.id) params.academicYearId = academicYear.id;
      const otHistory = await hrFetch<any[]>(hrUrl(`attendance/overtime/staff/${selectedStaff.id}`, params));
      setOvertimes(otHistory);
    } catch (err) {
      toast({ variant: 'error', title: 'Erreur lors du traitement' });
    } finally {
      setProcessingOvertime(null);
    }
  }

  async function handleDeleteOvertime(overtimeId: string) {
    if (!tenant?.id) return;
    try {
      await hrFetch(hrUrl(`attendance/overtime/${overtimeId}`, { tenantId: tenant.id }), { method: 'DELETE' });
      toast({ variant: 'success', title: 'Heures supplémentaires supprimées' });
      setOvertimes(prev => prev.filter(o => o.id !== overtimeId));
    } catch (err) {
      toast({ variant: 'error', title: 'Erreur lors de la suppression' });
    }
  }

  const filteredStaff = staffList.filter((s) =>
    `${s.firstName} ${s.lastName}`.toLowerCase().includes(searchQuery.toLowerCase())
  );

  // ⭐ 2026-11-26 — Séparation par niveau (retour promoteur) : la liste du
  //    personnel (présence) sépare Maternelle & Primaire / Secondaire.
  const secondaryEnabled = useSecondaryLevelEnabled();
  const staffLevelGroups = secondaryEnabled
    ? splitByLevel(filteredStaff, staffLevelCategory)
    : null;

  // Calculate total validated overtime hours
  const totalValidatedOvertimeHours = overtimes
    .filter((o) => o.validated === true)
    .reduce((acc, curr) => acc + Number(curr.hours), 0);
  const totalPendingOvertimeHours = overtimes
    .filter((o) => o.validated !== true)
    .reduce((acc, curr) => acc + Number(curr.hours), 0);

  return (
    <div className="grid grid-cols-1 lg:grid-cols-12 gap-6 pb-12">
      {/* Sidebar - Staff List */}
      <div className="lg:col-span-4 space-y-4">
        <div className="bg-white rounded-xl border border-slate-200 p-4 shadow-sm space-y-3">
          <div className="relative">
            <Search className="absolute left-3 top-1/2 -translate-y-1/2 h-4 w-4 text-slate-400" />
            <input
              type="text"
              placeholder="Rechercher un collaborateur…"
              className="w-full rounded-xl border border-slate-200 bg-white pl-9 pr-4 py-2 text-sm placeholder:text-slate-400 focus:outline-none focus:border-[#1A2BA6] focus:ring-2 focus:ring-[#1A2BA6]/10 transition"
              value={searchQuery}
              onChange={(e) => setSearchQuery(e.target.value)}
            />
          </div>

          <div className="divide-y divide-slate-100 max-h-[450px] overflow-y-auto space-y-1 pr-1">
            {loading ? (
              [1, 2, 3].map((i) => (
                <div key={i} className="h-14 bg-slate-50 animate-pulse rounded-lg mt-1" />
              ))
            ) : filteredStaff.length === 0 ? (
              <p className="text-sm text-slate-500 text-center py-4">Aucun collaborateur trouvé</p>
            ) : staffLevelGroups ? (
              <div className="space-y-4">
                {([
                  ['MATERNEL_PRIMAIRE', staffLevelGroups.maternelPrimaire],
                  ['SECONDAIRE', staffLevelGroups.secondaire],
                ] as const).map(([category, members]) => (
                  <div key={category} className="space-y-1">
                    <LevelSectionHeader category={category} count={members.length} className="my-1" />
                    {members.length === 0 ? (
                      <p className="text-xs text-slate-400 text-center py-2">Aucun personnel {category === 'SECONDAIRE' ? 'du secondaire' : 'maternelle & primaire'}.</p>
                    ) : (
                      members.map((member) => (
                        <button
                          key={member.id}
                          onClick={() => setSelectedStaff(member)}
                          className={cn(
                            'w-full flex items-center justify-between p-3 rounded-lg text-left transition-all',
                            selectedStaff?.id === member.id
                              ? 'bg-slate-50 border border-slate-300 shadow-sm'
                              : 'hover:bg-slate-50 border border-transparent'
                          )}
                        >
                          <div className="flex items-center gap-3">
                            {member.photoUrl ? (
                              <img src={member.photoUrl} alt={`${member.firstName} ${member.lastName}`} className="w-8 h-8 rounded-lg object-cover shrink-0" />
                            ) : (
                              <div
                                className="w-8 h-8 rounded-lg flex items-center justify-center text-xs font-bold shrink-0"
                                style={{ backgroundColor: PRIMARY + '15', color: PRIMARY }}
                              >
                                {member.firstName?.[0]}{member.lastName?.[0]}
                              </div>
                            )}
                            <div>
                              <p className="text-sm font-bold text-slate-900">{member.firstName} {member.lastName}</p>
                              <p className="text-[10px] text-slate-400 uppercase tracking-wider">{member.position || 'Poste non renseigné'}</p>
                            </div>
                          </div>
                          <ChevronRight className="h-4 w-4 text-slate-400" />
                        </button>
                      ))
                    )}
                  </div>
                ))}
              </div>
            ) : (
              filteredStaff.map((member) => (
                <button
                  key={member.id}
                  onClick={() => setSelectedStaff(member)}
                  className={cn(
                    'w-full flex items-center justify-between p-3 rounded-lg text-left transition-all',
                    selectedStaff?.id === member.id
                      ? 'bg-slate-50 border border-slate-300 shadow-sm'
                      : 'hover:bg-slate-50 border border-transparent'
                  )}
                >
                  <div className="flex items-center gap-3">
                    {member.photoUrl ? (
                      <img src={member.photoUrl} alt={`${member.firstName} ${member.lastName}`} className="w-8 h-8 rounded-lg object-cover shrink-0" />
                    ) : (
                      <div
                        className="w-8 h-8 rounded-lg flex items-center justify-center text-xs font-bold shrink-0"
                        style={{ backgroundColor: PRIMARY + '15', color: PRIMARY }}
                      >
                        {member.firstName?.[0]}{member.lastName?.[0]}
                      </div>
                    )}
                    <div>
                      <p className="text-sm font-bold text-slate-900">{member.firstName} {member.lastName}</p>
                      <p className="text-[10px] text-slate-400 uppercase tracking-wider">{member.position || 'Poste non renseigné'}</p>
                    </div>
                  </div>
                  <ChevronRight className="h-4 w-4 text-slate-400" />
                </button>
              ))
            )}
          </div>
        </div>
      </div>

      {/* Main Panel */}
      <div className="lg:col-span-8 space-y-6">
        {selectedStaff ? (
          <>
            {/* Staff Info and Stats */}
            <div className="bg-white rounded-xl border border-slate-200 p-6 shadow-sm">
              <div className="flex items-start justify-between pb-4 border-b border-slate-100 mb-6">
                <div>
                  <h3 className="text-lg font-bold text-slate-950">
                    Suivi de {selectedStaff.firstName} {selectedStaff.lastName}
                  </h3>
                  <p className="text-sm text-slate-500">{selectedStaff.position || 'Poste non renseigné'} · {selectedStaff.staffCode}</p>
                </div>
                <div className="flex items-center gap-2 px-3 py-1.5 rounded-full bg-slate-50 border border-slate-200 text-xs font-medium text-slate-700">
                  Taux de présence : <span className="font-bold text-[#1A2BA6]">{stats?.attendanceRate?.toFixed(1) || 0}%</span>
                </div>
              </div>

              <div className="grid grid-cols-2 lg:grid-cols-4 gap-3 sm:gap-4">
                <div className="p-4 rounded-xl bg-emerald-50/50 border border-emerald-100 flex items-center gap-3">
                  <div className="p-2.5 rounded-lg bg-emerald-500/10 text-emerald-600">
                    <UserCheck className="h-5 w-5" />
                  </div>
                  <div>
                    <p className="text-xs text-slate-500">Présences</p>
                    <p className="text-lg font-bold text-slate-800">{stats?.present || 0}</p>
                  </div>
                </div>

                <div className="p-4 rounded-xl bg-rose-50/50 border border-rose-100 flex items-center gap-3">
                  <div className="p-2.5 rounded-lg bg-rose-500/10 text-rose-600">
                    <UserX className="h-5 w-5" />
                  </div>
                  <div>
                    <p className="text-xs text-slate-500">Absences</p>
                    <p className="text-lg font-bold text-slate-800">{stats?.absent || 0}</p>
                  </div>
                </div>

                <div className="p-4 rounded-xl bg-indigo-50/50 border border-indigo-100 flex items-center gap-3">
                  <div className="p-2.5 rounded-lg bg-indigo-100 text-indigo-600">
                    <CheckCircle2 className="h-5 w-5" />
                  </div>
                  <div>
                    <p className="text-xs text-slate-500">H. supp. validées</p>
                    <p className="text-lg font-bold text-slate-800">{totalValidatedOvertimeHours} h</p>
                  </div>
                </div>

                <div className="p-4 rounded-xl bg-amber-50/50 border border-amber-100 flex items-center gap-3">
                  <div className="p-2.5 rounded-lg bg-amber-500/10 text-amber-600">
                    <Clock className="h-5 w-5" />
                  </div>
                  <div>
                    <p className="text-xs text-slate-500">H. supp. en attente</p>
                    <p className="text-lg font-bold text-slate-800">{totalPendingOvertimeHours} h</p>
                  </div>
                </div>
              </div>
            </div>

            {/* Forms section */}
            <div className="grid grid-cols-1 md:grid-cols-2 gap-6">
              {/* Record Attendance */}
              <div className="bg-white rounded-xl border border-slate-200 p-6 shadow-sm space-y-4">
                <h4 className="font-bold text-slate-900 text-sm">Enregistrer une Présence / Absence</h4>
                <form onSubmit={handleRecordAttendance} className="space-y-3">
                  <div>
                    <label className="block text-[10px] font-bold uppercase tracking-wider text-slate-400 mb-1">Date</label>
                    <input
                      type="date"
                      className="w-full rounded-lg border border-slate-200 px-3 py-2 text-sm focus:outline-none focus:border-[#1A2BA6]"
                      value={attendanceDate}
                      onChange={(e) => setAttendanceDate(e.target.value)}
                      required
                    />
                  </div>
                  <div className="grid grid-cols-1 sm:grid-cols-3 gap-3">
                    <div>
                      <label className="block text-[10px] font-bold uppercase tracking-wider text-slate-400 mb-1">Statut</label>
                      <select
                        className="w-full rounded-lg border border-slate-200 px-3 py-2 text-sm focus:outline-none focus:border-[#1A2BA6]"
                        value={attendanceStatus}
                        onChange={(e) => setAttendanceStatus(e.target.value)}
                      >
                        <option value="PRESENT">Présent</option>
                        <option value="ABSENT">Absent</option>
                        <option value="LATE">En retard</option>
                      </select>
                    </div>
                    {/* ⭐ 2026-12-12 — Heure d'arrivée RÉELLE au pointage */}
                    <div>
                      <label className="block text-[10px] font-bold uppercase tracking-wider text-slate-400 mb-1">Heure d&apos;arrivée (Présent/Retard)</label>
                      <input
                        type="time"
                        className="w-full rounded-lg border border-slate-200 px-3 py-2 text-sm focus:outline-none focus:border-[#1A2BA6]"
                        value={arrivalTime}
                        onChange={(e) => setArrivalTime(e.target.value)}
                      />
                    </div>
                    <div>
                      <label className="block text-[10px] font-bold uppercase tracking-wider text-slate-400 mb-1">Heures Travaillées</label>
                      <input
                        type="number"
                        step="0.5"
                        className="w-full rounded-lg border border-slate-200 px-3 py-2 text-sm focus:outline-none focus:border-[#1A2BA6]"
                        value={hoursWorked}
                        onChange={(e) => setHoursWorked(e.target.value)}
                        required
                      />
                    </div>
                  </div>
                  <div>
                    <label className="block text-[10px] font-bold uppercase tracking-wider text-slate-400 mb-1">Notes / Justification</label>
                    <input
                      type="text"
                      placeholder="Commentaire ou motif..."
                      className="w-full rounded-lg border border-slate-200 px-3 py-2 text-sm focus:outline-none focus:border-[#1A2BA6]"
                      value={notes}
                      onChange={(e) => setNotes(e.target.value)}
                    />
                  </div>
                  <button
                    type="submit"
                    disabled={savingAttendance}
                    className="w-full py-2.5 rounded-lg text-white font-semibold text-sm shadow-sm hover:opacity-90 transition flex items-center justify-center"
                    style={{ backgroundColor: PRIMARY }}
                  >
                    {savingAttendance ? 'Enregistrement...' : 'Valider la présence'}
                  </button>
                </form>
              </div>

              {/* Record Overtime */}
              <div className="bg-white rounded-xl border border-slate-200 p-6 shadow-sm space-y-4">
                <h4 className="font-bold text-slate-900 text-sm">Déclarer des Heures Supplémentaires</h4>
                <form onSubmit={handleRecordOvertime} className="space-y-3">
                  <div>
                    <label className="block text-[10px] font-bold uppercase tracking-wider text-slate-400 mb-1">Date</label>
                    <input
                      type="date"
                      className="w-full rounded-lg border border-slate-200 px-3 py-2 text-sm focus:outline-none focus:border-[#1A2BA6]"
                      value={overtimeDate}
                      onChange={(e) => setOvertimeDate(e.target.value)}
                      required
                    />
                  </div>
                  <div>
                    <label className="block text-[10px] font-bold uppercase tracking-wider text-slate-400 mb-1">Nombre d'heures</label>
                    <input
                      type="number"
                      step="0.5"
                      className="w-full rounded-lg border border-slate-200 px-3 py-2 text-sm focus:outline-none focus:border-[#1A2BA6]"
                      value={overtimeHours}
                      onChange={(e) => setOvertimeHours(e.target.value)}
                      required
                    />
                  </div>
                  <div>
                    <label className="block text-[10px] font-bold uppercase tracking-wider text-slate-400 mb-1">Raison</label>
                    <input
                      type="text"
                      placeholder="Ex: Soutien cours du soir, correction examens..."
                      className="w-full rounded-lg border border-slate-200 px-3 py-2 text-sm focus:outline-none focus:border-[#1A2BA6]"
                      value={overtimeReason}
                      onChange={(e) => setOvertimeReason(e.target.value)}
                      required
                    />
                  </div>
                  <button
                    type="submit"
                    disabled={savingOvertime}
                    className="w-full py-2.5 rounded-lg text-white font-semibold text-sm shadow-sm hover:opacity-90 transition flex items-center justify-center"
                    style={{ backgroundColor: PRIMARY }}
                  >
                    {savingOvertime ? 'Déclaration...' : 'Déclarer les heures'}
                  </button>
                </form>
              </div>
            </div>

            {/* Attendance History Table */}
            <div className="bg-white rounded-xl border border-slate-200 shadow-sm overflow-hidden">
              <div className="px-5 py-4 border-b border-slate-200 bg-slate-50 flex items-center justify-between">
                <h4 className="font-bold text-slate-900 text-sm">Historique des Présences</h4>
                <span className="text-xs text-slate-400">{attendances.length} enregistrement(s)</span>
              </div>
              <div className="overflow-x-auto">
                <table className="w-full text-left text-sm">
                  <thead>
                    <tr className="border-b border-slate-100 bg-slate-50/50">
                      <th className="px-5 py-3 text-slate-500 font-semibold">Date</th>
                      <th className="px-5 py-3 text-slate-500 font-semibold">Statut</th>
                      {/* ⭐ 2026-09-15 — Intégration cahier de semaine ↔ RH :
                          provenance du pointage (auto-pointage enseignant /
                          cahier du semainier / direction) pour le suivi
                          direction + promoteur */}
                      <th className="px-5 py-3 text-slate-500 font-semibold">Marqué par</th>
                      <th className="px-5 py-3 text-slate-500 font-semibold">Heures</th>
                      <th className="px-5 py-3 text-slate-500 font-semibold">Notes</th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-slate-100">
                    {attendances.length === 0 ? (
                      <tr>
                        <td colSpan={5} className="text-center py-6 text-slate-400">Aucun enregistrement de présence</td>
                      </tr>
                    ) : (
                      attendances.map((att) => (
                        <tr key={att.id} className="hover:bg-slate-50/50">
                          <td className="px-5 py-3.5 font-medium text-slate-900">
                            {new Date(att.date).toLocaleDateString('fr-FR')}
                          </td>
                          <td className="px-5 py-3.5">
                            <span className={cn(
                              'px-2 py-0.5 rounded-full text-xs font-bold uppercase',
                              att.status === 'PRESENT' && 'bg-emerald-50 text-emerald-700 border border-emerald-100',
                              att.status === 'ABSENT' && 'bg-rose-50 text-rose-700 border border-rose-100',
                              att.status === 'LATE' && 'bg-amber-50 text-amber-700 border border-amber-100',
                              att.status === 'HALF_DAY' && 'bg-blue-50 text-blue-700 border border-blue-100',
                              att.status === 'MISSION' && 'bg-purple-50 text-purple-700 border border-purple-100'
                            )}>
                              {att.status === 'PRESENT' ? 'Présent' : att.status === 'ABSENT' ? 'Absent' : att.status === 'LATE' ? 'En retard' : att.status === 'HALF_DAY' ? 'Demi-journée' : att.status === 'MISSION' ? 'Mission' : att.status}
                            </span>
                          </td>
                          <td className="px-5 py-3.5">
                            {att.markedByRole === 'SELF' ? (
                              <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-xs font-bold bg-emerald-50 text-emerald-700 border border-emerald-100">
                                <CheckCircle2 className="h-3 w-3" /> Enseignant (auto)
                              </span>
                            ) : att.markedByRole === 'SEMINARIER' ? (
                              <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-xs font-bold bg-purple-50 text-purple-700 border border-purple-100">
                                <UserCheck className="h-3 w-3" /> Semainier
                              </span>
                            ) : (
                              <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-xs font-bold bg-slate-50 text-slate-600 border border-slate-200">
                                Direction / RH
                              </span>
                            )}
                            {att.checkIn && (
                              <p className="text-[10px] text-slate-400 mt-0.5">
                                Arrivée {new Date(att.checkIn).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' })}
                                {att.geoVerified ? ' • GPS ✓' : ''}
                              </p>
                            )}
                          </td>
                          <td className="px-5 py-3.5 text-slate-600">{att.hoursWorked || 0} h</td>
                          <td className="px-5 py-3.5 text-slate-500 max-w-[200px] truncate" title={att.notes || ''}>{att.notes || '-'}</td>
                        </tr>
                      ))
                    )}
                  </tbody>
                </table>
              </div>
            </div>

            {/* Overtime History Table — NEW */}
            <div className="bg-white rounded-xl border border-slate-200 shadow-sm overflow-hidden">
              <div className="px-5 py-4 border-b border-slate-200 bg-slate-50 flex items-center justify-between">
                <div className="flex items-center gap-2">
                  <Clock className="h-4 w-4 text-[#1A2BA6]" />
                  <h4 className="font-bold text-slate-900 text-sm">Heures Supplémentaires</h4>
                </div>
                <div className="flex items-center gap-3 text-xs">
                  <span className="px-2 py-0.5 rounded-full bg-emerald-50 text-emerald-700 border border-emerald-100 font-bold">
                    {totalValidatedOvertimeHours} h validées
                  </span>
                  <span className="px-2 py-0.5 rounded-full bg-amber-50 text-amber-700 border border-amber-100 font-bold">
                    {totalPendingOvertimeHours} h en attente
                  </span>
                </div>
              </div>
              <div className="overflow-x-auto">
                <table className="w-full text-left text-sm">
                  <thead>
                    <tr className="border-b border-slate-100 bg-slate-50/50">
                      <th className="px-5 py-3 text-slate-500 font-semibold">Date</th>
                      <th className="px-5 py-3 text-slate-500 font-semibold">Heures</th>
                      <th className="px-5 py-3 text-slate-500 font-semibold">Raison</th>
                      <th className="px-5 py-3 text-slate-500 font-semibold">Statut</th>
                      <th className="px-5 py-3 text-slate-500 font-semibold text-right">Actions</th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-slate-100">
                    {overtimes.length === 0 ? (
                      <tr>
                        <td colSpan={5} className="text-center py-6 text-slate-400">Aucune heure supplémentaire déclarée</td>
                      </tr>
                    ) : (
                      overtimes.map((ot) => (
                        <tr key={ot.id} className="hover:bg-slate-50/50">
                          <td className="px-5 py-3.5 font-medium text-slate-900">
                            {new Date(ot.date).toLocaleDateString('fr-FR')}
                          </td>
                          <td className="px-5 py-3.5">
                            <span className="px-2 py-0.5 rounded-full text-xs font-bold bg-indigo-50 text-indigo-700 border border-indigo-100">
                              {Number(ot.hours)} h
                            </span>
                          </td>
                          <td className="px-5 py-3.5 text-slate-600 max-w-[250px] truncate">{ot.notes || '-'}</td>
                          <td className="px-5 py-3.5">
                            {ot.validated === true ? (
                              <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-xs font-bold bg-emerald-50 text-emerald-700 border border-emerald-100">
                                <CheckCircle2 className="h-3 w-3" /> Validée
                              </span>
                            ) : (
                              <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-xs font-bold bg-amber-50 text-amber-700 border border-amber-100">
                                <Clock className="h-3 w-3" /> En attente
                              </span>
                            )}
                          </td>
                          <td className="px-5 py-3.5 text-right">
                            {ot.validated !== true && (
                              <div className="flex justify-end gap-1">
                                <button
                                  onClick={() => handleProcessOvertime(ot.id, 'VALIDATE')}
                                  disabled={processingOvertime === ot.id}
                                  className="p-1.5 rounded-lg hover:bg-emerald-50 text-emerald-600 transition-colors disabled:opacity-50"
                                  title="Valider"
                                >
                                  {processingOvertime === ot.id ? <Clock className="h-4 w-4 animate-spin" /> : <CheckCircle2 className="h-4 w-4" />}
                                </button>
                                <button
                                  onClick={() => handleProcessOvertime(ot.id, 'REJECT')}
                                  disabled={processingOvertime === ot.id}
                                  className="p-1.5 rounded-lg hover:bg-rose-50 text-rose-500 transition-colors disabled:opacity-50"
                                  title="Rejeter"
                                >
                                  <XCircle className="h-4 w-4" />
                                </button>
                                <button
                                  onClick={() => handleDeleteOvertime(ot.id)}
                                  className="p-1.5 rounded-lg hover:bg-slate-100 text-slate-400 hover:text-slate-600 transition-colors"
                                  title="Supprimer"
                                >
                                  <X className="h-4 w-4" />
                                </button>
                              </div>
                            )}
                          </td>
                        </tr>
                      ))
                    )}
                  </tbody>
                </table>
              </div>
            </div>
          </>
        ) : (
          <div className="bg-white rounded-xl border border-slate-200 p-16 text-center shadow-sm">
            <AlertCircle className="h-10 w-10 text-slate-300 mx-auto mb-3" />
            <h3 className="text-base font-bold text-slate-800">Aucun collaborateur disponible</h3>
            <p className="text-sm text-slate-500 mt-2">Veuillez d'abord enregistrer un collaborateur dans le module Personnel.</p>
          </div>
        )}
      </div>
    </div>
  );
}
