import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/helm_palette.dart';
import 'pedagogy_models2.dart';
import 'pedagogy_repository.dart';
import 'pedagogy_repository2.dart';
import 'pedagogy_shared.dart';
import '../../../shared/widgets/zoomable_table.dart';

// ═══════════════════════════════════════════════════════════════════════════
// ⭐ 2026-12-14 — PISTE ANGLOPHONE (parité web PedagogicalSpaceWorkspaceEN) :
// deux documents EN adossés à /pedagogy/monthly-plans (le même backend que
// la planification mensuelle FR) grâce à `documentType` + `month` = terme :
//
//   • SchemeOfWorkTab.tsx  → documentType=SCHEME_OF_WORK — grille par
//     MATIÈRE : 12 semaines × 5 colonnes (Topic | Objectives | Activities |
//     Resources | Evaluation) ; cellule {weekNumber 1..12, domain = subject,
//     subDomain = colonne, content} ; month = « First Term » …
//
//   • WeeklyRecordOfWorkTab.tsx → documentType=WEEKLY_RECORD — grille
//     MATIÈRES (lignes) × 12 SEMAINES (colonnes) ; cellule
//     {weekNumber: 0, domain = subject, subDomain = '1'..'12' |
//     'DIRECTOR_OBS', content} ; month = terme.
//
// Workflow identique au FR : DRAFT → SUBMITTED (visa titulaire) →
// VALIDATED/REJECTED (signature directeur), export PDF, auto-save léger.
// ═══════════════════════════════════════════════════════════════════════════

const List<String> kEnTerms = <String>[
  'First Term',
  'Second Term',
  'Third Term',
];

/// Colonnes du Scheme of Work — labels EXACTS du web (l.121-127).
const List<String> kSowColumns = <String>[
  'Topic',
  'Objectives',
  'Activities',
  'Resources',
  'Evaluation',
];

/// Mapping d'affichage des classes — miroir web (l.206-216) :
/// CI→P1 … CM2→P6, MATERNELLE_GRANDS→Nursery.
String enClassCodeLabel(String code) {
  switch (code.toUpperCase()) {
    case 'CI':
      return 'P1';
    case 'CP':
      return 'P2';
    case 'CE1':
      return 'P3';
    case 'CE2':
      return 'P4';
    case 'CM1':
      return 'P5';
    case 'CM2':
      return 'P6';
    case 'MATERNELLE_GRANDS':
      return 'Nursery';
    default:
      return code;
  }
}

/// Vue « Scheme of Work » (onglet planning en piste EN).
class PedagogySowEnView extends StatelessWidget {
  const PedagogySowEnView({
    super.key,
    required this.api,
    required this.profile,
    required this.reload,
    this.isDirector = false,
  });

  final PedagogyApi2 api;
  final PedaProfileFull? profile;
  final VoidCallback reload;
  final bool isDirector;

  @override
  Widget build(BuildContext context) => _EnPlanDocView(
        api: api,
        profile: profile,
        reload: reload,
        isDirector: isDirector,
        mode: _EnDocMode.schemeOfWork,
      );
}

/// Vue « Weekly Record of Work » (onglet journal en piste EN).
class PedagogyWeeklyRecordEnView extends StatelessWidget {
  const PedagogyWeeklyRecordEnView({
    super.key,
    required this.api,
    required this.profile,
    required this.reload,
    this.isDirector = false,
  });

  final PedagogyApi2 api;
  final PedaProfileFull? profile;
  final VoidCallback reload;
  final bool isDirector;

  @override
  Widget build(BuildContext context) => _EnPlanDocView(
        api: api,
        profile: profile,
        reload: reload,
        isDirector: isDirector,
        mode: _EnDocMode.weeklyRecord,
      );
}

enum _EnDocMode { schemeOfWork, weeklyRecord }

class _EnPlanDocView extends ConsumerStatefulWidget {
  const _EnPlanDocView({
    required this.api,
    required this.profile,
    required this.reload,
    required this.isDirector,
    required this.mode,
  });

  final PedagogyApi2 api;
  final PedaProfileFull? profile;
  final VoidCallback reload;
  final bool isDirector;
  final _EnDocMode mode;

  @override
  ConsumerState<_EnPlanDocView> createState() => _EnPlanDocViewState();
}

class _EnPlanDocViewState extends ConsumerState<_EnPlanDocView> {
  bool get _isSow => widget.mode == _EnDocMode.schemeOfWork;
  String get _documentType =>
      _isSow ? 'SCHEME_OF_WORK' : 'WEEKLY_RECORD';

  bool _loading = true;
  bool _busy = false;
  List<PedaMyClass> _classes = const <PedaMyClass>[];
  final Map<String, String> _officialCodeByClassId = <String, String>{};
  String? _classId;
  String _term = kEnTerms.first;
  List<String> _subjects = const <String>[];
  String? _subject; // SOW : matière sélectionnée
  PedaMonthlyPlan _plan = const PedaMonthlyPlan();

  /// Contenu éditable — clé « subject|columnOrWeek|week » (SOW) ou
  /// « subject|week » (Weekly Record), alignée sur le modèle serveur.
  final Map<String, String> _cellContent = <String, String>{};
  final TextEditingController _cellCtl = TextEditingController();
  String? _editingKey; // clé de la cellule en cours d'édition

  @override
  void dispose() {
    _cellCtl.dispose();
    super.dispose();
  }

  String? get _effectiveTeacherId =>
      widget.profile?.teacherId ?? pedaUserId(ref);

