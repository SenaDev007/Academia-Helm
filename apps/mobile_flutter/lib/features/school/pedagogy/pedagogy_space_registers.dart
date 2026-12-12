import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_palette.dart';
import 'pedagogy_models2.dart';
import 'pedagogy_pdf_exports.dart';
import 'pedagogy_repository.dart';
import 'pedagogy_repository2.dart';
import 'pedagogy_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Registre d'Appel (AttendanceRegisterTab.tsx + MonthlyEvaluationTab.tsx web)
//   Sous-onglets : Registre d'appel · Évaluation mensuelle ·
//                  Tableau de relevés annuel · Paramètres
//   • POST /pedagogy-space/attendance-registers (get-or-create) + PUT
//   • POST /pedagogy-space/monthly-evaluations, monthly-summaries
//     (refresh auto, observations onBlur)
//   • POST /pedagogy-space/submit-unified · notify-director · export PDF
//   • GET /institutional-exams/evaluations + grades + PATCH submit
//   Grille d'absences (S1..S5 × L-V : · présent, − matin, │ après-midi,
//   + journée, — hors mois, 🎉 férié), récapitulatif, arrêté, signatures.
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyRegistersView extends ConsumerStatefulWidget {
  const PedagogyRegistersView({
    super.key,
    required this.api,
    required this.profile,
    required this.reload,
  });

  final PedagogyApi2 api;
  final PedaProfileFull? profile;
  final VoidCallback reload;

  @override
  ConsumerState<PedagogyRegistersView> createState() =>
      _PedagogyRegistersViewState();
}

class _PedagogyRegistersViewState extends ConsumerState<PedagogyRegistersView> {
  bool _loading = true;
  bool _busy = false;
  String _subTab = 'registre';
  List<PedaMyClass> _classes = const <PedaMyClass>[];
  String? _classId;
  int _month = DateTime.now().month;
  int _year = DateTime.now().year;
  Map<String, dynamic>? _register;
  List<PedaAttendanceRow> _students = const <PedaAttendanceRow>[];
  List<int> _holidays = const <int>[];
  Map<String, dynamic>? _summaries;
  List<Map<String, dynamic>> _evaluations = const <Map<String, dynamic>>[];
  final TextEditingController _obsCtrl = TextEditingController();

