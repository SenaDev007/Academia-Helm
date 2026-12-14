import 'dart:convert';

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
  // ⭐ 2026-12-14 — élèves du REGISTRE (forme web studentsData : numero,
  //    nom, prenom, sexe, absences[{week, day, marked}], motif, totaux).
  List<_RegStudent> _regStudents = const <_RegStudent>[];
  List<int> _holidays = const <int>[];
  Map<String, dynamic>? _summaries;
  List<Map<String, dynamic>> _evaluations = const <Map<String, dynamic>>[];
  // ⭐ Observations PAR MOIS (web : input onBlur par ligne du relevé,
  //    PUT /monthly-summaries/observations avec la map « mois-année » → texte).
  final Map<String, TextEditingController> _obsCtrls =
      <String, TextEditingController>{};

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
    for (final TextEditingController c in _obsCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  // ── Helpers de parsing (⭐ 2026-12-14, parité web) ────────────────────────

  /// Liste tolérante : List direct OU chaîne JSON (colonnes jsonb sérialisées
  /// renvoyées par l'API : studentsData, monthlyData…).
  static List<Map<String, dynamic>> _parseJsonList(dynamic v) {
    if (v is List) return v.whereType<Map<String, dynamic>>().toList();
    if (v is String && v.trim().isNotEmpty) {
      try {
        final dynamic d = jsonDecode(v);
        if (d is List) return d.whereType<Map<String, dynamic>>().toList();
        if (d is Map<String, dynamic>) return <Map<String, dynamic>>[d];
      } catch (_) {}
    }
    return const <Map<String, dynamic>>[];
  }

  /// Objet tolérant : Map direct OU chaîne JSON (observations…).
  static Map<String, dynamic>? _parseJsonMap(dynamic v) {
    if (v is Map<String, dynamic>) return v;
    if (v is String && v.trim().isNotEmpty) {
      try {
        final dynamic d = jsonDecode(v);
        if (d is Map<String, dynamic>) return d;
      } catch (_) {}
    }
    return null;
  }

  /// monthlyData[] du récapitulatif annuel — chaîne JSON côté API (web :
  /// refreshMonthlySummary service.ts:7854-7961). L'ancien code lisait une
  /// clé « monthly » inexistante → « Aucune donnée mensuelle » en permanence.
  List<Map<String, dynamic>> get _monthlyData =>
      _parseJsonList(_summaries?['monthlyData']);

  /// Observations par mois (web extractObservations l.115-138 : map
  /// summary.observations en priorité, puis monthlyData[].observations).
  void _syncObsCtrls(Map<String, dynamic>? summaries) {
    final Map<String, String> obs = <String, String>{};
    _parseJsonMap(summaries?['observations'])
        ?.forEach((String k, dynamic v) => obs[k] = '$v');
    for (final Map<String, dynamic> m in _monthlyData) {
      final String key = '${m['month']}-${m['year']}';
      obs.putIfAbsent(key, () => '${m['observations'] ?? ''}');
    }
    for (final MapEntry<String, TextEditingController> e in _obsCtrls.entries) {
      if (!obs.containsKey(e.key)) e.value.dispose();
    }
    _obsCtrls
      ..clear()
      ..addEntries(obs.entries.map((MapEntry<String, String> e) =>
          MapEntry<String, TextEditingController>(
              e.key, TextEditingController(text: e.value))));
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
      // ⭐ 2026-12-14 — PARITÉ WEB : l'appel renvoie un TABLEAU NU (l'ancien
      //    cast Map levait un TypeError → toast rouge dès l'ouverture du
      //    module + « Aucun élève dans ce registre »).
      final List<Map<String, dynamic>> attRows = _extractAttendanceRows(
          await widget.api.attendanceFor(_classId!, ''));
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
      // ⭐ PARITÉ WEB (AttendanceRegisterTab l.319-333) : studentsData peut
      //    être une CHAÎNE JSON ; si le registre est encore vide, on construit
      //    les élèves depuis l'appel du jour (puis ils sont persistés au save).
      final List<Map<String, dynamic>> saved =
          _parseJsonList(reg?['studentsData']);
      final List<_RegStudent> regs = saved.isNotEmpty
          ? saved.map(_RegStudent.fromData).toList()
          : <_RegStudent>[
              for (int i = 0; i < attRows.length; i++)
                _RegStudent.fromAttendance(attRows[i], i + 1),
            ];
      setState(() {
        _register = reg;
        _students = attRows.map(PedaAttendanceRow.fromJson).toList();
        _regStudents = regs;
        _summaries = summaries;
        _evaluations = evals;
        _holidays = reg?['holidays'] is List
            ? (reg!['holidays'] as List)
                .map((dynamic e) => int.tryParse('$e') ?? 0)
                .where((int e) => e > 0)
                .toList()
            : const <int>[];
        _syncObsCtrls(summaries);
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

  // ── Barre de sélecteurs commune (Classe / Mois / Année) — rendue DANS le
  //    panneau unique ; le badge de statut est en trailing du panneau. ──
  Widget _selectorsBar() {
    return Row(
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
    final List<_RegStudent> students = _regStudents;
    return RefreshIndicator(
      onRefresh: _loadRegister,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          // ⭐ 2026-12-14 — PANNEAU UNIQUE (retour direction : sélecteurs +
          //    boutons + tableau dans UNE SEULE carte, parité web).
          PedaPanel(
            title: 'Registre d\u2019appel — ${_monthNames[_month - 1]} $_year',
            trailing: _statusBadge(_register?['status']?.toString() ?? 'DRAFT'),
            controls: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _selectorsBar(),
                const SizedBox(height: 8),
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
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'Nombre de demi-journées : $_demiJournees · Classe : '
                  '${_classes.where((PedaMyClass c) => (c.classId ?? c.id) == _classId).firstOrNull?.className ?? '—'} '
                  '— Effectif : ${students.length} élèves',
                  style: const TextStyle(
                      fontSize: 10.5, color: HelmPalette.graphite500),
                ),
                const SizedBox(height: 10),
                if (students.isEmpty)
                  const PedaEmptyState(
                    message: 'Aucun élève dans ce registre — touchez « Faire '
                        'l\u2019appel » pour charger les élèves de la classe.',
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
                    _legend('E', 'excusé', const Color(0xFF7C3AED)),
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
                    'Effectif du jour : ${students.where((_RegStudent s) => s.sexe == 'F').length} filles, '
                    '${students.where((_RegStudent s) => s.sexe != 'F').length} garçons.',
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

  int get _demiJournees {
    // ⭐ 2026-12-14 — PARITÉ WEB (calculateDemiJourneesMois l.94-109) :
    //    Lun/Mar/Jeu/Ven = 2, MERCREDI = 1, week-ends et fériés exclus.
    final int daysInMonth = DateTime(_year, _month + 1, 0).day;
    int count = 0;
    for (int d = 1; d <= daysInMonth; d++) {
      final int wd = DateTime(_year, _month, d).weekday;
      if (wd <= 5 && !_holidays.contains(d)) count += wd == 3 ? 1 : 2;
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

  /// ⭐ 2026-12-14 — Semaines CALENDARIQUES (parité web getCellDate l.143-164)
  ///    : grille démarrant le lundi de la 1re semaine du mois, 5 lignes ×
  ///    lun-ven, valeur = jour du mois (null = hors mois).
  List<List<int?>> _buildWeeks() {
    final List<List<int?>> weeks = <List<int?>>[
      for (int w = 0; w < 5; w++) <int?>[for (int d = 0; d < 5; d++) null],
    ];
    final int offset = DateTime(_year, _month, 1).weekday - 1; // lundi = 0
    final int total = DateTime(_year, _month + 1, 0).day;
    final int start = 1 - offset;
    for (int w = 0; w < 5; w++) {
      for (int d = 0; d < 5; d++) {
        final int dom = start + w * 7 + d;
        if (dom >= 1 && dom <= total) weeks[w][d] = dom;
      }
    }
    return weeks;
  }

  /// Grille d'absences : S1→S5 × L-V (cellules datées), marques persistées
  /// en (semaine, jour) comme le web studentsData.absences.
  Widget _absenceGrid(List<_RegStudent> students) {
    final List<List<int?>> weeks = _buildWeeks();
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
                                  ? pedaDate('$_year-${_month.toString().padLeft(2, '0')}-${weeks[w].whereType<int>().first.toString().padLeft(2, '0')}')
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
              for (final _RegStudent s in students)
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
                            s.fullName,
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
                                Expanded(
                                    child: _absenceCell(s, w + 1, day + 1, weeks[w][day])),
                            ],
                          ),
                        ),
                      SizedBox(width: 60, child: _motifCell(s)),
                      SizedBox(
                        width: 40,
                        child: Text(
                          '${s.absenceCount}',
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

  Widget _absenceCell(_RegStudent s, int week, int day, int? dom) {
    if (dom == null) {
      return const Text('—',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 7, color: Color(0xFFCBD5E1)));
    }
    if (_holidays.contains(dom)) {
      return const Text('🎉',
          textAlign: TextAlign.center, style: TextStyle(fontSize: 8));
    }
    final String mark = s.absences[(week, day)] ?? '·';
    const Map<String, Color> colors = <String, Color>{
      '·': Color(0xFF334155),
      '−': Color(0xFFE11D48),
      '│': Color(0xFF7C3AED),
      '+': Color(0xFFDC2626),
      'E': Color(0xFF7C3AED),
    };
    return InkWell(
      onTap: () {
        setState(() {
          // Cycle parité web + excusé : présent → − matin → │ après-midi →
          // + journée (2 dj) → E excusé → présent.
          s.absences[(week, day)] = switch (mark) {
            '·' => '−',
            '−' => '│',
            '│' => '+',
            '+' => 'E',
            'E' => '·',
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

  Widget _motifCell(_RegStudent s) {
    return InkWell(
      onTap: () => _editMotif(s),
      child: Center(
        child: Text(
          s.motif.isEmpty ? '—' : s.motif,
          overflow: TextOverflow.ellipsis,
          maxLines: 1,
          style: const TextStyle(
              fontSize: 7.5,
              fontWeight: FontWeight.w700,
              color: HelmPalette.graphite700),
        ),
      ),
    );
  }

  Future<void> _editMotif(_RegStudent s) async {
    final TextEditingController ctrl = TextEditingController(text: s.motif);
    final String? v = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text('Motif — ${s.fullName}',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: const TextStyle(fontSize: 13),
          decoration: const InputDecoration(
            hintText: 'Ex. maladie, autorisation…',
            isDense: true,
            border: OutlineInputBorder(),
          ),
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text),
              child: const Text('OK')),
        ],
      ),
    );
    ctrl.dispose();
    if (v != null) setState(() => s.motif = v.trim());
  }

  Widget _registerRecap(List<_RegStudent> students) {
    final int totalAbs = students
        .fold<int>(0, (int n, _RegStudent s) => n + s.absenceCount);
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
          PedaPanel(
            title: 'Évaluation mensuelle — ${_monthNames[_month - 1]} $_year',
            trailing: _statusBadge(_register?['status']?.toString() ?? 'DRAFT'),
            controls: _selectorsBar(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (monthEvals.isEmpty)
                  Column(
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
                  )
                else
                  ...monthEvals.map(_evaluationCard),
              ],
            ),
          ),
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
  // Tableau de relevés annuel (⭐ 2026-12-14 — parité web page 3, l.1365-1487
  //   : monthlyData[] parsé de la chaîne JSON, 10 colonnes, moyenne générale,
  //   observations PAR MOIS avec PUT map « mois-année » → texte).
  // ═════════════════════════════════════════════════════════════════════════
  String _monthLabel(Map<String, dynamic> m) {
    final int? month = int.tryParse('${m['month']}');
    final String label = month != null && month >= 1 && month <= 12
        ? _monthNames[month - 1]
        : '${m['month']}';
    return '$label ${m['year'] ?? ''}'.trim();
  }

  double _avgOf(List<Map<String, dynamic>> rows, String field) {
    final List<num> vals = <num>[
      for (final Map<String, dynamic> m in rows)
        if (m['hasData'] != false && m[field] is num) m[field] as num,
    ];
    return vals.isEmpty ? 0 : vals.fold<num>(0, (num a, num b) => a + b) / vals.length;
  }

  Widget _relevesView() {
    final List<Map<String, dynamic>> monthly = _monthlyData;
    return RefreshIndicator(
      onRefresh: _loadRegister,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          PedaPanel(
            title: 'TABLEAU DE RELEVÉS MENSUELS POUR L\u2019ANNÉE SCOLAIRE',
            trailing: PedaIconBtn(
              icon: Icons.sync_rounded,
              tooltip: 'Actualiser',
              onPressed: _loadRegister,
            ),
            controls: _selectorsBar(),
            child: monthly.isEmpty
                ? const PedaEmptyState(
                    message: 'Aucune donnée mensuelle disponible — Les relevés se '
                        'remplissent au fil des registres d\u2019appel soumis.',
                    icon: Icons.table_chart_outlined,
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      PedaTable(
                        headers: const <String>[
                          'Mois', 'Dj. classe', 'Élèves', 'Prés. possibles',
                          'Absences', 'Prés. eff.', '% prés.', 'Jamais manqué',
                          '> 4 absences', 'Abs. imputables',
                        ],
                        widths: const <int>[3, 2, 2, 2, 2, 2, 2, 2, 2, 2],
                        minTableWidth: 900,
                        rows: <List<Widget>>[
                          for (final Map<String, dynamic> m in monthly) <Widget>[
                            pedaCellText(_monthLabel(m)),
                            pedaCellText('${m['demiJoursClasse'] ?? '—'}'),
                            pedaCellText('${m['totalElevesFrequentes'] ?? '—'}'),
                            pedaCellText('${m['totalPresencesPossibles'] ?? '—'}'),
                            pedaCellText('${m['totalAbsences'] ?? '—'}',
                                color: const Color(0xFF9F1239)),
                            pedaCellText('${m['nombrePresences'] ?? '—'}',
                                color: const Color(0xFF166534)),
                            pedaCellText(m['pourcentagePresences'] == null
                                ? '—'
                                : '${m['pourcentagePresences']}%'),
                            pedaCellText('${m['nombreElevesJamaisManque'] ?? '—'}'),
                            pedaCellText('${m['nombreElevesManquePlusDe4'] ?? '—'}'),
                            pedaCellText('${m['totalAbsencesImputables'] ?? '—'}'),
                          ],
                          if (monthly.any((Map<String, dynamic> m) => m['hasData'] != false)) ...<List<Widget>>[
                            <Widget>[
                              pedaCellText('Moyenne générale', bold: true),
                              pedaCellText(_avgOf(monthly, 'demiJoursClasse').toStringAsFixed(1), bold: true),
                              pedaCellText(_avgOf(monthly, 'totalElevesFrequentes').toStringAsFixed(1), bold: true),
                              pedaCellText(_avgOf(monthly, 'totalPresencesPossibles').toStringAsFixed(1), bold: true),
                              pedaCellText(_avgOf(monthly, 'totalAbsences').toStringAsFixed(1),
                                  bold: true, color: const Color(0xFF9F1239)),
                              pedaCellText(_avgOf(monthly, 'nombrePresences').toStringAsFixed(1),
                                  bold: true, color: const Color(0xFF166534)),
                              pedaCellText('${_avgOf(monthly, 'pourcentagePresences').toStringAsFixed(1)}%', bold: true),
                              pedaCellText(_avgOf(monthly, 'nombreElevesJamaisManque').toStringAsFixed(1), bold: true),
                              pedaCellText(_avgOf(monthly, 'nombreElevesManquePlusDe4').toStringAsFixed(1), bold: true),
                              pedaCellText(_avgOf(monthly, 'totalAbsencesImputables').toStringAsFixed(1), bold: true),
                            ],
                          ],
                        ],
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Observations par mois — enregistrées à la validation '
                        'de chaque champ (Entrée / OK)',
                        style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                            color: HelmPalette.graphite500),
                      ),
                      const SizedBox(height: 6),
                      for (final Map<String, dynamic> m in monthly) ...<Widget>[
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: <Widget>[
                            SizedBox(
                              width: 92,
                              child: Text(
                                _monthLabel(m),
                                style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: HelmPalette.graphite700),
                              ),
                            ),
                            Expanded(
                              child: TextFormField(
                                controller: _obsCtrls.putIfAbsent(
                                    '${m['month']}-${m['year']}',
                                    () => TextEditingController(
                                        text: '${m['observations'] ?? ''}')),
                                maxLines: 1,
                                style: const TextStyle(fontSize: 11.5),
                                decoration: InputDecoration(
                                  isDense: true,
                                  hintText: 'Observation du mois…',
                                  fillColor: const Color(0xFFF8FAFC),
                                  filled: true,
                                  border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      borderSide: BorderSide(color: HelmPalette.borderLight)),
                                ),
                                onFieldSubmitted: (String v) => _saveObservation(),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  /// PUT /monthly-summaries/observations — PARITÉ WEB : la clé `observations`
  /// est une MAP « mois-année » → texte (l'ancien code envoyait une chaîne).
  Future<void> _saveObservation() async {
    final String? yearId = pedaAcademicYearId(ref);
    if (_classId == null || yearId == null) return;
    try {
      await widget.api.saveMonthlyObservations(<String, dynamic>{
        'academicYearId': yearId,
        'classId': _classId,
        'observations': <String, String>{
          for (final MapEntry<String, TextEditingController> e in _obsCtrls.entries)
            e.key: e.value.text,
        },
      });
      if (mounted) pedaToast(context, 'Observations enregistrées');
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    }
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
    // Brut = jours ouvrés SANS exclusion des fériés (mercredi = 1, parité web).
    final int brut = <int>[
      for (int d = 1; d <= daysInMonth; d++)
        if (DateTime(_year, _month, d).weekday <= 5)
          DateTime(_year, _month, d).weekday == 3 ? 1 : 2,
    ].fold<int>(0, (int a, int b) => a + b);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        PedaPanel(
          title: 'Paramètres du mois — Configuration des jours fériés',
          trailing: _statusBadge(_register?['status']?.toString() ?? 'DRAFT'),
          controls: _selectorsBar(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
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
                    _recapRow('Demi-jours bruts', '$brut'),
                    _recapRow('Jours fériés déclarés', '${_holidays.length}'),
                    _recapRow('Demi-jours déduits', '${brut - _demiJournees}'),
                    _recapRow('Total demi-jours du mois', '$_demiJournees'),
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
          ),
        ),
      ],
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Actions
  // ═════════════════════════════════════════════════════════════════════════

  /// ⭐ 2026-12-14 — « Faire l'appel » (parité web AppelModal l.1637-1838) :
  ///    feuille modale avec date + grille matin/après-midi par élève +
  ///    enregistrer (POST /pedagogy-space/attendance) → pré-remplissage des
  ///    marques du mois (conversion web service.ts:7471-7477) + reload.
  ///    L'ancien bouton cassait sur le tableau nu de l'API (« Aucun appel
  ///    pour aujourd'hui ») et n'ouvrait aucune saisie.
  Future<void> _makeAttendance(BuildContext context) async {
    if (_classId == null) return;
    final String? saved = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (BuildContext ctx) => _AppelSheet(
        api: widget.api,
        classId: _classId!,
        initialStudents: _students,
        yearId: pedaAcademicYearId(ref),
      ),
    );
    if (saved == null || !mounted) return;
    _prefillMarksFromAttendance(saved);
    pedaToast(context, 'Appel enregistré — absences du mois pré-remplies');
    await _loadRegister();
  }

  /// Conversion des statuts de l'appel appelé en marques du registre pour
  /// la cellule (semaine, jour) correspondante de la grille calendrier.
  void _prefillMarksFromAttendance(String dateStr) {
    final DateTime? d = DateTime.tryParse(dateStr);
    if (d == null || d.year != _year || d.month != _month) return;
    final List<List<int?>> weeks = _buildWeeks();
    int? week;
    int? day;
    for (int w = 0; w < 5 && week == null; w++) {
      for (int dd = 0; dd < 5; dd++) {
        if (weeks[w][dd] == d.day) {
          week = w + 1;
          day = dd + 1;
          break;
        }
      }
    }
    if (week == null || day == null) return;
    final Map<String, _RegStudent> byId = <String, _RegStudent>{
      for (final _RegStudent s in _regStudents) s.studentId: s,
    };
    for (final PedaAttendanceRow r in _students) {
      final _RegStudent? s = byId[r.studentId];
      if (s == null) continue;
      final String mark = _absMarkFor(r.morningStatus, r.afternoonStatus);
      if (mark.isNotEmpty) s.absences[(week, day)] = mark;
    }
  }

  /// AM&PM absents → '+' (2 dj) · AM absent → '−' · PM absent → '│' ·
  /// excusé → 'E' · présent → '' (rien).
  static String _absMarkFor(String morning, String afternoon) {
    final bool mAbs = pedaStatusCode(morning) == 'ABSENT';
    final bool aAbs = pedaStatusCode(afternoon) == 'ABSENT';
    final bool mExc = pedaStatusCode(morning) == 'EXCUSED';
    final bool aExc = pedaStatusCode(afternoon) == 'EXCUSED';
    if (mAbs && aAbs) return '+';
    if (mAbs) return '−';
    if (aAbs) return '│';
    if (mExc || aExc) return 'E';
    return '';
  }

  Future<void> _saveRegister(BuildContext context) async {
    final String? yearId = pedaAcademicYearId(ref);
    final String? registerId = _register?['id']?.toString();
    if (yearId == null || registerId == null || registerId.isEmpty) return;
    setState(() => _busy = true);
    try {
      final int dj = _demiJournees;
      final int possible = dj * _regStudents.length;
      final int totalAbs = _regStudents
          .fold<int>(0, (int n, _RegStudent s) => n + s.absenceCount);
      final int effective = possible - totalAbs;
      final double pctP = possible > 0 ? effective / possible * 100 : 0;
      final double pctA = possible > 0 ? totalAbs / possible * 100 : 0;
      await widget.api.updateRegister(registerId, <String, dynamic>{
        // ⭐ 2026-12-14 — PARITÉ WEB (PUT body AttendanceRegisterTab l.528-548)
        //    : studentsData en FORME REGISTRE (numero/nom/prenom/sexe/
        //    absences[{week, day, marked}]/motif/totaux). L'ancien payload
        //    envoyait des records d'appel → grille corrompue à la relecture.
        'studentsData': <Map<String, dynamic>>[
          for (final _RegStudent s in _regStudents) s.toData(dj),
        ],
        'demiJourneeMois': dj,
        'presencePossibleMois': possible,
        'totalAbsencesMois': totalAbs,
        'totalPresencesEffectivesMois': effective,
        'pourcentagePresences': double.parse(pctP.toStringAsFixed(2)),
        'pourcentageAbsences': double.parse(pctA.toStringAsFixed(2)),
        'holidays': _holidays,
        if (_register?['teacherSignature'] != null)
          'teacherSignature': _register!['teacherSignature'],
        if (_register?['directorSignature'] != null)
          'directorSignature': _register!['directorSignature'],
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

// ═══════════════════════════════════════════════════════════════════════════
// Helpers top-level + modèle registre + feuille « Faire l'appel »
// ═══════════════════════════════════════════════════════════════════════════

/// Extraction tolérante de la liste d'élèves d'appel : TABLEAU NU (web
/// service.ts:711-736) ou clés Map ('students'/'records'/'data').
List<Map<String, dynamic>> _extractAttendanceRows(dynamic res) {
  final dynamic list = res is List
      ? res
      : (res is Map<String, dynamic>
          ? (res['students'] ?? res['records'] ?? res['data'])
          : null);
  return list is List
      ? list.whereType<Map<String, dynamic>>().toList()
      : const <Map<String, dynamic>>[];
}

/// ⭐ 2026-12-14 — Élève du REGISTRE D'APPEL (forme web studentsData,
/// AttendanceRegisterTab.tsx) : numero, nom, prenom, sexe, absences par
/// (semaine, jour) avec marques '·' présent / '−' matin / '│' après-midi /
/// '+' journée (2 dj) / 'E' excusé, motif et totaux recalculés.
class _RegStudent {
  final String studentId;
  final String numero;
  final String nom;
  final String prenom;
  final String sexe;
  String motif;
  final Map<(int, int), String> absences; // (semaine 1-5, jour 1-5) → marque

  _RegStudent({
    required this.studentId,
    required this.numero,
    required this.nom,
    required this.prenom,
    required this.sexe,
    this.motif = '',
    Map<(int, int), String>? absences,
  }) : absences = absences ?? <(int, int), String>{};

  factory _RegStudent.fromData(Map<String, dynamic> j) {
    final Map<(int, int), String> marks = <(int, int), String>{};
    if (j['absences'] is List) {
      for (final Map<String, dynamic> a
          in (j['absences'] as List).whereType<Map<String, dynamic>>()) {
        final int? w = int.tryParse('${a['week']}');
        final int? d = int.tryParse('${a['day']}');
        final String m = '${a['marked'] ?? a['mark'] ?? ''}';
        if (w != null && d != null && m.isNotEmpty) marks[(w, d)] = m;
      }
    }
    return _RegStudent(
      studentId: '${j['studentId'] ?? j['id'] ?? ''}',
      numero: '${j['numero'] ?? ''}',
      nom: '${j['nom'] ?? j['lastName'] ?? ''}',
      prenom: '${j['prenom'] ?? j['firstName'] ?? ''}',
      sexe: '${j['sexe'] ?? j['gender'] ?? ''}',
      motif: '${j['motif'] ?? j['observation'] ?? ''}',
      absences: marks,
    );
  }

  /// Fallback parité web : création depuis les élèves de l'appel si le
  /// registre est encore vide (AttendanceRegisterTab l.319-333).
  factory _RegStudent.fromAttendance(Map<String, dynamic> j, int numero) {
    String nom = '${j['lastName'] ?? ''}';
    String prenom = '${j['firstName'] ?? ''}';
    if (nom.isEmpty) {
      final String full = '${j['name'] ?? j['fullName'] ?? ''}'.trim();
      final List<String> parts = full.split(RegExp(r'\s+'));
      if (parts.isNotEmpty) nom = parts.first;
      if (parts.length > 1) prenom = parts.sublist(1).join(' ');
    }
    final String g = '${j['gender'] ?? ''}'.toUpperCase();
    return _RegStudent(
      studentId: '${j['studentId'] ?? j['id'] ?? ''}',
      numero: '$numero',
      nom: nom,
      prenom: prenom,
      sexe: g.startsWith('F') ? 'F' : 'M',
    );
  }

  /// Sérialisation web (PUT attendance-registers/:id → studentsData).
  Map<String, dynamic> toData(int demiJourneesMois) {
    final int abs = absenceCount;
    return <String, dynamic>{
      'studentId': studentId,
      'numero': numero,
      'nom': nom,
      'prenom': prenom,
      'sexe': sexe,
      'absences': <Map<String, dynamic>>[
        for (final MapEntry<(int, int), String> e in absences.entries)
          <String, dynamic>{'week': e.key.$1, 'day': e.key.$2, 'marked': e.value},
      ],
      'motif': motif,
      'totalPresencesPossibles': demiJourneesMois,
      'totalAbsences': abs,
      'totalPresenceEffectif': demiJourneesMois - abs,
      'nbDemiJournees': demiJourneesMois,
      'observation': motif,
    };
  }

  String get fullName => ('$nom $prenom').trim();

  /// Total d'absences en demi-journées : −/│ = 1, + = 2, E excusé = 0.
  int get absenceCount {
    int t = 0;
    for (final String m in absences.values) {
      t += (m == '−' || m == '│') ? 1 : (m == '+') ? 2 : 0;
    }
    return t;
  }
}

/// ⭐ 2026-12-14 — Feuille « Faire l'appel » (parité web AppelModal
/// AttendanceRegisterTab l.1637-1838) : date + grille matin/après-midi +
/// enregistrer (POST /pedagogy-space/attendance). Retourne la date appelée
/// (String) en cas de succès — null si annulée.
class _AppelSheet extends StatefulWidget {
  const _AppelSheet({
    required this.api,
    required this.classId,
    required this.initialStudents,
    this.yearId,
  });

  final PedagogyApi2 api;
  final String classId;
  final List<PedaAttendanceRow> initialStudents;
  final String? yearId;

  @override
  State<_AppelSheet> createState() => _AppelSheetState();
}

class _AppelSheetState extends State<_AppelSheet> {
  DateTime _date = DateTime.now();
  List<PedaAttendanceRow> _rows = const <PedaAttendanceRow>[];
  bool _loading = false;
  bool _busy = false;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _rows = List<PedaAttendanceRow>.from(widget.initialStudents);
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final dynamic res = await widget.api
          .attendanceFor(widget.classId, _date.toIso8601String().substring(0, 10));
      final List<Map<String, dynamic>> rows = _extractAttendanceRows(res);
      if (!mounted) return;
      setState(() {
        if (rows.isNotEmpty) {
          _rows = rows.map(PedaAttendanceRow.fromJson).toList();
        }
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _replace(int idx, {String? morning, String? afternoon}) {
    final PedaAttendanceRow s = _rows[idx];
    setState(() {
      _rows[idx] = PedaAttendanceRow(
        studentId: s.studentId,
        name: s.name,
        matricule: s.matricule,
        gender: s.gender,
        morningStatus: morning ?? s.morningStatus,
        afternoonStatus: afternoon ?? s.afternoonStatus,
        eveningStatus: s.eveningStatus,
        late: s.late,
        notes: s.notes,
      );
    });
  }

  void _markAllPresent() {
    setState(() {
      _rows = _rows
          .map((PedaAttendanceRow s) => PedaAttendanceRow(
              studentId: s.studentId,
              name: s.name,
              matricule: s.matricule,
              gender: s.gender,
              morningStatus: 'PM',
              afternoonStatus: 'PS',
              eveningStatus: s.eveningStatus,
              late: s.late,
              notes: s.notes))
          .toList();
    });
  }

  Future<void> _save() async {
    if (_rows.isEmpty) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await widget.api.saveAttendance(<String, dynamic>{
        if (widget.yearId != null) 'academicYearId': widget.yearId,
        'classId': widget.classId,
        'date': _date.toIso8601String().substring(0, 10),
        'records': _rows.map((PedaAttendanceRow s) => s.toRecord()).toList(),
      });
      if (!mounted) return;
      Navigator.pop(context, _date.toIso8601String().substring(0, 10));
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.85,
        child: Column(
          children: <Widget>[
            Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
              ),
              child: Row(
                children: <Widget>[
                  const Expanded(
                    child: Text('Faire l\u2019appel',
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                            color: HelmPalette.graphite900)),
                  ),
                  InkWell(
                    onTap: () async {
                      final DateTime? picked = await showDatePicker(
                        context: context,
                        initialDate: _date,
                        firstDate: DateTime(_date.year - 1),
                        lastDate: DateTime(_date.year + 1),
                      );
                      if (picked != null) {
                        _date = picked;
                        _load();
                      }
                    },
                    borderRadius: BorderRadius.circular(9),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          const Icon(Icons.calendar_month_outlined,
                              size: 15, color: HelmPalette.navy800),
                          const SizedBox(width: 6),
                          Text(
                              pedaDate(
                                  _date.toIso8601String().substring(0, 10)),
                              style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: HelmPalette.navy800)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : ListView(
                      padding: const EdgeInsets.all(16),
                      children: <Widget>[
                        for (int i = 0; i < _rows.length; i++)
                          _rowCard(i, _rows[i]),
                        if (_rows.isEmpty)
                          const PedaEmptyState(
                              message:
                                  'Aucun élève — la classe sélectionnée est vide.',
                              icon: Icons.people_outline_rounded),
                      ],
                    ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              decoration: const BoxDecoration(
                color: Color(0xFFF8FAFC),
                border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (_error.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(_error,
                          style: const TextStyle(
                              fontSize: 10.5, color: Color(0xFF9F1239))),
                    ),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: PedaButton(
                          label: 'Tous présents',
                          icon: Icons.check_circle_outline_rounded,
                          bg: const Color(0xFF0E9F6E),
                          onPressed: _markAllPresent,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: PedaButton(
                          label: 'Enregistrer l\u2019appel',
                          icon: Icons.save_outlined,
                          busy: _busy,
                          onPressed: _save,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _rowCard(int idx, PedaAttendanceRow s) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '${idx + 1}. ${s.name ?? 'Élève'}${s.late ? ' · ⏰ retard' : ''}',
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: HelmPalette.graphite900),
          ),
          const SizedBox(height: 7),
          Row(
            children: <Widget>[
              Expanded(
                child: _chips(idx, 'morning', s.morningStatus,
                    const <(String, String, Color)>[
                      ('PM', 'Présent', Color(0xFF0E9F6E)),
                      ('AM', 'Absent', Color(0xFFE11D48)),
                      ('EM', 'Excusé', Color(0xFF7C3AED)),
                    ]),
              ),
              Expanded(
                child: _chips(idx, 'afternoon', s.afternoonStatus,
                    const <(String, String, Color)>[
                      ('PS', 'Présent', Color(0xFF0E9F6E)),
                      ('AS', 'Absent', Color(0xFFE11D48)),
                      ('ES', 'Excusé', Color(0xFF7C3AED)),
                    ]),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _chips(int idx, String field, String current,
      List<(String, String, Color)> options) {
    return Wrap(
      spacing: 5,
      children: <Widget>[
        for (final (String, String, Color) o in options)
          InkWell(
            onTap: () => _replace(
                idx,
                morning: field == 'morning' ? o.$1 : null,
                afternoon: field == 'afternoon' ? o.$1 : null),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: pedaStatusCode(current) == pedaStatusCode(o.$1)
                    ? o.$3
                    : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                    color: pedaStatusCode(current) == pedaStatusCode(o.$1)
                        ? o.$3
                        : HelmPalette.borderLight),
              ),
              child: Text(
                '${o.$1} · ${o.$2}',
                style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    color: pedaStatusCode(current) == pedaStatusCode(o.$1)
                        ? Colors.white
                        : HelmPalette.graphite700),
              ),
            ),
          ),
      ],
    );
  }
}
