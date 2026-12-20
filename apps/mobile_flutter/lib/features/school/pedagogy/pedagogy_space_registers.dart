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
import '../../../shared/widgets/zoomable_table.dart';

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
  // ⭐ 2026-12-15 — PARITÉ WEB/BACKEND : les fériés sont stockés en DATES ISO
  //    « YYYY-MM-DD » (web holidays: string[] l.254 + PUT l.541 ; l'ancien code
  //    mobile envoyait des entiers « jour du mois » → fériés perdus d'un côté à
  //    l'autre). Les entiers hérités sont convertis au chargement.
  List<String> _holidayDates = const <String>[];
  Map<String, dynamic>? _summaries;
  List<Map<String, dynamic>> _evaluations = const <Map<String, dynamic>>[];
  // ⭐ 2026-12-15 — notes des évaluations du mois (evaluationId → lignes),
  //    préchargées à chaque chargement du registre (web l.267-283).
  final Map<String, List<Map<String, dynamic>>> _gradesCache =
      <String, List<Map<String, dynamic>>>{};
  // ⭐ Observations PAR MOIS (web : input onBlur par ligne du relevé,
  //    PUT /monthly-summaries/observations avec la map « mois-année » → texte).
  final Map<String, TextEditingController> _obsCtrls =
      <String, TextEditingController>{};
  // ⭐ 2026-12-15 — Phrase d'arrêt (4 champs PERSISTÉS, web l.1184-1219)
  //    + signatures automatiques (web l.1221-1333).
  final TextEditingController _arreteDateCtrl = TextEditingController();
  final TextEditingController _arreteHeureCtrl = TextEditingController();
  final TextEditingController _effFillesCtrl = TextEditingController();
  final TextEditingController _effGarconsCtrl = TextEditingController();
  String? _sigTeacher;
  String? _sigDirector;
  String? _settingsTeacherSignature;
  Map<String, dynamic>? _officialSeals;
  String? _directorName;

  /// ⭐ 2026-12-16 — PARITÉ WEB (MonthlyEvaluationTab l.147) : signatures du
  ///    Titulaire PAR groupe d'évaluation (clé « type|period » → dataURL).
  final Map<String, String?> _evalSignatures = <String, String?>{};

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
    _arreteDateCtrl.dispose();
    _arreteHeureCtrl.dispose();
    _effFillesCtrl.dispose();
    _effGarconsCtrl.dispose();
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

  /// Fériés — parse tolérant du champ registre : DATES ISO web (« YYYY-MM-DD »)
  /// OU entiers hérités « jour du mois » (ancienne écriture mobile) — les deux
  /// sont normalisés en ISO pour l'enregistrement (web l.299-305).
  List<String> _parseHolidayDates(dynamic raw) {
    if (raw is! List) return const <String>[];
    final String mm = _month.toString().padLeft(2, '0');
    final List<String> out = <String>[];
    for (final dynamic e in raw) {
      final String s = '$e'.trim();
      if (s.isEmpty) continue;
      final DateTime? d = DateTime.tryParse(s);
      if (d != null) {
        out.add(
            '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}');
        continue;
      }
      final int? n = int.tryParse(s);
      if (n != null && n >= 1 && n <= 31) {
        out.add('${_year.toString().padLeft(4, '0')}-$mm-${n.toString().padLeft(2, '0')}');
      }
    }
    return out..sort();
  }

  /// Jours du mois COURANT marqués fériés (grille + récapitulatif).
  List<int> get _holidayDays {
    final String mm = _month.toString().padLeft(2, '0');
    final List<int> days = <int>[
      for (final String iso in _holidayDates)
        if (iso.length >= 10 && iso.substring(0, 7) == '${_year.toString().padLeft(4, '0')}-$mm')
          int.tryParse(iso.substring(8, 10)) ?? 0,
    ]..sort();
    return days;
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
      // ⭐ 2026-12-15 — PARITÉ WEB STRICTE (AttendanceRegisterTab l.310-344) :
      //    les élèves du registre viennent de studentsData (chaîne JSON
      //    possible) ; si le registre est ENCORE VIDE, on construit les
      //    élèves depuis la liste des élèves de la CLASSE (my-classes →
      //    students[] — backend pedagogical-space.service l.502-510 :
      //    studentId/firstName/lastName/gender), TOUS PRÉSENTS PAR DÉFAUT
      //    (absences = []) — « le système reconnaît que les élèves sont
      //    présents », le tableau s'affiche SEUL dès la sélection de la
      //    classe. L'ANCIEN code interrogeait attendance/:classId SANS date
      //    (le backend renvoie 400 « date est requis ») → aucune liste,
      //    « touchez Faire l'appel » — le bug signalé depuis 3 jours.
      final List<Map<String, dynamic>> saved = _parseJsonList(reg?['studentsData']);
      final int dj = _demiJournees;
      final List<_RegStudent> regs;
      if (saved.isNotEmpty) {
        regs = saved.map(_RegStudent.fromData).toList();
      } else {
        final PedaMyClass? cls = _classes
            .where((PedaMyClass c) => (c.classId ?? c.id) == _classId)
            .firstOrNull;
        final List<Map<String, dynamic>> rawStudents = <Map<String, dynamic>>[
          for (final PedaMyClassStudent s in cls?.students ?? const <PedaMyClassStudent>[])
            <String, dynamic>{
              'studentId': s.studentId,
              // PedaMyClassStudent.name = « lastName firstName » (repo) —
              // on re-sépare pour la grille N°/Nom/prénom du web.
              'name': s.name,
              'matricule': s.matricule,
              'gender': s.gender,
            },
        ];
        regs = <_RegStudent>[
          for (int i = 0; i < rawStudents.length; i++)
            _RegStudent.fromStudent(rawStudents[i], i + 1,
                demiJournees: dj),
        ];
      }
      // Tri alphabétique (nom + prénom) + N° séquentiel — parité web l.1045-1052.
      regs.sort((_RegStudent a, _RegStudent b) =>
          a.fullName.toLowerCase().compareTo(b.fullName.toLowerCase()));
      for (int i = 0; i < regs.length; i++) {
        regs[i].numero = '${i + 1}';
      }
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
      final PedaMyClass? curCls = _classes
          .where((PedaMyClass c) => (c.classId ?? c.id) == _classId)
          .firstOrNull;
      final int effF = (reg?['effectifJourGirls'] ?? reg?['effectifJourFilles']) is num
          ? ((reg?['effectifJourGirls'] ?? reg?['effectifJourFilles']) as num).toInt()
          : regs.where((_RegStudent s) => s.sexe == 'F').length;
      final int effG = reg?['effectifJourGarcons'] is num
          ? (reg!['effectifJourGarcons'] as num).toInt()
          : regs.where((_RegStudent s) => s.sexe != 'F').length;
      if (!mounted) return;
      setState(() {
        _register = reg;
        // Phrase d'arrêt — valeurs persistées du registre (web l.1192-1216).
        _arreteDateCtrl.text = '${reg?['arreteDate'] ?? ''}';
        _arreteHeureCtrl.text = '${reg?['arreteHeure'] ?? ''}';
        _effFillesCtrl.text = '$effF';
        _effGarconsCtrl.text = '$effG';
        _sigTeacher = reg?['teacherSignature']?.toString();
        _sigDirector = reg?['directorSignature']?.toString();
        // Liste d'appel (feuille « Faire l'appel ») — élèves de la classe.
        _students = <PedaAttendanceRow>[
          for (final PedaMyClassStudent s in curCls?.students ??
              const <PedaMyClassStudent>[])
            PedaAttendanceRow(
              studentId: s.studentId,
              name: s.name,
              matricule: s.matricule,
              gender: s.gender,
            ),
        ];
        _regStudents = regs;
        _summaries = summaries;
        _evaluations = evals;
        _holidayDates = _parseHolidayDates(reg?['holidays']);
        _syncObsCtrls(summaries);
        _busy = false;
      });
      // ⭐ Signatures + cachets AUTOMATIQUES (web l.399-444) : cachet du
      //    niveau (maternelle/primaire), nom du directeur, signature du
      //    titulaire paramétrée dans le module Paramètres. Non fatal.
      _fetchSignatureContext();
      _fetchEvaluationGrades();
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        pedaToast(context, '$e', error: true);
      }
    }
  }

  /// Précharge les notes des évaluations du mois (evaluationGrades par id,
  /// web l.267-283 — une requête par évaluation, tolérante aux échecs).
  Future<void> _fetchEvaluationGrades() async {
    for (final Map<String, dynamic> ev in _monthEvaluations()) {
      final String id = ev['id']?.toString() ?? '';
      if (id.isEmpty || _gradesCache.containsKey(id)) continue;
      try {
        final Map<String, dynamic>? grades = await widget.api.evaluationGrades(id);
        final List<Map<String, dynamic>> rows = grades?['grades'] is List
            ? (grades!['grades'] as List).whereType<Map<String, dynamic>>().toList()
            : grades?['results'] is List
                ? (grades!['results'] as List).whereType<Map<String, dynamic>>().toList()
                : const <Map<String, dynamic>>[];
        _gradesCache[id] = rows;
        if (mounted) setState(() {});
      } catch (_) {
        _gradesCache[id] = const <Map<String, dynamic>>[];
      }
    }
  }

  Future<void> _fetchSignatureContext() async {
    try {
      final Map<String, dynamic>? seals =
          await widget.api.classOfficialSeals(_classId ?? '');
      if (mounted && seals != null) {
        setState(() => _officialSeals = seals);
      }
    } catch (_) {}
    try {
      final String? uid = pedaUserId(ref);
      if (uid != null && uid.isNotEmpty) {
        final Map<String, dynamic>? sig = await widget.api.teacherSignature(uid);
        final String? url =
            sig?['signatureDataUrl']?.toString() ?? sig?['signatureUrl']?.toString();
        if (mounted && url != null && url.isNotEmpty) {
          setState(() => _settingsTeacherSignature = url);
        }
      }
    } catch (_) {}
    try {
      final dynamic d = await widget.api
          .getRaw('/settings/identity', const <String, dynamic>{});
      final String? name = d is Map<String, dynamic>
          ? (d['directorName'] ?? d['director_name'])?.toString()
          : null;
      if (mounted && name != null && name.isNotEmpty) {
        setState(() => _directorName = name);
      }
    } catch (_) {}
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
  // ═════════════════════════════════════════════════════════════════════════
  // Page 1 — REGISTRE D'APPEL (document standard ministériel, parité web
  // AttendanceRegisterTab l.975-1334) : en-tête document + tableau 5 sem ×
  // 5 j + jours fériés + légende + récapitulatif 6 champs + phrase d'arrêt
  // (4 champs éditables persistés) + signatures Directeur/Titulaire.
  // ═════════════════════════════════════════════════════════════════════════
  Widget _registreView() {
    final bool locked =
        _register?['status']?.toString() == 'SUBMITTED' ||
            _register?['status']?.toString() == 'VALIDATED';
    // ⭐ PARITÉ WEB (l.894-902) : « Soumettre » actif UNIQUEMENT en DRAFT
    //    (l'ancien mobile permettait aussi REJECTED) ; « Enregistrer » reste
    //    actif jusqu'à la VALIDATION (web : Save toujours actif, le backend
    //    fusionne les marques — anti-écrasement l.7449-7470).
    final String status = _register?['status']?.toString() ?? 'DRAFT';
    final bool canSubmit = status == 'DRAFT';
    final bool canSave = status != 'VALIDATED';
    final List<_RegStudent> students = _regStudents;
    final PedaMyClass? cls = _classes
        .where((PedaMyClass c) => (c.classId ?? c.id) == _classId)
        .firstOrNull;
    final String levelCode =
        '${_register?['schoolLevelCode'] ?? cls?.schoolLevelName ?? ''}'.toUpperCase();
    final String title = levelCode.contains('MATERN')
        ? 'REGISTRE D\u2019APPEL MATERNELLE'
        : 'REGISTRE D\u2019APPEL';
    final int garcons = students.where((_RegStudent s) => s.sexe != 'F').length;
    final int filles = students.where((_RegStudent s) => s.sexe == 'F').length;
    return RefreshIndicator(
      onRefresh: _loadRegister,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          // ⭐ PANNEAU UNIQUE : sélecteurs + boutons + document dans UNE carte.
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
                      onPressed: canSave ? () => _saveRegister(context) : null,
                    ),
                    PedaButton(
                      label: 'Soumettre au directeur',
                      icon: Icons.send_outlined,
                      small: true,
                      bg: const Color(0xFF0E9F6E),
                      busy: _busy,
                      onPressed: canSubmit
                          ? () => _submitUnified(context)
                          : null,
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
                // ── En-tête du DOCUMENT (bordure foncée, parité web) ──
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: const Color(0xFF1E293B), width: 1.6),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Center(
                        child: Text(
                          title,
                          style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.5,
                              color: Color(0xFF0F172A)),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              'Mois de ${_monthNames[_month - 1]} $_year   |   '
                              'Nombre de demi-journées : $_demiJournees',
                              style: const TextStyle(
                                  fontSize: 9.5, color: Color(0xFF475569)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Classe : ${cls?.className ?? '—'} — Effectif : '
                        '${students.length} élèves ($garcons G, $filles F)',
                        style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF334155)),
                      ),
                      const SizedBox(height: 10),
                      if (students.isEmpty)
                        const PedaEmptyState(
                          message: 'Aucun élève inscrit dans cette classe.',
                          icon: Icons.people_outline_rounded,
                        )
                      else
                        _absenceGrid(students),
                      if (_holidayDays.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF2F2),
                            border: Border.all(color: const Color(0xFFFECACA)),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              const Text('🎉 JOURS FÉRIÉS DU MOIS',
                                  style: TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.w900,
                                      color: Color(0xFFB91C1C))),
                              const SizedBox(height: 5),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: <Widget>[
                                  for (final int h in _holidayDays)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 7, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        border: Border.all(
                                            color: const Color(0xFFFECACA)),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        '🎉 ${h.toString().padLeft(2, '0')}/${_month.toString().padLeft(2, '0')}',
                                        style: const TextStyle(
                                            fontSize: 9,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFFB91C1C)),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      // ── Légende (labels EXACTS du web l.1140-1146) ──
                      Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        children: <Widget>[
                          _legend('·', 'Présent', const Color(0xFF64748B)),
                          _legend('−', 'Absent le matin (1 demi-jour)',
                              const Color(0xFFB45309)),
                          _legend('│', 'Absent l\u2019après-midi (1 demi-jour)',
                              const Color(0xFFB45309)),
                          _legend('+', 'Absent toute la journée (2 demi-jours)',
                              const Color(0xFFB91C1C)),
                          _legend('—', 'Hors mois', const Color(0xFF94A3B8)),
                          _legend('🎉', 'Jour férié', const Color(0xFFB45309)),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _registerRecap(students),
                const SizedBox(height: 10),
                // ── Phrase d'arrêt — 4 champs éditables PERSISTÉS (web l.1184-1219) ──
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    border: Border.all(color: const Color(0xFFCBD5E1)),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Arrêté ce registre d\u2019appel ce jour :',
                        style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF1E293B)),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: PedaField(
                              label: 'Date d\u2019arrêt',
                              controller: _arreteDateCtrl,
                              enabled: !locked,
                              hint: 'jj/mm/aaaa',
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: PedaField(
                              label: 'Heure',
                              controller: _arreteHeureCtrl,
                              enabled: !locked,
                              hint: 'HH:mm',
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: PedaField(
                              label: 'Effectif filles du jour',
                              controller: _effFillesCtrl,
                              enabled: !locked,
                              hint: '0',
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: PedaField(
                              label: 'Effectif garçons du jour',
                              controller: _effGarconsCtrl,
                              enabled: !locked,
                              hint: '0',
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                _registerSignatures(locked),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Signatures — résolution AUTOMATIQUE comme le web (l.1221-1333) :
  /// signature + cachet du directeur (Paramètres direction, résolus par
  /// niveau), signature du titulaire (« Ma signature numérique »),
  /// dessin manuel en repli (persisté dans le registre — web SignatureCanvas
  /// l.1238-1244/1286-1292). Badges « Signé » / « En attente » + chip
  /// « auto — Paramètres » comme le web (l.1208-1219).
  Widget _registerSignatures(bool locked) {
    final String? directorSig = _sigDirector ??
        _officialSeals?['directorSignature']?.toString();
    final String? stamp = _officialSeals?['stampCircular']?.toString() ??
        _officialSeals?['stampRectangular']?.toString();
    final String? teacherSig =
        _sigTeacher ?? _settingsTeacherSignature;
    final bool directorAuto = _sigDirector == null &&
        (_officialSeals?['directorSignature']?.toString() ?? '').isNotEmpty;
    final bool teacherAuto =
        _sigTeacher == null && (_settingsTeacherSignature ?? '').isNotEmpty;
    Future<void> draw(bool isDirector) async {
      final GlobalKey<PedaSignaturePadState> padKey =
          GlobalKey<PedaSignaturePadState>();
      final String? result = await showDialog<String>(
        context: context,
        builder: (BuildContext ctx) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: Text(
              isDirector
                  ? 'Signature du Directeur'
                  : 'Signature du Titulaire',
              style: const TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w900)),
          content: SingleChildScrollView(
            child: PedaSignaturePad(
              key: padKey,
              width: 300,
              height: 130,
              initial: isDirector ? _sigDirector : _sigTeacher,
            ),
          ),
          actions: <Widget>[
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Annuler')),
            TextButton(
              onPressed: () async {
                final String? data = await padKey.currentState?.export();
                if (!ctx.mounted) return;
                Navigator.pop(ctx, data);
              },
              child: const Text('Valider',
                  style: TextStyle(fontWeight: FontWeight.w900)),
            ),
          ],
        ),
      );
      if (result == null || !mounted) return;
      setState(() {
        if (isDirector) {
          _sigDirector = result;
        } else {
          _sigTeacher = result;
        }
      });
    }
    Widget sigBox(String? dataUrl, {bool showStamp = false, bool auto = false, required bool isDirector}) {
      final Widget body;
      if (dataUrl != null && dataUrl.isNotEmpty) {
        body = Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFF6EE7B7), width: 1.6),
            color: const Color(0xFFECFDF5),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            children: <Widget>[
              for (final String part in <String>[
                if (dataUrl.startsWith('data:image') || dataUrl.startsWith('http')) dataUrl,
                if (showStamp && stamp != null && stamp.isNotEmpty) stamp,
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: pedaImageFromDataUrl(part, height: 64),
                ),
            ],
          ),
        );
      } else {
        body = Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
          decoration: BoxDecoration(
            border: Border.all(
                color: const Color(0xFFCBD5E1),
                width: 1.2,
                style: BorderStyle.solid),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            children: <Widget>[
              const Text(
                'Signature en attente',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 9, color: Color(0xFF94A3B8)),
              ),
              if (!locked) ...<Widget>[
                const SizedBox(height: 6),
                PedaButton(
                  label: '✍️ Dessiner',
                  icon: Icons.edit_outlined,
                  small: true,
                  onPressed: () => draw(isDirector),
                ),
              ],
            ],
          ),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          body,
          const SizedBox(height: 5),
          Row(children: <Widget>[
            PedaStatusBadge(
              label: dataUrl != null && dataUrl.isNotEmpty ? 'Signé' : 'En attente',
              bg: dataUrl != null && dataUrl.isNotEmpty
                  ? const Color(0xFFDCFCE7)
                  : const Color(0xFFF1F5F9),
              fg: dataUrl != null && dataUrl.isNotEmpty
                  ? const Color(0xFF166534)
                  : const Color(0xFF64748B),
            ),
            if (auto) ...<Widget>[
              const SizedBox(width: 6),
              const PedaStatusBadge(
                label: 'auto — Paramètres',
                bg: Color(0xFFEFF6FF),
                fg: Color(0xFF1D4ED8),
              ),
            ],
            if (!locked && dataUrl != null && dataUrl.isNotEmpty && !auto) ...<Widget>[
              const Spacer(),
              InkWell(
                onTap: () => setState(() {
                  if (isDirector) {
                    _sigDirector = null;
                  } else {
                    _sigTeacher = null;
                  }
                }),
                child: const Text('Effacer',
                    style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFFDC2626))),
              ),
            ],
          ]),
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text('Le Directeur / La Directrice',
                  style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF1E293B))),
              Text(
                _officialSeals?['directorName']?.toString() ??
                    _directorName ??
                    'Nom du directeur',
                style: const TextStyle(
                    fontSize: 9, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 6),
              sigBox(directorSig, showStamp: true, auto: directorAuto, isDirector: true),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text('Le Titulaire de la classe',
                  style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF1E293B))),
              Text(
                '${widget.profile?.teacherName ?? 'Nom du titulaire'}',
                style: const TextStyle(
                    fontSize: 9, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 6),
              sigBox(teacherSig, auto: teacherAuto, isDirector: false),
            ],
          ),
        ),
      ],
    );
  }

  int get _demiJournees {
    // ⭐ 2026-12-14 — PARITÉ WEB (calculateDemiJourneesMois l.94-109) :
    //    Lun/Mar/Jeu/Ven = 2, MERCREDI = 1, week-ends et fériés exclus.
    final int daysInMonth = DateTime(_year, _month + 1, 0).day;
    int count = 0;
    for (int d = 1; d <= daysInMonth; d++) {
      final int wd = DateTime(_year, _month, d).weekday;
      if (wd <= 5 && !_holidayDays.contains(d)) count += wd == 3 ? 1 : 2;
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

  /// ⭐ 2026-12-15 — PARITÉ WEB/BACKEND STRICTE (getCellDate web l.143-164 =
  ///    computeMonthCells API l.7420-7442) : la SEMAINE 1 commence au PREMIER
  ///    jour ouvré du mois (même un mercredi) ; on passe à la semaine suivante
  ///    à la transition VENDREDI → LUNDI ; week-ends ignorés. L'ANCIEN code
  ///    (lundi calendaire) laissait la semaine 1 vide quand le mois démarre
  ///    un samedi/dimanche et REPOUSSAIT les derniers jours hors de la grille
  ///    → marques (semaine, jour) désalignées du web et du backend.
  List<List<int?>> _buildWeeks() {
    final List<List<int?>> weeks = <List<int?>>[
      for (int w = 0; w < 5; w++) <int?>[for (int d = 0; d < 5; d++) null],
    ];
    final int total = DateTime(_year, _month + 1, 0).day;
    int currentWeek = 1;
    int lastDow = -1;
    for (int day = 1; day <= total; day++) {
      final int dow = DateTime(_year, _month, day).weekday; // 1=lun … 5=ven
      if (dow < 1 || dow > 5) continue; // week-ends ignorés
      if (lastDow == 5 && dow == 1) currentWeek++;
      if (currentWeek > 5) continue;
      weeks[currentWeek - 1][dow - 1] = day;
      lastDow = dow;
    }
    return weeks;
  }

  // ═════════════════════════════════════════════════════════════════════════
  // ⭐ 2026-12-15 — TABLEAU STANDARD DU MINISTÈRE (réplique EXACTE du web
  //    AttendanceRegisterTab l.996-1119) : N° | Nom et prénom | Sexe |
  //    « Indication des absences pour chaque jour de classe (5 semaines ×
  //    5 jours) » (S1..S5, sous-en-tête L M M J V + n° du jour) | Motif des
  //    absences | Total présences possibles | Total absences | Total
  //    présence effectif | Observation. Élèves triés alphabétiquement, N°
  //    séquentiel, cellules hors mois grisées « — », fériés « 🎉 », marques
  //    colorées (− matin / │ après-midi / + journée), lecture seule comme
  //    le web (la saisie passe par « Faire l'appel »).
  // ═════════════════════════════════════════════════════════════════════════
  static const double _kWNo = 36;
  static const double _kWNom = 156;
  static const double _kWSexe = 38;
  static const double _kWDay = 34;
  static const double _kWMotif = 118;
  static const double _kWTotal = 56;
  static const double _kWObs = 118;

  static const List<String> _kDayInitials = <String>['L', 'M', 'M', 'J', 'V'];

  String _cellDateStr(int dom) =>
      '$_year-${_month.toString().padLeft(2, '0')}-${dom.toString().padLeft(2, '0')}';

  String _weekRangeLabel(List<int?> week) {
    final List<int> days = week.whereType<int>().toList();
    if (days.isEmpty) return '';
    // Format web getWeekDateRanke l.184 : « 01/12 → 05/12 ».
    return '${days.first.toString().padLeft(2, '0')}/${_month.toString().padLeft(2, '0')}'
        ' → ${days.last.toString().padLeft(2, '0')}/${_month.toString().padLeft(2, '0')}';
  }

  Widget _th(String label,
      {double? width, double fontSize = 8, Color color = HelmPalette.graphite700}) {
    final Widget t = Text(
      label,
      textAlign: TextAlign.center,
      maxLines: label.length > 18 ? 2 : 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
          fontSize: fontSize, fontWeight: FontWeight.w900, color: color),
    );
    return Container(
      width: width,
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
      ),
      alignment: Alignment.center,
      child: t,
    );
  }

  /// En-tête 3 niveaux du tableau ministériel (row-span simulés par
  /// colonnes fixes haute = 3 lignes d'en-tête).
  Widget _registerHeader(List<List<int?>> weeks) {
    const double h3 = 88; // hauteur des 3 lignes d'en-tête
    Widget fixed(String label, double w) => Container(
          width: w,
          height: h3,
          decoration: BoxDecoration(
            color: const Color(0xFFF1F5F9),
            border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
          ),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 7.5,
                fontWeight: FontWeight.w900,
                color: HelmPalette.graphite700),
          ),
        );
    return Row(children: <Widget>[
      fixed('N°', _kWNo),
      fixed('Nom et prénom', _kWNom),
      fixed('Sexe', _kWSexe),
      // Bloc 5 semaines × 5 jours (3 lignes empilées).
      Container(
        width: _kWDay * 25,
        height: h3,
        child: Column(children: <Widget>[
          Container(
            height: 32,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            decoration: const BoxDecoration(
              color: Color(0xFFF1F5F9),
              border: Border(
                top: BorderSide(color: Color(0xFFCBD5E1), width: 0.6),
                left: BorderSide(color: Color(0xFFCBD5E1), width: 0.6),
                right: BorderSide(color: Color(0xFFCBD5E1), width: 0.6),
                bottom: BorderSide(color: Color(0xFFCBD5E1), width: 0.6),
              ),
            ),
            child: Text(
              'Indication des absences pour chaque jour de classe '
              '(5 semaines × 5 jours)',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 7.5,
                  fontWeight: FontWeight.w900,
                  color: HelmPalette.graphite700),
            ),
          ),
          // S1..S5 + plages de dates.
          Row(children: <Widget>[
            for (int w = 0; w < 5; w++)
              Container(
                width: _kWDay * 5,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Text('S${w + 1}',
                        style: const TextStyle(
                            fontSize: 7.5,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF334155))),
                    Text(_weekRangeLabel(weeks[w]),
                        style: const TextStyle(
                            fontSize: 6, color: Color(0xFF94A3B8))),
                  ],
                ),
              ),
          ]),
          // Initiales des jours + n° du jour.
          Row(children: <Widget>[
            for (int w = 0; w < 5; w++)
              for (int d = 0; d < 5; d++)
                Container(
                  width: _kWDay,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: weeks[w][d] == null
                        ? const Color(0xFFE2E8F0)
                        : const Color(0xFFF8FAFC),
                    border:
                        Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Text(_kDayInitials[d],
                          style: TextStyle(
                              fontSize: 7,
                              fontWeight: FontWeight.w900,
                              color: weeks[w][d] == null
                                  ? const Color(0xFFCBD5E1)
                                  : const Color(0xFF64748B))),
                      Text(weeks[w][d] == null ? '—' : '${weeks[w][d]}',
                          style: const TextStyle(
                              fontSize: 6, color: Color(0xFF94A3B8))),
                    ],
                  ),
                ),
          ]),
        ]),
      ),
      fixed('Motif des absences', _kWMotif),
      fixed('Total présences possibles', _kWTotal),
      fixed('Total absences', _kWTotal),
      fixed('Total présence effectif', _kWTotal),
      fixed('Observation', _kWObs),
    ]);
  }

  /// Cellule d'absence (lecture seule — saisie par « Faire l'appel »).
  Widget _absenceCell(_RegStudent s, int week, int day, int? dom) {
    if (dom == null) {
      return Container(
        width: _kWDay,
        height: 30,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xFFE2E8F0),
          border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
        ),
        child: const Text('—',
            style: TextStyle(fontSize: 8, color: Color(0xFF94A3B8))),
      );
    }
    if (_holidayDays.contains(dom)) {
      return Container(
        width: _kWDay,
        height: 30,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xFFFEF2F2),
          border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
        ),
        child: const Text('🎉', style: TextStyle(fontSize: 10)),
      );
    }
    // ⭐ PARITÉ BACKEND (pedagogical-space.service l.2186-2212) : les marques
    //    stockées sont ASCII « - » (matin) / « | » (après-midi) / « + » (journée)
    //    / « E » (excusé) — les glyphes « −  │ » ne sont que du rendu. Les
    //    anciennes marques Unicode mobiles sont encore COLORÉES (lecture).
    final String mark = _displayMark(s.absences[(week, day)] ?? '');
    const Map<String, Color> bgs = <String, Color>{
      '−': Color(0xFFFEF3C7),
      '│': Color(0xFFFEF3C7),
      '+': Color(0xFFFEE2E2),
      'E': Color(0xFFEDE9FE),
    };
    const Map<String, Color> fgs = <String, Color>{
      '−': Color(0xFFB45309),
      '│': Color(0xFFB45309),
      '+': Color(0xFFB91C1C),
      'E': Color(0xFF6D28D9),
      '·': Color(0xFF94A3B8),
    };
    return Container(
      width: _kWDay,
      height: 30,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bgs[mark] ?? Colors.white,
        border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
      ),
      child: Text(
          mark.isEmpty ? '·' : mark,
          style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w900,
              color: fgs[mark] ?? const Color(0xFF94A3B8))),
    );
  }

  /// Glyphes d'affichage : ASCII stocké → symbole visuel (comme le web
  /// l.1056-1068). Les marques Unicode héritées passent telles quelles.
  static String _displayMark(String raw) {
    switch (raw) {
      case '-':
        return '−';
      case '|':
        return '│';
      default:
        return raw;
    }
  }

  /// Champ texte de cellule (Motif / Observation) — édition par dialogue,
  /// comme les inputs du web.
  Widget _textCell(_RegStudent s, {required bool isMotif}) {
    final String v = isMotif ? s.motif : s.observation;
    final double w = isMotif ? _kWMotif : _kWObs;
    return InkWell(
      onTap: () => isMotif ? _editMotif(s) : _editObservation(s),
      child: Container(
        width: w,
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 3),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
        ),
        child: Text(
          v.isEmpty ? '—' : v,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              fontSize: 7.5,
              fontWeight: FontWeight.w600,
              color: v.isEmpty
                  ? const Color(0xFFCBD5E1)
                  : HelmPalette.graphite700),
        ),
      ),
    );
  }

  Widget _numCell(String v,
      {Color color = HelmPalette.graphite900, Color bg = const Color(0xFFF8FAFC)}) {
    return Container(
      width: _kWTotal,
      height: 30,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
      ),
      child: Text(v,
          style: TextStyle(
              fontSize: 8.5, fontWeight: FontWeight.w900, color: color)),
    );
  }

  Widget _absenceGrid(List<_RegStudent> students) {
    final List<List<int?>> weeks = _buildWeeks();
    final double rowH = 30;
    return SizedBox(
      height: 88 + students.length * rowH,
      child:       ZoomableTable(  // ⭐ pinch-zoom
        child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _registerHeader(weeks),
            for (int i = 0; i < students.length; i++)
              ..._registerRow(students[i], i, weeks),
          ],
        ),
      ),
      ),
    );
  }

  List<Widget> _registerRow(_RegStudent s, int idx, List<List<int?>> weeks) {
    final int dj = s.demiJournees > 0 ? s.demiJournees : _demiJournees;
    final int abs = s.absenceCount;
    final Color rowBg = idx.isOdd ? const Color(0xFFF8FAFC) : Colors.white;
    Container cell(Widget child, {double? w, Color? bg}) => Container(
          width: w,
          height: 30,
          decoration: BoxDecoration(
            color: bg ?? rowBg,
            border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
          ),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: child,
        );
    return <Widget>[
      Row(children: <Widget>[
        cell(Text('${idx + 1}',
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 8.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFF475569))), w: _kWNo),
        cell(Align(
          alignment: Alignment.centerLeft,
          child: Text(s.fullName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 8.5,
                  fontWeight: FontWeight.w700,
                  color: HelmPalette.graphite900)),), w: _kWNom),
        cell(Text(s.sexe.isEmpty ? '—' : s.sexe,
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 8.5, fontWeight: FontWeight.w800)), w: _kWSexe),
        for (int w = 0; w < 5; w++)
          for (int d = 0; d < 5; d++) _absenceCell(s, w + 1, d + 1, weeks[w][d]),
        _textCell(s, isMotif: true),
        _numCell('$dj'),
        _numCell('$abs', color: const Color(0xFFDC2626)),
        _numCell('${dj - abs}', color: const Color(0xFF059669)),
        _textCell(s, isMotif: false),
      ]),
    ];
  }

  /// Édition de l'observation (champ distinct du motif — parité web).
  Future<void> _editObservation(_RegStudent s) async {
    final TextEditingController ctrl =
        TextEditingController(text: s.observation);
    final String? v = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text('Observation — ${s.fullName}',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: const TextStyle(fontSize: 13),
          decoration: const InputDecoration(
            hintText: 'Ex. élève transféré…',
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
    if (v != null) setState(() => s.observation = v.trim());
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
          _recapRow('% présences', '${pctPresence.toStringAsFixed(2)}%'),
          _recapRow('% absences', '${pctAbsence.toStringAsFixed(2)}%'),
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
  // ═════════════════════════════════════════════════════════════════════════
  // PAGE 2 — ÉVALUATION MENSUELLE (réplique EXACTE du web
  // MonthlyEvaluationTab l.838-1181 — tableau standard du ministère) :
  // N° | Nom et prénom | Sexe | Présence (P/A) | matières (CM /18 · CP /2 ·
  // Total au primaire — TS/S/PS en maternelle) | Total gén. | Rang |
  // Seuil fixé | Seuil atteint Oui/Non | (Appréciation globale maternelle) |
  // Observation + RÉCAPITULATIF G/F/Total.
  // Regroupement identique au web : classId × evaluationType × period ×
  // start × end ; notes par GET /institutional-exams/grades/evaluation/:id.
  // ═════════════════════════════════════════════════════════════════════════
  List<Map<String, dynamic>> _monthEvaluations() {
    final String mm = _month.toString().padLeft(2, '0');
    return _evaluations.where((Map<String, dynamic> e) {
      final dynamic d = e['evaluationDate'] ?? e['examDate'] ??
          e['startDate'] ?? e['date'] ?? e['createdAt'];
      return d is String && d.length >= 7 && d.substring(5, 7) == mm;
    }).toList();
  }

  Map<String, List<Map<String, dynamic>>> _groupEvaluations() {
    final Map<String, List<Map<String, dynamic>>> groups =
        <String, List<Map<String, dynamic>>>{};
    for (final Map<String, dynamic> ev in _monthEvaluations()) {
      final String key =
          '${ev['classId'] ?? ''}__${(ev['evaluationType'] is Map<String, dynamic> ? (ev['evaluationType'] as Map<String, dynamic>)['id'] : ev['evaluationTypeId']) ?? ''}__${(ev['period'] is Map<String, dynamic> ? (ev['period'] as Map<String, dynamic>)['id'] : ev['periodId']) ?? ''}__${ev['startDate'] ?? ev['evaluationDate'] ?? ''}__${ev['endDate'] ?? ''}';
      groups.putIfAbsent(key, () => <Map<String, dynamic>>[]).add(ev);
    }
    return groups;
  }

  String _formatRang(int rang, String gender) {
    if (rang <= 0) return '—';
    if (rang == 1) return gender.toUpperCase() == 'F' ? '1ère' : '1er';
    return '${rang}ème';
  }

  /// Appréciation globale maternelle (GradingSheet l.249-269).
  String _appreciationGlobale(List<Map<String, dynamic>> scores) {
    int ts = 0, s = 0, total = 0;
    for (final Map<String, dynamic> sc in scores) {
      final String? code = sc['qualitativeCode']?.toString();
      if (sc['isAbsent'] == true || code == null || code.isEmpty) continue;
      total++;
      if (code == 'TS') {
        ts++;
      } else if (code == 'S') {
        s++;
      }
    }
    if (total == 0) return '—';
    if (ts > total / 2) return 'Très Satisfaisant';
    if ((ts + s) >= total / 2) return 'Satisfaisant';
    return 'Peu Satisfaisant';
  }

  Widget _evaluationView() {
    final Map<String, List<Map<String, dynamic>>> groups = _groupEvaluations();
    return RefreshIndicator(
      onRefresh: _loadRegister,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          PedaPanel(
            title:
                'Évaluation mensuelle — ${_monthNames[_month - 1]} $_year',
            trailing: _statusBadge(_register?['status']?.toString() ?? 'DRAFT'),
            controls: _selectorsBar(),
            child: groups.isEmpty
                ? Column(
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
                        '1. L\u2019administration crée une évaluation dans Module '
                        'Examen → Évaluations.\n'
                        '2. L\u2019enseignant saisit les notes dans Module Examen '
                        '→ Saisie des notes.\n'
                        '3. L\u2019enseignant clique sur « Valider » pour valider '
                        'sa saisie.\n'
                        '4. L\u2019évaluation validée apparaît ici automatiquement '
                        'pour signature et soumission au directeur.',
                        style: TextStyle(
                            fontSize: 11,
                            height: 1.5,
                            color: HelmPalette.graphite500),
                      ),
                    ],
                  )
                : Column(
                    children: <Widget>[
                      for (final List<Map<String, dynamic>> group in groups.values)
                        _evaluationTable(group),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  /// Rang global du groupe (tri décroissant du total — web l.928-949).
  int _rangOf(Map<String, Map<String, dynamic>> row,
      List<Map<String, Map<String, dynamic>>> rows, bool isMaternelle) {
    int totalOf(Map<String, Map<String, dynamic>> r) {
      int t = 0;
      for (final Map<String, dynamic> sc in r.values) {
        if (sc['isAbsent'] == true) continue;
        if (isMaternelle) {
          t += switch ('${sc['qualitativeCode'] ?? ''}') {
            'TS' => 3,
            'S' => 2,
            'PS' => 1,
            _ => 0,
          };
        } else {
          t += ((sc['cm'] as num?)?.toInt() ?? 0) +
              ((sc['cp'] as num?)?.toInt() ?? 0);
        }
      }
      return t;
    }

    final List<int> totals = <int>[for (final Map<String, Map<String, dynamic>> r in rows) totalOf(r)];
    totals.sort((int a, int b) => b - a);
    final int mine = totalOf(row);
    return totals.indexOf(mine) + 1;
  }

  Widget _evaluationTable(List<Map<String, dynamic>> group) {
    final bool isMaternelle =
        '${_classes.where((PedaMyClass c) => (c.classId ?? c.id) == _classId).firstOrNull?.schoolLevelName ?? _register?['schoolLevelCode'] ?? ''}'
            .toUpperCase()
            .contains('MATERN');
    final Map<String, dynamic> first = group.first;
    final String type = (first['evaluationType'] is Map<String, dynamic>
            ? (first['evaluationType'] as Map<String, dynamic>)['name']
            : null) ??
        first['evaluationTypeName']?.toString() ??
        'Évaluation';
    final String period = (first['period'] is Map<String, dynamic>
            ? (first['period'] as Map<String, dynamic>)['name']
            : null) ??
        first['periodName']?.toString() ??
        '${_monthNames[_month - 1]} $_year';
    final List<Map<String, dynamic>> subjectEvals = <Map<String, dynamic>>[
      for (final Map<String, dynamic> ev in group)
        if ((ev['subject'] is Map<String, dynamic>
                ? (ev['subject'] as Map<String, dynamic>)['name']
                : ev['subjectName']) !=
            null)
          ev,
    ];
    // ── Notes par évaluation ──
    final Map<String, Map<String, Map<String, dynamic>>> rows =
        <String, Map<String, Map<String, dynamic>>>{}; // studentId → subjectId → score
    final Map<String, Map<String, dynamic>> meta =
        <String, Map<String, dynamic>>{}; // studentId → studentName/gender
    for (final Map<String, dynamic> ev in subjectEvals) {
      final String subjectId = (ev['subject'] is Map<String, dynamic>
              ? (ev['subject'] as Map<String, dynamic>)['id']
              : ev['subjectId']) ??
          ev['id']?.toString() ??
          '';
      // Grades chargés à la demande + mémorisés.
      final List<Map<String, dynamic>> gradeRows =
          _gradesCache[ev['id']?.toString() ?? ''] ?? const <Map<String, dynamic>>[];
      for (final Map<String, dynamic> g in gradeRows) {
        final String sid = '${g['studentId'] ?? g['student']?['id'] ?? ''}';
        meta[sid] ??= <String, dynamic>{
          'studentName': g['studentName']?.toString() ?? '',
          'gender': '${g['gender'] ?? ''}',
        };
        rows.putIfAbsent(sid, () => <String, Map<String, dynamic>>{});
        rows[sid]![subjectId] = g;
      }
    }
    final List<String> studentIds = meta.keys.toList()
      ..sort((String a, String b) =>
          '${(meta[a] ?? const <String, dynamic>{})['studentName']}'
              .toLowerCase()
              .compareTo(
                  '${(meta[b] ?? const <String, dynamic>{})['studentName']}'
                      .toLowerCase()));
    final bool allValidated = group.every((Map<String, dynamic> e) =>
        e['status'] == 'VALIDATED' || e['status'] == 'LOCKED');
    final bool allSubmitted = group.every((Map<String, dynamic> e) =>
        <String>['SUBMITTED', 'VALIDATED', 'LOCKED'].contains(e['status']));
    final (String, Color, Color) badge = allValidated
        ? ('Validée par l\u2019administration — Notes verrouillées',
            const Color(0xFFD1FAE5), const Color(0xFF047857))
        : allSubmitted
            ? ('Soumise au directeur — En attente de validation',
                const Color(0xFFEDE9FE), const Color(0xFF5B21B6))
            : ('Validée par l\u2019enseignant — Prête à signer',
                const Color(0xFFD1FAE5), const Color(0xFF047857));
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFF1E293B), width: 1.6),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  first['title']?.toString() ??
                      'ÉVALUATION MENSUELLE — $type',
                  style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0F172A)),
                ),
              ),
              PedaStatusBadge(
                  label: badge.$1.length > 42
                      ? badge.$1.substring(0, 42)
                      : badge.$1,
                  bg: badge.$2,
                  fg: badge.$3),
            ],
          ),
          Text(
            'Classe : ${_classes.where((PedaMyClass c) => (c.classId ?? c.id) == _classId).firstOrNull?.className ?? '—'} — $period',
            style: const TextStyle(fontSize: 9.5, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 6),
          Center(
            child: PedaButton(
              label: 'Export PDF',
              icon: Icons.picture_as_pdf_outlined,
              small: true,
              bg: const Color(0xFFBE123C),
              onPressed: () => _exportEvaluationPdf(context, first),
            ),
          ),
          const SizedBox(height: 6),
          // ⭐ 2026-12-16 — PARITÉ WEB (l.800-845) : bandeau d'état du groupe —
          //    soumis / validé / signature requise avant soumission unifiée.
          _evalStateBanner(group),
          const SizedBox(height: 6),
          const SizedBox(height: 4),
          const Text(
            'NB : Pour chaque épreuve, l\u2019élève évalué(e) n\u2019aura de bonus de '
            'perfectionnement que lorsqu\u2019il(elle) aura atteint la maîtrise '
            'minimale fixée.',
            style: TextStyle(
                fontSize: 8.5,
                fontStyle: FontStyle.italic,
                color: Color(0xFF475569)),
          ),
          const SizedBox(height: 8),
          if (studentIds.isEmpty)
            const Text('Aucune note saisie.',
                style: TextStyle(
                    fontSize: 10,
                    fontStyle: FontStyle.italic,
                    color: HelmPalette.graphite500))
          else
            _evalTableRows(studentIds, meta, rows, subjectEvals, isMaternelle),
          const SizedBox(height: 10),
          _evalRecap(studentIds, meta, rows, subjectEvals, isMaternelle),
          // ⭐ 2026-12-16 — PARITÉ WEB (l.1183-1268) : signatures du groupe —
          //    Titulaire (dessinable) + Directeur (après validation).
          const SizedBox(height: 12),
          _evalSignatureBlock(group, type, period),
        ],
      ),
    );
  }

  /// ⭐ 2026-12-16 — PARITÉ WEB (l.800-845) : bandeau d'état du groupe
  ///    (soumis / validé / signature requise avant soumission unifiée).
  Widget _evalStateBanner(List<Map<String, dynamic>> group) {
    final List<String> statuses = <String>[
      for (final Map<String, dynamic> e in group)
        if ('${e['status'] ?? ''}'.toUpperCase() != 'CANCELLED')
          '${e['status'] ?? ''}'.toUpperCase(),
    ];
    final bool allSubmitted = statuses.isNotEmpty &&
        statuses.every((String s) =>
            s == 'SUBMITTED' || s == 'VALIDATED' || s == 'LOCKED');
    final bool allValidated = statuses.isNotEmpty &&
        statuses.every((String s) => s == 'VALIDATED' || s == 'LOCKED');
    final String message = allSubmitted
        ? 'Cette évaluation a été soumise au directeur.'
        : allValidated
            ? 'Cette évaluation a été validée par l\u2019administration.'
            : 'Vous devez signer avant de soumettre au directeur.';
    final Color fg = allValidated
        ? const Color(0xFF166534)
        : const Color(0xFF92400E);
    // ⭐ PARITÉ WEB (l.833-842) : indicateur de préparation à la soumission
    //    unifiée (bouton unifié en haut du registre d'appel).
    final String? hint = (!allSubmitted && !allValidated)
        ? '⚠ Signature requise avant soumission (bouton unifié en haut)'
        : null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: const Color(0xFFFDE68A)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.error_outline_rounded,
                  size: 14, color: const Color(0xFFD97706)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: fg),
                ),
              ),
            ],
          ),
          if (hint != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                hint,
                style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFB45309)),
              ),
            ),
        ],
      ),
    );
  }

  /// ⭐ 2026-12-16 — PARITÉ WEB (l.1183-1268) : signatures du groupe —
  ///    « Le Titulaire de la classe » (dessinable, badge « Signé », effaçable)
  ///    + « Le Directeur / La Directrice » (après validation uniquement).
  Widget _evalSignatureBlock(
      List<Map<String, dynamic>> group, String type, String period) {
    final String key = '$type|$period';
    final List<String> statuses = <String>[
      for (final Map<String, dynamic> e in group)
        if ('${e['status'] ?? ''}'.toUpperCase() != 'CANCELLED')
          '${e['status'] ?? ''}'.toUpperCase(),
    ];
    final bool allSubmitted = statuses.isNotEmpty &&
        statuses.every((String s) =>
            s == 'SUBMITTED' || s == 'VALIDATED' || s == 'LOCKED');
    final bool allValidated = statuses.isNotEmpty &&
        statuses.every((String s) => s == 'VALIDATED' || s == 'LOCKED');
    final bool readOnly = allSubmitted || allValidated;
    final String? sig = _evalSignatures[key];

    Future<void> drawSignature() async {
      final GlobalKey<PedaSignaturePadState> padKey =
          GlobalKey<PedaSignaturePadState>();
      final String? result = await showDialog<String>(
        context: context,
        builder: (BuildContext ctx) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: const Text('Signature du Titulaire',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900)),
          content: SingleChildScrollView(
            child: PedaSignaturePad(
              key: padKey,
              width: 300,
              height: 130,
              initial: sig,
            ),
          ),
          actions: <Widget>[
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Annuler')),
            TextButton(
              onPressed: () async {
                final String? data = await padKey.currentState?.export();
                if (!ctx.mounted) return;
                Navigator.pop(ctx, data);
              },
              child: const Text('Valider',
                  style: TextStyle(fontWeight: FontWeight.w900)),
            ),
          ],
        ),
      );
      if (result == null || !mounted) return;
      setState(() => _evalSignatures[key] = result);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // ── Titulaire ──
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text('Le Titulaire de la classe',
                      style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF1E293B))),
                  Text(
                    '${widget.profile?.teacherName ?? 'Nom du titulaire'} — Signature',
                    style: const TextStyle(
                        fontSize: 9, color: Color(0xFF64748B)),
                  ),
                  if (sig != null && sig.isNotEmpty)
                    Container(
                      margin: const EdgeInsets.only(top: 6),
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        border: Border.all(
                            color: const Color(0xFF6EE7B7), width: 1.6),
                        color: const Color(0xFFECFDF5),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: pedaImageFromDataUrl(sig, height: 56),
                    )
                  else
                    InkWell(
                      onTap: readOnly ? null : drawSignature,
                      child: Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(top: 6),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: const Color(0xFFCBD5E1),
                              width: 1.2,
                              style: BorderStyle.solid),
                          color: const Color(0xFFF8FAFC),
                        ),
                        child: Text(
                          readOnly
                              ? 'Signature verrouillée (document soumis/validé)'
                              : '✍️ Dessiner la signature',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: readOnly
                                  ? const Color(0xFF94A3B8)
                                  : HelmPalette.navy700),
                        ),
                      ),
                    ),
                  if (sig != null &&
                      sig.isNotEmpty &&
                      !readOnly) ...<Widget>[
                    const SizedBox(height: 4),
                    InkWell(
                      onTap: () => setState(() => _evalSignatures[key] = null),
                      child: const Text('Effacer la signature',
                          style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFE11D48))),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            // ── Directeur ──
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text('Le Directeur / La Directrice',
                      style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF1E293B))),
                  Text(
                    _officialSeals?['directorName']?.toString() ??
                        _directorName ??
                        'Nom du directeur',
                    style: const TextStyle(
                        fontSize: 9, color: Color(0xFF64748B)),
                  ),
                  const SizedBox(height: 6),
                  if ((allValidated &&
                      ((_officialSeals?['directorSignature'] ?? '')
                              .toString()
                              .isNotEmpty)))
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        border: Border.all(
                            color: const Color(0xFF6EE7B7), width: 1.6),
                        color: const Color(0xFFECFDF5),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: pedaImageFromDataUrl(
                          (_officialSeals?['directorSignature'] ?? '')
                              .toString(),
                          height: 56),
                    )
                  else
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: const Color(0xFFE2E8F0),
                            width: 1.2,
                            style: BorderStyle.solid),
                        color: const Color(0xFFF8FAFC),
                      ),
                      child: const Text(
                        'La signature du directeur sera apposée après validation',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 9.5,
                            fontStyle: FontStyle.italic,
                            color: Color(0xFF94A3B8)),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _evalTableRows(
      List<String> studentIds,
      Map<String, Map<String, dynamic>> meta,
      Map<String, Map<String, Map<String, dynamic>>> rows,
      List<Map<String, dynamic>> subjectEvals,
      bool isMaternelle) {
    const double kWNo = 32, kWNom = 148, kWSexe = 34, kWPres = 44;
    const double kWCm = 44, kWCp = 40, kWTotal = 46;
    const double kWTotalG = 50, kWRang = 46, kWSeuil = 44, kWOui = 30;
    const double kWApp = 104, kWObs = 120;
    Widget th(String label, double w, {double fs = 7.5}) => Container(
          width: w,
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          decoration: BoxDecoration(
            color: const Color(0xFFF1F5F9),
            border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
          ),
          alignment: Alignment.center,
          child: Text(label,
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: fs,
                  fontWeight: FontWeight.w900,
                  color: const Color(0xFF334155))),
        );
    Widget td(Widget child, double w, {Color bg = Colors.white}) => Container(
          width: w,
          height: 28,
          decoration: BoxDecoration(
            color: bg,
            border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
          ),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: child,
        );
    final List<double> widths = <double>[
      kWNo, kWNom, kWSexe, kWPres,
      for (final _ in subjectEvals)
        isMaternelle ? kWTotal : (kWCm + kWCp + kWTotal),
      if (!isMaternelle) kWTotalG,
      kWRang, kWSeuil,
      kWOui, kWOui,
      if (isMaternelle) kWApp,
      kWObs,
    ];
    final double totalW = widths.fold<double>(0, (double a, double b) => a + b);
    // En-tête (2 lignes).
    final Widget header = Row(children: <Widget>[
      Container(width: kWNo, height: 56, alignment: Alignment.center,
        decoration: BoxDecoration(color: const Color(0xFFF1F5F9),
          border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6)),
        child: const Text('N°', style: TextStyle(fontSize: 7.5, fontWeight: FontWeight.w900, color: Color(0xFF334155)))),
      Container(width: kWNom, height: 56, alignment: Alignment.center,
        decoration: BoxDecoration(color: const Color(0xFFF1F5F9),
          border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6)),
        child: const Text('Nom et prénom', textAlign: TextAlign.center, style: TextStyle(fontSize: 7.5, fontWeight: FontWeight.w900, color: Color(0xFF334155)))),
      Container(width: kWSexe, height: 56, alignment: Alignment.center,
        decoration: BoxDecoration(color: const Color(0xFFF1F5F9),
          border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6)),
        child: const Text('Sexe', style: TextStyle(fontSize: 7.5, fontWeight: FontWeight.w900, color: Color(0xFF334155)))),
      Container(width: kWPres, height: 56, alignment: Alignment.center,
        decoration: BoxDecoration(color: const Color(0xFFF1F5F9),
          border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6)),
        child: const Text('Présence', style: TextStyle(fontSize: 7.5, fontWeight: FontWeight.w900, color: Color(0xFF334155)))),
      for (final Map<String, dynamic> ev in subjectEvals)
        if (isMaternelle)
          Container(width: kWTotal, height: 56, alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 2),
            decoration: BoxDecoration(color: const Color(0xFFF1F5F9),
              border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6)),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: <Widget>[
              Flexible(child: Text('${(ev['subject'] is Map<String, dynamic> ? (ev['subject'] as Map<String, dynamic>)['name'] : ev['subjectName']) ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontSize: 6.5, fontWeight: FontWeight.w900, color: Color(0xFF334155)))),
              const Text('TS / S / PS', style: TextStyle(fontSize: 5.5, color: Color(0xFF94A3B8))),
            ]))
        else
          Row(children: <Widget>[
            Container(width: kWCm + kWCp + kWTotal, height: 24, alignment: Alignment.center,
              decoration: BoxDecoration(color: const Color(0xFFF1F5F9),
                border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6)),
              child: Text('${(ev['subject'] is Map<String, dynamic> ? (ev['subject'] as Map<String, dynamic>)['name'] : ev['subjectName']) ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 6.5, fontWeight: FontWeight.w900, color: Color(0xFF334155)))),
          ]),
      if (!isMaternelle)
        Container(width: kWTotalG, height: 56, alignment: Alignment.center,
          decoration: BoxDecoration(color: const Color(0xFFF1F5F9),
            border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6)),
          child: const Text('Total gén.', style: TextStyle(fontSize: 7.5, fontWeight: FontWeight.w900, color: Color(0xFF334155)))),
      Container(width: kWRang, height: 56, alignment: Alignment.center,
        decoration: BoxDecoration(color: const Color(0xFFF1F5F9),
          border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6)),
        child: const Text('Rang', style: TextStyle(fontSize: 7.5, fontWeight: FontWeight.w900, color: Color(0xFF334155)))),
      Container(width: kWSeuil, height: 56, alignment: Alignment.center,
        decoration: BoxDecoration(color: const Color(0xFFF1F5F9),
          border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6)),
        child: const Text('Seuil fixé', style: TextStyle(fontSize: 7.5, fontWeight: FontWeight.w900, color: Color(0xFF334155)))),
      Container(width: kWOui * 2, height: 24, alignment: Alignment.center,
        decoration: BoxDecoration(color: const Color(0xFFF1F5F9),
          border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6)),
        child: const Text('Seuil atteint', style: TextStyle(fontSize: 7.5, fontWeight: FontWeight.w900, color: Color(0xFF334155)))),
      if (isMaternelle)
        Container(width: kWApp, height: 56, alignment: Alignment.center,
          decoration: BoxDecoration(color: const Color(0xFFF1F5F9),
            border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6)),
          child: const Text('Appréciation globale', textAlign: TextAlign.center, style: TextStyle(fontSize: 7, fontWeight: FontWeight.w900, color: Color(0xFF334155)))),
      Container(width: kWObs, height: 56, alignment: Alignment.center,
        decoration: BoxDecoration(color: const Color(0xFFF1F5F9),
          border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6)),
        child: const Text('Observation', style: TextStyle(fontSize: 7.5, fontWeight: FontWeight.w900, color: Color(0xFF334155)))),
    ]);
    // Sous-en-tête (ligne 2) — primaire : CM/CP/Total × matières + Oui/Non.
    final Widget subHeader = Row(children: <Widget>[
      const SizedBox(width: kWNo + kWNom + kWSexe + kWPres),
      for (final Map<String, dynamic> _ in subjectEvals)
        if (isMaternelle)
          const SizedBox(width: kWTotal)
        else
          Row(children: <Widget>[
            th('CM /18', kWCm), th('CP /2', kWCp), th('Total', kWTotal),
          ]),
      if (!isMaternelle) const SizedBox(width: kWTotalG),
      const SizedBox(width: kWRang + kWSeuil),
      th('Oui', kWOui), th('Non', kWOui),
      if (isMaternelle) const SizedBox(width: kWApp),
      const SizedBox(width: kWObs),
    ]);
    // Corps.
    final List<Widget> bodyRows = <Widget>[];
    for (int i = 0; i < studentIds.length; i++) {
      final String sid = studentIds[i];
      final Map<String, dynamic> m = meta[sid]!;
      final Map<String, Map<String, dynamic>> scores = rows[sid] ?? const <String, Map<String, dynamic>>{};
      final String g = '${m['gender'] ?? ''}'.toUpperCase();
      final String sexe = g.startsWith('F') ? 'F' : (g.startsWith('M') ? 'M' : '');
      bool hasComposed = false;
      double totalGeneral = 0;
      int nbEval = 0;
      for (final Map<String, dynamic> ev in subjectEvals) {
        final String subjectId = (ev['subject'] is Map<String, dynamic>
                ? (ev['subject'] as Map<String, dynamic>)['id']
                : ev['subjectId']) ?? ev['id']?.toString() ?? '';
        final Map<String, dynamic>? sc = scores[subjectId];
        if (sc == null || sc['isAbsent'] == true) continue;
        if (isMaternelle) {
          if ('${sc['qualitativeCode'] ?? ''}'.isNotEmpty) {
            hasComposed = true;
            nbEval++;
          }
        } else if (sc['cm'] != null || sc['cp'] != null) {
          hasComposed = true;
          nbEval++;
          totalGeneral += ((sc['cm'] as num?)?.toDouble() ?? 0) +
              ((sc['cp'] as num?)?.toDouble() ?? 0);
        }
      }
      final double moyenne = nbEval > 0 ? totalGeneral / nbEval : 0;
      final bool seuilAtteint = isMaternelle
          ? <String>['Très Satisfaisant', 'Satisfaisant']
              .contains(_appreciationGlobale(scores.values.toList()))
          : hasComposed && moyenne >= 10;
      final bool seuilNon = isMaternelle
          ? _appreciationGlobale(scores.values.toList()) == 'Peu Satisfaisant'
          : hasComposed && !seuilAtteint;
      final int rang = _rangOf(scores, studentIds.map((String id) => rows[id] ?? const <String, Map<String, dynamic>>{}).toList(), isMaternelle);
      final Color rowBg =
          scores.values.any((Map<String, dynamic> s) => s['isAbsent'] == true)
              ? const Color(0xFFFEF2F2)
              : (i.isOdd ? const Color(0xFFF8FAFC) : Colors.white);
      bodyRows.add(Row(children: <Widget>[
        td(Text('${i + 1}', style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w700, color: Color(0xFF475569))), kWNo, bg: rowBg),
        td(Align(alignment: Alignment.centerLeft, child: Text('${m['studentName']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w700, color: rowBg == const Color(0xFFF8FAFC) ? HelmPalette.graphite900 : HelmPalette.graphite900))), kWNom, bg: rowBg),
        td(Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          decoration: BoxDecoration(
            color: sexe == 'F' ? const Color(0xFFFCE7F3) : const Color(0xFFCFFAFE),
            borderRadius: BorderRadius.circular(5)),
          child: Text(sexe, style: TextStyle(fontSize: 7.5, fontWeight: FontWeight.w900, color: sexe == 'F' ? const Color(0xFFBE185D) : const Color(0xFF0E7490)))), kWSexe, bg: rowBg),
        td(Row(mainAxisAlignment: MainAxisAlignment.center, children: <Widget>[
          Container(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            decoration: BoxDecoration(
              color: scores.values.every((Map<String, dynamic> s) => s['isAbsent'] != true) && scores.isNotEmpty
                  ? const Color(0xFF059669) : const Color(0xFFF3F4F6),
              borderRadius: BorderRadius.circular(4)),
            child: Text('P', style: TextStyle(fontSize: 7.5, fontWeight: FontWeight.w900, color: scores.values.every((Map<String, dynamic> s) => s['isAbsent'] != true) && scores.isNotEmpty ? Colors.white : const Color(0xFF6B7280)))),
          const SizedBox(width: 2),
          Container(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            decoration: BoxDecoration(
              color: scores.isNotEmpty && scores.values.every((Map<String, dynamic> s) => s['isAbsent'] == true)
                  ? const Color(0xFFDC2626) : const Color(0xFFF3F4F6),
              borderRadius: BorderRadius.circular(4)),
            child: Text('A', style: TextStyle(fontSize: 7.5, fontWeight: FontWeight.w900, color: scores.isNotEmpty && scores.values.every((Map<String, dynamic> s) => s['isAbsent'] == true) ? Colors.white : const Color(0xFF6B7280)))),
        ]), kWPres, bg: rowBg),
        for (final Map<String, dynamic> ev in subjectEvals) ...<Widget>[
          if (isMaternelle)
            td(_matCell(scores[(ev['subject'] is Map<String, dynamic> ? (ev['subject'] as Map<String, dynamic>)['id'] : ev['subjectId']) ?? ''], kWTotal), kWTotal, bg: rowBg)
          else ...<Widget>[
            td(_cmCell(scores[(ev['subject'] is Map<String, dynamic> ? (ev['subject'] as Map<String, dynamic>)['id'] : ev['subjectId']) ?? ''], kWCm), kWCm, bg: rowBg),
            td(_cpCell(scores[(ev['subject'] is Map<String, dynamic> ? (ev['subject'] as Map<String, dynamic>)['id'] : ev['subjectId']) ?? ''], kWCp), kWCp, bg: rowBg),
            td(_totalCell(scores[(ev['subject'] is Map<String, dynamic> ? (ev['subject'] as Map<String, dynamic>)['id'] : ev['subjectId']) ?? ''], kWTotal), kWTotal, bg: rowBg),
          ],
        ],
        if (!isMaternelle)
          td(Text(hasComposed ? totalGeneral.toStringAsFixed(2) : '—', style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w900, color: Color(0xFF1D4ED8))), kWTotalG, bg: const Color(0xFFEFF6FF)),
        td(Text(_formatRang(rang, sexe), style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w900, color: Color(0xFF334155))), kWRang, bg: rowBg),
        td(Text(isMaternelle ? 'S' : '10', style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w700, color: Color(0xFF475569))), kWSeuil, bg: rowBg),
        td(Text(seuilAtteint ? '✓' : '', style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: Color(0xFF047857))), kWOui, bg: rowBg),
        td(Text(seuilNon ? '✓' : '', style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: Color(0xFFB91C1C))), kWOui, bg: rowBg),
        if (isMaternelle)
          td(Text(_appreciationGlobale(scores.values.toList()), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 7, fontWeight: FontWeight.w700, color: _appreciationColor(_appreciationGlobale(scores.values.toList())))), kWApp, bg: rowBg),
        (() {
          String? firstSubjectId;
          if (subjectEvals.isNotEmpty) {
            final Map<String, dynamic> ev0 = subjectEvals.first;
            firstSubjectId = (ev0['subject'] is Map<String, dynamic>
                    ? (ev0['subject'] as Map<String, dynamic>)['id']
                    : ev0['subjectId'])
                ?.toString();
          }
          final Map<String, dynamic>? sc0 =
              firstSubjectId == null ? null : scores[firstSubjectId];
          final String obs = sc0 == null
              ? '—'
              : pedaHtmlToPlain(sc0['comment']?.toString() ?? '').trim().isEmpty
                  ? '—'
                  : pedaHtmlToPlain(sc0['comment']?.toString() ?? '');
          return td(Text(obs, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 7.5, color: Color(0xFF475569))), kWObs, bg: rowBg);
        })(),
      ]));
    }
    return     ZoomableTable(  // ⭐ pinch-zoom
      child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[header, subHeader, ...bodyRows],
      ),
    ),
    );
  }

  Color _appreciationColor(String a) => a == 'Très Satisfaisant'
      ? const Color(0xFF059669)
      : a == 'Satisfaisant'
          ? const Color(0xFF2563EB)
          : a == 'Peu Satisfaisant'
              ? const Color(0xFFD97706)
              : const Color(0xFF94A3B8);

  Widget _matCell(Map<String, dynamic>? sc, double w, {Color bg = Colors.white}) {
    final String? code = sc?['qualitativeCode']?.toString();
    if (sc?['isAbsent'] == true) {
      return _plainCell('—', w, const Color(0xFFEF4444), bg);
    }
    if (code == null || code.isEmpty) {
      return _plainCell('—', w, const Color(0xFF94A3B8), bg);
    }
    final Color c = code == 'TS'
        ? const Color(0xFF059669)
        : code == 'S'
            ? const Color(0xFF2563EB)
            : const Color(0xFFD97706);
    return Container(
      width: w,
      height: 28,
      decoration: BoxDecoration(
          color: bg, border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6)),
      alignment: Alignment.center,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(4)),
        child: Text(code,
            style: const TextStyle(
                fontSize: 7.5, fontWeight: FontWeight.w900, color: Colors.white)),
      ),
    );
  }

  Widget _cmCell(Map<String, dynamic>? sc, double w, {Color bg = Colors.white}) {
    if (sc?['isAbsent'] == true) return _plainCell('—', w, const Color(0xFFEF4444), bg);
    final num? v = sc?['cm'] as num?;
    if (v == null) return _plainCell('—', w, const Color(0xFF94A3B8), bg);
    final Color c = v < 10
        ? const Color(0xFFE11D48)
        : v >= 14
            ? const Color(0xFF059669)
            : const Color(0xFF0F172A);
    return _plainCell('$v', w, c, bg, bold: true);
  }

  Widget _cpCell(Map<String, dynamic>? sc, double w, {Color bg = Colors.white}) {
    if (sc?['isAbsent'] == true) return _plainCell('—', w, const Color(0xFFEF4444), bg);
    final num? cm = sc?['cm'] as num?;
    final num? v = sc?['cp'] as num?;
    if (v == null || cm == null || cm < 10) {
      return _plainCell('${v ?? '—'}', w,
          (v == null || cm == null || cm < 10)
              ? const Color(0xFF94A3B8)
              : const Color(0xFF0F172A),
          bg);
    }
    return _plainCell('$v', w, const Color(0xFF0F172A), bg, bold: true);
  }

  Widget _totalCell(Map<String, dynamic>? sc, double w, {Color bg = Colors.white}) {
    if (sc?['isAbsent'] == true) return _plainCell('—', w, const Color(0xFFEF4444), bg);
    final num? cm = sc?['cm'] as num?;
    final num? cp = sc?['cp'] as num?;
    if (cm == null && cp == null) return _plainCell('—', w, const Color(0xFF94A3B8), bg);
    final double t = ((cm ?? 0) + (cp ?? 0)).toDouble();
    return _plainCell(t.toStringAsFixed(2), w, const Color(0xFF0F172A),
        const Color(0xFFF8FAFC), bold: true);
  }

  Widget _plainCell(String v, double w, Color fg, Color bg, {bool bold = false}) {
    return Container(
      width: w,
      height: 28,
      decoration: BoxDecoration(
          color: bg, border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6)),
      alignment: Alignment.center,
      child: Text(v,
          style: TextStyle(
              fontSize: 8.5,
              fontWeight: bold ? FontWeight.w900 : FontWeight.w700,
              color: fg)),
    );
  }

  /// ⭐ Export PDF natif de l'évaluation mensuelle (parité web
  ///    MonthlyEvaluationTab.handleExportPDF) : notes rechargées depuis
  ///    /institutional-exams/grades/evaluation/:id, totaux / rangs / seuils
  ///    comme le web, PDF A4 paysage à en-tête officiel.
  Future<void> _exportEvaluationPdf(
      BuildContext context, Map<String, dynamic> eval) async {
    final String evalId = eval['id']?.toString() ?? '';
    if (evalId.isEmpty) return;
    final PedaMyClass? cls = _classes
        .where((PedaMyClass c) => (c.classId ?? c.id) == _classId)
        .firstOrNull;
    final String className = cls?.className ?? '—';
    final String levelName = '${cls?.schoolLevelName ?? ''}'.toUpperCase();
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
    final String monthLabel = '${_monthNames[_month - 1]} $_year';
    await ExportService.runWithLoader(
      context,
      'Génération du PDF de l\'évaluation…',
      'PDF de l\'évaluation enregistré dans Téléchargements.',
      () async {
        final Map<String, dynamic>? grades = _gradesCache.containsKey(evalId)
            ? <String, dynamic>{'grades': _gradesCache[evalId]}
            : await widget.api.evaluationGrades(evalId);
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
              'Le ${pedaDate(eval['examDate']?.toString() ?? eval['evaluationDate']?.toString() ?? eval['date']?.toString() ?? '')}',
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

  /// Récapitulatif G/F/Total (web computeStats l.384-467 + table l.1134-1181).
  Widget _evalRecap(
      List<String> studentIds,
      Map<String, Map<String, dynamic>> meta,
      Map<String, Map<String, Map<String, dynamic>>> rows,
      List<Map<String, dynamic>> subjectEvals,
      bool isMaternelle) {
    String sexeOf(String sid) =>
        '${meta[sid]?['gender'] ?? ''}'.toUpperCase().startsWith('F')
            ? 'F'
            : 'M';
    int effectifG = 0, effectifF = 0;
    int composeG = 0, composeF = 0;
    int atteintG = 0, atteintF = 0;
    for (final String sid in studentIds) {
      final bool isF = sexeOf(sid) == 'F';
      isF ? effectifF++ : effectifG++;
      final Map<String, Map<String, dynamic>> scores = rows[sid] ?? const <String, Map<String, dynamic>>{};
      bool hasComposed = false;
      double totalGeneral = 0;
      int nbEval = 0;
      for (final Map<String, dynamic> ev in subjectEvals) {
        final String subjectId = (ev['subject'] is Map<String, dynamic>
                ? (ev['subject'] as Map<String, dynamic>)['id']
                : ev['subjectId']) ?? ev['id']?.toString() ?? '';
        final Map<String, dynamic>? sc = scores[subjectId];
        if (sc == null || sc['isAbsent'] == true) continue;
        if (isMaternelle) {
          if ('${sc['qualitativeCode'] ?? ''}'.isNotEmpty) {
            hasComposed = true;
            nbEval++;
          }
        } else if (sc['cm'] != null || sc['cp'] != null) {
          hasComposed = true;
          nbEval++;
          totalGeneral += ((sc['cm'] as num?)?.toDouble() ?? 0) +
              ((sc['cp'] as num?)?.toDouble() ?? 0);
        }
      }
      if (!hasComposed) continue;
      isF ? composeF++ : composeG++;
      final double moyenne = nbEval > 0 ? totalGeneral / nbEval : 0;
      final bool atteint = isMaternelle
          ? <String>['Très Satisfaisant', 'Satisfaisant']
              .contains(_appreciationGlobale(scores.values.toList()))
          : moyenne >= 10;
      if (atteint) {
        isF ? atteintF++ : atteintG++;
      }
    }
    final int composeT = composeG + composeF;
    final int atteintT = atteintG + atteintF;
    Widget row(String label, String g, String f, String t,
        {Color bg = Colors.white, Color fg = HelmPalette.graphite900}) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 8),
        decoration: BoxDecoration(
            color: bg,
            border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6)),
        child: Row(children: <Widget>[
          Expanded(child: Text(label, style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: fg))),
          SizedBox(width: 44, child: Text(g, textAlign: TextAlign.center, style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w900, color: fg))),
          SizedBox(width: 44, child: Text(f, textAlign: TextAlign.center, style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w900, color: fg))),
          SizedBox(width: 48, child: Text(t, textAlign: TextAlign.center, style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w900, color: fg))),
        ]),
      );
    }

    String z(int v) => v == 0 ? '—' : '$v';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Text('RÉCAPITULATIF DE L\u2019ÉVALUATION',
            style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w900,
                color: Color(0xFF334155))),
        const SizedBox(height: 5),
        row('Indicateur', 'Garçons', 'Filles', 'Total',
            bg: const Color(0xFFF1F5F9), fg: const Color(0xFF334155)),
        row('Effectif total de la classe', '$effectifG', '$effectifF',
            '${effectifG + effectifF}'),
        row('Nombre d\u2019élèves ayant composé', z(composeG), z(composeF),
            z(composeT)),
        row('Ont atteint le seuil de réussite', z(atteintG), z(atteintF),
            z(atteintT),
            bg: const Color(0xFFECFDF5), fg: const Color(0xFF047857)),
        row('N\u2019ont pas atteint le seuil',
            z(composeG - atteintG), z(composeF - atteintF),
            z(composeT - atteintT),
            bg: const Color(0xFFFEF2F2), fg: const Color(0xFFB91C1C)),
        row('% de réussite',
            composeG > 0
                ? '${(atteintG / composeG * 100).toStringAsFixed(2)}%'
                : '0%',
            composeF > 0
                ? '${(atteintF / composeF * 100).toStringAsFixed(2)}%'
                : '0%',
            composeT > 0
                ? '${(atteintT / composeT * 100).toStringAsFixed(2)}%'
                : '0%',
            bg: const Color(0xFFEFF6FF), fg: const Color(0xFF1E40AF)),
      ],
    );
  }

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

  /// Somme des mois AVEC données (parité web l.1457-1458 — totaux annuels).
  num _sumOf(List<Map<String, dynamic>> rows, String field) {
    return rows.fold<num>(0, (num a, Map<String, dynamic> m) {
      if (m['hasData'] == false) return a;
      final dynamic v = m[field];
      return a + (v is num ? v : 0);
    });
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
                              // ⭐ Parité web (l.1460-1475) : moyennes sur les
                              //    mois AVEC données, SOMMES pour les totaux
                              //    annuels (Dj classe / Élèves fréquentés / %
                              //    présences = moyennes ; le reste = sommes).
                              pedaCellText('Moyenne générale', bold: true),
                              pedaCellText(monthly.any((Map<String, dynamic> m) => m['hasData'] != false && m['demiJoursClasse'] is num)
                                  ? _avgOf(monthly, 'demiJoursClasse').toStringAsFixed(1)
                                  : '—', bold: true),
                              pedaCellText(monthly.any((Map<String, dynamic> m) => m['hasData'] != false && m['totalElevesFrequentes'] is num)
                                  ? _avgOf(monthly, 'totalElevesFrequentes').toStringAsFixed(1)
                                  : '—', bold: true),
                              pedaCellText(_sumOf(monthly, 'totalPresencesPossibles') == 0
                                  ? '—'
                                  : '${_sumOf(monthly, 'totalPresencesPossibles')}', bold: true),
                              pedaCellText(_sumOf(monthly, 'totalAbsences') == 0
                                  ? '—'
                                  : '${_sumOf(monthly, 'totalAbsences')}',
                                  bold: true, color: const Color(0xFF9F1239)),
                              pedaCellText(_sumOf(monthly, 'nombrePresences') == 0
                                  ? '—'
                                  : '${_sumOf(monthly, 'nombrePresences')}',
                                  bold: true, color: const Color(0xFF166534)),
                              pedaCellText(monthly.any((Map<String, dynamic> m) => m['hasData'] != false && m['pourcentagePresences'] is num)
                                  ? '${_avgOf(monthly, 'pourcentagePresences').toStringAsFixed(2)}%'
                                  : '—', bold: true),
                              pedaCellText(_sumOf(monthly, 'nombreElevesJamaisManque') == 0
                                  ? '—'
                                  : '${_sumOf(monthly, 'nombreElevesJamaisManque')}', bold: true),
                              pedaCellText(_sumOf(monthly, 'nombreElevesManquePlusDe4') == 0
                                  ? '—'
                                  : '${_sumOf(monthly, 'nombreElevesManquePlusDe4')}', bold: true),
                              pedaCellText(_sumOf(monthly, 'totalAbsencesImputables') == 0
                                  ? '—'
                                  : '${_sumOf(monthly, 'totalAbsencesImputables')}', bold: true),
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
                      color: _holidayDays.contains(d)
                          ? const Color(0xFFFECDD3)
                          : Colors.white,
                      borderRadius: BorderRadius.circular(9),
                      child: InkWell(
                        // ⭐ Bascule en DATE ISO (parité web l.254/541).
                        onTap: () => setState(() {
                          final String iso = '${_year.toString().padLeft(4, '0')}-'
                              '${_month.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}';
                          _holidayDates.contains(iso)
                              ? _holidayDates = _holidayDates.where((String e) => e != iso).toList()
                              : _holidayDates = <String>[..._holidayDates, iso]..sort();
                        }),
                        borderRadius: BorderRadius.circular(9),
                        child: Container(
                          padding:
                              const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(
                                color: _holidayDays.contains(d)
                                    ? const Color(0xFFE11D48)
                                    : HelmPalette.borderLight),
                          ),
                          child: Text(
                            _holidayDays.contains(d)
                                ? '${kPedaWeekDays[DateTime(_year, _month, d).weekday - 1].substring(0, 3)} $d · 🎉 Férié'
                                : '${kPedaWeekDays[DateTime(_year, _month, d).weekday - 1].substring(0, 3)} $d',
                            style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                color: _holidayDays.contains(d)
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
                    _recapRow('Jours fériés déclarés', '${_holidayDays.length}'),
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
                  // ⭐ PARITÉ WEB (Settings save disabled when read-only,
                  //    l.1544) : plus d'écriture sur un registre soumis/validé.
                  onPressed: (_register?['status']?.toString() == 'SUBMITTED' ||
                          _register?['status']?.toString() == 'VALIDATED')
                      ? null
                      : () => _saveRegister(context),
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
      useSafeArea: true,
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

  /// AM&PM absents → '+' (2 dj) · AM absent → '-' · PM absent → '|' ·
  /// excusé → 'E' · présent → '' (rien). ⭐ MARQUES ASCII identiques au
  /// backend (syncAttendanceToRegister l.7484-7488) — l'ancien code écrivait
  /// « −  │ » Unicode que le web et l'API ne comptent PAS → totaux à 0.
  static String _absMarkFor(String morning, String afternoon) {
    final bool mAbs = pedaStatusCode(morning) == 'ABSENT';
    final bool aAbs = pedaStatusCode(afternoon) == 'ABSENT';
    final bool mExc = pedaStatusCode(morning) == 'EXCUSED';
    final bool aExc = pedaStatusCode(afternoon) == 'EXCUSED';
    if (mAbs && aAbs) return '+';
    if (mAbs) return '-';
    if (aAbs) return '|';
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
      final int effFilles = _regStudents
          .where((_RegStudent s) => s.sexe == 'F')
          .length;
      final int effGarcons = _regStudents
          .where((_RegStudent s) => s.sexe != 'F')
          .length;
      await widget.api.updateRegister(registerId, <String, dynamic>{
        // ⭐ 2026-12-14 — PARITÉ WEB (PUT body AttendanceRegisterTab l.528-548)
        //    : studentsData en FORME REGISTRE (numero/nom/prenom/sexe/
        //    absences[{week, day, marked}]/motif/observation/totaux).
        'studentsData': <Map<String, dynamic>>[
          for (final _RegStudent s in _regStudents) s.toData(dj),
        ],
        'demiJourneeMois': dj,
        'presencePossibleMois': possible,
        'totalAbsencesMois': totalAbs,
        'totalPresencesEffectivesMois': effective,
        'pourcentagePresences': double.parse(pctP.toStringAsFixed(2)),
        'pourcentageAbsences': double.parse(pctA.toStringAsFixed(2)),
        'holidays': _holidayDates,
        // ⭐ 2026-12-15 — phrase d'arrêt PERSISTÉE + PARITÉ CLÉ WEB :
        //    le web lit « effectifJourGirls » (l.1184-1192) — l'ancien mobile
        //    n'envoyait que « effectifJourFilles » → l'effectif filles ne
        //    faisait jamais l'aller-retour entre les deux interfaces.
        'arreteDate': _arreteDateCtrl.text.trim(),
        'arreteHeure': _arreteHeureCtrl.text.trim(),
        'effectifJourGirls': int.tryParse(_effFillesCtrl.text.trim()) ?? effFilles,
        'effectifJourFilles': int.tryParse(_effFillesCtrl.text.trim()) ?? effFilles,
        'effectifJourGarcons':
            int.tryParse(_effGarconsCtrl.text.trim()) ?? effGarcons,
        'teacherSignature': _sigTeacher,
        'directorSignature': _sigDirector,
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
/// '+' journée (2 dj) / 'E' excusé, motif, observation et totaux recalculés.
/// ⭐ 2026-12-15 — observation DISTINCTE du motif (parité web : 2 champs
///    séparés), totaux par élève (totalPresencesPossibles / totalAbsences /
///    totalPresenceEffectif / nbDemiJournees), numero mutable (N° séquentiel
///    après tri alphabétique — web l.1045-1052).
class _RegStudent {
  final String studentId;
  String numero;
  final String nom;
  final String prenom;
  final String sexe;
  String motif;
  String observation;
  final int demiJournees;
  final Map<(int, int), String> absences; // (semaine 1-5, jour 1-5) → marque

  _RegStudent({
    required this.studentId,
    required this.numero,
    required this.nom,
    required this.prenom,
    required this.sexe,
    this.motif = '',
    this.observation = '',
    this.demiJournees = 0,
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
      motif: '${j['motif'] ?? ''}',
      observation: '${j['observation'] ?? ''}',
      demiJournees:
          int.tryParse('${j['nbDemiJournees'] ?? j['totalPresencesPossibles'] ?? 0}') ?? 0,
      absences: marks,
    );
  }

  /// Construction web-parité depuis la liste des élèves de la classe
  /// (my-classes → students[] — AttendanceRegisterTab l.314-334) : élève
  /// PRÉSENT PAR DÉFAUT (aucune absence), totaux = demi-journées du mois.
  factory _RegStudent.fromStudent(Map<String, dynamic> j, int numero,
      {int demiJournees = 0}) {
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
      sexe: g.startsWith('F') ? 'F' : (g.startsWith('M') ? 'M' : ''),
      demiJournees: demiJournees,
    );
  }

  /// Sérialisation web (PUT attendance-registers/:id → studentsData).
  Map<String, dynamic> toData(int demiJourneesMois) {
    final int dj = demiJournees > 0 ? demiJournees : demiJourneesMois;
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
      'totalPresencesPossibles': dj,
      'totalAbsences': abs,
      'totalPresenceEffectif': dj - abs,
      'nbDemiJournees': dj,
      'observation': observation,
    };
  }

  String get fullName => ('$nom $prenom').trim();

  /// Total d'absences en demi-journées (backend l.7508) : '-'/'|' = 1,
  /// '+' = 2, 'E' excusé = 0. Tolérant aux marques Unicode héritées.
  int get absenceCount {
    int t = 0;
    for (final String raw in absences.values) {
      if (raw == '+' || raw == '−') {
        t += 2;
      } else if (raw == '-' || raw == '|' || raw == '│') {
        t += 1;
      }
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
    // ⭐ PARITÉ WEB (AppelModal l.1758-1762) : élèves triés ALPHABÉTIQUEMENT.
    _rows.sort(_byName);
    _load();
  }

  static int _byName(PedaAttendanceRow a, PedaAttendanceRow b) =>
      (a.name ?? '').toLowerCase().compareTo((b.name ?? '').toLowerCase());

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final dynamic res = await widget.api
          .attendanceFor(widget.classId, _date.toIso8601String().substring(0, 10));
      final List<Map<String, dynamic>> rows = _extractAttendanceRows(res);
      if (!mounted) return;
      setState(() {
        if (rows.isNotEmpty) {
          _rows = rows.map(PedaAttendanceRow.fromJson).toList()
            ..sort(_byName);
        }
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _replace(int idx, {String? morning, String? afternoon, bool? late}) {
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
        late: late ?? s.late,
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
        // ⭐ P2 — hauteur réduite du viewInsets pour éviter l'overflow quand
        //    le clavier virtuel s'ouvre (les champs restent accessibles).
        height: MediaQuery.of(context).size.height * 0.85 -
            MediaQuery.of(context).viewInsets.bottom,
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
                        setState(() => _date = picked);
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
            '${idx + 1}. ${s.name ?? 'Élève'}',
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: HelmPalette.graphite900),
          ),
          const SizedBox(height: 4),
          // ⭐ PARITÉ WEB (AppelModal l.1659-1661/1784-1786) : bascule « Late ».
          Row(children: <Widget>[
            InkWell(
              onTap: () => _replace(idx, late: !s.late),
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: s.late
                      ? const Color(0xFFF5A623)
                      : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: s.late
                          ? const Color(0xFFF5A623)
                          : HelmPalette.borderLight),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                  Icon(Icons.schedule_rounded,
                      size: 12,
                      color: s.late
                          ? Colors.white
                          : HelmPalette.graphite500),
                  const SizedBox(width: 4),
                  Text('⏰ En retard',
                      style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: s.late
                              ? Colors.white
                              : HelmPalette.graphite700)),
                ]),
              ),
            ),
            if (s.late)
              const Padding(
                padding: EdgeInsets.only(left: 6),
                child: Text('· statut LATE',
                    style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFF5A623))),
              ),
          ]),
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
