'use client';

/**
 * ============================================================================
 * TRANSFER DOSSIER MODAL — Dossier élève COMPLET d'un transfert (⭐ batch 213)
 * ============================================================================
 * Demande promoteur (05/12/2026) : « le dossier transféré doit être
 * exactement ce qui est au niveau de l'onglet dossier élève [...] en plus
 * des informations complémentaires comme matricule et autres, et carte de
 * demande. Il faut qu'on puisse le voir et pouvoir générer le PDF. »
 *
 * Ce modal ouvre le MÊME dossier que l'onglet « Dossier élève »
 * (StudentDossierContent — 7 sections : identité & situation administrative,
 * responsables légaux, parcours scolaire, résultats & bulletins, frais &
 * paiements, assiduité & discipline, documents & carte scolaire) :
 *   - côté DESTINATION : le dossier du NOUVEL élève inscrit (élève local,
 *     matricule local, compte financier de l'école d'accueil) ;
 *   - côté SOURCE : le dossier de l'élève archivé « Transféré » (historique
 *     complet de son passage dans l'établissement).
 * Au-dessus du dossier : un BANDEAU DES COMPLÉMENTS DU TRANSFERT (ID global,
 * matricules origine/destination, écoles, motif, dates, statut) + la carte de
 * demande (modal de synthèse du transfert). La génération PDF du dossier
 * complet est intégrée (bouton du dossier — PDF ou ZIP avec documents joints).
 * ============================================================================
 */

import { X, ArrowRightLeft, FileText, MapPin } from 'lucide-react';
import StudentDossierContent from './StudentDossierContent';

/** Informations du transfert (sous-ensemble de TransferRecord — pas d'import
 *  circulaire avec StudentTransferContent). */
export interface TransferDossierInfo {
  id: string;
  status: string;
  motif?: string | null;
  message?: string | null;
  createdAt: string;
  executedAt?: string | null;
  sourceLocalMatricule?: string | null;
  destinationLocalMatricule?: string | null;
  student: {
    id: string;
    firstName: string;
    lastName: string;
    photoUrl?: string | null;
    matricule?: string | null;
    globalStudentId?: string | null;
  };
  sourceSchool?: { id: string; name: string } | null;
  targetSchool?: { id: string; name: string } | null;
}

interface TransferDossierModalProps {
  /** Le transfert concerné (compléments affichés dans le bandeau). */
  transfer: TransferDossierInfo;
  /** L'élève dont on ouvre le dossier : destination (nouvel élève local) ou
   *  source (élève archivé « Transféré »). */
  studentId: string;
  /** true = on est l'école d'accueil (dossier de l'élève inscrit localement). */
  isDestination: boolean;
  onClose: () => void;
  /** Ouvrir la CARTE DE DEMANDE (modal de synthèse du transfert). */
  onViewRequestCard: () => void;
}

const fmtDate = (d?: string | null) => {
  if (!d) return '—';
  return new Date(d).toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit', year: 'numeric' });
};

