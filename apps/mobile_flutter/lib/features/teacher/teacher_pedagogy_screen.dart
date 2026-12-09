import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/user_scope.dart';
import '../../core/theme/helm_palette.dart';
import '../school/pedagogy/pedagogy_tab_space.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Espace Pédagogique enseignant — miroir de `/app/teacher/pedagogy/page.tsx` :
//   • piste FR (défaut) → PedagogicalSpaceWorkspace (libellés français) ;
//   • piste EN → PedagogicalSpaceWorkspaceEN (libellés anglais).
// La piste est imposée par le PÉRIMÈTRE SERVEUR (AccessScopeService — même
// règle que le web : un enseignant mono-piste EN reçoit l'espace anglais,
// un enseignant bi-piste démarre en FR comme `currentTrack` web défaut).
// On réutilise le composant mobile `PedagogySpaceTab` (8 sous-onglets,
// mêmes endpoints /pedagogy-space/*) SANS le modifier (import lecture).
// ═══════════════════════════════════════════════════════════════════════════

class TeacherPedagogyScreen extends ConsumerWidget {
  const TeacherPedagogyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // ⭐ Piste du profil (scope serveur) — mono-piste EN → workspace anglais.
    final UserScope? scope = ref.watch(userScopeProvider);
    final bool isEnglishTrack =
        scope != null && scope.isMonoTrack && scope.trackCodes.first == 'EN';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                isEnglishTrack ? 'Pedagogical Space' : 'Espace Pédagogique',
                style: const TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                isEnglishTrack
                    ? 'Class journal, sheets, attendance register, course diary, homework'
                    : 'Cahier journal, fiches, registre d\u2019appel, cahier de texte, devoirs',
                style: const TextStyle(
                    fontSize: 11.5, color: HelmPalette.graphite500),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(child: PedagogySpaceTab(isEnglishTrack: isEnglishTrack)),
      ],
    );
  }
}
