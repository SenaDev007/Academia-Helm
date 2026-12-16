import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'parent_repository.dart';
import 'parent_state.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module 6 « Présences » — PARITÉ WEB COMPLÈTE (/app/parent/attendance) :
//   GET /parent/attendance/:studentId?academicYearId=  (TOUTE l'année)
// Collapses hiérarchisés auto-générés depuis les données réelles :
//   ▼ Trimestre 1 → ▼ Mois → lignes (date · statut · détail)
// Aucun sélecteur de mois — tout est dépliable/repliable (comme le web).
// Stats globales calculées via attendanceDisplay (demi-journées incluses).
//
// ⭐ FIX 2026-12-14 — « erreur du serveur » : le module appelait
//   ?month=YYYY-MM et le cast SQL du backend renvoyait 500. Le module passe
//   désormais par le mode année complète (parité web) ; le mode mois
//   normalisé côté serveur reste disponible.
// ═══════════════════════════════════════════════════════════════════════════

class ParentAttendanceScreen extends ConsumerStatefulWidget {
  const ParentAttendanceScreen({super.key});

  @override
  ConsumerState<ParentAttendanceScreen> createState() =>
      _ParentAttendanceScreenState();
}

class _AttendanceMonthGroup {
  final String monthKey; // « 2026-09 »
  final String monthLabel; // « Septembre 2026 »
  final List<Map<String, dynamic>> records;

  const _AttendanceMonthGroup(this.monthKey, this.monthLabel, this.records);
}

class _AttendanceTrimesterGroup {
  final int trimesterNumber;
  final List<_AttendanceMonthGroup> months;

  const _AttendanceTrimesterGroup(this.trimesterNumber, this.months);
}

