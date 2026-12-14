'use client';

/**
 * ============================================================================
 * PAGE — Onglet « Importation Educmaster » (module Examen, après Bulletins)
 * ============================================================================
 * ⭐ 2026-12-10 — Deux modes complémentaires :
 *
 *   1. « Remplir le template EduMaster » (PAR DÉFAUT) — flux officiel :
 *      l'école télécharge le template depuis la plateforme EduMaster (il
 *      contient déjà les élèves + matricules EduMaster, dans l'ordre
 *      EduMaster), l'importe ici, valide les correspondances de noms
 *      (indulgent : conserver le nom EduMaster / corriger notre base /
 *      ignorer — ligne de notes vide), puis télécharge LE FICHIER UPLOADÉ
 *      rempli des notes. Les matricules EduMaster sont enregistrés dans les
 *      fiches élèves de notre plateforme. → EducMasterImportWorkspace
 *
 *   2. « Génération directe » (avancé) — génère un fichier au format du
 *      template depuis les données de l'application (utile en brouillon
 *      quand le template EduMaster n'est pas disponible). → EducMasterNotesExport
 * ============================================================================
 */

import { Suspense, useState } from 'react';
import { ModuleContainer } from '@/components/modules/blueprint';
import { EXAMS_SUB_MODULES } from '../sub-modules';
import { useExamSubModules, useExamScope } from '../layout';
import EducMasterNotesExport from '@/components/exams/EducMasterNotesExport';
import EducMasterImportWorkspace from '@/components/exams/EducMasterImportWorkspace';
import { FileSpreadsheet, UploadCloud, Wand2 } from 'lucide-react';
import { cn } from '@/lib/utils';

type ImportMode = 'template' | 'direct';

export default function EducmasterImportPage() {
  const scopedSubModules = useExamSubModules(EXAMS_SUB_MODULES);
  // ⭐ 2026-12-15 — Importation Educmaster : réservée à la piste FRANCOPHONE
  //    (plateforme nationale Educ Master / MEMP — système francophone).
  //    L'onglet est masqué pour la piste EN (useExamSubModules) ; cette garde
  //    couvre l'accès direct par URL (?level=NURSERY&lang=EN).
  const { language: scopeLang } = useExamScope();
  const isEN = scopeLang === 'EN';
  const [mode, setMode] = useState<ImportMode>('template');

  return (
    <ModuleContainer
      header={{
        title: 'Importation Educmaster',
        description: 'Remplissage du template officiel EduMaster avec les notes de l\'application (primaire et secondaire).',
        icon: 'spreadsheet',
      }}
      subModules={{ modules: scopedSubModules, activeModuleId: 'educmaster-import' }}
      content={{
        layout: 'full',
        children: (
          <Suspense fallback={null}>
            {/* ⭐ 2026-12-15 — Piste anglophone : l'importation EduMaster
                (plateforme nationale MEMP) ne concerne que le système
                francophone — panneau explicite au lieu de l'espace de travail. */}
            {isEN ? (
              <div className="bg-white rounded-lg border border-slate-200 p-8 text-center">
                <FileSpreadsheet className="w-10 h-10 text-slate-300 mx-auto mb-3" />
                <p className="text-sm font-semibold text-slate-700">
                  EduMaster Import is not available for the anglophone track
                </p>
                <p className="text-xs text-slate-500 mt-1">
                  The national EduMaster platform (MEMP) applies to the francophone system only.
                </p>
              </div>
            ) : (
            <div className="space-y-4">
              {/* ─── Sélecteur de mode ─── */}
              <div className="bg-white rounded-lg border border-slate-200 p-3">
                <div className="flex flex-wrap gap-2">
                  <button
                    onClick={() => setMode('template')}
                    className={cn(
                      'inline-flex items-center gap-2 px-4 py-2 rounded-lg text-sm font-semibold border transition-colors',
                      mode === 'template'
                        ? 'bg-blue-600 text-white border-blue-600 shadow-sm'
                        : 'bg-white text-slate-700 border-slate-300 hover:bg-slate-50',
                    )}
                  >
                    <UploadCloud className="w-4 h-4" />
                    Remplir le template EduMaster
                    {mode === 'template' && (
                      <span className="ml-1 px-1.5 py-0.5 rounded text-[10px] font-bold bg-white/20">
                        Recommandé
                      </span>
                    )}
                  </button>
                  <button
                    onClick={() => setMode('direct')}
                    className={cn(
                      'inline-flex items-center gap-2 px-4 py-2 rounded-lg text-sm font-semibold border transition-colors',
                      mode === 'direct'
                        ? 'bg-blue-600 text-white border-blue-600 shadow-sm'
                        : 'bg-white text-slate-700 border-slate-300 hover:bg-slate-50',
                    )}
                  >
                    <Wand2 className="w-4 h-4" />
                    Génération directe (avancé)
                  </button>
                </div>
                <p className="mt-2 text-xs text-slate-500 flex items-center gap-1.5">
                  <FileSpreadsheet className="w-3.5 h-3.5" />
                  {mode === 'template'
                    ? 'Flux officiel : le fichier téléchargé depuis EduMaster (avec les élèves et matricules EduMaster) est rempli exactement — même ordre, noms EduMaster conservés.'
                    : 'Mode avancé : génère un fichier au format EduMaster depuis les données de l\'application, sans template préalable.'}
                </p>
              </div>

              {/* ─── Contenu du mode ─── */}
              {mode === 'template' ? <EducMasterImportWorkspace /> : <EducMasterNotesExport />}
            </div>
            )}
          </Suspense>
        ),
      }}
    />
  );
}
