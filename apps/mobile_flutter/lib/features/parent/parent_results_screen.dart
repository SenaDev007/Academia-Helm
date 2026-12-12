import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/export/export_service.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'parent_repository.dart';
import 'parent_state.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module 8 « Notes et Bulletins » — miroir du web /app/parent/results :
//   GET /parent/grades/:studentId?academicYearId=      (notes validées par
//        trimestre → type d'évaluation → matières)
//   GET /parent/results/:studentId?academicYearId=     (bulletins ReportCard
//        + items par matière + filePath PDF)
//   GET /parent/national-exams/:studentId              (CEPD/BEPC — décision,
//        moyenne, mention, rang) + releve PDF
// Onglets trimestres côté Notes, moyenne pondérée mise en avant, tableau
// matières fluide (matière · moyenne · coef · appréciation).
// ═══════════════════════════════════════════════════════════════════════════

class ParentResultsScreen extends ConsumerStatefulWidget {
  const ParentResultsScreen({super.key});

  @override
  ConsumerState<ParentResultsScreen> createState() =>
      _ParentResultsScreenState();
}

class _ParentResultsScreenState extends ConsumerState<ParentResultsScreen> {
  String _tab = 'grades'; // grades | bulletins | national
  bool _loading = true;
  String _error = '';
  List<Map<String, dynamic>> _grades = const <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _bulletins = const <Map<String, dynamic>>[];
  Map<String, dynamic> _national = const <String, dynamic>{};
  int _quarterIndex = 0;
  bool _nationalTried = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final List<Map<String, dynamic>> children = ref.read(childrenProvider);
    final String? yearId = ref.read(parentAcademicYearIdProvider);
    final int idx =
        clampIdx(ref.read(selectedChildIndexProvider) ?? 0, children.length - 1);
    if (children.isEmpty || yearId == null) {
      if (!mounted) return;
      setState(() => _loading = false);
      return;
    }
    final String studentId = (children[idx]['id'] ?? '').toString();
    setState(() {
      _loading = true;
      _error = '';
      _quarterIndex = 0;
    });
    try {
      final ParentRepository repo =
          ParentRepository(ref.read(apiClientProvider).dio);
      final List<dynamic> results = await Future.wait(<Future<dynamic>>[
        repo.grades(studentId, yearId),
        repo.results(studentId, yearId),
        repo.nationalExams(studentId),
      ]);
      if (!mounted) return;
      setState(() {
        _grades = (results[0] as List).cast<Map<String, dynamic>>();
        _bulletins = (results[1] as List).cast<Map<String, dynamic>>();
        _national = results[2] as Map<String, dynamic>;
        _nationalTried = true;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Impossible de charger les notes et bulletins.';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> children = ref.watch(childrenProvider);
    final int? selected = ref.watch(selectedChildIndexProvider);

    ref.listen<int?>(selectedChildIndexProvider, (int? prev, int? next) {
      if (prev != next) _load();
    });

    final int idx = clampIdx(selected ?? 0, children.length - 1);
    final Map<String, dynamic> child =
        children.isNotEmpty ? children[idx] : const <String, dynamic>{};
    final String childName =
        '${(child['firstName'] ?? '').toString()} ${(child['lastName'] ?? '').toString()}';

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: <Widget>[
          FadeSlideIn(
            child: Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: HelmPalette.emeraldDeep.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(HelmRadius.field),
                  ),
                  child: const Icon(Icons.description_outlined,
                      size: 20, color: HelmPalette.emeraldDeep),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Notes et Bulletins',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      Text(
                        childName,
                        style: TextStyle(
                          fontSize: 12,
                          color: HelmPalette.graphite500.withValues(alpha: 0.95),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (children.isEmpty)
            const ParentEmptyState(
              icon: Icons.groups,
              title: 'Aucun enfant lié à votre compte',
              message:
                  "Contactez l'administration de l'école pour lier vos enfants à votre compte.",
            )
          else ...<Widget>[
            if (children.length > 1)
              FadeSlideIn(
                delay: const Duration(milliseconds: 40),
                child: ChildSelectorChips(),
              ),
            if (children.length > 1) const SizedBox(height: 14),

            // ── Onglets principaux ──
            FadeSlideIn(
              delay: const Duration(milliseconds: 80),
              child: Row(
                children: <Widget>[
                  _mainTab('grades', 'Notes et Résultats', Icons.grade_outlined),
                  const SizedBox(width: 8),
                  _mainTab('bulletins', 'Bulletins', Icons.description_outlined),
                  const SizedBox(width: 8),
                  _mainTab('national', 'Examens nationaux', Icons.emoji_events_outlined),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _body(),
          ],
        ],
      ),
    );
  }

  Widget _mainTab(String id, String label, IconData icon) {
    final bool active = _tab == id;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(HelmRadius.field),
        onTap: () => setState(() => _tab = id),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: active
                ? HelmPalette.navySite
                : Colors.white,
            borderRadius: BorderRadius.circular(HelmRadius.field),
            border: Border.all(
              color: active ? HelmPalette.navySite : HelmPalette.borderLight,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon,
                  size: 14,
                  color: active ? Colors.white : HelmPalette.graphite500),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: active ? Colors.white : HelmPalette.graphite700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return HelmCard(
        child: Column(
          children: <Widget>[
            const ShimmerBox(width: double.infinity, height: 56, radius: HelmRadius.field),
            const SizedBox(height: 12),
            for (int i = 0; i < 3; i++) ...<Widget>[
              const ShimmerBox(width: double.infinity, height: 34, radius: HelmRadius.field),
              const SizedBox(height: 8),
            ],
          ],
        ),
      );
    }
    if (_error.isNotEmpty) {
      return ErrorPanel(message: _error, onRetry: _load);
    }
    switch (_tab) {
      case 'bulletins':
        return _bulletinsTab();
      case 'national':
        return _nationalTab();
      default:
        return _gradesTab();
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Onglet Notes — trimestres (chips) → évaluations → matières
  // ═════════════════════════════════════════════════════════════════════════

  Widget _gradesTab() {
    if (_grades.isEmpty) {
      return const ParentEmptyState(
        icon: Icons.grade_outlined,
        title: 'Aucune note disponible',
        message:
            "Les notes validées par l'école apparaîtront ici après les évaluations.",
      );
    }
    final int qi = clampIdx(_quarterIndex, _grades.length - 1);
    final Map<String, dynamic> quarter = _grades[qi];
    final List<Map<String, dynamic>> evaluations =
        (quarter['evaluations'] as List? ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .toList();
    final num? weighted = _quarterAverage(quarter);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // ── Onglets trimestres ──
        SizedBox(
          height: 36,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _grades.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (BuildContext context, int i) {
              final Map<String, dynamic> q = _grades[i];
              final bool active = i == qi;
              return InkWell(
                borderRadius: BorderRadius.circular(HelmRadius.chip),
                onTap: () => setState(() => _quarterIndex = i),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: active ? HelmPalette.navySite : Colors.white,
                    borderRadius: BorderRadius.circular(HelmRadius.chip),
                    border: Border.all(
                      color:
                          active ? HelmPalette.navySite : HelmPalette.borderLight,
                    ),
                  ),
                  child: Text(
                    (q['quarterName'] ?? 'Trimestre').toString(),
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: active ? Colors.white : HelmPalette.graphite700,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),

        // ── Moyenne mise en avant ──
        FadeSlideIn(
          child: HelmCard(
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        (quarter['quarterName'] ?? 'Trimestre').toString(),
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${evaluations.length} évaluation(s) · moyenne pondérée des notes validées',
                        style: TextStyle(
                          fontSize: 11,
                          color: HelmPalette.graphite500.withValues(alpha: 0.95),
                        ),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    Text(
                      weighted == null ? '—' : weighted.toStringAsFixed(2),
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: weighted != null && weighted >= 10
                            ? HelmPalette.emeraldDeep
                            : HelmPalette.crimson600,
                      ),
                    ),
                    const Text(
                      '/ 20',
                      style: TextStyle(
                        fontSize: 11,
                        color: HelmPalette.graphite500,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),

        // ── Évaluations ──
        if (evaluations.isEmpty)
          const ParentEmptyState(
            icon: Icons.grade_outlined,
            title: 'Aucune évaluation ce trimestre',
            message: 'Les notes du trimestre apparaîtront ici.',
          )
        else
          ...List<Widget>.generate(evaluations.length, (int i) {
            return FadeSlideIn(
              delay: Duration(milliseconds: clampIdx(i * 40, 400)),
              child: Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _evaluationCard(evaluations[i]),
              ),
            );
          }),
      ],
    );
  }

  num? _quarterAverage(Map<String, dynamic> quarter) {
    final List<Map<String, dynamic>> evals =
        (quarter['evaluations'] as List? ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .toList();
    num sum = 0;
    num coefSum = 0;
    bool any = false;
    for (final Map<String, dynamic> e in evals) {
      final List<Map<String, dynamic>> subjects =
          (e['subjects'] as List? ?? const <dynamic>[])
              .whereType<Map<String, dynamic>>()
              .toList();
      for (final Map<String, dynamic> s in subjects) {
        final dynamic score = s['score'];
        final num coef = _num(s['coefficient'], fallback: 1);
        if (score is num && coef > 0) {
          // Note ramenée sur 20 (maxScore peut varier).
          final num maxScore = _num(s['maxScore'], fallback: 20);
          final num on20 = maxScore > 0 ? (score / maxScore) * 20 : score;
          sum += on20 * coef;
          coefSum += coef;
          any = true;
        }
      }
    }
    if (!any || coefSum == 0) return null;
    return sum / coefSum;
  }

  Widget _evaluationCard(Map<String, dynamic> e) {
    final List<Map<String, dynamic>> subjects =
        (e['subjects'] as List? ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .toList();
    final String code = (e['evaluationTypeCode'] ?? 'EVAL').toString();
    final String name = (e['evaluationTypeName'] ?? 'Évaluation').toString();

    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: HelmPalette.navySite.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(HelmRadius.chip),
                ),
                child: Text(
                  code,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navySite,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  name,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.navy900,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if ((e['evaluationDate'] ?? '').toString().isNotEmpty)
                Text(
                  fmtDate(e['evaluationDate']?.toString()),
                  style: TextStyle(
                    fontSize: 10.5,
                    color: HelmPalette.graphite500.withValues(alpha: 0.9),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          // Tableau matières — colonnes fluides, jamais de débord.
          for (int i = 0; i < subjects.length; i++) ...<Widget>[
            _subjectRow(subjects[i]),
            if (i < subjects.length - 1)
              const Divider(height: 1, indent: 8, endIndent: 8),
          ],
        ],
      ),
    );
  }

  Widget _subjectRow(Map<String, dynamic> s) {
    final dynamic score = s['score'];
    final bool isAbsent = s['isAbsent'] == true;
    final num maxScore = _num(s['maxScore'], fallback: 20);
    final num coef = _num(s['coefficient'], fallback: 1);
    String note;
    Color noteColor = HelmPalette.graphite700;
    if (isAbsent) {
      note = 'Absent';
      noteColor = HelmPalette.crimson600;
    } else if (score is num) {
      final num on20 = maxScore > 0 ? (score / maxScore) * 20 : score;
      note = on20.toStringAsFixed(2);
      if (on20 >= 10) {
        noteColor = HelmPalette.emeraldDeep;
      } else {
        noteColor = HelmPalette.crimson600;
      }
    } else {
      note = (s['qualitativeCode'] ?? '—').toString();
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  (s['subjectName'] ?? 'Matière').toString(),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.navy900,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if ((s['appreciation'] ?? '').toString().isNotEmpty &&
                    (s['appreciation'] ?? '—').toString() != '—')
                  Text(
                    (s['appreciation'] ?? '').toString(),
                    style: TextStyle(
                      fontSize: 10,
                      color: HelmPalette.graphite500.withValues(alpha: 0.9),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: noteColor.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(HelmRadius.chip),
            ),
            child: Text(
              note,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: noteColor,
              ),
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 44,
            child: Text(
              'coef $coef',
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 10.5,
                color: HelmPalette.graphite500.withValues(alpha: 0.95),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Onglet Bulletins — ReportCards avec moyenne, rang, items, PDF
  // ═════════════════════════════════════════════════════════════════════════

  Widget _bulletinsTab() {
    if (_bulletins.isEmpty) {
      return const ParentEmptyState(
        icon: Icons.description_outlined,
        title: 'Aucun bulletin disponible pour cette période.',
        message:
            "Les bulletins seront publiés par l'école après les compositions.",
      );
    }
    return Column(
      children: <Widget>[
        for (int i = 0; i < _bulletins.length; i++)
          FadeSlideIn(
            delay: Duration(milliseconds: clampIdx(i * 40, 400)),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _bulletinCard(_bulletins[i]),
            ),
          ),
      ],
    );
  }

  Widget _bulletinCard(Map<String, dynamic> rc) {
    final String quarter = (rc['quarterName'] ?? 'Bulletin').toString();
    final String evalType = (rc['evaluationTypeName'] ?? '').toString();
    final num? avg = rc['overallAverage'] is num ? rc['overallAverage'] as num : null;
    final num? rank = rc['rank'] is num ? rc['rank'] as num : null;
    final String type = (rc['type'] ?? '').toString();
    final List<Map<String, dynamic>> items =
        (rc['items'] as List? ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .toList();
    final String filePath = (rc['filePath'] ?? '').toString();

    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      evalType.isEmpty ? quarter : '$quarter — $evalType',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                    Text(
                      '${type == 'QUARTERLY' ? 'Bulletin trimestriel' : (type.isEmpty ? 'Bulletin' : type)}'
                      ' · Publié le ${fmtDateLong(rc['publishedAt']?.toString() ?? rc['createdAt']?.toString())}'
                      '${rc['status'] == 'PARENT_SENT' && (rc['sentToParentAt'] ?? '').toString().isNotEmpty ? ' · Reçu le ${fmtDateLong(rc['sentToParentAt']?.toString())}' : ''}',
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.35,
                        color: HelmPalette.graphite500.withValues(alpha: 0.95),
                      ),
                    ),
                  ],
                ),
              ),
              if (avg != null)
                statusBadge('Moy. ${avg.toStringAsFixed(2)}/20',
                    HelmPalette.emeraldDeep, fontSize: 10.5),
              if (rank != null) ...<Widget>[
                const SizedBox(width: 6),
                statusBadge('Rang $rank', HelmPalette.navySite, fontSize: 10.5),
              ],
            ],
          ),
          if (items.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            const Divider(height: 1),
            const SizedBox(height: 6),
            for (int i = 0; i < items.length; i++) ...<Widget>[
              _bulletinItemRow(items[i]),
              if (i < items.length - 1)
                const Divider(height: 1, indent: 8, endIndent: 8),
            ],
          ],
          if (filePath.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            GradientButton(
              label: 'Partager le PDF du bulletin',
              icon: Icons.picture_as_pdf_outlined,
              onPressed: () => _shareBulletinPdf(filePath, quarter),
              height: 42,
            ),
          ],
        ],
      ),
    );
  }

  Widget _bulletinItemRow(Map<String, dynamic> item) {
    final num? average = _numOrNull(item['average']);
    final num coef = _num(item['coefficient'], fallback: 1);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  (item['subjectName'] ?? 'Matière').toString(),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.navy900,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if ((item['comments'] ?? '').toString().isNotEmpty)
                  Text(
                    (item['comments'] ?? '').toString(),
                    style: TextStyle(
                      fontSize: 10,
                      fontStyle: FontStyle.italic,
                      color: HelmPalette.graphite500.withValues(alpha: 0.9),
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (average != null)
            statusBadge(
              '${average.toStringAsFixed(2)}',
              average >= 10 ? HelmPalette.emeraldDeep : HelmPalette.crimson600,
              fontSize: 11,
            ),
          const SizedBox(width: 6),
          SizedBox(
            width: 44,
            child: Text(
              'coef $coef',
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 10.5,
                color: HelmPalette.graphite500.withValues(alpha: 0.95),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// ⭐ 2026-12-13 — le bulletin PDF est ENREGISTRÉ dans Téléchargements
  /// publics (plus de feuille de partage).
  Future<void> _shareBulletinPdf(String url, String quarter) async {
    if (!mounted) return;
    await ExportService.downloadAndShare(
      context,
      null,
      client: ref.read(apiClientProvider),
      method: 'GET',
      path: url,
      fallbackFileName:
          'bulletin-${quarter.toLowerCase().replaceAll(RegExp(r'\s+'), '-')}.pdf',
      shareText: 'Bulletin « $quarter »',
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Onglet Examens nationaux — décision, moyenne, mention, rang + relevé PDF
  // ═════════════════════════════════════════════════════════════════════════

  Widget _nationalTab() {
    final List<Map<String, dynamic>> exams =
        (_national['exams'] as List? ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .toList();
    if (exams.isEmpty) {
      return ParentEmptyState(
        icon: Icons.emoji_events_outlined,
        title: 'Aucun examen national pour cet élève pour l\'instant',
        message: _national['message']?.toString() ??
            "Les résultats apparaîtront ici dès que l'école présente l'élève "
                "et que le patronat délibère.",
      );
    }
    return Column(
      children: <Widget>[
        for (int i = 0; i < exams.length; i++)
          FadeSlideIn(
            delay: Duration(milliseconds: clampIdx(i * 40, 400)),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _nationalCard(exams[i]),
            ),
          ),
      ],
    );
  }

  Widget _nationalCard(Map<String, dynamic> e) {
    final num? moyenne = _numOrNull(e['moyenne']);
    final String decisionLabel =
        (e['decisionLabel'] ?? e['decision'] ?? '—').toString();
    final bool admitted = decisionLabel.toLowerCase().contains('admis') &&
        !decisionLabel.toLowerCase().contains('ajourn');
    final bool releve = e['releveDispatched'] == true;

    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      (e['examName'] ?? 'Examen national').toString(),
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                    Text(
                      '${(e['level'] ?? '').toString()}'
                      '${(e['academicYearLabel'] ?? '').toString().isNotEmpty ? ' · ${(e['academicYearLabel'] ?? '').toString()}' : ''}',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: HelmPalette.graphite500.withValues(alpha: 0.95),
                      ),
                    ),
                  ],
                ),
              ),
              statusBadge(
                decisionLabel,
                admitted ? HelmPalette.emeraldDeep : HelmPalette.crimson600,
                fontSize: 10.5,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              if (moyenne != null)
                statusBadge('Moy. ${moyenne.toStringAsFixed(2)}',
                    HelmPalette.navySite, fontSize: 10.5),
              if ((e['mention'] ?? '').toString().isNotEmpty)
                statusBadge((e['mention'] ?? '').toString(), HelmPalette.goldText,
                    fontSize: 10.5),
              if (e['rank'] != null)
                statusBadge(
                    'Rang ${e['rank']}'
                    '${(e['totalCandidates'] ?? '').toString().isNotEmpty ? ' / ${e['totalCandidates']}' : ''}',
                    HelmPalette.graphite700,
                    fontSize: 10.5),
              if (releve)
                statusBadge('Relevé distribué', HelmPalette.emeraldDeep,
                    fontSize: 10.5),
            ],
          ),
          if (releve &&
              (e['candidateId'] ?? '').toString().isNotEmpty &&
              (e['examId'] ?? '').toString().isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            GradientButton(
              label: 'Partager le relevé de notes (PDF)',
              icon: Icons.picture_as_pdf_outlined,
              onPressed: () => _shareReleve(e),
              height: 42,
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _shareReleve(Map<String, dynamic> e) async {
    final List<Map<String, dynamic>> children = ref.read(childrenProvider);
    if (children.isEmpty || !mounted) return;
    final int idx = clampIdx(
        ref.read(selectedChildIndexProvider) ?? 0, children.length - 1);
    final String studentId = (children[idx]['id'] ?? '').toString();
    await ExportService.downloadAndShare(
      context,
      null,
      client: ref.read(apiClientProvider),
      method: 'GET',
      path: '/parent/national-exams/$studentId/releve/${(e['candidateId'] ?? '').toString()}/pdf',
      query: <String, dynamic>{'examId': (e['examId'] ?? '').toString()},
      fallbackFileName:
          'releve-${(e['examCode'] ?? 'examen').toString().toLowerCase()}.pdf',
      shareText:
          'Relevé de notes — ${(e['examName'] ?? 'Examen national').toString()}',
    );
  }
}

num _num(dynamic v, {num fallback = 0}) {
  if (v is num) return v;
  if (v is String) return num.tryParse(v) ?? fallback;
  return fallback;
}

num? _numOrNull(dynamic v) {
  if (v is num) return v;
  if (v is String) return num.tryParse(v);
  return null;
}