  // ── Chargement des classes (miroir PedagogyPlanningView._load) ──
  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? yearId = pedaAcademicYearId(ref);
      final String? userId = _effectiveTeacherId;
      if (yearId == null || userId == null) {
        setState(() => _loading = false);
        return;
      }
      final dynamic rawClasses = await widget.api.getRaw(
          '/pedagogy-space/my-classes',
          <String, dynamic>{'teacherId': userId, 'academicYearId': yearId});
      final List<Map<String, dynamic>> rawRows = rawClasses is List
          ? rawClasses.whereType<Map<String, dynamic>>().toList()
          : const <Map<String, dynamic>>[];
      // Correspondance officielle classId → code (miroir web :147-150 et
      // PedagogyPlanningView l.157-195).
      final Map<String, String> official = <String, String>{};
      try {
        final dynamic res = await widget.api.getRaw(
            '/pedagogy/teacher-class-assignments',
            <String, dynamic>{'teacherId': userId, 'academicYearId': yearId});
        final List<dynamic> list = res is List
            ? res
            : (res is Map<String, dynamic> && res['data'] is List
                ? res['data'] as List<dynamic>
                : const <dynamic>[]);
        for (final dynamic a in list) {
          if (a is! Map<String, dynamic>) continue;
          final dynamic ac = (a['classSubject'] is Map<String, dynamic>
                  ? (a['classSubject']
                      as Map<String, dynamic>)['academicClass']
                  : null) ??
              a['academicClass'];
          final dynamic codeNode =
              ac is Map<String, dynamic> ? ac['officialClassId'] : null;
          final String? code = codeNode?.toString().toUpperCase();
          if (code != null && code.isNotEmpty) {
            final dynamic pc = a['physicalClass'];
            final String? classKey = pc is Map<String, dynamic>
                ? (pc['id'] ?? pc['name'])?.toString()
                : null;
            if (classKey != null) official[classKey] = code;
          }
        }
      } catch (_) {
        // Silencieux — repli sur le nom de classe.
      }
      if (!mounted) return;
      List<PedaMyClass> resolved = rawRows.map(PedaMyClass.fromJson).toList();
      if (resolved.isEmpty && widget.isDirector) {
        resolved = const <PedaMyClass>[
          PedaMyClass(
              id: 'MATERNELLE_GRANDS',
              classId: 'MATERNELLE_GRANDS',
              className: 'Nursery',
              schoolLevelName: 'MATERNELLE_GRANDS'),
          PedaMyClass(
              id: 'CI', classId: 'CI', className: 'P1', schoolLevelName: 'CI'),
          PedaMyClass(
              id: 'CP', classId: 'CP', className: 'P2', schoolLevelName: 'CP'),
          PedaMyClass(
              id: 'CE1',
              classId: 'CE1',
              className: 'P3',
              schoolLevelName: 'CE1'),
          PedaMyClass(
              id: 'CE2',
              classId: 'CE2',
              className: 'P4',
              schoolLevelName: 'CE2'),
          PedaMyClass(
              id: 'CM1',
              classId: 'CM1',
              className: 'P5',
              schoolLevelName: 'CM1'),
          PedaMyClass(
              id: 'CM2',
              classId: 'CM2',
              className: 'P6',
              schoolLevelName: 'CM2'),
        ];
      }
      setState(() {
        _classes = resolved;
        _classId ??= resolved.isNotEmpty ? resolved.first.classId : null;
        _officialCodeByClassId
          ..clear()
          ..addAll(official);
        _loading = false;
      });
      await _loadSubjects(rawRows);
      await _loadPlan();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Matières de la classe sélectionnée, filtrées par piste — règle web
  /// MyClassesTab.tsx :82-100 (EN : garde 'EN' ou non marquée).
  Future<void> _loadSubjects(List<Map<String, dynamic>> rawRows) async {
    final String key = _classId ?? '';
    for (final Map<String, dynamic> row in rawRows) {
      final String id = '${row['classId'] ?? row['id'] ?? ''}';
      if (id != key) continue;
      final dynamic subjects = row['subjects'];
      final List<String> names = <String>[];
      if (subjects is List) {
        for (final dynamic s in subjects) {
          if (s is! Map<String, dynamic>) continue;
          final String? lang =
              '${s['subjectLanguage'] ?? s['language'] ?? ''}';
          if (lang == 'FR') continue; // piste EN : matière francophone exclue
          final String n = '${s['subjectName'] ?? s['name'] ?? ''}'.trim();
          if (n.isNotEmpty) names.add(n);
        }
      }
      setState(() {
        _subjects = names;
        _subject = names.isNotEmpty ? names.first : null;
      });
      return;
    }
    setState(() {
      _subjects = const <String>[];
      _subject = null;
    });
  }

  String get _classLevel {
    final PedaMyClass? selected = _classes
        .where((PedaMyClass c) => (c.classId ?? c.id) == _classId)
        .firstOrNull;
    if (selected == null) return '';
    final String? viaOfficial =
        _officialCodeByClassId[(selected.classId ?? selected.id)];
    if (viaOfficial != null) return viaOfficial;
    final String name = (selected.className ?? '').toUpperCase();
    final RegExpMatch? m =
        RegExp(r'\b(CI|CP|CE1|CE2|CM1|CM2|MATERNELLE_GRANDS)\b').firstMatch(name);
    if (m != null) return m.group(1)!;
    final String level = (selected.schoolLevelName ?? '').toUpperCase();
    if (level.contains('MATERN') ||
        RegExp(r'\b(TPS|PS|MS|GS)\b').hasMatch(name.trim())) {
      return 'MATERNELLE_GRANDS';
    }
    return name;
  }

