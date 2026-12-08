import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'pedagogy_repository.dart';
import 'pedagogy_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Pédagogie — Onglet « Espace Pédagogie »
// (PedagogicalSpaceWorkspace.tsx web — mes classes, cahiers, devoirs).
//   • GET /pedagogy-space/my-classes (classes de l'enseignant courant)
//   • GET /pedagogy-space/class-logs (cahiers journal)
//   • GET /pedagogy-space/homeworks (devoirs & stats par élève)
// Pour un compte administratif (promoteur/directeur), l'API renvoie les
// données liées au user courant — vide si aucun profil enseignant.
// ═══════════════════════════════════════════════════════════════════════════

class PedagogySpaceTab extends ConsumerStatefulWidget {
  const PedagogySpaceTab({super.key, this.isEnglishTrack = false});

  /// Piste anglophone (`/app/pedagogy/production-en`) — mêmes endpoints,
  /// libellés du workspace EN.
  final bool isEnglishTrack;

  @override
  ConsumerState<PedagogySpaceTab> createState() => _PedagogySpaceTabState();
}

class _PedagogySpaceTabState extends ConsumerState<PedagogySpaceTab> {
  PedagogyRepository? _repo;
  bool _loading = true;
  List<PedaMyClass> _classes = const <PedaMyClass>[];
  List<PedaClassLog> _logs = const <PedaClassLog>[];
  List<PedaHomework> _homeworks = const <PedaHomework>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? yearId = pedaAcademicYearId(ref);
      final String? userId = pedaUserId(ref);
      if (yearId == null || yearId.isEmpty || userId == null || userId.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _repo ??= PedagogyRepository(ref.read(apiClientProvider).dio);
      final PedagogyRepository repo = _repo!;
      final List<dynamic> results = await Future.wait(<Future<dynamic>>[
        repo.myClasses(userId, yearId),
        repo.classLogs(userId, yearId),
        repo.homeworks(yearId),
      ]);
      if (!mounted) return;
      setState(() {
        _classes = results[0] as List<PedaMyClass>;
        _logs = results[1] as List<PedaClassLog>;
        _homeworks = results[2] as List<PedaHomework>;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 4; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 64, radius: 14),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    final bool en = widget.isEnglishTrack;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── KPIs ──
          Row(
            children: <Widget>[
              Expanded(
                child: PedaStatCard(
                  label: en ? 'My Classes' : 'Mes Classes',
                  value: '${_classes.length}',
                  icon: Icons.groups_outlined,
                  bg: const Color(0xFFEFF6FF),
                  fg: const Color(0xFF1D4ED8),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PedaStatCard(
                  label: en ? 'Class Journals' : 'Cahiers journal',
                  value: '${_logs.length}',
                  icon: Icons.menu_book_outlined,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PedaStatCard(
                  label: en ? 'Homeworks' : 'Devoirs',
                  value: '${_homeworks.length}',
                  icon: Icons.edit_note_outlined,
                  bg: const Color(0xFFF5F3FF),
                  fg: const Color(0xFF6D28D9),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // ── Mes classes ──
          PedaSectionHeader(title: en ? 'My Classes' : 'Mes Classes'),
          if (_classes.isEmpty)
            PedaEmptyState(
              message: en
                  ? 'No teaching class linked to this account — the space is '
                      'populated for teacher profiles.'
                  : 'Aucune classe rattachée à ce compte — l\u2019espace se '
                      'remplit pour les profils enseignants (promoteur / '
                      'directeur : voir Validation Direction).',
              icon: Icons.groups_outlined,
            )
          else
            ..._classes.map(_MyClassTile.new),
          const SizedBox(height: 16),

          // ── Cahiers journal ──
          PedaSectionHeader(title: en ? 'Class Journals' : 'Cahiers journal'),
          if (_logs.isEmpty)
            PedaEmptyState(
              message: en
                  ? 'No class journal submitted yet.'
                  : 'Aucun cahier journal soumis pour l\u2019instant.',
              icon: Icons.menu_book_outlined,
            )
          else
            ..._logs.take(15).map(_ClassLogTile.new),
          const SizedBox(height: 16),

          // ── Devoirs & exercices ──
          PedaSectionHeader(title: en ? 'Homeworks' : 'Devoirs & Exercices'),
          if (_homeworks.isEmpty)
            PedaEmptyState(
              message: en
                  ? 'No homework recorded for this academic year.'
                  : 'Aucun devoir enregistré pour cette année scolaire.',
              icon: Icons.edit_note_outlined,
            )
          else
            ..._homeworks.take(15).map(_HomeworkTile.new),
        ],
      ),
    );
  }
}

/// Tuile classe — nom + effectif.
class _MyClassTile extends StatelessWidget {
  const _MyClassTile(this.cls);

  final PedaMyClass cls;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.groups_outlined,
                size: 16, color: Color(0xFF1D4ED8)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              cls.className ?? 'Classe',
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: HelmPalette.graphite900,
              ),
            ),
          ),
          Text(
            '${cls.studentsCount} élève(s)',
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFF1D4ED8),
            ),
          ),
        ],
      ),
    );
  }
}

/// Tuile cahier journal — classe, enseignant, statut, date.
class _ClassLogTile extends StatelessWidget {
  const _ClassLogTile(this.log);

  final PedaClassLog log;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.menu_book_outlined,
                size: 16, color: Color(0xFF047857)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  log.className ?? 'Classe',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  '${log.teacherName ?? '—'} · ${pedaDate(log.weekStart)}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 10, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          pedaBadge(kPedaDocStatusBadges, log.status),
        ],
      ),
    );
  }
}

/// Tuile devoir — titre, classe, matière, échéance, stats de complétion.
class _HomeworkTile extends StatelessWidget {
  const _HomeworkTile(this.hw);

  final PedaHomework hw;

  @override
  Widget build(BuildContext context) {
    final int total = hw.totalStudents;
    final double doneRatio = total > 0 ? hw.done / total : 0.0;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  hw.title ?? 'Devoir',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              if (hw.className != null)
                PedaStatusBadge(
                  label: hw.className!,
                  bg: const Color(0xFFDBEAFE),
                  fg: const Color(0xFF1E40AF),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${hw.subjectName ?? '—'} · Échéance ${pedaDate(hw.dueDate)}',
            style: const TextStyle(
                fontSize: 10, color: HelmPalette.graphite500),
          ),
          if (total > 0) ...<Widget>[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: doneRatio.clamp(0.0, 1.0).toDouble(),
                minHeight: 6,
                backgroundColor: HelmPalette.mist,
                valueColor:
                    AlwaysStoppedAnimation<Color>(HelmPalette.navySite),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              '$total élève(s) — ${hw.done} fait · ${hw.notDone} non fait · ${hw.late} en retard',
              style: const TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
                color: HelmPalette.graphite700,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
