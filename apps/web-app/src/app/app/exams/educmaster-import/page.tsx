'use client';

/**
 * ============================================================================
 * PAGE — Onglet « Importation Educmaster » (module Examen)
 * ============================================================================
 * ⭐ 2026-12-10 — Nouvel onglet juste APRÈS « Bulletins ». Génère les fichiers
 * Excel d'importation des notes pour la plateforme nationale Educ Master
 * (MEMP). L'interface s'adapte au niveau sélectionné (Maternelle/Primaire →
 * informations maternel + primaire ; Secondaire → trimestre + classes).
 * ============================================================================
 */

import { Suspense } from 'react';
import { ModuleContainer } from '@/components/modules/blueprint';
import { EXAMS_SUB_MODULES } from '../sub-modules';
import { useExamSubModules } from '../layout';
import EducMasterNotesExport from '@/components/exams/EducMasterNotesExport';

export default function EducmasterImportPage() {
  const scopedSubModules = useExamSubModules(EXAMS_SUB_MODULES);

  return (
    <ModuleContainer
      header={{
        title: 'Importation Educmaster',
        description: 'Génération des fichiers Excel d\'importation des notes pour la plateforme Educ Master (MEMP).',
        icon: 'spreadsheet',
      }}
      subModules={{ modules: scopedSubModules, activeModuleId: 'educmaster-import' }}
      content={{
        layout: 'full',
        children: (
          <Suspense fallback={null}>
            <EducMasterNotesExport />
          </Suspense>
        ),
      }}
    />
  );
}