  Future<void> _loadPlan() async {
    final String? yearId = pedaAcademicYearId(ref);
    if (_classLevel.isEmpty || yearId == null) return;
    final Map<String, dynamic>? res = await widget.api.monthlyPlan(
        yearId, _classLevel, _term, _effectiveTeacherId,
        documentType: _documentType);
    if (!mounted) return;
    setState(() {
      _plan = res != null
          ? PedaMonthlyPlan.fromJson(res)
          : const PedaMonthlyPlan();
      _cellContent
        ..clear()
        ..addAll(<String, String>{
          for (final PedaPlanCell c in _plan.cells)
            // ⭐ 2026-12-15 — ZONES ENRICHIES : le contenu serveur est du HTML
            //    (RichTextEditor web) → TEXTE propre pour l'édition (fin des
            //    balises visibles dans les cellules EN).
            _cellKey(c): pedaHtmlToPlain(c.content ?? ''),
        });
      // Matières découvertes dans les cellules (repli si my-classes vide).
      if (_subjects.isEmpty) {
        final Set<String> domains = _plan.cells
            .map((final PedaPlanCell c) => c.domain ?? '')
            .where((final String d) => d.isNotEmpty)
            .toSet();
        _subjects = domains.toList()..sort();
        _subject ??= _subjects.isNotEmpty ? _subjects.first : null;
      }
    });
  }

  /// Clé d'édition d'une cellule — SOW : « subject|column|week » ;
  /// Weekly : « subject|week|0 » (weekNumber toujours 0 côté serveur).
  String _cellKey(PedaPlanCell c) {
    if (_isSow) {
      return '${c.domain ?? ''}|${c.subDomain ?? ''}|${c.weekNumber}';
    }
    return '${c.domain ?? ''}|${c.subDomain ?? ''}|0';
  }

  String _keyFor(String subject, String colOrWeek, int week) =>
      _isSow ? '$subject|$colOrWeek|$week' : '$subject|$colOrWeek|0';

  Future<void> _savePlanInternal(String yearId) async {
    // Cells serveur — SOW : {weekNumber 1..12, domain, subDomain, content} ;
    // Weekly : {weekNumber: 0, domain, subDomain, content}.
    await widget.api.saveMonthlyPlan(<String, dynamic>{
      'academicYearId': yearId,
      'classLevel': _classLevel,
      'month': _term,
      'teacherId': _effectiveTeacherId,
      'documentType': _documentType,
      'cells': <Map<String, dynamic>>[
        for (final MapEntry<String, String> e in _cellContent.entries)
          if (e.value.trim().isNotEmpty)
            <String, dynamic>{
              'domain': e.key.split('|').first,
              'subDomain': e.key.split('|').elementAt(1),
              'weekNumber':
                  _isSow ? (int.tryParse(e.key.split('|').last) ?? 1) : 0,
              // ⭐ PARITÉ WEB : contenu HTML (l'ancien mobile envoyait du
              //    texte brut — le web affichait alors les \n littéraux).
              'content': pedaPlainToHtmlRich(e.value.trim()),
              'isCustom': true,
            },
      ],
    });
  }

  /// Auto-save léger (miroir web : save silencieux toutes les 5 s si dirty).
  Future<void> _autoSave() async {
    final String? yearId = pedaAcademicYearId(ref);
    if (yearId == null || _classLevel.isEmpty || _busy) return;
    try {
      await _savePlanInternal(yearId);
    } catch (_) {
      // Silencieux — l'auto-save n'interrompt jamais la saisie (web :363).
    }
  }

