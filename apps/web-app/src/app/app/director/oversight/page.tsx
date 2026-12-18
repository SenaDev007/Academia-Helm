'use client';

/**
 * ============================================================================
 * PORTAIL DIRECTEUR — ESPACE DIRECTEUR (oversight)
 * ============================================================================
 *
 * Score de risque croisé + décrochage scolaire. Contenu historique de
 * /app/director, déplacé ici car /app/director est devenu la home du
 * portail dédié du directeur.
 *
 * Composants partagés (zéro duplication) : DirectorRiskDashboard,
 * DropoutDashboard — également accessibles depuis les autres portails à
 * mesure de leur migration.
 * ============================================================================
 */

import { useState } from 'react';
import { useModuleContext } from '@/hooks/useModuleContext';
import DirectorRiskDashboard from '@/components/director/DirectorRiskDashboard';
import DropoutDashboard from '@/components/director/DropoutDashboard';
import { Activity, TrendingDown } from 'lucide-react';

type DirectorTab = 'risk-score' | 'dropout';

const TABS = [
  {
    id: 'risk-score' as const,
    label: 'Score de Risque',
    description: 'Croisement conduite (SG) + pédagogie (censeur) + assiduité',
    icon: Activity,
    color: 'from-blue-700 to-blue-900',
  },
  {
    id: 'dropout' as const,
    label: 'Décrochage scolaire',
    description: 'Élèves en dégradation — tendances inter-trimestres',
    icon: TrendingDown,
    color: 'from-purple-700 to-purple-900',
  },
];

export default function DirectorOversightPage() {
  const { academicYear, tenant, schoolLevel } = useModuleContext();
  const [activeTab, setActiveTab] = useState<DirectorTab>('risk-score');

  // ⭐ 2026-12-18 (retour promoteur) — l'Espace Directeur N'EST PLUS limité au
  //    secondaire : le promoteur (tous niveaux), le directeur maternelle/
  //    primaire (sa tranche) et le directeur secondaire (sa tranche) consultent
  //    leurs données — le filtrage par niveau est appliqué côté API via le
  //    périmètre du compte (AccessScope).
  // ⭐ quarterId OPTIONNEL : l'API résout automatiquement la période active /
  //    courante de l'année (plus de blocage « Sélectionnez un trimestre »).
  const quarterId = (academicYear as any)?.activeQuarterId || (schoolLevel as any)?.quarterId || undefined;

  return (
    <div className="p-4 sm:p-6 space-y-6">
      {/* Tabs */}
      <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-2 flex gap-1">
        {TABS.map(tab => {
          const Icon = tab.icon;
          const isActive = activeTab === tab.id;
          return (
            <button
              key={tab.id}
              onClick={() => setActiveTab(tab.id)}
              className={`flex-1 flex items-center gap-3 px-4 py-3 rounded-lg transition ${
                isActive
                  ? 'bg-blue-50 text-blue-700 shadow-sm'
                  : 'text-gray-600 hover:bg-gray-50'
              }`}
            >
              <Icon className={`w-5 h-5 ${isActive ? 'text-blue-600' : 'text-gray-400'}`} />
              <div className="text-left">
                <div className="text-sm font-bold">{tab.label}</div>
                <div className="text-[10px] text-gray-500">{tab.description}</div>
              </div>
            </button>
          );
        })}
      </div>

      {/* Content */}
      {activeTab === 'risk-score' ? (
        <DirectorRiskDashboard
          tenant={tenant}
          academicYear={academicYear}
          quarterId={quarterId}
        />
      ) : (
        <DropoutDashboard
          tenant={tenant}
          academicYear={academicYear}
          quarterId={quarterId}
        />
      )}
    </div>
  );
}
