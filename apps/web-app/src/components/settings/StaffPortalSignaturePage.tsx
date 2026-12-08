'use client';

/**
 * ============================================================================
 * STAFF PORTAL SIGNATURE PAGE — Module « Paramètres » des portails admin
 * ============================================================================
 *
 * ⭐ 2026-12-08 — Chaque métier de l'administration dispose désormais de SON
 * module Paramètres (/app/<portail>/settings) où il enregistre SA signature
 * UNE FOIS :
 *   - Secrétaire            → /app/secretaire/settings
 *   - Secrétaire-comptable  → /app/secretaire-comptable/settings
 *     (signature sur les reçus de paiement + reçus d'achat Academia Shop)
 *   - Comptable             → /app/comptable/settings
 *     (signature sur les reçus de paiement + reçus d'achat Academia Shop)
 *   - Surveillant           → /app/surveillant/settings
 *   - Censeur               → /app/censeur/settings
 *
 * Même pattern que le module Paramètres du directeur (/app/director/settings)
 * — miroir DirectorSignatureSettings / StaffSignatureSettings (self-service
 * JWT sur /api/hr/my-signature → staff.signatureDataUrl).
 * ============================================================================
 */

import { Settings, PenTool } from 'lucide-react';
import StaffSignatureSettings from '@/components/settings/StaffSignatureSettings';

export interface StaffPortalSignaturePageProps {
  /** Libellé du métier, ex. « de comptable » */
  roleLabel: string;
  /** Phrase d'application, ex. « sur les reçus de paiement et les reçus d'achat » */
  applicationHint?: string;
}

export default function StaffPortalSignaturePage({
  roleLabel,
  applicationHint,
}: StaffPortalSignaturePageProps) {
  return (
    <div className="space-y-6">
      {/* En-tête du module */}
      <div className="flex items-center gap-3">
        <div className="w-10 h-10 rounded-xl bg-indigo-100 flex items-center justify-center shrink-0">
          <Settings className="w-5 h-5 text-indigo-600" />
        </div>
        <div>
          <h1 className="text-xl font-bold text-slate-900">Paramètres</h1>
          <p className="text-sm text-slate-500">
            Signature et informations de votre compte professionnel.
          </p>
        </div>
      </div>

      {/* Ma signature */}
      <div className="bg-white rounded-2xl border border-slate-200 shadow-sm overflow-hidden">
        <div className="px-5 py-4 border-b border-slate-100 bg-slate-50/60 flex items-center gap-2">
          <PenTool className="w-4 h-4 text-indigo-600" />
          <h2 className="text-sm font-bold text-slate-800">
            Ma signature {roleLabel}
          </h2>
        </div>
        <div className="p-5">
          <StaffSignatureSettings roleLabel={roleLabel} applicationHint={applicationHint} />
        </div>
      </div>
    </div>
  );
}