  Future<void> _submitModal(BuildContext context) async {
    final GlobalKey<PedaSignaturePadState> padKey =
        GlobalKey<PedaSignaturePadState>();
    await pedaSheet<void>(
      context,
      title: 'Teacher\u2019s Signature (Visa)',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) =>
            ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          shrinkWrap: true,
          children: <Widget>[
            PedaBanner(
              text: _isSow
                  ? 'Save first — your signature will be applied as the '
                      'Subject Teacher\u2019s visa and the Scheme of Work '
                      'sent to the Head Teacher.'
                  : 'Save first — your signature will be applied as the '
                      'Subject Teacher\u2019s visa and the Weekly Record '
                      'sent to the Head Teacher.',
              icon: Icons.info_outline_rounded,
            ),
            const SizedBox(height: 10),
            PedaSignaturePad(key: padKey, width: 320, height: 140),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                PedaButton(
                  label: 'Cancel',
                  small: true,
                  bg: HelmPalette.graphite500,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                const SizedBox(width: 8),
                PedaButton(
                  label: 'Submit',
                  icon: Icons.send_outlined,
                  small: true,
                  bg: const Color(0xFF0E9F6E),
                  busy: _busy,
                  onPressed: () async {
                    final String? sig = await padKey.currentState?.export();
                    if (sig == null || sig.isEmpty) {
                      if (ctx.mounted) {
                        pedaToast(ctx, 'Signature required', error: true);
                      }
                      return;
                    }
                    setModal(() => _busy = true);
                    try {
                      final String? yearId = pedaAcademicYearId(ref);
                      if (yearId == null) return;
                      await _savePlanInternal(yearId);
                      await widget.api.submitMonthlyPlan(
                        <String, dynamic>{'teacherSignature': sig},
                        yearId: yearId,
                        classLevel: _classLevel,
                        month: _term,
                        teacherId: _effectiveTeacherId,
                        documentType: _documentType,
                      );
                      if (mounted) {
                        pedaToast(context,
                            'Document submitted to the Head Teacher');
                      }
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      await _loadPlan();
                    } catch (e) {
                      if (ctx.mounted) pedaToast(ctx, '$e', error: true);
                    } finally {
                      if (mounted) setState(() => _busy = false);
                    }
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _exportPdf(BuildContext context) async {
    final String? yearId = pedaAcademicYearId(ref);
    if (yearId == null || _classLevel.isEmpty) return;
    // ⭐ PDF via l'API directe (miroir FR :839-850) + documentType EN.
    final String title = _isSow
        ? 'Scheme of Work — ${enClassCodeLabel(_classLevel)} — $_term'
        : 'Weekly Record of Work — ${enClassCodeLabel(_classLevel)} — $_term';
    pedaPdfShare(
      context,
      title,
      '/pedagogy/monthly-plans/export-pdf'
      '?academicYearId=$yearId&classLevel=$_classLevel&month=${Uri.encodeComponent(_term)}'
      '&teacherId=${_effectiveTeacherId ?? ''}&documentType=$_documentType',
    );
  }

  // ── Édition d'une cellule (feuille modal + auto-save à la fermeture) ──
  void _openCellEditor(String key, String label) {
    _editingKey = key;
    _cellCtl.text = _cellContent[key] ?? '';
    pedaSheet<void>(
      context,
      title: label,
      builder: (BuildContext ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // ⭐ ZONE ENRICHIE (miroir du RichTextEditor web) : insertions
            //    Titre souligné / Gras / listes / Tableau / Symboles.
            PedaRichField(
              label: label,
              controller: _cellCtl,
              minLines: 4,
              maxLines: 12,
              hint: 'Enter content…',
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                PedaButton(
                  label: 'Cancel',
                  small: true,
                  bg: HelmPalette.graphite500,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                const SizedBox(width: 8),
                PedaButton(
                  label: 'Save',
                  icon: Icons.save_outlined,
                  small: true,
                  onPressed: () async {
                    setState(() {
                      if (_cellCtl.text.trim().isEmpty) {
                        _cellContent.remove(_editingKey);
                      } else {
                        _cellContent[_editingKey!] = _cellCtl.text.trim();
                      }
                    });
                    Navigator.of(ctx).pop();
                    await _autoSave();
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const PedaCenterLoader(message: 'Loading…');
    }
    if (_classes.isEmpty) {
      return const PedaEmptyState(
        message: 'No assigned class — Contact the administration to receive '
            'class assignments.',
        icon: Icons.event_note_outlined,
      );
    }
    final String status = _plan.status ?? 'DRAFT';
    final String title = _isSow ? 'Scheme of Work' : 'Weekly Record of Work';
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          PedaPanel(
            title: title,
            trailing: _statusBadge(status),
            controls: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${enClassCodeLabel(_classLevel)} — $_term — '
                  '${_isSow ? '12 weeks × ${kSowColumns.length} columns' : 'Subjects × 12 weeks'}',
                  style: const TextStyle(
                      fontSize: 11, color: HelmPalette.graphite700),
                ),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: PedaDropdown(
                        label: 'Class',
                        value: _classId,
                        items: _classes
                            .map((PedaMyClass c) => (
                                  (c.classId ?? c.id),
                                  '${c.className ?? 'Class'}'
                                  ' (${enClassCodeLabel(_officialCodeByClassId[c.classId ?? c.id] ?? (c.className ?? ''))})',
                                ) as (String, String))
                            .toList(),
                        onChanged: (String? v) async {
                          setState(() => _classId = v);
                          await _loadSubjects(<Map<String, dynamic>>[]);
                          // Recharge les matières depuis l'API.
                          final String? yearId = pedaAcademicYearId(ref);
                          final String? userId = _effectiveTeacherId;
                          if (yearId != null && userId != null) {
                            final dynamic raw = await widget.api.getRaw(
                                '/pedagogy-space/my-classes',
                                <String, dynamic>{
                                  'teacherId': userId,
                                  'academicYearId': yearId,
                                });
                            if (mounted && raw is List) {
                              await _loadSubjects(raw
                                  .whereType<Map<String, dynamic>>()
                                  .toList());
                            }
                          }
                          await _loadPlan();
                        },
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: PedaDropdown(
                        label: 'Term',
                        value: _term,
                        items: kEnTerms
                            .map((String t) => (t, t) as (String, String))
                            .toList(),
                        onChanged: (String? v) async {
                          setState(() => _term = v ?? _term);
                          await _loadPlan();
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                // Sélecteur de matière (SOW : le document est PAR MATIÈRE).
                if (_subjects.isEmpty)
                  PedaBanner(
                    text: 'No anglophone-track subject on this class — check '
                        'subject assignments (Subjects of the EN track only).',
                    icon: Icons.warning_amber_rounded,
                  )
                else ...<Widget>[
                  SizedBox(
                    height: 34,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _subjects.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 6),
                      itemBuilder: (BuildContext ctx, int i) {
                        final bool active = _subjects[i] == _subject;
                        return GestureDetector(
                          onTap: () => setState(() => _subject = _subjects[i]),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 7),
                            decoration: BoxDecoration(
                              color: active
                                  ? HelmPalette.navySite
                                  : Colors.white,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                  color: active
                                      ? HelmPalette.navySite
                                      : HelmPalette.borderLight),
                            ),
                            child: Text(
                              _subjects[i],
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: active
                                    ? Colors.white
                                    : HelmPalette.graphite500,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                if (_plan.directorObservation != null &&
                    _plan.directorObservation!.isNotEmpty) ...<Widget>[
                  PedaBanner(
                    text: 'Head Teacher\u2019s observation: '
                        '${_plan.directorObservation}',
                    icon: Icons.feedback_outlined,
                  ),
                  const SizedBox(height: 8),
                ],
                Row(
                  children: <Widget>[
                    Expanded(
                      child: PedaButton(
                        label: 'Export PDF',
                        icon: Icons.picture_as_pdf_outlined,
                        small: true,
                        onPressed: () => _exportPdf(context),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: PedaButton(
                        label: 'Submit',
                        icon: Icons.send_outlined,
                        small: true,
                        bg: const Color(0xFF0E9F6E),
                        busy: _busy,
                        onPressed: status != 'DRAFT' && status != 'REJECTED'
                            ? null
                            : () => _submitModal(context),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            // ⭐ Contenu du panneau unique : la grille (ou l'état vide) et
            //    les signatures vivent DANS le PedaPanel (child requis),
            //    parité avec le FR (pedagogy_space_planning.dart).
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const SizedBox(height: 12),
                if (_subject == null)
                  const PedaEmptyState(
                    message: 'Select a subject to edit its content.',
                    icon: Icons.edit_note_outlined,
                  )
                else
                  _isSow ? _sowGrid() : _weeklyGrid(),
                const SizedBox(height: 12),
                // Signatures (miroir web : bandeau signatures).
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _signatureCard('Teacher\u2019s visa',
                          _plan.teacherSignature, 'Pending'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _signatureCard('Head Teacher\u2019s approval',
                          _plan.directorSignature, 'Pending'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Grille SOW : 12 semaines × 5 colonnes (Topic|Objectives|…) ──
  Widget _sowGrid() {
    return PedaPanel(
      title: '$_subject — weekly plan',
      child:       ZoomableTable(  // ⭐ pinch-zoom
        child: Column(
        children: <Widget>[
          for (int week = 1; week <= 12; week++) ...<Widget>[
            Row(
              children: <Widget>[
                SizedBox(
                  width: 58,
                  child: Text(
                    'Week $week',
                    style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w900,
                        color: HelmPalette.graphite700),
                  ),
                ),
                Expanded(
                  child: Text(
                    _cellContent[_keyFor(_subject!, 'Topic', week)] ??
                        '— empty —',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 10.5,
                        color: (_cellContent[_keyFor(_subject!, 'Topic', week)]
                                        ?.isNotEmpty ??
                                    false)
                                ? HelmPalette.graphite900
                                : HelmPalette.graphite500),
                  ),
                ),
                const SizedBox(width: 6),
                PedaButton(
                  label: 'Edit',
                  icon: Icons.edit_outlined,
                  small: true,
                  onPressed: () => _openWeekColumnsSheet(week),
                ),
              ],
            ),
            if (week < 12) const Divider(height: 10),
          ],
        ],
      ),
      ),
    );
  }

  /// Feuille d'édition d'une semaine SOW : les 5 colonnes.
  void _openWeekColumnsSheet(int week) {
    // Contrôleurs par colonne — écriture de retour au « Save week ».
    final Map<String, TextEditingController> weekCtrls =
        <String, TextEditingController>{
      for (final String col in kSowColumns)
        col: TextEditingController(
            text: _cellContent[_keyFor(_subject!, col, week)] ?? ''),
    };
    pedaSheet<void>(
      context,
      title: 'Week $week — $_subject',
      builder: (BuildContext ctx) => ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        shrinkWrap: true,
        children: <Widget>[
          for (final String col in kSowColumns) ...<Widget>[
            // ⭐ ZONES ENRICHIES (miroir du RichTextEditor web) : chaque
            //    colonne Scheme of Work devient une zone enrichie.
            PedaRichField(
              label: col,
              controller: weekCtrls[col]!,
              minLines: 2,
              maxLines: 6,
              hint: '—',
              enabled: true,
            ),
            const SizedBox(height: 12),
          ],
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              PedaButton(
                label: 'Save week',
                icon: Icons.save_outlined,
                small: true,
                busy: _busy,
                onPressed: () async {
                  // ⭐ Écriture de retour dans _cellContent (5 colonnes).
                  setState(() {
                    for (final String col in kSowColumns) {
                      final String key = _keyFor(_subject!, col, week);
                      final String v = weekCtrls[col]!.text.trim();
                      if (v.isEmpty) {
                        _cellContent.remove(key);
                      } else {
                        _cellContent[key] = v;
                      }
                    }
                  });
                  Navigator.of(ctx).pop();
                  await _autoSave();
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Grille Weekly Record : matières × 12 semaines ──
  Widget _weeklyGrid() {
    return PedaPanel(
      title: '$_subject — work done per week',
      child:       ZoomableTable(  // ⭐ pinch-zoom
        child: Column(
        children: <Widget>[
          for (int week = 1; week <= 12; week++) ...<Widget>[
            Row(
              children: <Widget>[
                SizedBox(
                  width: 58,
                  child: Text(
                    'W$week',
                    style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w900,
                        color: HelmPalette.graphite700),
                  ),
                ),
                Expanded(
                  child: Text(
                    _cellContent[_keyFor(_subject!, '$week', 0)] ?? '— empty —',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 10.5,
                        color: (_cellContent[_keyFor(_subject!, '$week', 0)]
                                        ?.isNotEmpty ??
                                    false)
                                ? HelmPalette.graphite900
                                : HelmPalette.graphite500),
                  ),
                ),
                const SizedBox(width: 6),
                PedaButton(
                  label: 'Edit',
                  icon: Icons.edit_outlined,
                  small: true,
                  onPressed: () => _openCellEditor(
                      _keyFor(_subject!, '$week', 0),
                      'Week $week — $_subject'),
                ),
              ],
            ),
            if (week < 12) const Divider(height: 10),
          ],
          // Observations du directeur (subDomain = DIRECTOR_OBS).
          for (final PedaPlanCell c in _plan.cells)
            if ((c.subDomain ?? '') == 'DIRECTOR_OBS' &&
                (c.content ?? '').isNotEmpty) ...<Widget>[
              const Divider(height: 14),
              PedaBanner(
                text:
                    'Head Teacher\u2019s observation (${c.domain ?? ''}): ${c.content}',
                icon: Icons.feedback_outlined,
              ),
            ],
        ],
      ),
      ),
    );
  }

  Widget _statusBadge(String status) {
    final (Color bg, Color fg) = switch (status) {
      'VALIDATED' => (const Color(0xFFDCFCE7), const Color(0xFF166534)),
      'SUBMITTED' => (const Color(0xFFDBEAFE), const Color(0xFF1E40AF)),
      'REJECTED' => (const Color(0xFFFEE2E2), const Color(0xFF991B1B)),
      _ => (const Color(0xFFF1F5F9), HelmPalette.graphite700),
    };
    return PedaStatusBadge(label: status, bg: bg, fg: fg);
  }

  Widget _signatureCard(String label, String? dataUrl, String pending) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label,
              style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  color: HelmPalette.graphite500,
                  letterSpacing: 1.1)),
          const SizedBox(height: 6),
          SizedBox(
            height: 54,
            child: (dataUrl != null && dataUrl.isNotEmpty)
                ? Image.memory(
                    Uri.parse(dataUrl).data!.contentAsBytes(),
                    fit: BoxFit.contain,
                  )
                : Text(pending,
                    style: const TextStyle(
                        fontSize: 10.5,
                        color: HelmPalette.graphite500,
                        fontStyle: FontStyle.italic)),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ⭐ 2026-12-15 — PARITÉ WEB (CahierJournalFichesContainer.tsx EN, 114 l.) :
// l'onglet « Weekly Record of Work » de la piste anglophone est un CONTENEUR
// à 2 sous-onglets — 1. « Weekly Record of Work » (grille) ; 2. « Catalogue »
// (archive hiérarchique des Weekly Records des années antérieures,
// WeeklyRecordCatalogueTab.tsx 636 l.). L'ANCIEN mobile montait le document
// SEUL : aucun sous-onglet, AUCUN catalogue EN.
// Catalogue masqué pour un compte secondaire-only sans accès global
// (miroir showCatalogue = !isSecondaryLevel || hasGlobalAccess, l.66).
// ═══════════════════════════════════════════════════════════════════════════
class PedagogyWeeklyRecordEnContainer extends ConsumerStatefulWidget {
  const PedagogyWeeklyRecordEnContainer({
    super.key,
    required this.api,
    required this.profile,
    required this.reload,
    this.isDirector = false,
  });

  final PedagogyApi2 api;
  final PedaProfileFull? profile;
  final VoidCallback reload;
  final bool isDirector;

  @override
  ConsumerState<PedagogyWeeklyRecordEnContainer> createState() =>
      _PedagogyWeeklyRecordEnContainerState();
}

class _PedagogyWeeklyRecordEnContainerState
    extends ConsumerState<PedagogyWeeklyRecordEnContainer> {
  String _subTab = 'cahier';

  bool get _showCatalogue => !pedaHideMatPrimaireOnly(ref);

  @override
  Widget build(BuildContext context) {
    final List<(String, String)> tabs = <(String, String)>[
      ('cahier', 'Weekly Record of Work'),
      if (_showCatalogue) ('catalogue', 'Catalogue'),
    ];
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: PedaSubTabBar(
            tabs: tabs,
            active: _subTab,
            onSelect: (String id) => setState(() => _subTab = id),
          ),
        ),
        Expanded(
          child: _subTab == 'catalogue' && _showCatalogue
              ? _EnWeeklyCatalogueView(api: widget.api, profile: widget.profile)
              : _EnPlanDocView(
                  api: widget.api,
                  profile: widget.profile,
                  reload: widget.reload,
                  isDirector: widget.isDirector,
                  mode: _EnDocMode.weeklyRecord,
                ),
        ),
      ],
    );
  }
}

/// Catalogue EN — WeeklyRecordCatalogueTab.tsx : arbre Class → Academic year
/// → Term, actions View / PDF / Reuse (duplicate-to-year → Brouillon).
class _EnWeeklyCatalogueView extends ConsumerStatefulWidget {
  const _EnWeeklyCatalogueView({required this.api, required this.profile});

  final PedagogyApi2 api;
  final PedaProfileFull? profile;

  @override
  ConsumerState<_EnWeeklyCatalogueView> createState() =>
      _EnWeeklyCatalogueViewState();
}

class _EnWeeklyCatalogueViewState extends ConsumerState<_EnWeeklyCatalogueView> {
  bool _loading = true;
  bool _busy = false;
  Map<String, dynamic>? _data;
  String _search = '';
  final Set<String> _openYears = <String>{};
  final Set<String> _openClasses = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? userId = widget.profile?.teacherId ?? pedaUserId(ref);
      final dynamic res = await widget.api.getRaw(
          '/pedagogy-space/weekly-record-catalogue',
          <String, dynamic>{'teacherId': userId});
      if (!mounted) return;
      setState(() {
        _data = res is Map<String, dynamic> ? res : null;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _statusLabel(String? status) => switch (status) {
        'VALIDATED' => 'Validated',
        'SUBMITTED' => 'Submitted',
        'REJECTED' => 'Rejected',
        _ => 'Draft',
      };

  (Color, Color) _statusColors(String? status) => switch (status) {
        'VALIDATED' => (const Color(0xFFDCFCE7), const Color(0xFF166534)),
        'SUBMITTED' => (const Color(0xFFDBEAFE), const Color(0xFF1E40AF)),
        'REJECTED' => (const Color(0xFFFEE2E2), const Color(0xFF991B1B)),
        _ => (const Color(0xFFF1F5F9), HelmPalette.graphite700),
      };

  List<Map<String, dynamic>> get _classes {
    final dynamic c = _data?['classes'];
    return c is List
        ? c.whereType<Map<String, dynamic>>().toList()
        : const <Map<String, dynamic>>[];
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const PedaCenterLoader(message: 'Loading Weekly Record catalogue…');
    }
    final List<Map<String, dynamic>> classes = _search.trim().isEmpty
        ? _classes
        : _classes
            .where((Map<String, dynamic> c) =>
                '${c['name'] ?? c['classLevel'] ?? ''}'
                    .toLowerCase()
                    .contains(_search.trim().toLowerCase()))
            .toList();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          PedaPanel(
            title: 'Catalogue',
            controls: TextField(
              onChanged: (String v) => setState(() => _search = v),
              decoration: InputDecoration(
                hintText: 'Search a class…',
                prefixIcon: const Icon(Icons.search, size: 18),
                isDense: true,
                filled: true,
                fillColor: Colors.white,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: HelmPalette.borderLight),
                ),
              ),
            ),
            child: classes.isEmpty
                ? const PedaEmptyState(
                    message: 'Catalogue empty — No Weekly Record of Work found '
                        'for your account yet. Start by saving a Weekly Record '
                        'in the main tab.',
                    icon: Icons.folder_off_outlined,
                  )
                : Column(children: <Widget>[
                    for (final Map<String, dynamic> c in classes)
                      _classCard(c),
                  ]),
          ),
        ],
      ),
    );
  }

  Widget _classCard(Map<String, dynamic> c) {
    final String name =
        '${c['name'] ?? c['classLevel'] ?? 'Class'}';
    final String key = 'class:$name';
    final List<Map<String, dynamic>> years = c['academicYears'] is List
        ? (c['academicYears'] as List).whereType<Map<String, dynamic>>().toList()
        : const <Map<String, dynamic>>[];
    final bool open = _openClasses.contains(key);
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
          InkWell(
            onTap: () => setState(() => open
                ? _openClasses.remove(key)
                : _openClasses.add(key)),
            child: Row(
              children: <Widget>[
                Icon(
                    open
                        ? Icons.folder_open_rounded
                        : Icons.folder_rounded,
                    size: 17,
                    color: const Color(0xFFB45309)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(name,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w900,
                          color: HelmPalette.graphite900)),
                ),
                Icon(
                    open
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 18,
                    color: HelmPalette.graphite500),
              ],
            ),
          ),
          Text('${years.length} year(s) with records',
              style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: HelmPalette.navy700)),
          if (open) ...<Widget>[
            const SizedBox(height: 8),
            ...years.map(_yearCard),
          ],
        ],
      ),
    );
  }

  Widget _yearCard(Map<String, dynamic> y) {
    final String yearId = '${y['id'] ?? ''}';
    final String label = '${y['label'] ?? 'Academic year'}';
    final bool active = y['isActive'] == true;
    final String key = 'year:$yearId:$label';
    final List<Map<String, dynamic>> terms = y['terms'] is List
        ? (y['terms'] as List).whereType<Map<String, dynamic>>().toList()
        : const <Map<String, dynamic>>[];
    final bool open = _openYears.contains(key);
    final bool isCurrentYear =
        yearId == (pedaAcademicYearId(ref) ?? '');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        InkWell(
          onTap: () => setState(() =>
              open ? _openYears.remove(key) : _openYears.add(key)),
          child: Row(
            children: <Widget>[
              const Text('📂',
                  style: TextStyle(fontSize: 12)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(label,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF3730A3))),
              ),
              if (active)
                const PedaStatusBadge(
                    label: 'CURRENT',
                    bg: Color(0xFFDCFCE7),
                    fg: Color(0xFF166534)),
              Icon(
                  open
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  size: 16,
                  color: HelmPalette.graphite500),
            ],
          ),
        ),
        if (open) ...<Widget>[
          const SizedBox(height: 6),
          if (terms.isEmpty)
            const Padding(
              padding: EdgeInsets.only(left: 18, bottom: 6),
              child: Text('No Weekly Record for this academic year.',
                  style: TextStyle(
                      fontSize: 10,
                      fontStyle: FontStyle.italic,
                      color: HelmPalette.graphite500)),
            )
          else
            ...terms.map((Map<String, dynamic> t) => _termRow(
                  t,
                  yearId: yearId,
                  yearLabel: label,
                  isCurrentYear: isCurrentYear,
                )),
        ],
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _termRow(Map<String, dynamic> t,
      {required String yearId,
      required String yearLabel,
      required bool isCurrentYear}) {
    final String month = '${t['month'] ?? t['term'] ?? ''}';
    final String classLevel =
        '${t['classLevel'] ?? t['className'] ?? ''}';
    final String? status = t['status']?.toString();
    final (Color bg, Color fg) = _statusColors(status);
    final int cells = t['cellCount'] is num ? (t['cellCount'] as num).toInt() : 0;
    final String teacher = '${t['teacherName'] ?? t['teacher'] ?? ''}';
    return Container(
      margin: const EdgeInsets.only(left: 12, bottom: 6),
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '$month — ${enClassCodeLabel(classLevel)}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.graphite900),
                ),
              ),
              PedaStatusBadge(
                  label: _statusLabel(status), bg: bg, fg: fg),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            '$cells entries'
            '${teacher.isNotEmpty ? ' · Teacher: $teacher' : ''}'
            '${(t['headTeacherInitials'] ?? '').toString().isNotEmpty ? ' · Head Teacher: ${t['headTeacherInitials']}' : ''}',
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 9.5, color: HelmPalette.graphite700),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              PedaButton(
                label: 'View',
                icon: Icons.visibility_outlined,
                small: true,
                onPressed: () => _viewTerm(month, classLevel),
              ),
              PedaButton(
                label: 'PDF',
                icon: Icons.picture_as_pdf_outlined,
                small: true,
                bg: const Color(0xFFDC2626),
                onPressed: () => pedaPdfShare(
                    context,
                    'Weekly Record $month ${enClassCodeLabel(classLevel)}',
                    '/pedagogy/monthly-plans/export-pdf'
                    '?academicYearId=$yearId&classLevel=$classLevel'
                    '&month=${Uri.encodeComponent(month)}'
                    '&teacherId=${t['teacherId'] ?? pedaUserId(ref) ?? ''}'
                    '&documentType=WEEKLY_RECORD'),
              ),
              // ⭐ Parité web (l.456-461) : « Reuse » masqué sur l'année
              //    courante — l'enregistrement est déjà dans le main tab.
              if (!isCurrentYear)
                PedaButton(
                  label: 'Reuse',
                  icon: Icons.copy_rounded,
                  small: true,
                  bg: const Color(0xFF1D4ED8),
                  busy: _busy,
                  onPressed: () => _reuseTerm(t, yearId, month, classLevel),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// Visionneuse inline (web WeeklyRecordViewer l.477-636) : grille
  /// subjects × 12 semaines, lecture seule.
  Future<void> _viewTerm(String month, String classLevel) async {
    final String? yearId = pedaAcademicYearId(ref);
    if (yearId == null) return;
    await pedaSheet<void>(
      context,
      title: 'Weekly Record of Work — $month',
      full: true,
      builder: (BuildContext ctx) => FutureBuilder<Map<String, dynamic>?>(
        future: widget.api.getRaw('/pedagogy/monthly-plans',
            <String, dynamic>{
          'academicYearId': yearId,
          'classLevel': classLevel,
          'month': month,
          'teacherId': widget.profile?.teacherId ?? pedaUserId(ref) ?? '',
          'documentType': 'WEEKLY_RECORD',
        }).then((dynamic d) => d is Map<String, dynamic> ? d : null),
        builder: (BuildContext ctx2,
            AsyncSnapshot<Map<String, dynamic>?> snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const PedaCenterLoader(message: 'Loading…');
          }
          final Map<String, dynamic>? plan = snap.data;
          final Map<String, String> bySubjectWeek =
              <String, String>{};
          final Set<String> subjects = <String>{};
          final dynamic cells = plan?['data'] is Map<String, dynamic>
              ? (plan!['data'] as Map<String, dynamic>)['cells']
              : plan?['cells'];
          if (cells is List) {
            for (final Map<String, dynamic> cell
                in cells.whereType<Map<String, dynamic>>()) {
              final String subj = '${cell['domain'] ?? ''}';
              final String week = '${cell['subDomain'] ?? ''}';
              subjects.add(subj);
              bySubjectWeek['$subj|$week'] =
                  pedaHtmlToPlain('${cell['content'] ?? ''}');
            }
          }
          final List<String> subjList = subjects.toList()..sort();
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            children: <Widget>[
              PedaInfoRow(label: 'Term', value: month),
              PedaInfoRow(label: 'Class', value: enClassCodeLabel(classLevel)),
              if (subjList.isEmpty)
                const PedaEmptyState(
                    message: 'No entries found in this record.',
                    icon: Icons.inbox_outlined)
              else ...<Widget>[
                for (final String subj in subjList) ...<Widget>[
                  Text(subj.toUpperCase(),
                      style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                          color: HelmPalette.navy800)),
                  const SizedBox(height: 5),
                  for (int w = 1; w <= 12; w++)
                    if ((bySubjectWeek['$subj|$w'] ?? '').isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 5),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            SizedBox(
                              width: 96,
                              child: Text('Week $w',
                                  style: const TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w800,
                                      color: HelmPalette.graphite700)),
                            ),
                            Expanded(
                              child: Text(bySubjectWeek['$subj|$w'] ?? '',
                                  style: const TextStyle(
                                      fontSize: 10,
                                      color: HelmPalette.graphite900)),
                            ),
                          ],
                        ),
                      ),
                  const SizedBox(height: 8),
                ],
                // ⭐ Parité web (l.605) : note de semaine fermée.
                Text(
                  'NOTE: WHEN THE SCHOOL IS SHUT DURING A COMPLETE WEEK '
                  'NO ENTRY SHOULD BE MADE',
                  style: const TextStyle(
                      fontSize: 9,
                      fontStyle: FontStyle.italic,
                      color: HelmPalette.graphite500),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  /// Reuse → POST /pedagogy/monthly-plans/duplicate-to-year (web l.209-235) :
  /// copie en Draft pour l'année courante, modifiable dans le main tab.
  Future<void> _reuseTerm(Map<String, dynamic> t, String yearId,
      String month, String classLevel) async {
    final bool ok = await pedaConfirm(
      context,
      title: 'Reuse this Weekly Record',
      message: 'A copy will be created as a Draft for $month — '
          '${enClassCodeLabel(classLevel)}. You can then edit it and submit '
          'it to the director.',
      confirmLabel: 'Reuse',
    );
    if (!ok) return;
    final String? targetYearId = pedaAcademicYearId(ref);
    final String? teacherId =
        widget.profile?.teacherId ?? pedaUserId(ref);
    if (targetYearId == null || teacherId == null) return;
    setState(() => _busy = true);
    try {
      await widget.api.postRaw('/pedagogy/monthly-plans/duplicate-to-year',
          <String, dynamic>{
        'academicYearId': yearId,
        'classLevel': classLevel,
        'month': month,
        'teacherId': t['teacherId'] ?? teacherId,
        'targetAcademicYearId': targetYearId,
        'targetTeacherId': teacherId,
      });
      if (!mounted) return;
      pedaToast(context,
          '✅ Weekly Record reused — Status: Draft. Edit it in the '
          '"Weekly Record of Work" tab.');
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
