import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'parent_repository.dart';
import 'parent_state.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module 6 « Présences » — miroir du web /app/parent/attendance :
//   GET /parent/attendance/:studentId[?month=YYYY-MM]
// KPIs du mois (absences / retards / présences) + liste chronologique avec
// badges de statut. Navigation mensuelle réelle (paramètre month du backend).
// ═══════════════════════════════════════════════════════════════════════════

class ParentAttendanceScreen extends ConsumerStatefulWidget {
  const ParentAttendanceScreen({super.key});

  @override
  ConsumerState<ParentAttendanceScreen> createState() =>
      _ParentAttendanceScreenState();
}

class _ParentAttendanceScreenState extends ConsumerState<ParentAttendanceScreen> {
  bool _loading = true;
  String _error = '';
  List<Map<String, dynamic>> _records = const <Map<String, dynamic>>[];
  late DateTime _month;

  @override
  void initState() {
    super.initState();
    _month = DateTime.now();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final List<Map<String, dynamic>> children = ref.read(childrenProvider);
    final int idx =
        clampIdx(ref.read(selectedChildIndexProvider) ?? 0, children.length - 1);
    if (children.isEmpty) {
      if (!mounted) return;
      setState(() => _loading = false);
      return;
    }
    final String studentId = (children[idx]['id'] ?? '').toString();
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final String monthParam =
          '${_month.year.toString().padLeft(4, '0')}-${_month.month.toString().padLeft(2, '0')}';
      final List<Map<String, dynamic>> records = await ParentRepository(
        ref.read(apiClientProvider).dio,
      ).attendance(studentId, month: monthParam);
      if (!mounted) return;
      setState(() {
        _records = records;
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
        _error = "Impossible de charger l'assiduité de cet enfant.";
        _loading = false;
      });
    }
  }

  void _shiftMonth(int delta) {
    setState(() {
      _month = DateTime(_month.year, _month.month + delta, 1);
    });
    _load();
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

    int present = 0;
    int absent = 0;
    int late = 0;
    // ⭐ déc. 2026 (parité web EXACTE — stats reduce de la page parent) :
    //    le décompte passe par getAttendanceDisplay — demi-journées
    //    (ABSENT_HALF / notes matin-après-midi) comptées dans « retards »,
    //    jamais perdues (avant : case manquant → KPIs faux).
    for (final Map<String, dynamic> r in _records) {
      final String label = attendanceDisplay(r).label;
      if (label == 'Présent') {
        present++;
      } else if (label == 'Absent') {
        absent++;
      } else if (label == 'Demi-journée' || label == 'En retard') {
        late++;
      }
    }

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
                  child: const Icon(Icons.event_available,
                      size: 20, color: HelmPalette.emeraldDeep),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Présences',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      Text(
                        '${(child['firstName'] ?? '').toString()} ${(child['lastName'] ?? '').toString()}',
                        style: TextStyle(
                          fontSize: 12,
                          color: HelmPalette.graphite500.withValues(alpha: 0.95),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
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

            // ── Navigation mois ──
            FadeSlideIn(
              delay: const Duration(milliseconds: 80),
              child: HelmCard(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: <Widget>[
                    IconButton(
                      onPressed: () => _shiftMonth(-1),
                      icon: const Icon(Icons.chevron_left, size: 20),
                      color: HelmPalette.graphite700,
                      tooltip: 'Mois précédent',
                    ),
                    Expanded(
                      child: Text(
                        '${_monthLabel(_month.month)} ${_month.year}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => _shiftMonth(1),
                      icon: const Icon(Icons.chevron_right, size: 20),
                      color: HelmPalette.graphite700,
                      tooltip: 'Mois suivant',
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            _body(present, absent, late),
          ],
        ],
      ),
    );
  }

  Widget _body(int present, int absent, int late) {
    if (_loading) {
      return HelmCard(
        child: Column(
          children: <Widget>[
            const ShimmerBox(width: double.infinity, height: 56, radius: HelmRadius.field),
            const SizedBox(height: 12),
            for (int i = 0; i < 4; i++) ...<Widget>[
              const ShimmerBox(width: double.infinity, height: 40, radius: HelmRadius.field),
              const SizedBox(height: 8),
            ],
          ],
        ),
      );
    }
    if (_error.isNotEmpty) {
      return ErrorPanel(message: _error, onRetry: _load);
    }

    return FadeSlideIn(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // ── KPIs ──
          LayoutBuilder(
            builder: (BuildContext context, BoxConstraints c) {
              final int cols = c.maxWidth >= 600 ? 4 : 2;
              final double w = (c.maxWidth - (cols - 1) * 10) / cols;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: <Widget>[
                  _kpi(w, 'Présences', '$present', HelmPalette.emeraldDeep,
                      Icons.check_circle_outline),
                  _kpi(w, 'Absences', '$absent', HelmPalette.crimson600,
                      Icons.event_busy),
                  _kpi(w, 'Retards', '$late', HelmPalette.amber,
                      Icons.schedule),
                  _kpi(w, 'Relevés', '${_records.length}', HelmPalette.navySite,
                      Icons.calendar_month),
                ],
              );
            },
          ),
          const SizedBox(height: 16),

          // ── Liste chronologique ──
          Text(
            'Historique du mois',
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
              color: HelmPalette.graphite700,
            ),
          ),
          const SizedBox(height: 10),
          if (_records.isEmpty)
            const ParentEmptyState(
              icon: Icons.event_available,
              title: 'Aucun relevé ce mois-ci',
              message:
                  "Les présences saisies par la surveillance apparaîtront ici.",
            )
          else
            HelmCard(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                children: <Widget>[
                  for (int i = 0; i < _records.length; i++) ...<Widget>[
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 9),
                      child: Builder(builder: (BuildContext ctx) {
                        // ⭐ déc. 2026 (parité web) — libellé/couleur/détail
                        //    calculés comme le web (demi-journées incluses).
                        final ({String label, Color color, String detail})
                            disp = attendanceDisplay(_records[i]);
                        return Row(
                          children: <Widget>[
                            Container(
                              width: 36,
                              height: 36,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: disp.color.withValues(alpha: 0.10),
                                borderRadius:
                                    BorderRadius.circular(HelmRadius.chip),
                              ),
                              child: Text(
                                _dayNum(_records[i]['date']?.toString()),
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: disp.color,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    fmtDateShort(
                                        _records[i]['date']?.toString()),
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: HelmPalette.navy900,
                                    ),
                                  ),
                                  if (disp.detail.isNotEmpty)
                                    Text(
                                      disp.detail,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: HelmPalette.graphite500
                                            .withValues(alpha: 0.95),
                                      ),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            statusBadge(
                              disp.label,
                              disp.color,
                              fontSize: 10.5,
                            ),
                          ],
                        );
                      }),
                    ),
                    if (i < _records.length - 1)
                      const Divider(height: 1, indent: 12, endIndent: 12),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _kpi(double w, String label, String value, Color color, IconData icon) {
    return Container(
      width: w,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(HelmRadius.card),
        border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.10)),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: color,
                  ),
                ),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: HelmPalette.graphite500.withValues(alpha: 0.95),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _dayNum(String? iso) {
    final DateTime? d = DateTime.tryParse(iso ?? '');
    if (d == null) return '—';
    return '${d.day}';
  }

  String _monthLabel(int m) {
    const List<String> months = <String>[
      'janvier', 'février', 'mars', 'avril', 'mai', 'juin',
      'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre',
    ];
    return months[clampIdx(m - 1, 11)];
  }
}