class _ParentAttendanceScreenState
    extends ConsumerState<ParentAttendanceScreen> {
  bool _loading = true;
  String _error = '';
  List<Map<String, dynamic>> _records = const <Map<String, dynamic>>[];

  // ⭐ 2026-12-14 — piste (écoles bilingues) : 'all' | 'FR' | 'EN'.
  String _trackFilter = 'all';
  bool _bilingual = false;

  // Collapsibles — trimestres (int) et mois (monthKey) ouverts.
  final Set<int> _openTrimesters = <int>{};
  final Set<String> _openMonths = <String>{};
  bool _autoExpanded = false;

  @override
  void initState() {
    super.initState();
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
    // ⭐ 2026-12-14 — mode bilingue (payload /parent/children).
    _bilingual = children[idx]['bilingualEnabled'] == true;
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final List<Map<String, dynamic>> records = await ParentRepository(
        ref.read(apiClientProvider).dio,
      ).attendance(
        studentId,
        // ⭐ 2026-12-16 — FIX « erreur du serveur » (retour direction) : le
        //    web (attendance/page.tsx:180) appelle /parent/attendance/:id
        //    SANS AUCUN paramètre — le mobile envoyait ?academicYearId=,
        //    variante que le backend déployé n'assume pas (cast SQL → 500
        //    « Erreur du serveur. Veuillez réessayer… »). PARITÉ EXACTE :
        //    même appel que le web — le backend renvoie alors exactement
        //    les mêmes relevés que sur le web (groupage trimestres/mois
        //    fait côté client dans les deux UIs).
      );
      if (!mounted) return;
      setState(() {
        _records = records;
        _autoExpanded = false;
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

  // ─── Groupage trimestres → mois (miroir trimesterGroups du web) ───────────

  /// T1 : sept–déc · T2 : janv–mars · T3 : avril–juin (juil–août → T1),
  /// exactement comme getTrimesterNumber du web.
  int _trimesterOf(DateTime d) {
    final int m = d.month;
    if (m >= 9) return 1; // Sep–Dec → T1
    if (m <= 3) return 2; // Jan–Mar → T2
    if (m >= 4 && m <= 6) return 3; // Apr–Jun → T3
    return 1; // Jul–Aug → T1 (préparation année suivante)
  }

  static const List<String> _kMonths = <String>[
    'Janvier', 'Février', 'Mars', 'Avril', 'Mai', 'Juin',
    'Juillet', 'Août', 'Septembre', 'Octobre', 'Novembre', 'Décembre',
  ];

  List<_AttendanceTrimesterGroup> get _groups {
    final Map<int, Map<String, List<Map<String, dynamic>>>> trimesterMap =
        <int, Map<String, List<Map<String, dynamic>>>>{};
    // ⭐ 2026-12-14 — écoles bilingues : filtre PAR PISTE via l'enseignant
    //    enregistreur (assignedLanguages : EN seul → EN, sinon FR).
    final List<Map<String, dynamic>> records =
        _bilingual && _trackFilter != 'all'
            ? _records.where((Map<String, dynamic> r) {
                final dynamic langs = r['recorderLanguages'];
                final List<String> list = langs is List
                    ? langs.whereType<String>().toList()
                    : const <String>[];
                final String track = list.contains('EN') && !list.contains('FR')
                    ? 'EN'
                    : 'FR';
                return track == _trackFilter;
              }).toList()
            : _records;
    for (final Map<String, dynamic> r in records) {
      final DateTime? d = DateTime.tryParse((r['date'] ?? '').toString());
      if (d == null) continue;
      final int trim = _trimesterOf(d);
      final String monthKey =
          '${d.year}-${d.month.toString().padLeft(2, '0')}';
      trimesterMap
          .putIfAbsent(trim, () => <String, List<Map<String, dynamic>>>{})
          .putIfAbsent(monthKey, () => <Map<String, dynamic>>[])
          .add(r);
    }
    final List<_AttendanceTrimesterGroup> out = <_AttendanceTrimesterGroup>[];
    final List<int> trims = trimesterMap.keys.toList()..sort();
    for (final int trim in trims) {
      final Map<String, List<Map<String, dynamic>>> monthMap =
          trimesterMap[trim]!;
      final List<_AttendanceMonthGroup> months =
          <_AttendanceMonthGroup>[];
      final List<String> keys = monthMap.keys.toList()..sort();
      for (final String key in keys) {
        final List<Map<String, dynamic>> recs = monthMap[key]!..sort(
            (Map<String, dynamic> a, Map<String, dynamic> b) =>
                (DateTime.tryParse((b['date'] ?? '').toString()) ??
                        DateTime(2000))
                    .compareTo(DateTime.tryParse((a['date'] ?? '').toString()) ??
                        DateTime(2000)));
        final List<String> p = key.split('-');
        final int mi = (int.tryParse(p[1]) ?? 1) - 1;
        months.add(_AttendanceMonthGroup(
          key,
          '${_kMonths[clampIdx(mi, 11)]} ${p[0]}',
          recs,
        ));
      }
      out.add(_AttendanceTrimesterGroup(trim, months));
    }
    return out;
  }

  // Comptes globaux (tous les relevés — identique au web).
  int _present = 0;
  int _absent = 0;
  int _late = 0;

  void _computeStats() {
    _present = 0;
    _absent = 0;
    _late = 0;
    for (final Map<String, dynamic> r in _records) {
      final String label = attendanceDisplay(r).label;
      if (label == 'Présent') {
        _present++;
      } else if (label == 'Absent') {
        _absent++;
      } else if (label == 'Demi-journée' || label == 'En retard') {
        _late++;
      }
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

    final List<_AttendanceTrimesterGroup> groups = _groups;
    _computeStats();

    // Auto-expand : 1er trimestre + son 1er mois (une seule fois).
    if (!_autoExpanded && groups.isNotEmpty) {
      _autoExpanded = true;
      _openTrimesters.clear();
      _openMonths.clear();
      _openTrimesters.add(groups.first.trimesterNumber);
      if (groups.first.months.isNotEmpty) {
        _openMonths.add(groups.first.months.first.monthKey);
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
                    color: HelmPalette.amber.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(HelmRadius.field),
                  ),
                  child: const Icon(Icons.event_available,
                      size: 20, color: HelmPalette.amber),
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

            // ⭐ 2026-12-14 — Filtre par piste (écoles bilingues) : les
            //    journées sont rattachées à l'enseignant enregistreur.
            if (_bilingual)
              FadeSlideIn(
                delay: const Duration(milliseconds: 60),
                child: SizedBox(
                  height: 34,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: <Widget>[
                      for (final (String, String) p in <(String, String)>[
                        ('all', 'Toutes pistes'),
                        ('FR', 'Piste francophone'),
                        ('EN', 'Piste anglophone'),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: InkWell(
                            borderRadius:
                                BorderRadius.circular(HelmRadius.chip),
                            onTap: () => setState(() => _trackFilter = p.$1),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: _trackFilter == p.$1
                                    ? HelmPalette.navySite
                                    : Colors.white,
                                borderRadius:
                                    BorderRadius.circular(HelmRadius.chip),
                                border: Border.all(
                                  color: _trackFilter == p.$1
                                      ? HelmPalette.navySite
                                      : HelmPalette.borderLight,
                                ),
                              ),
                              child: Text(
                                p.$2,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: _trackFilter == p.$1
                                      ? Colors.white
                                      : HelmPalette.graphite700,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            if (_bilingual) const SizedBox(height: 14),

            // ── Stats globales (tous les relevés de l'année — parité web) ──
            FadeSlideIn(
              delay: const Duration(milliseconds: 80),
              child: LayoutBuilder(
                builder: (BuildContext context, BoxConstraints c) {
                  final int cols = c.maxWidth >= 600 ? 4 : 2;
                  final double w = (c.maxWidth - (cols - 1) * 10) / cols;
                  return Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: <Widget>[
                      _kpi(w, 'Jours enregistrés', '${_records.length}',
                          HelmPalette.navy900, Icons.calendar_month),
                      _kpi(w, 'Présents', '$_present',
                          HelmPalette.emeraldDeep, Icons.check_circle_outline),
                      _kpi(w, 'Absents', '$_absent',
                          HelmPalette.crimson600, Icons.event_busy),
                      _kpi(w, 'Demi-journées / Retards', '$_late',
                          HelmPalette.amber, Icons.schedule),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 16),
            _body(groups),
          ],
        ],
      ),
    );
  }

  Widget _body(List<_AttendanceTrimesterGroup> groups) {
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
    if (groups.isEmpty) {
      return const ParentEmptyState(
        icon: Icons.event_available,
        title: "Aucune donnée d'assiduité enregistrée pour le moment.",
        message:
            "Les présences saisies par la surveillance apparaîtront ici, "
            "groupées par trimestre et par mois.",
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (int i = 0; i < groups.length; i++)
          FadeSlideIn(
            delay: Duration(milliseconds: clampIdx(i * 40, 240)),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _trimesterCard(groups[i]),
            ),
          ),
      ],
    );
  }

  // ─── Carte trimestre (dépliable) ────────────────────────────────────────────

  Widget _trimesterCard(_AttendanceTrimesterGroup trim) {
    final bool open = _openTrimesters.contains(trim.trimesterNumber);
    final int recordCount = trim.months
        .fold<int>(0, (int s, _AttendanceMonthGroup m) => s + m.records.length);

    return HelmCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: <Widget>[
          InkWell(
            borderRadius: BorderRadius.circular(HelmRadius.card),
            onTap: () => setState(() {
              if (open) {
                _openTrimesters.remove(trim.trimesterNumber);
              } else {
                _openTrimesters.add(trim.trimesterNumber);
              }
            }),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: <Widget>[
                  AnimatedRotation(
                    turns: open ? 0.25 : 0,
                    duration: const Duration(milliseconds: 160),
                    child: const Icon(Icons.chevron_right,
                        size: 20, color: HelmPalette.graphite500),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: HelmPalette.blue500.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(HelmRadius.chip),
                    ),
                    child: Text(
                      'T${trim.trimesterNumber}',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navySite,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Trimestre ${trim.trimesterNumber}',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.navy900,
                          ),
                        ),
                        Text(
                          '${trim.months.length} mois · $recordCount enregistrement(s)',
                          style: TextStyle(
                            fontSize: 11,
                            color:
                                HelmPalette.graphite500.withValues(alpha: 0.95),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (open) ...<Widget>[
            const Divider(height: 1),
            for (int j = 0; j < trim.months.length; j++)
              _monthSection(trim.months[j]),
          ],
        ],
      ),
    );
  }

  // ─── Section mois (dépliable) ──────────────────────────────────────────────

  Widget _monthSection(_AttendanceMonthGroup month) {
    final bool open = _openMonths.contains(month.monthKey);
    int mp = 0;
    int ma = 0;
    int ml = 0;
    for (final Map<String, dynamic> r in month.records) {
      final String label = attendanceDisplay(r).label;
      if (label == 'Présent') {
        mp++;
      } else if (label == 'Absent') {
        ma++;
      } else if (label == 'Demi-journée' || label == 'En retard') {
        ml++;
      }
    }

    return Column(
      children: <Widget>[
        InkWell(
          onTap: () => setState(() {
            if (open) {
              _openMonths.remove(month.monthKey);
            } else {
              _openMonths.add(month.monthKey);
            }
          }),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: <Widget>[
                AnimatedRotation(
                  turns: open ? 0.25 : 0,
                  duration: const Duration(milliseconds: 160),
                  child: Icon(Icons.chevron_right,
                      size: 17, color: HelmPalette.graphite500.withValues(alpha: 0.8)),
                ),
                const SizedBox(width: 6),
                Icon(Icons.calendar_today_outlined,
                    size: 14, color: HelmPalette.graphite500.withValues(alpha: 0.7)),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        month.monthLabel,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite700,
                        ),
                      ),
                      Text(
                        '${month.records.length} jour(s) · $mp présent(s) · '
                        '$ma absent(s) · $ml demi-journée(s)',
                        style: TextStyle(
                          fontSize: 10.5,
                          color:
                              HelmPalette.graphite500.withValues(alpha: 0.9),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (open) ...<Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
            child: Column(
              children: <Widget>[
                for (int k = 0; k < month.records.length; k++)
                  _recordRow(month.records[k]),
              ],
            ),
          ),
        ],
      ],
    );
  }

  // ─── Ligne relevé (icône + date + statut + détail) ─────────────────────────

  Widget _recordRow(Map<String, dynamic> r) {
    final ({String label, Color color, String detail}) disp =
        attendanceDisplay(r);
    final DateTime? d = DateTime.tryParse((r['date'] ?? '').toString());
    final String dateLabel = d == null
        ? '—'
        : fmtDateLong((r['date'] ?? '').toString());
    final IconData icon = switch (disp.label) {
      'Présent' => Icons.check_circle_outline,
      'Absent' => Icons.cancel_outlined,
      _ => Icons.schedule,
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: HelmPalette.cloud.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(HelmRadius.chip),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: disp.color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(HelmRadius.chip),
            ),
            child: Icon(icon, size: 15, color: disp.color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  dateLabel,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite900,
                  ),
                ),
                if (disp.detail.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      disp.detail,
                      style: TextStyle(
                        fontSize: 10.5,
                        color:
                            HelmPalette.graphite500.withValues(alpha: 0.95),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          statusBadge(disp.label, disp.color, fontSize: 10),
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
                    fontSize: 10,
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
}
