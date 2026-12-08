import 'package:flutter/material.dart';

import '../../shared/widgets/module_list_shell.dart';
import '../../core/theme/helm_palette.dart';

/// Portail Enseignant — navigation transposée de `/app/teacher`
/// (`TEACHER_MODULES`, labels exacts).
class TeacherShell extends StatelessWidget {
  const TeacherShell({super.key});

  @override
  Widget build(BuildContext context) {
    return const ModuleListShell(
      portalTitle: 'Portail Enseignant',
      subtitle: 'Pédagogie & suivi',
      accent: HelmPalette.navy700,
      modules: <SimpleModule>[
        SimpleModule('Dashboard', Icons.dashboard),
        SimpleModule('Présence & Absences', Icons.event_available),
        SimpleModule('Emploi du Temps', Icons.calendar_month),
        SimpleModule('Planification annuelle', Icons.list_alt),
        SimpleModule('Espace Pédagogique', Icons.menu_book),
        SimpleModule('Travaux & Suivi', Icons.content_paste),
        SimpleModule("Préparation d'examen", Icons.history_edu),
        SimpleModule('Examens & Notes', Icons.edit_note),
        SimpleModule('EduCast', Icons.videocam_outlined),
        SimpleModule('Helm Connect', Icons.chat_bubble_outline),
      ],
    );
  }
}
