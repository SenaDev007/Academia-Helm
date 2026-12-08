/**
 * ============================================================================
 * PORTAIL DIRECTEUR — MODULE PARAMÈTRES (/app/director/settings)
 * ============================================================================
 *
 * ⭐ Nouveau module demandé par le promoteur : le directeur (tous niveaux —
 * maternelle + primaire en fusion MAT_PRI, secondaire pour les directeurs
 * secondaire) dispose d'un module Paramètres où il enregistre SA signature
 * UNE FOIS. Une fois enregistrée, elle s'applique automatiquement :
 *   - à TOUS les bulletins de SES niveaux (workflow de signature + PDF,
 *     via la chaîne getDirectorSeals → school_directors) ;
 *   - au registre d'appel (signatures + cachet injectés automatiquement) ;
 *   - à la validation de l'Espace Pédagogique (planification mensuelle).
 *
 * Exactement le même pattern que l'UI enseignant (« Ma signature » du cahier
 * de texte) — miroir DirectorSignatureSettings.
 *
 * ⭐ Double casquette : si le promoteur est aussi directeur, ce module est
 * également disponible dans l'UI promoteur (section dédiée de Paramètres) —
 * la signature du promoteur-directeur est requise sur les bulletins.
 * ============================================================================
 */

'use client';

import { Settings, PenTool } from 'lucide-react';
import DirectorSignatureSettings from '@/components/settings/DirectorSignatureSettings';

export default function DirectorSettingsPage() {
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
            Signature, préférences d&apos;affichage et informations de votre compte de direction.
          </p>
        </div>
      </div>

      {/* Ma signature de directeur */}
      <div className="bg-white rounded-2xl border border-slate-200 shadow-sm overflow-hidden">
        <div className="px-5 py-4 border-b border-slate-100 bg-slate-50/60 flex items-center gap-2">
          <PenTool className="w-4 h-4 text-indigo-600" />
          <h2 className="text-sm font-bold text-slate-800">Ma signature de directeur</h2>
        </div>
        <div className="p-5">
          <DirectorSignatureSettings />
        </div>
      </div>
    </div>
  );
}
