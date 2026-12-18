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
 * ⭐ 2026-12-18 (I1 — retour promoteur « tout doit être bien scopé par
 *    niveau : maternelle seule, primaire seule, secondaire seule ») :
 *    sélecteur de NIVEAU SCOLAIRE synchronisé avec le sélecteur global —
 *    le promoteur bascule entre Maternelle / Primaire / Secondaire / Tous,
 *    un directeur de niveau ne voit que les niveaux de son périmètre (le
 *    filtrage serveur reste l'autorité : scope ∩ filtre demandé).
 * ============================================================================
 */

import { useState } from 'react';
import { useModuleContext } from '@/hooks/useModuleContext';
import { useSchoolLevel } from '@/hooks/useSchoolLevel';
import DirectorRiskDashboard from '@/components/director/DirectorRiskDashboard';
import DropoutDashboard from '@/components/director/DropoutDashboard';
import { Activity, TrendingDown, Layers } from 'lucide-react';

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
  const { academicYear, tenant } = useModuleContext();
  const { currentLevel, availableLevels, setCurrentLevel } = useSchoolLevel();
  const [activeTab, setActiveTab] = useState<DirectorTab>('risk-score');

  // ⭐ 2026-12-18 (retour promoteur) — l'Espace Directeur N'EST PLUS limité au
  //    secondaire : le promoteur (tous niveaux), le directeur maternelle/
  //    primaire (sa tranche) et le directeur secondaire (sa tranche) consultent
  //    leurs données — le filtrage par niveau est appliqué côté API via le
  //    périmètre du compte (AccessScope).
  // ⭐ quarterId OPTIONNEL : l'API résout automatiquement la période active /
  //    courante de l'année (plus de blocage « Sélectionnez un trimestre »).
  const quarterId = (academicYear as any)?.activeQuarterId || undefined;

  // ⭐ I1 — filtre niveau scolaire : suit le sélecteur global (l'option
  //    « Tous les niveaux » porte schoolLevelId='ALL' → pas de filtre).
  const schoolLevelId = currentLevel?.schoolLevelId || currentLevel?.id || undefined;

  // Niveaux réellement sélectionnables (hors option virtuelle ALL — le bouton
  // « Tous les niveaux » est rendu à part pour rester premier).
  const levelOptions = availableLevels.filter((l) => l.id !== 'ALL');
  const allOption = availableLevels.find((l) => l.id === 'ALL');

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

      {/* ⭐ I1 — Sélecteur de niveau scolaire (Maternelle / Primaire /
          Secondaire / Tous) — synchronisé avec le sélecteur global de l'app. */}
      {levelOptions.length > 0 && (
        <div className="bg-white rounded-lg shadow-sm border border-gray-200 p-3">
          <div className="flex flex-wrap items-center gap-2">
            <span className="text-xs font-semibold text-gray-500 uppercase tracking-wide flex items-center gap-1.5 mr-1">
              <Layers className="w-3.5 h-3.5" /> Niveau scolaire
            </span>
            {allOption && (
              <LevelChip
                label="Tous les niveaux"
                active={(currentLevel?.id ?? '') === 'ALL'}
                onClick={() => setCurrentLevel('ALL')}
              />
            )}
            {levelOptions.map(level => (
              <LevelChip
                key={level.id}
                label={level.label || level.code}
                active={currentLevel?.id === level.id}
                onClick={() => setCurrentLevel(level.id)}
              />
            ))}
          </div>
        </div>
      )}

      {/* Content */}
      {activeTab === 'risk-score' ? (
        <DirectorRiskDashboard
          tenant={tenant}
          academicYear={academicYear}
          quarterId={quarterId}
          schoolLevelId={schoolLevelId}
        />
      ) : (
        <DropoutDashboard
          tenant={tenant}
          academicYear={academicYear}
          quarterId={quarterId}
          schoolLevelId={schoolLevelId}
        />
      )}
    </div>
  );
}

function LevelChip({ label, active, onClick }: { label: string; active: boolean; onClick: () => void }) {
  return (
    <button
      onClick={onClick}
      className={`px-3.5 py-1.5 rounded-full text-xs font-bold border transition ${
        active
          ? 'bg-blue-700 text-white border-blue-700 shadow-sm'
          : 'bg-white text-gray-700 border-gray-300 hover:border-blue-400 hover:text-blue-700'
      }`}
    >
      {label}
    </button>
  );
}