  static const List<String> _monthNames = <String>[
    'Janvier', 'Février', 'Mars', 'Avril', 'Mai', 'Juin',
    'Juillet', 'Août', 'Septembre', 'Octobre', 'Novembre', 'Décembre',
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _obsCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? yearId = pedaAcademicYearId(ref);
      // ⭐ Parité web : teacherId du PROFIL prioritaire (User.id ≠ Teacher.id —
      //    le match email du shell résout le vrai profil enseignant).
      final String? userId = widget.profile?.teacherId ?? pedaUserId(ref);
      if (yearId == null || userId == null) {
        setState(() => _loading = false);
        return;
      }
      final List<PedaMyClass> classes = await widget.api
          .getRaw('/pedagogy-space/my-classes',
              <String, dynamic>{'teacherId': userId, 'academicYearId': yearId})
          .then((dynamic d) => (d is List
              ? d.whereType<Map<String, dynamic>>().map(PedaMyClass.fromJson).toList()
              : const <PedaMyClass>[]));
      if (!mounted) return;
      setState(() {
        _classes = classes;
        _classId ??= classes.isNotEmpty ? classes.first.classId : null;
        _loading = false;
      });
      if (_classId != null) await _loadRegister();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadRegister() async {
    if (_classId == null) return;
    final String? yearId = pedaAcademicYearId(ref);
    if (yearId == null) return;
    setState(() => _busy = true);
    try {
      final Map<String, dynamic>? reg = await widget.api.getOrCreateRegister(
        <String, dynamic>{
          'academicYearId': yearId,
          'teacherId': widget.profile?.teacherId ?? pedaUserId(ref),
          'classId': _classId,
          'month': _month,
          'year': _year,
        },
      );
      // Élèves de la classe
      final Map<String, dynamic>? studentsRes =
          await widget.api.attendanceFor(_classId!, '');
      // Sommaries + refresh auto (parité web)
      await widget.api.refreshMonthlySummaries(<String, dynamic>{
        'academicYearId': yearId,
        'classId': _classId,
      });
      final Map<String, dynamic>? summaries =
          await widget.api.monthlySummaries(yearId, _classId!);
      final List<Map<String, dynamic>> evals =
          await widget.api.institutionalEvaluations(yearId, _classId!);
      if (!mounted) return;
      setState(() {
        _register = reg;
        _summaries = summaries;
        _evaluations = evals;
        _holidays = reg?['holidays'] is List
            ? (reg!['holidays'] as List).map((dynamic e) => int.tryParse('$e') ?? 0).where((int e) => e > 0).toList()
            : const <int>[];
        _obsCtrl.text = summaries?['observations']?.toString() ?? '';
        if (studentsRes != null) {
          final dynamic rows = studentsRes['students'] ??
              studentsRes['records'] ??
              studentsRes['data'];
          if (rows is List) {
            _students = rows
                .whereType<Map<String, dynamic>>()
                .map(PedaAttendanceRow.fromJson)
                .toList();
          }
        } else {
          _students = reg?['studentsData'] is List
              ? (reg!['studentsData'] as List)
                  .whereType<Map<String, dynamic>>()
                  .map(PedaAttendanceRow.fromJson)
                  .toList()
              : const <PedaAttendanceRow>[];
        }
        _busy = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        pedaToast(context, '$e', error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const PedaCenterLoader(message: 'Chargement du registre…');
    }
    if (_classes.isEmpty) {
      return const PedaEmptyState(
        message: 'Aucune classe assignée — le registre d\u2019appel nécessite '
            'une classe.',
        icon: Icons.class_outlined,
      );
    }
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: PedaSubTabBar(
            tabs: const <(String, String)>[
              ('registre', 'Registre d\u2019appel'),
              ('evaluation', 'Évaluation mensuelle'),
              ('releves', 'Tableau de relevés annuel'),
              ('settings', 'Paramètres'),
            ],
            active: _subTab,
            onSelect: (String id) => setState(() => _subTab = id),
          ),
        ),
        Expanded(child: _content()),
      ],
    );
  }

  Widget _content() {
    switch (_subTab) {
      case 'registre':
        return _registreView();
      case 'evaluation':
        return _evaluationView();
      case 'releves':
        return _relevesView();
      case 'settings':
        return _settingsView();
      default:
        return _registreView();
    }
  }

  // ── Barre de sélecteurs commune (Classe / Mois / Année + statut) ──
  Widget _selectorsBar() {
    final String status = _register?['status']?.toString() ?? 'DRAFT';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: PedaDropdown(
                label: 'Classe',
                value: _classId,
                items: _classes
                    .map((PedaMyClass c) => (c.classId ?? c.id,
                        '${c.className} (${c.studentsCount} élèves)') as (String, String))
                    .toList(),
                onChanged: (String? v) async {
                  setState(() => _classId = v);
                  await _loadRegister();
                },
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: PedaDropdown(
                label: 'Mois',
                value: '$_month',
                items: List<(String, String)>.generate(
                    12, (int i) => ('${i + 1}', _monthNames[i])),
                onChanged: (String? v) async {
                  setState(() => _month = int.tryParse(v ?? '') ?? _month);
                  await _loadRegister();
                },
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: PedaDropdown(
                label: 'Année',
                value: '$_year',
                items: List<(String, String)>.generate(
                    4, (int i) => ('${DateTime.now().year - 2 + i}', '${DateTime.now().year - 2 + i}')),
                onChanged: (String? v) async {
                  setState(() => _year = int.tryParse(v ?? '') ?? _year);
                  await _loadRegister();
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _statusBadge(status),
      ],
    );
  }

  Widget _statusBadge(String status) {
    const Map<String, (String, Color, Color)> m = <String, (String, Color, Color)>{
      'DRAFT': ('Brouillon', Color(0xFFF1F5F9), Color(0xFF64748B)),
      'SUBMITTED': ('Soumis', Color(0xFFDBEAFE), HelmPalette.navy800),
      'VALIDATED': ('Validé', Color(0xFFDCFCE7), Color(0xFF166534)),
      'REJECTED': ('Rejeté', Color(0xFFFFF1F2), Color(0xFF9F1239)),
    };
    final (String label, Color bg, Color fg) =
        m[status] ?? (status, const Color(0xFFF1F5F9), const Color(0xFF64748B));
    return PedaStatusBadge(label: label, bg: bg, fg: fg);
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Page 1 — Registre d'appel (grille d'absences)
  // ═════════════════════════════════════════════════════════════════════════
  Widget _registreView() {
    final bool locked =
        _register?['status']?.toString() == 'SUBMITTED' ||
            _register?['status']?.toString() == 'VALIDATED';
    final List<PedaMyClassStudent> students = _classStudents;
    return RefreshIndicator(
      onRefresh: _loadRegister,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          _selectorsBar(),
          const SizedBox(height: 10),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: <Widget>[
              PedaButton(
                label: 'Faire l\u2019appel',
                icon: Icons.touch_app_outlined,
                small: true,
                onPressed: () => _makeAttendance(context),
              ),
              PedaButton(
                label: 'Enregistrer',
                icon: Icons.save_outlined,
                small: true,
                busy: _busy,
                onPressed: locked ? null : () => _saveRegister(context),
              ),
              PedaButton(
                label: 'Soumettre au directeur',
                icon: Icons.send_outlined,
                small: true,
                bg: const Color(0xFF0E9F6E),
                busy: _busy,
                onPressed: locked
                    ? null
                    : () => _submitUnified(context),
              ),
              PedaButton(
                label: 'Notifier',
                icon: Icons.notifications_outlined,
                small: true,
                bg: const Color(0xFFF5A623),
                onPressed: () => _notify(context),
              ),
              PedaButton(
                label: 'Export PDF',
                icon: Icons.picture_as_pdf_outlined,
                small: true,
                bg: const Color(0xFFDC2626),
                onPressed: () => _pdf(context),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'REGISTRE D\u2019APPEL',
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1,
                      color: HelmPalette.graphite900),
                ),
                Text(
                  'Mois de ${_monthNames[_month - 1]} $_year',
                  style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.graphite700),
                ),
                Text(
                  'Nombre de demi-journées : ${_demiJournees} · Classe : '
                  '${_classes.where((PedaMyClass c) => (c.classId ?? c.id) == _classId).firstOrNull?.className ?? '—'} '
                  '— Effectif : ${students.length} élèves',
                  style: const TextStyle(
                      fontSize: 10.5, color: HelmPalette.graphite500),
                ),
                const SizedBox(height: 10),
                if (_students.isEmpty)
                  const PedaEmptyState(
                    message: 'Aucun élève dans ce registre.',
                    icon: Icons.people_outline_rounded,
                  )
                else
                  _absenceGrid(students),
                const SizedBox(height: 8),
                // ── Légende complète (parité web) ──
                Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  children: <Widget>[
                    _legend('·', 'présent', HelmPalette.graphite700),
                    _legend('−', 'absent matin', const Color(0xFFE11D48)),
                    _legend('│', 'absent après-midi', const Color(0xFF7C3AED)),
                    _legend('+', 'absent journée (2 dj)', const Color(0xFFDC2626)),
                    _legend('—', 'hors mois', const Color(0xFF94A3B8)),
                    _legend('🎉', 'férié', const Color(0xFFB45309)),
                  ],
                ),
                const SizedBox(height: 12),
                _registerRecap(students),
                const SizedBox(height: 10),
                // ── Arrêté du registre ──
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    'Arrêté ce registre d\u2019appel ce jour — '
                    '${DateTime.now().day}/${DateTime.now().month}/${DateTime.now().year} '
                    'à ${DateTime.now().toIso8601String().substring(11, 16)}. '
                    'Effectif du jour : ${students.where((PedaMyClassStudent s) => (s.gender ?? '') == 'F').length} filles, '
                    '${students.where((PedaMyClassStudent s) => (s.gender ?? '') != 'F').length} garçons.',
                    style: const TextStyle(
                        fontSize: 10.5,
                        fontStyle: FontStyle.italic,
                        height: 1.4,
                        color: HelmPalette.graphite700),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<PedaMyClassStudent> get _classStudents => _students
      .map((PedaAttendanceRow s) => PedaMyClassStudent(
          studentId: s.studentId, name: s.name, matricule: s.matricule, gender: s.gender))
      .toList();

  int get _demiJournees {
    final DateTime now = DateTime(_year, _month);
    final int daysInMonth = DateTime(_year, _month + 1, 0).day;
    int count = 0;
    for (int d = 1; d <= daysInMonth; d++) {
      final DateTime date = DateTime(now.year, now.month, d);
      if (date.weekday <= 5 && !_holidays.contains(d)) count += 2;
    }
    return count;
  }

  Widget _legend(String mark, String label, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 20,
          height: 18,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(mark, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: color)),
        ),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(fontSize: 9, fontWeight: FontWeight.w600, color: color)),
      ],
    );
  }

  /// Grille d'absences : S1→S5 × L-V (cellules datées).
  Widget _absenceGrid(List<PedaMyClassStudent> students) {
    final int daysInMonth = DateTime(_year, _month + 1, 0).day;
    // Dates réelles de chaque semaine (S1..S5)
    final List<List<int?>> weeks = <List<int?>>[];
    for (int w = 0; w < 5; w++) {
      weeks.add(<int?>[for (int d = 0; d < 5; d++) null]);
    }
    for (int d = 1; d <= daysInMonth; d++) {
      final DateTime date = DateTime(_year, _month, d);
      if (date.weekday > 5) continue;
      final int weekIdx = ((d - 1) ~/ 7).clamp(0, 4);
      final int dayIdx = date.weekday - 1;
      weeks[weekIdx][dayIdx] = d;
    }
    return SizedBox(
      height: students.length * 30 + 62,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 680),
          child: Column(
            children: <Widget>[
              // ── En-tête S1..S5 ──
              Container(
                color: const Color(0xFFF8FAFC),
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: <Widget>[
                    const SizedBox(
                      width: 110,
                      child: Text('Nom et prénom',
                          style: TextStyle(
                              fontSize: 8.5,
                              fontWeight: FontWeight.w900,
                              color: HelmPalette.graphite700)),
                    ),
                    for (int w = 0; w < 5; w++)
                      SizedBox(
                        width: 90,
                        child: Column(
                          children: <Widget>[
                            Text('S${w + 1}',
                                style: const TextStyle(
                                    fontSize: 7.5,
                                    fontWeight: FontWeight.w900,
                                    color: Color(0xFF3730A3))),
                            Text(
                              weeks[w].whereType<int>().isNotEmpty
                                  ? '${pedaDate('$_year-${_month.toString().padLeft(2, '0')}-${weeks[w].whereType<int>().first.toString().padLeft(2, '0')}')}'
                                  : '',
                              style: const TextStyle(fontSize: 6.5, color: HelmPalette.graphite500),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(
                      width: 60,
                      child: Text('Motif',
                          style: TextStyle(
                              fontSize: 7.5,
                              fontWeight: FontWeight.w900,
                              color: HelmPalette.graphite700)),
                    ),
                    const SizedBox(
                      width: 40,
                      child: Text('T.Abs',
                          style: TextStyle(
                              fontSize: 7.5,
                              fontWeight: FontWeight.w900,
                              color: HelmPalette.graphite700)),
                    ),
                  ],
                ),
              ),
              // ── Lignes élèves ──
              for (final PedaMyClassStudent s in students)
                Container(
                  height: 30,
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: HelmPalette.borderLight)),
                  ),
                  child: Row(
                    children: <Widget>[
                      SizedBox(
                        width: 110,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child: Text(
                            s.name ?? '—',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 8.5,
                                fontWeight: FontWeight.w700,
                                color: HelmPalette.graphite900),
                          ),
                        ),
                      ),
                      for (int w = 0; w < 5; w++)
                        SizedBox(
                          width: 90,
                          child: Row(
                            children: <Widget>[
                              for (int day = 0; day < 5; day++)
                                Expanded(child: _absenceCell(s, weeks[w][day])),
                            ],
                          ),
                        ),
                      SizedBox(
                        width: 60,
                        child: Text(
                          '—',
                          style: const TextStyle(fontSize: 7.5),
                        ),
                      ),
                      SizedBox(
                        width: 40,
                        child: Text(
                          '${_absenceCount(s)}',
                          style: const TextStyle(
                              fontSize: 8.5,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF9F1239)),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _absenceKey(PedaMyClassStudent s) => 'abs-${s.studentId}';

  final Map<String, Map<int, String>> _absenceMarks = <String, Map<int, String>>{};

  Widget _absenceCell(PedaMyClassStudent s, int? day) {
    if (day == null) return const Text('—', textAlign: TextAlign.center, style: TextStyle(fontSize: 7, color: Color(0xFFCBD5E1)));
    if (_holidays.contains(day)) {
      return const Text('🎉', textAlign: TextAlign.center, style: TextStyle(fontSize: 8));
    }
    final String mark =
        _absenceMarks[_absenceKey(s)]?[day] ?? '·';
    const Map<String, Color> colors = <String, Color>{
      '·': Color(0xFF334155),
      '−': Color(0xFFE11D48),
      '│': Color(0xFF7C3AED),
      '+': Color(0xFFDC2626),
    };
    return InkWell(
      onTap: () {
        setState(() {
          final Map<int, String> row =
              _absenceMarks.putIfAbsent(_absenceKey(s), () => <int, String>{});
          // Cycle : présent → − matin → │ après-midi → + journée → présent
          row[day] = switch (mark) {
            '·' => '−',
            '−' => '│',
            '│' => '+',
            _ => '·',
          };
        });
      },
      child: Center(
        child: Text(
          mark,
          style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w900,
              color: colors[mark] ?? const Color(0xFF334155)),
        ),
      ),
    );
  }

  int _absenceCount(PedaMyClassStudent s) {
    final Map<int, String> marks =
        _absenceMarks[_absenceKey(s)] ?? const <int, String>{};
    int total = 0;
    for (final String m in marks.values) {
      total += m == '−' || m == '│' ? 1 : m == '+' ? 2 : 0;
    }
    return total;
  }

  Widget _registerRecap(List<PedaMyClassStudent> students) {
    final int totalAbs = students.fold<int>(0, (int n, PedaMyClassStudent s) => n + _absenceCount(s));
    final int possible = _demiJournees * students.length;
    final int effective = possible - totalAbs;
    final double pctPresence = possible > 0 ? effective / possible * 100 : 0;
    final double pctAbsence = possible > 0 ? totalAbs / possible * 100 : 0;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: <Widget>[
          _recapRow('Demi-journées du mois', '$_demiJournees'),
          _recapRow('Présence possible', '$possible'),
          _recapRow('Total absences', '$totalAbs'),
          _recapRow('Total présences effectives', '$effective'),
          _recapRow('% présences', '${pctPresence.toStringAsFixed(1)}%'),
          _recapRow('% absences', '${pctAbsence.toStringAsFixed(1)}%'),
        ],
      ),
    );
  }

  Widget _recapRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: <Widget>[
          Expanded(child: Text(label, style: const TextStyle(fontSize: 10.5, color: HelmPalette.graphite700))),
          Text(value,
              style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  color: HelmPalette.graphite900)),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Évaluation mensuelle (read-only, identique au GradingSheet web)
  // ═════════════════════════════════════════════════════════════════════════
  Widget _evaluationView() {
    final List<Map<String, dynamic>> monthEvals = _evaluations.where((Map<String, dynamic> e) {
      final dynamic d = e['examDate'] ?? e['date'] ?? e['createdAt'];
      return d is String && d.length >= 7 && d.substring(5, 7) == _month.toString().padLeft(2, '0');
    }).toList();
    return RefreshIndicator(
      onRefresh: _loadRegister,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          _selectorsBar(),
          const SizedBox(height: 10),
          if (monthEvals.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Column(
                children: <Widget>[
                  Text(
                    'Aucune évaluation pour ${_monthNames[_month - 1]} $_year',
                    style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite700),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Procédure :\n'
                    '1. Module Examen → créer l\u2019évaluation mensuelle\n'
                    '2. Saisie des notes par les enseignants\n'
                    '3. Validation de la saisie\n'
                    '4. L\u2019évaluation apparaît ici pour soumission au directeur.',
                    style: TextStyle(
                        fontSize: 11, height: 1.5, color: HelmPalette.graphite500),
                  ),
                ],
              ),
            )
          else
            ...monthEvals.map(_evaluationCard),
        ],
      ),
    );
  }

  Widget _evaluationCard(Map<String, dynamic> eval) {
    final String status = eval['status']?.toString() ?? '';
    final String title = eval['title']?.toString() ??
        'ÉVALUATION MENSUELLE — ${eval['type'] ?? ''}';
    final Color badgeBg = status == 'VALIDATED' || status == 'LOCKED'
        ? const Color(0xFFDCFCE7)
        : status == 'SUBMITTED'
            ? const Color(0xFFEDE9FE)
            : const Color(0xFFDBEAFE);
    final Color badgeFg = status == 'VALIDATED' || status == 'LOCKED'
        ? const Color(0xFF166534)
        : status == 'SUBMITTED'
            ? const Color(0xFF5B21B6)
            : HelmPalette.navy800;
    final String badgeText = status == 'VALIDATED' || status == 'LOCKED'
        ? 'Validée par l\u2019administration — Notes verrouillées'
        : status == 'SUBMITTED'
            ? 'Soumise au directeur — En attente de validation'
            : 'Validée par l\u2019enseignant — Prête à signer';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  title,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.graphite900),
                ),
              ),
              PedaStatusBadge(label: badgeText, bg: badgeBg, fg: badgeFg),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Classe : ${_classes.where((PedaMyClass c) => (c.classId ?? c.id) == _classId).firstOrNull?.className ?? '—'}'
            ' — Évaluation du ${pedaDate(eval['examDate']?.toString() ?? eval['date']?.toString())}',
            style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 6),
          const Text(
            'NB : Pour chaque épreuve, l\u2019élève évalué(e) n\u2019aura de bonus '
            'de perfectionnement.',
            style: TextStyle(
                fontSize: 9.5, fontStyle: FontStyle.italic, color: HelmPalette.graphite700),
          ),
          const SizedBox(height: 8),
          // ── Notes des élèves (grades) ──
          _evaluationGrades(eval),
          const SizedBox(height: 10),
          // ⭐ 2026-12-11 (parité 100 % web MonthlyEvaluationTab) — bouton
          //    « Export PDF » : génération NATIVE du PDF (en-tête officiel,
          //    tableau des notes, récapitulatif G/F/Total, signatures) — le
          //    web le génère côté client (jsPDF) et AUCUNE route backend
          //    n'existe → le mobile le rend lui-même (indépendance totale).
          Center(
            child: PedaButton(
              label: 'Export PDF',
              icon: Icons.picture_as_pdf_outlined,
              small: true,
              bg: const Color(0xFFBE123C),
              onPressed: () => _exportEvaluationPdf(context, eval),
            ),
          ),
          const SizedBox(height: 6),
          Center(
            child: PedaButton(
              label: status == 'OPEN_FOR_GRADING'
                  ? 'Soumettre au directeur'
                  : 'Soumise',
              icon: Icons.send_outlined,
              small: true,
              bg: status == 'OPEN_FOR_GRADING'
                  ? const Color(0xFF0E9F6E)
                  : const Color(0xFF64748B),
              busy: _busy,
              onPressed: status == 'OPEN_FOR_GRADING'
                  ? () => _submitEvaluation(context, eval)
                  : null,
            ),
          ),
        ],
      ),
    );
  }

  /// ⭐ 2026-12-11 (parité 100 % web MonthlyEvaluationTab.handleExportPDF) —
  /// export PDF natif de l'évaluation mensuelle : notes brutes rechargées
  /// depuis /institutional-exams/grades/evaluation/:id, totaux / rangs /
  /// seuils calculés comme le web, PDF A4 paysage à en-tête officiel partagé
  /// via la feuille système. 100 % indépendant (aucun domaine web).
  Future<void> _exportEvaluationPdf(
      BuildContext context, Map<String, dynamic> eval) async {
    final String evalId = eval['id']?.toString() ?? '';
    if (evalId.isEmpty) return;
    final PedaMyClass? cls = _classes
        .where((PedaMyClass c) => (c.classId ?? c.id) == _classId)
        .firstOrNull;
    final String className = cls?.className ?? '—';
    final String levelName =
        '${cls?.schoolLevelName ?? ''}'.toUpperCase();
    final bool isMaternelle = levelName.contains('MATERN');
    final bool isSecondaire = !isMaternelle &&
        (levelName.contains('SECONDAIRE') ||
            levelName.contains('COLLÈGE') ||
            levelName.contains('COLLEGE') ||
            levelName.contains('LYCÉE') ||
            levelName.contains('LYCEE'));
    final String subjectName =
        (eval['subjectName'] ??
                (eval['subject'] is Map<String, dynamic>
                    ? (eval['subject'] as Map<String, dynamic>)['name']
                    : null) ??
                eval['type'] ??
                'Évaluation')
            .toString();
    final String typeName = (eval['type'] ??
            eval['evaluationTypeName'] ??
            'Évaluation mensuelle')
        .toString();
    final String monthLabel =
        '${_monthNames[_month - 1]} $_year';
    await ExportService.runWithLoader(
      context,
      'Génération du PDF de l\u2019évaluation…',
      'PDF de l\u2019évaluation enregistré dans Téléchargements.',
      () async {
        final Map<String, dynamic>? grades =
            await widget.api.evaluationGrades(evalId);
        final List<Map<String, dynamic>> raw = <Map<String, dynamic>>[
          if (grades?['grades'] is List)
            ...(grades!['grades'] as List)
                .whereType<Map<String, dynamic>>()
          else if (grades?['results'] is List)
            ...(grades!['results'] as List)
                .whereType<Map<String, dynamic>>(),
        ];
        if (raw.isEmpty) return false;
        final ({List<PedEvalRow> rows, PedEvalRecap recap}) built =
            PedagogyPdfExports.buildRows(
          isMaternelle: isMaternelle,
          subjectNames: <String>[subjectName],
          grades: raw,
        );
        final String safeClass = className.replaceAll(RegExp(r'\s+'), '_');
        return PedagogyPdfExports.shareMonthlyEvaluation(
          fileName:
              'Evaluation_Mensuelle_${safeClass}_${monthLabel.replaceAll(RegExp(r'\s+'), '_')}.pdf',
          className: className,
          periodName: monthLabel,
          dateRange:
              'Le ${pedaDate(eval['examDate']?.toString() ?? eval['date']?.toString() ?? '')}',
          evaluationTypeName: typeName,
          isMaternelle: isMaternelle,
          isSecondaire: isSecondaire,
          subjectNames: <String>[subjectName],
          rows: built.rows,
          recap: built.recap,
        );
      },
    );
  }

  /// Notes de l'évaluation (GET /institutional-exams/grades/evaluation/:id).
  Widget _evaluationGrades(Map<String, dynamic> eval) {
    final String evalId = eval['id']?.toString() ?? '';
    if (evalId.isEmpty) return const SizedBox.shrink();
    return FutureBuilder<Map<String, dynamic>?>(
      future: widget.api.evaluationGrades(evalId),
      builder: (BuildContext ctx, AsyncSnapshot<Map<String, dynamic>?> snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const PedaCenterLoader(message: 'Chargement des notes…');
        }
        final Map<String, dynamic>? grades = snap.data;
        final List<Map<String, dynamic>> rows = grades?['grades'] is List
            ? (grades!['grades'] as List).whereType<Map<String, dynamic>>().toList()
            : grades?['results'] is List
                ? (grades!['results'] as List).whereType<Map<String, dynamic>>().toList()
                : const <Map<String, dynamic>>[];
        if (rows.isEmpty) {
          return const Text('Aucune note saisie.',
              style: TextStyle(
                  fontSize: 10.5,
                  fontStyle: FontStyle.italic,
                  color: HelmPalette.graphite500));
        }
        return PedaTable(
          headers: const <String>['N°', 'Nom et prénom', 'Sexe', 'Total gén.', 'Rang', 'Seuil'],
          widths: const <int>[1, 4, 1, 2, 1, 2],
          minTableWidth: 440,
          rows: <List<Widget>>[
            for (int i = 0; i < rows.length; i++)
              <Widget>[
                pedaCellText('${i + 1}'),
                pedaCellText(
                    rows[i]['studentName']?.toString() ??
                        rows[i]['name']?.toString() ??
                        '—',
                    size: 10.5),
                pedaCellText(rows[i]['gender']?.toString() ?? '—', size: 10.5),
                pedaCellText(rows[i]['total']?.toString() ?? rows[i]['totalScore']?.toString() ?? '—'),
                pedaCellText(rows[i]['rank']?.toString() ?? '—'),
                PedaStatusBadge(
                  label: (num.tryParse(rows[i]['total']?.toString() ?? rows[i]['totalScore']?.toString() ?? '0') ?? 0) >= 10
                      ? 'Oui'
                      : 'Non',
                  bg: (num.tryParse(rows[i]['total']?.toString() ?? rows[i]['totalScore']?.toString() ?? '0') ?? 0) >= 10
                      ? const Color(0xFFDCFCE7)
                      : const Color(0xFFFFF1F2),
                  fg: (num.tryParse(rows[i]['total']?.toString() ?? rows[i]['totalScore']?.toString() ?? '0') ?? 0) >= 10
                      ? const Color(0xFF166534)
                      : const Color(0xFF9F1239),
                ),
              ],
          ],
        );
      },
    );
  }

  Future<void> _submitEvaluation(BuildContext context, Map<String, dynamic> eval) async {
    final bool ok = await pedaConfirm(
      context,
      title: 'Soumission au directeur',
      message: 'Soumettre l\u2019évaluation « ${eval['title'] ?? ''} » au '
          'directeur ? Le directeur sera notifié (email + WhatsApp + SMS).',
      confirmLabel: 'Soumettre',
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await widget.api.submitEvaluation(eval['id']?.toString() ?? '');
      if (mounted) pedaToast(context, 'Évaluation soumise au directeur');
      await _loadRegister();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Tableau de relevés annuel
  // ═════════════════════════════════════════════════════════════════════════
  Widget _relevesView() {
    final List<dynamic> monthly = _summaries?['monthly'] is List
        ? _summaries!['monthly'] as List
        : const <dynamic>[];
    return RefreshIndicator(
      onRefresh: _loadRegister,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          _selectorsBar(),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'TABLEAU DE RELEVÉS MENSUELS POUR L\u2019ANNÉE SCOLAIRE',
                  style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.graphite900),
                ),
              ),
              PedaIconBtn(
                icon: Icons.sync_rounded,
                tooltip: 'Actualiser',
                onPressed: _loadRegister,
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (monthly.isEmpty)
            const PedaEmptyState(
              message: 'Aucune donnée mensuelle disponible — Les relevés se '
                  'remplissent au fil des registres d\u2019appel soumis.',
              icon: Icons.table_chart_outlined,
            )
          else
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Column(
                children: <Widget>[
                  PedaTable(
                    headers: const <String>[
                      'Mois', 'Demi-jours', 'Prés. possibles', 'Absences',
                      'Présences', '% prés. eff.',
                    ],
                    widths: const <int>[3, 2, 2, 2, 2, 2],
                    minTableWidth: 520,
                    rows: <List<Widget>>[
                      for (final Map<String, dynamic> m in monthly
                          .whereType<Map<String, dynamic>>())
                        <Widget>[
                          pedaCellText(m['monthName']?.toString() ?? m['month']?.toString() ?? '—'),
                          pedaCellText(m['demiJournees']?.toString() ?? '—'),
                          pedaCellText(m['presencePossible']?.toString() ?? '—'),
                          pedaCellText(m['totalAbsences']?.toString() ?? '—',
                              color: const Color(0xFF9F1239)),
                          pedaCellText(m['totalPresences']?.toString() ?? '—',
                              color: const Color(0xFF166534)),
                          pedaCellText('${m['pourcentagePresences'] ?? '—'}'),
                        ],
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Observations (enregistrées automatiquement)',
                    style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                        color: HelmPalette.graphite500),
                  ),
                  const SizedBox(height: 6),
                  TextFormField(
                    controller: _obsCtrl,
                    maxLines: 3,
                    style: const TextStyle(fontSize: 11.5),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'Observations générales…',
                      fillColor: const Color(0xFFF8FAFC),
                      filled: true,
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: HelmPalette.borderLight)),
                    ),
                    onFieldSubmitted: (String v) async {
                      final String? yearId = pedaAcademicYearId(ref);
                      if (_classId == null || yearId == null) return;
                      try {
                        await widget.api.saveMonthlyObservations(<String, dynamic>{
                          'academicYearId': yearId,
                          'classId': _classId,
                          'observations': v,
                        });
                        if (mounted) pedaToast(context, 'Observations enregistrées');
                      } catch (e) {
                        if (mounted) pedaToast(context, '$e', error: true);
                      }
                    },
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Paramètres — jours fériés du mois
  // ═════════════════════════════════════════════════════════════════════════
  Widget _settingsView() {
    final int daysInMonth = DateTime(_year, _month + 1, 0).day;
    final List<int> workDays = <int>[
      for (int d = 1; d <= daysInMonth; d++)
        if (DateTime(_year, _month, d).weekday <= 5) d,
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        _selectorsBar(),
        const SizedBox(height: 10),
        Text(
          'Paramètres du mois — Configuration des jours fériés',
          style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w900,
              color: HelmPalette.graphite900),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            for (final int d in workDays)
              Material(
                color: _holidays.contains(d)
                    ? const Color(0xFFFECDD3)
                    : Colors.white,
                borderRadius: BorderRadius.circular(9),
                child: InkWell(
                  onTap: () => setState(() {
                    _holidays.contains(d)
                        ? _holidays = _holidays.where((int e) => e != d).toList()
                        : _holidays = <int>[..._holidays, d]..sort();
                  }),
                  borderRadius: BorderRadius.circular(9),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(
                          color: _holidays.contains(d)
                              ? const Color(0xFFE11D48)
                              : HelmPalette.borderLight),
                    ),
                    child: Text(
                      _holidays.contains(d)
                          ? '${kPedaWeekDays[DateTime(_year, _month, d).weekday - 1].substring(0, 3)} $d · 🎉 Férié'
                          : '${kPedaWeekDays[DateTime(_year, _month, d).weekday - 1].substring(0, 3)} $d',
                      style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: _holidays.contains(d)
                              ? const Color(0xFF9F1239)
                              : HelmPalette.graphite700),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            children: <Widget>[
              _recapRow('Demi-jours bruts', '${workDays.length * 2}'),
              _recapRow('Jours fériés déclarés', '${_holidays.length}'),
              _recapRow('Demi-jours déduits', '${_holidays.length * 2}'),
              _recapRow('Total demi-jours du mois', '${_demiJournees - _holidays.length * 2}'),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Center(
          child: PedaButton(
            label: 'Enregistrer les paramètres',
            icon: Icons.save_outlined,
            busy: _busy,
            onPressed: () => _saveRegister(context),
          ),
        ),
      ],
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Actions
  // ═════════════════════════════════════════════════════════════════════════

  /// Faire l'appel : charge l'appel du jour et pré-remplit les absences du
  /// mois depuis les statuts PM/AM (parité du web via AppelModal).
  Future<void> _makeAttendance(BuildContext context) async {
    if (_classId == null) return;
    final Map<String, dynamic>? res = await widget.api
        .attendanceFor(_classId!, DateTime.now().toIso8601String().substring(0, 10));
    if (!mounted) return;
    final dynamic rows = res?['students'] ?? res?['records'] ?? res?['data'];
    if (rows is List) {
      setState(() {
        _students = rows
            .whereType<Map<String, dynamic>>()
            .map(PedaAttendanceRow.fromJson)
            .toList();
      });
      // Pré-remplissage des absences du mois depuis les statuts du jour.
      for (final PedaAttendanceRow s in _students) {
        final Map<int, String> marks =
            _absenceMarks.putIfAbsent(_absenceKey(PedaMyClassStudent(studentId: s.studentId)), () => <int, String>{});
        if (s.morningStatus == 'AM') {
          marks[DateTime.now().day] = s.afternoonStatus == 'AS' ? '+' : '−';
        } else if (s.afternoonStatus == 'AS') {
          marks[DateTime.now().day] = '│';
        }
      }
      pedaToast(context, 'Appel du jour chargé — absences pré-remplies');
    } else {
      pedaToast(context, 'Aucun appel pour aujourd\u2019hui');
    }
  }

  Future<void> _saveRegister(BuildContext context) async {
    final String? yearId = pedaAcademicYearId(ref);
    final String? registerId = _register?['id']?.toString();
    if (yearId == null || registerId == null || registerId.isEmpty) return;
    setState(() => _busy = true);
    try {
      await widget.api.updateRegister(registerId, <String, dynamic>{
        'studentsData': _students.map((PedaAttendanceRow s) => s.toRecord()).toList(),
        'holidays': _holidays,
        'demiJourneeMois': _demiJournees - _holidays.length * 2,
        'presencePossibleMois': _demiJournees * _students.length,
        'totalAbsencesMois': _students.fold<int>(0, (int n, PedaAttendanceRow s) => n + _absenceCount(PedaMyClassStudent(studentId: s.studentId))),
        'totalPresencesEffectivesMois':
            _demiJournees * _students.length - _students.fold<int>(0, (int n, PedaAttendanceRow s) => n + _absenceCount(PedaMyClassStudent(studentId: s.studentId))),
      });
      if (mounted) pedaToast(context, 'Registre enregistré');
      await _loadRegister();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Soumission unifiée (registre + évaluation + cahier journal).
  Future<void> _submitUnified(BuildContext context) async {
    final bool ok = await pedaConfirm(
      context,
      title: 'Soumission unifiée',
      message: 'Soumettre le registre d\u2019appel, l\u2019évaluation mensuelle '
          'et le cahier journal du mois ? Le directeur sera notifié par email, '
          'WhatsApp et SMS.',
      confirmLabel: 'Soumettre',
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await widget.api.submitUnified(<String, dynamic>{
        'academicYearId': pedaAcademicYearId(ref),
        'teacherId': widget.profile?.teacherId ?? pedaUserId(ref),
        'classId': _classId,
        'month': _month,
        'year': _year,
      });
      if (mounted) pedaToast(context, 'Soumission envoyée au directeur');
      await _loadRegister();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _notify(BuildContext context) async {
    final bool ok = await pedaConfirm(
      context,
      title: 'Notification manuelle',
      message: 'Renvoyer une relance de soumission au directeur pour ce mois ?',
      confirmLabel: 'Notifier',
    );
    if (!ok) return;
    try {
      await widget.api.notifyDirector(<String, dynamic>{
        'classId': _classId,
        'month': _month,
        'year': _year,
        'teacherId': widget.profile?.teacherId ?? pedaUserId(ref),
        'channels': <String>['email', 'whatsapp', 'sms'],
      });
      if (mounted) pedaToast(context, 'Directeur notifié');
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    }
  }

  Future<void> _pdf(BuildContext context) async {
    final String? registerId = _register?['id']?.toString();
    if (registerId == null) return;
    // ⭐ 2026-12-11 — PDF via l'API directe (découplage Vercel).
    // ⭐ FIX 2026-12-11 (parité web exportAttendanceRegister) : la route
    //    NestJS est GET /pedagogy-space/attendance-registers/:id/export
    //    avec ?format=pdf (voir pedagogy-space.service.ts web) — l'ancien
    //    chemin /export-pdf renvoyait 404 → repli lien web intempestif.
    pedaPdfShare(
      context,
      'Registre d\u2019appel ${_monthNames[_month - 1]} $_year',
      '/pedagogy-space/attendance-registers/$registerId/export?format=pdf',
    );
  }
}
