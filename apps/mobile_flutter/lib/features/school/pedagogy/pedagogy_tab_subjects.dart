import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'pedagogy_repository.dart';
import 'pedagogy_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Pédagogie — Onglet « Matières & programmes » (SubjectsWorkspace).
//   • GET /subjects?academicYearId= (catalogue, filtre piste FR/EN)
//   • GET /pedagogy/academic-structure/classes (classes de la structure)
//   • GET /pedagogy/academic-series (séries du secondaire)
//   • GET /pedagogy/class-subjects?academicYearId= (affectations classe↔matière)
// ═══════════════════════════════════════════════════════════════════════════

class PedagogySubjectsTab extends ConsumerStatefulWidget {
  const PedagogySubjectsTab({super.key});

  @override
  ConsumerState<PedagogySubjectsTab> createState() => _PedagogySubjectsTabState();
}

class _PedagogySubjectsTabState extends ConsumerState<PedagogySubjectsTab> {
  PedagogyRepository? _repo;
  bool _loading = true;
  List<PedaSubject> _subjects = const <PedaSubject>[];
  List<PedaClassroom> _classes = const <PedaClassroom>[];
  List<PedaSeries> _series = const <PedaSeries>[];
  List<PedaClassSubject> _links = const <PedaClassSubject>[];
  String _language = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? yearId = pedaAcademicYearId(ref);
      if (yearId == null || yearId.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _repo ??= PedagogyRepository(ref.read(apiClientProvider).dio);
      final PedagogyRepository repo = _repo!;
      final List<PedaSubject> subjects =
          await repo.subjects(yearId, language: _language.isEmpty ? null : _language);
      final List<dynamic> rest = await Future.wait(<Future<dynamic>>[
        repo.classes(yearId),
        repo.series(yearId),
        repo.classSubjects(yearId),
      ]);
      if (!mounted) return;
      setState(() {
        _subjects = subjects;
        _classes = rest[0] as List<PedaClassroom>;
        _series = rest[1] as List<PedaSeries>;
        _links = rest[2] as List<PedaClassSubject>;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Map<String, int> get _linksBySubject {
    final Map<String, int> counts = <String, int>{};
    for (final PedaClassSubject l in _links) {
      final String k = l.subjectName ?? '—';
      counts[k] = (counts[k] ?? 0) + 1;
    }
    return counts;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 5; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 56, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    final Map<String, int> links = _linksBySubject;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Filtre piste linguistique (comme le web V10c) ──
          PedaFilterRow(
            label: 'PISTE LINGUISTIQUE',
            options: const <(String, String)>[
              ('', 'Toutes'),
              ('FR', 'Francophone'),
              ('EN', 'Anglophone'),
            ],
            selectedId: _language,
            onSelect: (String id) {
              setState(() => _language = id);
              _load();
            },
          ),
          const SizedBox(height: 12),

          // ── KPIs du programme ──
          Row(
            children: <Widget>[
              Expanded(
                child: PedaStatCard(
                  label: 'Matières',
                  value: '${_subjects.length}',
                  icon: Icons.menu_book_outlined,
                  bg: const Color(0xFFEFF6FF),
                  fg: const Color(0xFF1D4ED8),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PedaStatCard(
                  label: 'Classes',
                  value: '${_classes.length}',
                  icon: Icons.groups_outlined,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PedaStatCard(
                  label: 'Séries (2nd)',
                  value: '${_series.length}',
                  icon: Icons.account_tree_outlined,
                  bg: const Color(0xFFF5F3FF),
                  fg: const Color(0xFF6D28D9),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // ── Catalogue des matières ──
          PedaSectionHeader(
              title: 'Catalogue des matières',
              trailing: PedaStatusBadge(
                label: '${_subjects.length} matières',
                bg: const Color(0xFFEFF6FF),
                fg: const Color(0xFF1D4ED8),
              )),
          if (_subjects.isEmpty)
            const PedaEmptyState(
              message:
                  'Aucune matière pour cette année et cette piste — créez les '
                  'matières depuis la version web (Matières & programmes).',
              icon: Icons.menu_book_outlined,
            )
          else
            ..._subjects.map(_SubjectTile.new),
          const SizedBox(height: 16),

          // ── Affectations classe ↔ matière ──
          PedaSectionHeader(title: 'Affectations classe ↔ matière'),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: links.isEmpty
                ? const Text(
                    'Aucune affectation matière-classe enregistrée pour '
                    'l\u2019année courante.',
                    style: TextStyle(
                        fontSize: 11.5, color: HelmPalette.graphite500),
                  )
                : Column(
                    children: <Widget>[
                      for (final MapEntry<String, int> e in links.entries)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  e.key,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: HelmPalette.graphite900,
                                  ),
                                ),
                              ),
                              Text(
                                '${e.value} classe(s)',
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF1D4ED8),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 16),

          // ── Séries du secondaire ──
          if (_series.isNotEmpty) ...<Widget>[
            PedaSectionHeader(title: 'Séries du secondaire'),
            ..._series.map(_SeriesTile.new),
          ],
        ],
      ),
    );
  }
}

/// Tuile matière — nom, code, coefficient, catégorie.
class _SubjectTile extends StatelessWidget {
  const _SubjectTile(this.subject);

  final PedaSubject subject;

  @override
  Widget build(BuildContext context) {
    final String base = (subject.code ?? subject.name ?? '?').trim();
    final String initial =
        base.isEmpty ? '?' : base.substring(0, 1).toUpperCase();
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
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(10),
            ),
            alignment: Alignment.center,
            child: Text(
              initial,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w900,
                color: Color(0xFF1D4ED8),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  subject.name ?? 'Matière',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                const SizedBox(height: 2),
                Wrap(
                  spacing: 6,
                  runSpacing: 3,
                  children: <Widget>[
                    if (subject.code != null)
                      Text(
                        subject.code!,
                        style: const TextStyle(
                            fontSize: 9.5, color: HelmPalette.graphite500),
                      ),
                    if (subject.category != null)
                      PedaStatusBadge(
                        label: subject.category!,
                        bg: const Color(0xFFF1F5F9),
                        fg: const Color(0xFF475569),
                      ),
                    if (subject.language != null)
                      PedaStatusBadge(
                        label: subject.language == 'EN'
                            ? 'Anglophone'
                            : 'Francophone',
                        bg: const Color(0xFFDBEAFE),
                        fg: const Color(0xFF1E40AF),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF3C7),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              'Coef. ${subject.coefficient.toStringAsFixed(
                  subject.coefficient == subject.coefficient.roundToDouble() ? 0 : 1)}',
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: Color(0xFF92400E),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Tuile série du secondaire — nom + nombre de matières.
class _SeriesTile extends StatelessWidget {
  const _SeriesTile(this.series);

  final PedaSeries series;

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
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: const Color(0xFFF5F3FF),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(Icons.account_tree_outlined,
                size: 16, color: Color(0xFF6D28D9)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              series.name ?? 'Série',
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: HelmPalette.graphite900,
              ),
            ),
          ),
          Text(
            '${series.subjectsCount} matière(s)',
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFF6D28D9),
            ),
          ),
        ],
      ),
    );
  }
}