export default function TransferDossierModal({
  transfer,
  studentId,
  isDestination,
  onClose,
  onViewRequestCard,
}: TransferDossierModalProps) {
  const s = transfer.student;
  return (
    <div className="fixed inset-0 z-[70] overflow-y-auto bg-slate-100">
      {/* ── Bandeau des COMPLÉMENTS DU TRANSFERT (en plus du dossier élève) ── */}
      <div className="sticky top-0 z-10 bg-white border-b border-slate-200 shadow-sm">
        <div className="max-w-6xl mx-auto px-4 py-3">
          <div className="flex flex-wrap items-center justify-between gap-3">
            <div className="flex items-center gap-3">
              <div className="w-10 h-10 rounded-lg bg-gradient-to-br from-blue-900 to-indigo-700 flex items-center justify-center shrink-0">
                <ArrowRightLeft className="w-5 h-5 text-white" />
              </div>
              <div>
                <h3 className="text-sm font-bold text-slate-900">
                  Dossier transféré — {s.lastName} {s.firstName}
                </h3>
                <p className="text-xs text-slate-500">
                  {isDestination
                    ? `Élève inscrit dans votre établissement${transfer.destinationLocalMatricule ? ` (matricule local : ${transfer.destinationLocalMatricule})` : ''} — dossier complet ci-dessous.`
                    : `Élève transféré vers ${transfer.targetSchool?.name || 'son nouvel établissement'} — dossier archivé de son passage chez vous.`}
                </p>
              </div>
            </div>
            <div className="flex items-center gap-2">
              <button
                onClick={onViewRequestCard}
                className="inline-flex items-center gap-1.5 px-3 py-1.5 bg-slate-100 hover:bg-slate-200 text-slate-700 rounded-lg text-xs font-semibold border border-slate-200 transition"
                title="Carte de demande — synthèse du transfert"
              >
                <FileText className="w-3.5 h-3.5" />
                Carte de demande
              </button>
              <button
                onClick={onClose}
                className="p-2 text-slate-400 hover:text-slate-700 hover:bg-slate-100 rounded-lg transition"
                title="Fermer"
              >
                <X className="w-5 h-5" />
              </button>
            </div>
          </div>

          {/* Compléments du transfert */}
          <div className="mt-3 grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-6 gap-2 text-xs">
            <div className="bg-slate-50 border border-slate-200 rounded-lg px-2.5 py-1.5">
              <p className="text-[9px] font-bold text-slate-400 uppercase tracking-wider">ID global</p>
              <p className="font-mono font-semibold text-indigo-600 truncate">{s.globalStudentId || '—'}</p>
            </div>
            <div className="bg-slate-50 border border-slate-200 rounded-lg px-2.5 py-1.5">
              <p className="text-[9px] font-bold text-slate-400 uppercase tracking-wider">Matricule origine</p>
              <p className="font-mono font-semibold text-slate-700 truncate">{transfer.sourceLocalMatricule || s.matricule || '—'}</p>
            </div>
            <div className="bg-slate-50 border border-slate-200 rounded-lg px-2.5 py-1.5">
              <p className="text-[9px] font-bold text-slate-400 uppercase tracking-wider">Matricule destination</p>
              <p className="font-mono font-semibold text-emerald-600 truncate">{transfer.destinationLocalMatricule || '—'}</p>
            </div>
            <div className="bg-slate-50 border border-slate-200 rounded-lg px-2.5 py-1.5">
              <p className="text-[9px] font-bold text-slate-400 uppercase tracking-wider">École source</p>
              <p className="font-semibold text-slate-700 truncate flex items-center gap-1">
                <MapPin className="w-3 h-3 text-slate-400 shrink-0" />
                {transfer.sourceSchool?.name || '—'}
              </p>
            </div>
            <div className="bg-slate-50 border border-slate-200 rounded-lg px-2.5 py-1.5">
              <p className="text-[9px] font-bold text-slate-400 uppercase tracking-wider">École destination</p>
              <p className="font-semibold text-slate-700 truncate flex items-center gap-1">
                <MapPin className="w-3 h-3 text-slate-400 shrink-0" />
                {transfer.targetSchool?.name || '—'}
              </p>
            </div>
            <div className="bg-slate-50 border border-slate-200 rounded-lg px-2.5 py-1.5">
              <p className="text-[9px] font-bold text-slate-400 uppercase tracking-wider">Dates</p>
              <p className="font-semibold text-slate-700">
                Demande {fmtDate(transfer.createdAt)} · Exécution {fmtDate(transfer.executedAt)}
              </p>
            </div>
          </div>
          {transfer.motif && (
            <p className="mt-2 text-xs text-slate-600 bg-amber-50 border border-amber-200 rounded-lg px-3 py-1.5">
              <span className="font-bold text-amber-800">Motif du transfert :</span> {transfer.motif}
              {transfer.message ? ` — « ${transfer.message} »` : ''}
            </p>
          )}
        </div>
      </div>

      {/* ── LE DOSSIER ÉLÈVE COMPLET (même rendu que l'onglet Dossier élève) ── */}
      <div className="max-w-6xl mx-auto px-4 py-4 pb-16">
        <StudentDossierContent
          student={{
            id: studentId,
            firstName: s.firstName,
            lastName: s.lastName,
            matricule: isDestination ? (transfer.destinationLocalMatricule || s.matricule || undefined) : (s.matricule || undefined),
            status: 'ACTIVE',
            isActive: true,
            photoUrl: s.photoUrl || undefined,
            globalStudentId: s.globalStudentId || undefined,
          }}
          academicYear={null}
          onBack={onClose}
          currentIndex={0}
          totalStudents={1}
          onNavigate={() => {/* navigation mono-élève */}}
        />
      </div>
    </div>
  );
}
