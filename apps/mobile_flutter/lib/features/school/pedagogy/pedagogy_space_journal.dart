import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/helm_palette.dart';
import 'pedagogy_models2.dart';
import 'pedagogy_repository.dart';
import 'pedagogy_repository2.dart';
import 'pedagogy_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Cahier Journal & Fiches Pédagogiques (CahierJournalFichesContainer.tsx +
// CahierJournalTab.tsx + PedagogicalSheetsTab.tsx + CatalogueTab.tsx web).
//   Sous-onglets : Cahier Journal · Fiches Pédagogiques · Catalogue
//   • POST /pedagogy-space/cahier-journal (get-or-create) + PUT (autosave 10 s)
//   • GET /cahier-journal/{id}/fiches (stats « fiches à préparer »)
//   • POST /submit-with-fiches {dayRange} — email + WhatsApp + SMS
//   • GET /subjects/available + /hr/school-directors/by-level (visas)
//   • POST /pedagogy-space/homeworks (devoirs liés à la semaine)
//   • Fiches : GET/POST/PUT/DELETE /fiches + submit + export-pdf +
//     previous-years + duplicate-to-year
//   • Catalogue : GET /pedagogy-space/catalogue (arbre classe→année→trim→mois)
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyJournalContainer extends ConsumerStatefulWidget {
  const PedagogyJournalContainer({
    super.key,
    required this.api,
    required this.profile,
    required this.reload,
  });

  final PedagogyApi2 api;
  final PedaProfileFull? profile;
  final VoidCallback reload;

  @override
  ConsumerState<PedagogyJournalContainer> createState() =>
      _PedagogyJournalContainerState();
}

class _PedagogyJournalContainerState extends ConsumerState<PedagogyJournalContainer> {
  bool _loading = true;
  bool _busy = false;
  bool _autosaved = false;
  String _subTab = 'journal';
  List<PedaMyClass> _classes = const <PedaMyClass>[];
  String? _classId;
  DateTime _weekStart = _mondayOf(DateTime.now());
  Map<String, dynamic>? _journal;
  Map<String, dynamic>? _fichesInfo;
  List<Map<String, dynamic>> _subjectsAvail = const <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _tasks = const <Map<String, dynamic>>[];
  final Map<String, String> _cellContent = <String, String>{};
  // ⭐ 2026-12-15 — ZONES ENRICHIES : HTML BRUT conservé pour l'APERÇU riche
  //    (gras/souligné/puces/tableaux via PedaHtmlText — miroir du
  //    dangerouslySetInnerHTML web) pendant que _cellContent reste le TEXTE
  //    éditable avec marqueurs légers (**…**, *…*, ^{}…, |…|).
  final Map<String, String> _cellHtml = <String, String>{};
  final TextEditingController _obsCtrl = TextEditingController();
  String? _journalId;
  String? _signature;

  static DateTime _mondayOf(DateTime d) =>
      DateTime(d.year, d.month, d.day).subtract(Duration(days: d.weekday - 1));

  // ⭐ 2026-12-15 — copies brutes des entries (clés réservées web incluses :
  //    __fichesAPreparer__, __footerRight__, directorObservation par jour)
  //    renvoyées INTACTES au save — jamais d'écrasement des données web.
  final Map<String, dynamic> _entriesRaw = <String, dynamic>{};
  static const List<String> _days = <String>['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi'];
  static const List<String> _dayLabels = <String>['LUNDI', 'MARDI', 'MERCREDI', 'JEUDI', 'VENDREDI'];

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
      // ⭐ Parité web : teacherId du PROFIL prioritaire (User.id ≠ Teacher.id).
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
      if (_classId != null) await _loadJournal();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  PedaMyClass? get _currentClass =>
      _classes.where((PedaMyClass c) => (c.classId ?? c.id) == _classId).firstOrNull;

  String get _weekIso => _weekStart.toIso8601String().substring(0, 10);

  /// Charge (ou crée) le cahier journal de la semaine + stats fiches.
  Future<void> _loadJournal() async {
    final String? yearId = pedaAcademicYearId(ref);
    if (_currentClass == null || yearId == null) return;
    setState(() => _busy = true);
    try {
      final Map<String, dynamic>? j = await widget.api.getOrCreateCahierJournal(
        <String, dynamic>{
          'academicYearId': yearId,
          'teacherId': widget.profile?.teacherId ?? pedaUserId(ref),
          'classId': _classId,
          'weekStartDate': _weekIso,
          'className': _currentClass!.className,
        },
      );
      final Map<String, dynamic>? info = j?['id'] != null
          ? await widget.api.cahierJournalFiches(j!['id'].toString())
          : null;
      final List<Map<String, dynamic>> subjects = await widget.api
          .availableSubjects(yearId, _classId!, widget.profile?.teacherId ?? pedaUserId(ref));
      final Map<String, dynamic>? tasks = j?['id'] != null
          ? await widget.api.cahierJournalTasks(j!['id'].toString())
          : null;
      final Map<String, dynamic>? sig = await widget.api
          .teacherSignature(pedaUserId(ref) ?? '');
      if (!mounted) return;
      setState(() {
        _journal = j;
        _journalId = j?['id']?.toString();
        _fichesInfo = info;
        _subjectsAvail = subjects;
        _tasks = tasks?['tasks'] is List
            ? (tasks!['tasks'] as List).whereType<Map<String, dynamic>>().toList()
            : const <Map<String, dynamic>>[];
        _signature = sig?['signatureDataUrl']?.toString() ??
            sig?['signatureUrl']?.toString();
        _obsCtrl.text = j?['observations']?.toString() ?? '';
        // ⭐ 2026-12-15 — FORME WEB STRICTE des entries (JSONB imbriqué
        //    {jour: {colonne: html}} — CahierJournalTab l.477-492) :
        //    • lecture NESTED : entries[day][columnKey] ;
        //    • contenu HTML (RichTextEditor web) → texte propre
        //      (pedaHtmlToPlain) — FIN des « balises et écritures bizarres » ;
        //    • clés réservées (__fichesAPreparer__, __footerRight__…)
        //      PRÉSERVÉES dans _entriesRaw et renvoyées telles quelles au
        //      save — l'ancien save écrasait les fiches à préparer et les
        //      observations du directeur du web !
        final Map<String, dynamic> raw = j?['entries'] is Map<String, dynamic>
            ? Map<String, dynamic>.from(j!['entries'] as Map<String, dynamic>)
            : <String, dynamic>{};
        _entriesRaw
          ..clear()
          ..addAll(raw);
        _cellContent
          ..clear();
        for (final MapEntry<String, dynamic> day in raw.entries) {
          if (day.key.startsWith('__') || day.value is! Map<String, dynamic>) {
            continue;
          }
          final Map<String, dynamic> dayMap =
              day.value as Map<String, dynamic>;
          for (final MapEntry<String, dynamic> col in dayMap.entries) {
            _cellHtml['${day.key}|${col.key}'] = col.value?.toString() ?? '';
            _cellContent['${day.key}|${col.key}'] =
                pedaHtmlToPlain(col.value?.toString() ?? '');
          }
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
      return const PedaCenterLoader(message: 'Chargement du cahier journal…');
    }
    if (_classes.isEmpty) {
      return const PedaEmptyState(
        message: 'Aucune classe assignée — Pour préparer le cahier journal et '
            'les fiches pédagogiques, enregistrez d\u2019abord vos classes.',
        icon: Icons.class_outlined,
      );
    }
    final String status = _journal?['status']?.toString() ?? 'DRAFT';
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: PedaSubTabBar(
            tabs: <(String, String)>[
              ('journal', 'Cahier Journal'),
              ('fiches', 'Fiches Pédagogiques${_missingFiches > 0 ? ' ($_missingFiches)' : ''}'),
              ('catalogue', 'Catalogue'),
            ],
            active: _subTab,
            onSelect: (String id) => setState(() => _subTab = id),
          ),
        ),
        Expanded(child: _content(status)),
      ],
    );
  }

  int get _missingFiches {
    final dynamic stats = _fichesInfo?['stats'];
    if (stats is Map<String, dynamic>) {
      return (stats['totalFichesManquantes'] as num?)?.toInt() ?? 0;
    }
    return 0;
  }

  Widget _content(String status) {
    switch (_subTab) {
      case 'journal':
        return _journalView(status);
      case 'fiches':
        return PedagogyFichesTab(api: widget.api, profile: widget.profile, journalId: _journalId);
      case 'catalogue':
        return PedagogyCatalogueTab(api: widget.api);
      default:
        return _journalView(status);
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  // CAHIER JOURNAL
  // ═════════════════════════════════════════════════════════════════════════
  Widget _journalView(String status) {
    final bool locked = status == 'SUBMITTED' || status == 'VALIDATED';
    return RefreshIndicator(
      onRefresh: _loadJournal,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          // ⭐ 2026-12-14 — PANNEAU UNIQUE (retour direction : sélecteurs +
          //    boutons + document dans UNE SEULE carte, parité web).
          PedaPanel(
            title: 'Cahier Journal — ${_currentClass?.className ?? ''}',
            controls: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // ── Barre outils : classe + semaine + statut ──
                Row(
                  children: <Widget>[
                    Expanded(
                      child: PedaDropdown(
                        label: 'Classe',
                        value: _classId,
                        items: _classes
                            .map((PedaMyClass c) =>
                                ((c.classId ?? c.id), '${c.className} (${c.studentsCount} élèves)') as (String, String))
                            .toList(),
                        onChanged: (String? v) async {
                          setState(() => _classId = v);
                          await _loadJournal();
                        },
                      ),
                    ),
                    IconButton(
                      onPressed: () async {
                        setState(() => _weekStart = _weekStart.subtract(const Duration(days: 7)));
                        await _loadJournal();
                      },
                      icon: const Icon(Icons.chevron_left_rounded),
                    ),
                    Expanded(
                      child: Center(
                        child: Text(
                          'du ${pedaDate(_weekIso)} au '
                          '${pedaDate(_weekStart.add(const Duration(days: 4)).toIso8601String())}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.graphite700),
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () async {
                        setState(() => _weekStart = _weekStart.add(const Duration(days: 7)));
                        await _loadJournal();
                      },
                      icon: const Icon(Icons.chevron_right_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    _statusBadge(status),
                    const Spacer(),
                    if (_autosaved)
                      const Text('Enregistré ✓',
                          style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF047857))),
                  ],
                ),
                if (status == 'REJECTED') ...<Widget>[
                  const SizedBox(height: 8),
                  PedaBanner(
                    text: 'Motif du rejet : ${_journal?['rejectionReason'] ?? _journal?['directorObservation'] ?? '—'}',
                    bg: const Color(0xFFFFF1F2),
                    fg: const Color(0xFF9F1239),
                    icon: Icons.warning_amber_outlined,
                  ),
                ],
                if (locked) ...<Widget>[
                  const SizedBox(height: 8),
                  PedaBanner(
                    text: 'Ce cahier journal est verrouillé (statut : $status).',
                    bg: const Color(0xFFF1F5F9),
                    fg: const Color(0xFF64748B),
                    icon: Icons.lock_outline_rounded,
                  ),
                ],
                const SizedBox(height: 10),

                // ── Actions ──
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: <Widget>[
                    PedaButton(
                      label: 'Enregistrer',
                      icon: Icons.save_outlined,
                      small: true,
                      busy: _busy,
                      onPressed: locked ? null : () => _saveJournal(context),
                    ),
                    PedaButton(
                      label: 'Soumettre',
                      icon: Icons.send_outlined,
                      small: true,
                      bg: const Color(0xFF0E9F6E),
                      busy: _busy,
                      onPressed: locked ? null : () => _submitModal(context),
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

          // ── Document : grille matières × jours ──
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
                  'CAHIER JOURNAL — ${_currentClass?.className ?? ''}',
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.6,
                      color: HelmPalette.graphite900),
                ),
                Text(
                  'Nom de la classe : ${_currentClass?.className ?? '—'} — '
                  'Effectif : ${_currentClass?.studentsCount ?? 0} élèves '
                  '(${_currentClass?.boys ?? 0} G, ${_currentClass?.girls ?? 0} F)',
                  style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF334155)),
                ),
                const SizedBox(height: 2),
                Text(
                  'Semaine du ${pedaDate(_weekIso)} au '
                  '${pedaDate(_weekStart.add(const Duration(days: 4)).toIso8601String())}',
                  style: const TextStyle(
                      fontSize: 10, color: HelmPalette.graphite500),
                ),
                const SizedBox(height: 10),
                if (_subjectsAvail.isEmpty)
                  const PedaEmptyState(
                    message: 'Aucune matière configurée pour cette classe.',
                    icon: Icons.menu_book_outlined,
                  )
                else
                  _journalGrid(locked),
                const SizedBox(height: 12),

                // ── Observations générales ──
                Text(
                  status == 'VALIDATED' || status == 'REJECTED'
                      ? 'Observation générale du Directeur'
                      : 'Observations générales de la semaine',
                  style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w900,
                      color: status == 'VALIDATED' || status == 'REJECTED'
                          ? const Color(0xFF9F1239)
                          : HelmPalette.graphite500),
                ),
                const SizedBox(height: 5),
                TextFormField(
                  controller: _obsCtrl,
                  maxLines: 3,
                  enabled: !locked,
                  style: const TextStyle(fontSize: 11.5),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: 'Observations générales de la semaine…',
                    fillColor: const Color(0xFFF8FAFC),
                    filled: true,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: HelmPalette.borderLight)),
                  ),
                ),

                // ── Signatures ──
                const SizedBox(height: 12),
                _signatureRow(status),
              ],
            ),
          ),
                const SizedBox(height: 12),

                // ── Bloc « Fiches à préparer » ──
                _fichesToPrepareBlock(),

                // ── Travaux & Suivi de la semaine ──
                _tasksBlock(context, locked),
              ],
            ),
          ),
        ],
      ),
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

  // ⭐ 2026-12-15 — GRILLE WEB STRICTE (CahierJournalTab l.572-655 + 1468-1610)
  //    : JOURS en LIGNES (Lundi→Vendredi avec dates), COLONNES = matières
  //    dynamiques GROUPÉES (Français / Éducation sociale / Éducation
  //    artistique + matières isolées), réparties en 2 pages RECTO/VERSO
  //    (moitié/moitié), + colonne OBSERVATIONS ; badge « Fiche à préparer »
  //    par cellule et observation du DIRECTEUR en rouge sous chaque jour.
  //    (L'ancienne grille matière-en-ligne était une simplification.)
  static const List<(String, List<String>)> _subjectGroups = <(String, List<String>)>[
    (
      'Français',
      <String>[
        'Dictée', 'Grammaire', 'Exercices structuraux', 'Conjugaison',
        'Communication orale', 'Orthographe', 'Lecture', 'Vocabulaire',
        'Expression écrite', 'Graphisme', 'Écriture', 'Combinatoire',
        'Dictee', 'Exercices Structuraux', 'Communication Orale',
        'Expression Ecrite', 'Conte', 'Récitation',
      ],
    ),
    (
      'Éducation sociale',
      <String>['Morale', 'Civisme', 'Histoire', 'Géographie', 'Geographie',
        'Education sociale', 'Éducation sociale'],
    ),
    (
      'Éducation artistique',
      <String>[
        'Chant', 'Poésie', 'Dessin', 'Compte', 'Couture', 'Atelier',
        'Art dramatique', 'Éducation artistique plastique',
        'Éducation artistique vivante', 'Education artistique plastique',
        'Education artistique vivante', 'Poesie',
        'Éducation Artistique (EA) Plastique', 'Éducation Artistique (EA) Vivant',
        'Education Artistique (EA) Plastique', 'Education Artistique (EA) Vivant',
        'Éducation artistique plastique (EA)', 'Éducation artistique vivante (EA)',
        'Éducation artistique vivant', 'Education artistique vivant',
      ],
    ),
  ];

  /// Normalisation web (l.610-617) : minuscules + accents retirés +
  /// parenthèses retirées + espaces compactés.
  static String _normalizeSubject(String s) {
    String out = s.toLowerCase();
    final StringBuffer b = StringBuffer();
    // NFD approximatif : retire les diacritiques courants FR.
    const Map<String, String> accents = <String, String>{
      'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', 'à': 'a', 'â': 'a', 'ä': 'a',
      'ù': 'u', 'û': 'u', 'ü': 'u', 'î': 'i', 'ï': 'i', 'ô': 'o', 'ö': 'o',
      'ç': 'c', 'ÿ': 'y', 'æ': 'ae', 'œ': 'oe',
    };
    for (final int rune in out.runes) {
      final String ch = String.fromCharCode(rune);
      b.write(accents[ch] ?? ch);
    }
    out = b.toString();
    out = out.replaceAll(RegExp(r'\([^)]*\)'), ' ');
    out = out.replaceAll(RegExp(r'\s+'), ' ').trim();
    return out;
  }

  /// Colonnes groupées (web groupedColumns l.625-650).
  List<(String, List<Map<String, dynamic>>)> get _groupedColumns {
    final List<(String, List<Map<String, dynamic>>)> cols =
        <(String, List<Map<String, dynamic>>)>[];
    final Set<String> used = <String>{};
    for (final (String, List<String>) g in _subjectGroups) {
      final List<Map<String, dynamic>> match = <Map<String, dynamic>>[];
      for (final Map<String, dynamic> s in _subjectsAvail) {
        final String n =
            s['subjectName']?.toString() ?? s['name']?.toString() ?? '';
        if (n.isEmpty) continue;
        final String norm = _normalizeSubject(n);
        if (g.$2.any((String m) => _normalizeSubject(m) == norm)) {
          match.add(s);
          used.add('${s['subjectId'] ?? n}');
        }
      }
      if (match.isNotEmpty) cols.add((g.$1, match));
    }
    for (final Map<String, dynamic> s in _subjectsAvail) {
      final String n =
          s['subjectName']?.toString() ?? s['name']?.toString() ?? '';
      if (n.isEmpty) continue;
      if (!used.contains('${s['subjectId'] ?? n}')) {
        cols.add((n, <Map<String, dynamic>>[s]));
      }
    }
    return cols;
  }

  List<(String, List<Map<String, dynamic>>)> get _rectoColumns {
    final List<(String, List<Map<String, dynamic>>)> all = _groupedColumns;
    final int half = (all.length + 1) ~/ 2; // Math.ceil — web l.653
    return all.sublist(0, half);
  }

  List<(String, List<Map<String, dynamic>>)> get _versoColumns {
    final List<(String, List<Map<String, dynamic>>)> all = _groupedColumns;
    final int half = (all.length + 1) ~/ 2;
    return all.sublist(half);
  }

  Widget _journalGrid(bool locked) {
    final bool isMaternelle =
        '${_journal?['schoolLevelCode'] ?? ''}'.toUpperCase().contains('MATERN') ||
            (_currentClass?.className ?? '').toUpperCase().contains('MAT');
    return Column(
      children: <Widget>[
        _journalPageTable(_rectoColumns, 'Page 1 — Recto', locked, isMaternelle),
        if (_versoColumns.isNotEmpty) ...<Widget>[
          const SizedBox(height: 14),
          _journalPageTable(_versoColumns, 'Page 2 — Verso', locked, isMaternelle),
        ],
      ],
    );
  }

  static const double _kDayColW = 92;
  static const double _kSubjectColW = 150;
  static const double _kObsColW = 150;

  Widget _journalPageTable(
      List<(String, List<Map<String, dynamic>>)> cols, String pageLabel,
      bool locked, bool isMaternelle) {
    Widget th(String label, double w, {bool left = false}) => Container(
          width: w,
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
          decoration: BoxDecoration(
            color: const Color(0xFFF1F5F9),
            border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
          ),
          alignment: left ? Alignment.centerLeft : Alignment.center,
          child: Text(label, textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 8,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF334155))),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(pageLabel.toUpperCase(),
            style: const TextStyle(
                fontSize: 8.5,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.4,
                color: Color(0xFF64748B))),
        const SizedBox(height: 5),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // En-tête : JOURS | colonnes (groupe + sous-libellés) | OBSERVATIONS
              Row(children: <Widget>[
                th('JOURS', _kDayColW),
                for (final (String, List<Map<String, dynamic>>) col in cols)
                  Container(
                    width: _kSubjectColW,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      border:
                          Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
                    ),
                    padding: const EdgeInsets.all(3),
                    child: Column(children: <Widget>[
                      Text(col.$1.toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 7.5,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF334155))),
                      if (col.$2.length > 1)
                        Text(
                          col.$2
                              .map((Map<String, dynamic> s) =>
                                  s['subjectName']?.toString() ??
                                      s['name']?.toString() ?? '')
                              .join(' · '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 5.5, color: Color(0xFF94A3B8)),
                        ),
                    ]),
                  ),
                th('OBSERVATIONS', _kObsColW),
              ]),
              // Lignes jours (1 ligne = 1 jour + dates).
              for (int d = 0; d < 5; d++) ...<Widget>[
                Row(children: <Widget>[
                  Container(
                    width: _kDayColW,
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      border:
                          Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(_dayLabels[d],
                            style: const TextStyle(
                                fontSize: 8,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF334155))),
                        Text(pedaDate(_weekStart
                                .add(Duration(days: d))
                                .toIso8601String()
                                .substring(0, 10)),
                            style: const TextStyle(
                                fontSize: 6.5, color: Color(0xFF94A3B8))),
                      ],
                    ),
                  ),
                  for (final (String, List<Map<String, dynamic>>) col in cols)
                    _journalCell(col.$1, d, locked, isMaternelle),
                  _observationsCell(d, locked),
                ]),
                // ⭐ Observation du DIRECTEUR (web l.1553-1559) — bloc rouge.
                if (pedaHtmlToPlain(_entriesRaw[_days[d]]
                            is Map<String, dynamic>
                        ? (((_entriesRaw[_days[d]]
                                as Map<String, dynamic>)['directorObservation'] ??
                                '')
                                .toString())
                            : '')
                        .trim()
                        .isNotEmpty)
                  Container(
                    width: _kDayColW +
                        cols.length * _kSubjectColW +
                        _kObsColW,
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('Observation du Directeur',
                            style: TextStyle(
                                fontSize: 7,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFFDC2626))),
                        Text(
                          pedaHtmlToPlain(((_entriesRaw[_days[d]]
                                      as Map<String, dynamic>)['directorObservation'] ??
                                  '')
                              .toString()),
                          style: const TextStyle(
                              fontSize: 7.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF7F1D1D)),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// Colonne OBSERVATIONS d'un jour (web l.1544-1559).
  Widget _observationsCell(int dayIdx, bool locked) {
    final String key = '${_days[dayIdx]}|observations';
    final String text = _cellContent[key] ?? '';
    return Container(
      width: _kObsColW,
      height: 96,
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
      ),
      child: InkWell(
        onTap: locked
            ? null
            : () => _editCell(context, key, 'Observations', dayIdx),
        child: Padding(
          padding: const EdgeInsets.all(4),
          // ⭐ APERÇU RICHE — HTML web réel si disponible, sinon conversion
          //    des marqueurs mobiles (gras/souligné/puces) — miroir du web.
          child: PedaHtmlText(
            html: (_cellHtml[key] != null && _cellHtml[key]!.isNotEmpty)
                ? _cellHtml[key]!
                : pedaPlainToHtmlRich(text),
            fontSize: 7.5,
            weight: FontWeight.w600,
            maxLines: 6,
            color: text.isEmpty
                ? const Color(0xFFCBD5E1)
                : HelmPalette.graphite700,
          ),
        ),
      ),
    );
  }

  /// Cellule journal — contenu de séance + badge fiche préparée/à préparer
  /// (largeur fixe, JOURS en lignes — parité web).
  Widget _journalCell(String subj, int dayIdx, bool locked, bool isMaternelle) {
    // ⭐ Les entrées web sont indexées par jour MINUSULE + clé de colonne
    //    (nom du groupe ou nom de matière) — même clé en écriture.
    final String key = '${_days[dayIdx]}|$subj';
    final String text = _cellContent[key] ?? '';
    final bool ficheReady = _ficheReadyFor(subj, _dayLabels[dayIdx]);
    return Container(
      width: _kSubjectColW,
      height: 96,
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
      ),
      child: Column(
        children: <Widget>[
          Expanded(
            child: InkWell(
              onTap: locked ? null : () => _editCell(context, key, subj, dayIdx),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  // ⭐ APERÇU RICHE — HTML web réel si disponible, sinon
                  //    conversion des marqueurs mobiles (miroir du
                  //    dangerouslySetInnerHTML web, CahierJournalTab l.2593).
                  child: PedaHtmlText(
                    html: (_cellHtml[key] != null && _cellHtml[key]!.isNotEmpty)
                        ? _cellHtml[key]!
                        : pedaPlainToHtmlRich(text),
                    fontSize: 7.5,
                    weight: FontWeight.w600,
                    maxLines: 5,
                    color: text.isEmpty
                        ? const Color(0xFFCBD5E1)
                        : HelmPalette.graphite700,
                  ),
                ),
              ),
            ),
          ),
          if (!isMaternelle)
            GestureDetector(
              onTap: () => setState(() => _subTab = 'fiches'),
              child: Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 3, vertical: 1.5),
                decoration: BoxDecoration(
                  color: ficheReady
                      ? const Color(0xFFDCFCE7)
                      : const Color(0xFFFEF3C7),
                ),
                child: Text(
                  ficheReady ? '✓ Fiche préparée' : 'Fiche à préparer +',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 6.5,
                      fontWeight: FontWeight.w900,
                      color: ficheReady
                          ? const Color(0xFF166534)
                          : const Color(0xFFB45309)),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Fiche préparée pour (matière, jour) — depuis les stats du backend.
  bool _ficheReadyFor(String subject, String day) {
    final dynamic mp = _fichesInfo?['matieresPlanifiees'];
    if (mp is Map<String, dynamic>) {
      final String d = day.toLowerCase(); // stats indexées jour minuscule
      final dynamic dayInfo = mp[day] ?? mp[d] ?? mp['${d[0].toUpperCase()}${d.substring(1)}'];
      if (dayInfo is List) {
        for (final Map<String, dynamic> m in dayInfo
            .whereType<Map<String, dynamic>>()) {
          if ((m['matiere']?.toString() ?? '') == subject) {
            return m['fichePreparede'] == true || m['ficheId'] != null;
          }
        }
      }
    }
    return false;
  }

  Future<void> _editCell(BuildContext context, String key, String subj, int dayIdx) async {
    final TextEditingController ctrl =
        TextEditingController(text: _cellContent[key] ?? '');
    await pedaSheet<void>(
      context,
      title: '$subj — ${_dayLabels[dayIdx]}',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          shrinkWrap: true,
          children: <Widget>[
            // ⭐ 2026-12-15 — ZONE ENRICHIE (miroir du RichTextEditor web) :
            //    barre d'insertions Titre souligné / Gras / exposant / indice /
            //    listes / Tableau / Symboles mathématiques.
            PedaRichField(
              label: 'Séance de la journée',
              controller: ctrl,
              minLines: 5,
              maxLines: 14,
              hint: 'Contenu / activités de la séance…',
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                PedaButton(
                  label: 'Annuler',
                  small: true,
                  bg: const Color(0xFFF1F5F9),
                  fg: HelmPalette.graphite700,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                const SizedBox(width: 8),
                PedaButton(
                  label: 'OK',
                  onPressed: () {
                    setState(() {
                      _cellContent[key] = ctrl.text.trim();
                      _cellHtml[key] = pedaPlainToHtmlRich(ctrl.text.trim());
                    });
                    Navigator.of(ctx).pop();
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _signatureRow(String status) {
    final String directorName =
        _journal?['directorName']?.toString() ?? 'Le Directeur / La Directrice';
    return Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Visa du $directorName',
                style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    color: HelmPalette.graphite700),
              ),
              const SizedBox(height: 4),
              Text(
                status == 'VALIDATED'
                    ? 'Cahier journal validé — signature apposée'
                    : status == 'SUBMITTED'
                        ? 'Cahier journal soumis — en attente…'
                        : status == 'REJECTED'
                            ? 'Rejeté — à corriger'
                            : 'La signature du directeur apparaîtra après validation',
                style: const TextStyle(
                    fontSize: 9,
                    fontStyle: FontStyle.italic,
                    color: HelmPalette.graphite500),
              ),
            ],
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Visa du Titulaire',
                style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    color: HelmPalette.graphite700),
              ),
              const SizedBox(height: 4),
              if (_signature != null)
                PedaSignatureImage(dataUrl: _signature!, height: 40)
              else
                Text(
                  'Aucune signature — créez-la côté web (Paramètres) ou via '
                  'l\u2019onglet Matériel (Signer la réception).',
                  style: const TextStyle(
                      fontSize: 9,
                      fontStyle: FontStyle.italic,
                      color: HelmPalette.graphite500),
                ),
            ],
          ),
        ),
      ],
    );
  }

  // ── Bloc « Fiches à préparer » ──
  Widget _fichesToPrepareBlock() {
    if (_journalId == null) return const SizedBox.shrink();
    final dynamic stats = _fichesInfo?['stats'];
    if (stats is! Map<String, dynamic>) return const SizedBox.shrink();
    final int planifiees = (stats['totalFichesManquantes'] as num?)?.toInt() ?? 0;
    final int preparees = (stats['totalFichesPreparees'] as num?)?.toInt() ?? 0;
    final int total = (stats['totalFiches'] as num?)?.toInt() ?? 0;
    final bool allReady = stats['toutesFichesPreparees'] == true;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: allReady ? const Color(0xFFF0FDF4) : const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: allReady ? const Color(0xFF86EFAC) : const Color(0xFFFCD34D)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            allReady
                ? 'Toutes les fiches pédagogiques sont préparées ✨'
                : '$planifiees fiche(s) pédagogique(s) à préparer pour cette semaine',
            style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w900,
                color: allReady ? const Color(0xFF166534) : const Color(0xFF92400E)),
          ),
          const SizedBox(height: 4),
          Text(
            '$preparees/$total fiches préparées',
            style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: allReady ? const Color(0xFF166534) : const Color(0xFFB45309)),
          ),
          const SizedBox(height: 6),
          PedaButton(
            label: 'Aller aux Fiches Pédagogiques',
            icon: Icons.description_outlined,
            small: true,
            onPressed: () => setState(() => _subTab = 'fiches'),
          ),
        ],
      ),
    );
  }

  // ── Travaux & Suivi de la semaine (devoirs liés) ──
  Widget _tasksBlock(BuildContext context, bool locked) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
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
                  'Travaux & Suivi de la semaine',
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.graphite900),
                ),
              ),
              PedaButton(
                label: 'Créer un devoir lié',
                icon: Icons.add_rounded,
                small: true,
                onPressed: locked ? null : () => _homeworkModal(context),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_tasks.isEmpty)
            Text(
              'Aucun devoir/exercice/leçon lié à cette semaine.',
              style: const TextStyle(
                  fontSize: 11,
                  fontStyle: FontStyle.italic,
                  color: HelmPalette.graphite500),
            )
          else
            ..._tasks.map((Map<String, dynamic> t) {
              final dynamic stats = t['stats'] is Map<String, dynamic>
                  ? t['stats'] as Map<String, dynamic>
                  : const <String, dynamic>{};
              final String type = t['taskType']?.toString() ?? 'HOMEWORK';
              final String typeLabel = switch (type) {
                'LESSON' => 'Leçon à recopier',
                'RECITATION' => 'Récitation',
                'RESEARCH' => 'Recherche-Exposé',
                'PRACTICAL' => 'Activité pratique',
                'PROJECT' => 'Projet',
                _ => 'Devoir',
              };
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            t['title']?.toString() ?? t['description']?.toString() ?? 'Devoir',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.graphite900),
                          ),
                        ),
                        PedaStatusBadge(
                          label: typeLabel,
                          bg: const Color(0xFFE0E7FF),
                          fg: const Color(0xFF3730A3),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '📅 Échéance ${pedaDate(t['dueDate']?.toString())} · '
                      '📊 Note max ${t['maxScore'] ?? 20}',
                      style: const TextStyle(
                          fontSize: 9.5, color: HelmPalette.graphite500),
                    ),
                    if (stats.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(
                        '✓ ${stats['done'] ?? 0} · ✗ ${stats['notDone'] ?? 0} · '
                        '⏳ ${stats['late'] ?? 0} / ${stats['totalStudents'] ?? 0} élèves',
                        style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: HelmPalette.navy700),
                      ),
                    ],
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  /// Modal « Créer un devoir lié à la semaine » (POST /pedagogy-space/homeworks).
  Future<void> _homeworkModal(BuildContext context) async {
    final TextEditingController titleCtrl = TextEditingController();
    final TextEditingController descCtrl = TextEditingController();
    final TextEditingController maxCtrl = TextEditingController(text: '20');
    final TextEditingController dueCtrl = TextEditingController(
        text: _weekStart.add(const Duration(days: 4)).toIso8601String().substring(0, 10));
    String type = 'HOMEWORK';
    await pedaSheet<void>(
      context,
      title: 'Créer un devoir lié à la semaine',
      full: true,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          children: <Widget>[
            PedaField(
              label: 'Titre *',
              controller: titleCtrl,
              hint: 'Ex : Exercices sur les fractions',
            ),
            const SizedBox(height: 10),
            PedaField(
              label: 'Description',
              controller: descCtrl,
              maxLines: 3,
            ),
            const SizedBox(height: 10),
            PedaDropdown(
              label: 'Type',
              value: type,
              items: const <(String, String)>[
                ('HOMEWORK', 'Devoir'),
                ('LESSON', 'Leçon à recopier'),
                ('RECITATION', 'Récitation'),
                ('RESEARCH', 'Recherche-Exposé'),
                ('PRACTICAL', 'Activité pratique'),
                ('PROJECT', 'Projet'),
              ],
              onChanged: (String? v) => setModal(() => type = v ?? 'HOMEWORK'),
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: PedaField(
                    label: 'Note max',
                    controller: maxCtrl,
                    keyboardType: TextInputType.number,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: PedaField(
                    label: 'Date d\u2019échéance *',
                    controller: dueCtrl,
                    hint: 'AAAA-MM-JJ',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                PedaButton(
                  label: 'Annuler',
                  small: true,
                  bg: const Color(0xFFF1F5F9),
                  fg: HelmPalette.graphite700,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                const SizedBox(width: 8),
                PedaButton(
                  label: 'Créer le devoir',
                  busy: _busy,
                  onPressed: () async {
                    if (titleCtrl.text.trim().isEmpty || dueCtrl.text.trim().isEmpty) {
                      pedaToast(ctx, 'Titre et échéance obligatoires', error: true);
                      return;
                    }
                    setState(() => _busy = true);
                    try {
                      await widget.api.createHomework(<String, dynamic>{
                        'academicYearId': pedaAcademicYearId(ref),
                        'schoolLevelId': _journal?['schoolLevelId'],
                        'teacherId': widget.profile?.teacherId ?? pedaUserId(ref),
                        'classId': _classId,
                        'title': titleCtrl.text.trim(),
                        'description': descCtrl.text.trim(),
                        'dueDate': dueCtrl.text.trim(),
                        'taskType': type,
                        'maxScore': num.tryParse(maxCtrl.text) ?? 20,
                        'cahierJournalId': _journalId,
                      });
                      if (mounted) pedaToast(context, 'Devoir créé');
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      await _loadJournal();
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

  // ── Sauvegarde / soumission ──
  Future<void> _saveJournal(BuildContext context) async {
    if (_journalId == null) return;
    if (_cellContent.values.every((String v) => v.trim().isEmpty)) {
      pedaToast(context,
          'Aucun contenu à enregistrer… Remplissez au moins une cellule',
          error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.api.updateCahierJournal(
        _journalId!,
        <String, dynamic>{
          'entries': _buildEntriesPayload(),
          'observations': _obsCtrl.text.trim(),
        },
      );
      if (!mounted) return;
      setState(() => _autosaved = true);
      pedaToast(context, 'Cahier journal enregistré');
      await _loadJournal();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// ⭐ 2026-12-15 — payload entries FORME WEB (l.477-492) : {jour: {colonne:
  ///    html}} avec les clés réservées conservées telles quelles. Le texte
  ///    saisi sur mobile est converti en HTML sûr (\n → <br>) pour rester
  ///    lisible par l'éditeur riche du web — et réciproquement au chargement.
  Map<String, dynamic> _buildEntriesPayload() {
    final Map<String, dynamic> out = <String, dynamic>{
      for (final MapEntry<String, dynamic> e in _entriesRaw.entries)
        if (e.key.startsWith('__')) e.key: e.value,
    };
    // Jours de la semaine : fusion raw + cellules éditées.
    for (int i = 0; i < _days.length; i++) {
      final String day = _days[i];
      final Map<String, dynamic> dayMap = <String, dynamic>{};
      final dynamic rawDay = _entriesRaw[day];
      if (rawDay is Map<String, dynamic>) {
        dayMap.addAll(rawDay);
      }
      for (final MapEntry<String, String> e in _cellContent.entries) {
        final int sep = e.key.indexOf('|');
        if (sep <= 0) continue;
        final String cellDay = e.key.substring(0, sep);
        final String cellCol = e.key.substring(sep + 1);
        if (cellDay != day) continue;
        if (e.value.trim().isEmpty) {
          dayMap.remove(cellCol);
        } else if (cellCol == 'directorObservation') {
          dayMap[cellCol] = e.value.trim(); // texte brut du directeur
        } else {
          dayMap[cellCol] = pedaPlainToHtmlRich(e.value.trim());
        }
      }
      out[day] = dayMap;
    }
    return out;
  }

  /// Modal « Soumettre au directeur » — cases Lun/Ven + avertissement.
  Future<void> _submitModal(BuildContext context) async {
    final Set<String> days = _dayLabels.toSet();
    await pedaSheet<void>(
      context,
      title: 'Soumettre au directeur',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          shrinkWrap: true,
          children: <Widget>[
            PedaInfoRow(label: 'Classe', value: _currentClass?.className ?? '—'),
            PedaInfoRow(label: 'Semaine', value: 'du ${pedaDate(_weekIso)}'),
            const SizedBox(height: 10),
            Text(
              'Jours à soumettre (fiches pédagogiques liées)',
              style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite700),
            ),
            const SizedBox(height: 6),
            PedaChipMulti(
              options: <(String, String)>[
                for (int i = 0; i < 5; i++) (_dayLabels[i], _dayLabels[i]),
              ],
              selected: days,
              onToggle: (String id) => setModal(() {
                days.contains(id) ? days.remove(id) : days.add(id);
              }),
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                InkWell(
                  onTap: () => setModal(() {
                    days
                      ..clear()
                      ..addAll(_dayLabels);
                  }),
                  child: const Text('Tout sélectionner',
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy700)),
                ),
                const SizedBox(width: 10),
                InkWell(
                  onTap: () => setModal(() => days.clear()),
                  child: const Text('Tout désélectionner',
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite500)),
                ),
              ],
            ),
            const SizedBox(height: 10),
            PedaBanner(
              text: '⚠️ La soumission est irréversible : le directeur sera '
                  'notifié par email, WhatsApp et SMS.',
              bg: const Color(0xFFFFF1F2),
              fg: const Color(0xFF9F1239),
              icon: Icons.warning_amber_outlined,
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                PedaButton(
                  label: 'Annuler',
                  small: true,
                  bg: const Color(0xFFF1F5F9),
                  fg: HelmPalette.graphite700,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                const SizedBox(width: 8),
                PedaButton(
                  label: 'Soumettre',
                  busy: _busy,
                  bg: const Color(0xFF0E9F6E),
                  onPressed: () async {
                    if (_journalId == null) return;
                    setState(() => _busy = true);
                    try {
                      await _saveJournalInternal();
                      await widget.api.submitCahierJournalWithFiches(
                          _journalId!, days.toList());
                      if (mounted) {
                        pedaToast(context,
                            'Cahier journal + fiches soumis — le directeur a été notifié');
                      }
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      await _loadJournal();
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

  Future<void> _saveJournalInternal() async {
    if (_journalId == null) return;
    await widget.api.updateCahierJournal(
      _journalId!,
      <String, dynamic>{
        'entries': _buildEntriesPayload(),
        'observations': _obsCtrl.text.trim(),
      },
    );
  }

  Future<void> _pdf(BuildContext context) async {
    if (_journalId == null) return;
    // ⭐ 2026-12-11 — PDF via l'API directe (découplage Vercel).
    pedaPdfShare(
      context,
      'Cahier Journal — ${_currentClass?.className ?? ''}',
      '/pedagogy-space/cahier-journal/$_journalId/export?format=pdf',
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// SOUS-ONGLET FICHES PÉDAGOGIQUES (PedagogicalSheetsTab.tsx)
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyFichesTab extends ConsumerStatefulWidget {
  const PedagogyFichesTab({
    super.key,
    required this.api,
    required this.profile,
    this.journalId,
  });

  final PedagogyApi2 api;
  final PedaProfileFull? profile;
  final String? journalId;

  @override
  ConsumerState<PedagogyFichesTab> createState() => _PedagogyFichesTabState();
}

class _PedagogyFichesTabState extends ConsumerState<PedagogyFichesTab> {
  bool _loading = true;
  bool _busy = false;
  List<Map<String, dynamic>> _fiches = const <Map<String, dynamic>>[];
  List<PedaMyClass> _classes = const <PedaMyClass>[];
  String? _classId;
  String _typeFilter = '';

  static const Map<String, String> _sheetTypeLabels = <String, String>{
    'MATH': 'Mathématiques',
    'FRANCAIS': 'Français',
    'EST': 'EST',
    'ES': 'Éducation Sociale',
    'EA': 'Éducation Artistique',
    'EPS': 'EPS',
    'STANDARD': 'Anglais / Informatique (fiche standard)',
    'DOMAINE': 'Domaine (n° à renseigner)',
    'DOMAINE_2': 'Domaine 2',
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final String? yearId = pedaAcademicYearId(ref);
    if (yearId == null) {
      setState(() => _loading = false);
      return;
    }
    try {
      final List<PedaMyClass> classes = await widget.api
          .getRaw('/pedagogy-space/my-classes',
              <String, dynamic>{'teacherId': widget.profile?.teacherId ?? pedaUserId(ref), 'academicYearId': yearId})
          .then((dynamic d) => (d is List
              ? d.whereType<Map<String, dynamic>>().map(PedaMyClass.fromJson).toList()
              : const <PedaMyClass>[]));
      final List<Map<String, dynamic>> fiches = await widget.api.fiches(
        yearId,
        _classId,
        _typeFilter.isEmpty ? null : _typeFilter,
        teacherId: widget.profile?.teacherId ?? pedaUserId(ref),
      );
      if (!mounted) return;
      setState(() {
        _classes = classes;
        _classId ??= classes.isNotEmpty ? classes.first.classId : null;
        _fiches = fiches;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const PedaCenterLoader(message: 'Chargement des fiches…');
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          if (_classId == null)
            const PedaEmptyState(
              message: 'Sélectionnez une classe pour afficher les fiches.',
              icon: Icons.description_outlined,
            )
          else
            // ⭐ 2026-12-14 — PANNEAU UNIQUE (sélecteurs + boutons + fiches
            //    dans une seule carte, parité web).
            PedaPanel(
              title: 'Fiches pédagogiques',
              controls: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  PedaDropdown(
                    label: 'Classe (obligatoire)',
                    value: _classId,
                    items: _classes
                        .map((PedaMyClass c) =>
                            ((c.classId ?? c.id), c.className ?? 'Classe') as (String, String))
                        .toList(),
                    onChanged: (String? v) async {
                      setState(() => _classId = v);
                      await _load();
                    },
                  ),
                  const SizedBox(height: 8),
                  PedaFilterRow(
                    label: 'TYPE DE FICHE',
                    options: <(String, String)>[
                      const ('', 'Tous les types'),
                      ..._sheetTypeLabels.entries
                          .map((MapEntry<String, String> e) => (e.key, e.value) as (String, String)),
                    ],
                    selectedId: _typeFilter,
                    onSelect: (String id) {
                      setState(() => _typeFilter = id);
                      _load();
                    },
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: <Widget>[
                      PedaButton(
                        label: 'Réutiliser fiche année précédente',
                        icon: Icons.history_rounded,
                        small: true,
                        bg: const Color(0xFF0E9F6E),
                        onPressed: () => _previousYearsModal(context),
                      ),
                      PedaButton(
                        label: 'Nouvelle fiche',
                        icon: Icons.add_rounded,
                        small: true,
                        onPressed: () => _ficheEditor(context, null),
                      ),
                    ],
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const SizedBox(height: 2),
                  if (_fiches.isEmpty)
                    const PedaEmptyState(
                      message: 'Aucune fiche pédagogique — Créez votre première fiche '
                          'en cliquant sur "Nouvelle fiche".',
                      icon: Icons.description_outlined,
                    )
                  else
                    ..._fiches.map((Map<String, dynamic> f) => _ficheCard(context, f)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _ficheCard(BuildContext context, Map<String, dynamic> f) {
    final String type = f['sheetType']?.toString() ?? 'STANDARD';
    final String status = f['status']?.toString() ?? 'DRAFT';
    final String title = f['titre']?.toString() ?? f['title']?.toString() ?? 'Fiche';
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
              PedaStatusBadge(
                label: _sheetTypeLabels[type] ?? type,
                bg: const Color(0xFFEFF6FF),
                fg: HelmPalette.navy700,
              ),
              const SizedBox(width: 6),
              _statusBadge(status),
              const Spacer(),
              Text(
                pedaDate(f['lessonDate']?.toString() ?? f['adminDate']?.toString() ?? f['createdAt']?.toString()),
                style: const TextStyle(fontSize: 9.5, color: HelmPalette.graphite500),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w900,
                color: HelmPalette.graphite900),
          ),
          if ((f['competence'] ?? f['theme']) != null)
            Text(
              'Thème : ${pedaHtmlToPlain('${f['competence'] ?? f['theme']}')}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              PedaIconBtn(
                icon: Icons.edit_outlined,
                tooltip: 'Modifier',
                onPressed: () => _ficheEditor(context, f),
              ),
              const SizedBox(width: 6),
              if (status == 'DRAFT' || status == 'REJECTED')
                PedaButton(
                  label: 'Soumettre',
                  small: true,
                  bg: const Color(0xFF0E9F6E),
                  busy: _busy,
                  onPressed: () => _submitFiche(context, f),
                ),
              const SizedBox(width: 6),
              PedaIconBtn(
                icon: Icons.picture_as_pdf_outlined,
                tooltip: 'PDF',
                color: const Color(0xFFDC2626),
                bg: const Color(0xFFFFF1F2),
                onPressed: () => pedaPdfShare(context, 'Fiche pédagogique', '/pedagogy-space/fiches/${f['id']}/export-pdf'),
              ),
              const SizedBox(width: 6),
              PedaIconBtn(
                icon: Icons.delete_outline_rounded,
                tooltip: 'Supprimer',
                color: const Color(0xFFE11D48),
                bg: const Color(0xFFFFF1F2),
                onPressed: () => _deleteFiche(context, f),
              ),
            ],
          ),
        ],
      ),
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

  /// Modal « Fiches des années précédentes » — duplication vers l'année.
  Future<void> _previousYearsModal(BuildContext context) async {
    final String? yearId = pedaAcademicYearId(ref);
    if (_classId == null || yearId == null) return;
    setState(() => _busy = true);
    List<Map<String, dynamic>> prev = const <Map<String, dynamic>>[];
    try {
      prev = await widget.api.fichesPreviousYears(yearId, _classId!);
    } catch (_) {}
    if (mounted) setState(() => _busy = false);
    await pedaSheet<void>(
      context,
      title: 'Fiches des années précédentes',
      builder: (BuildContext ctx) => ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        children: <Widget>[
          if (prev.isEmpty)
            const PedaEmptyState(
              message: 'Aucune fiche des années précédentes pour cette classe.',
              icon: Icons.history_rounded,
            )
          else
            ...prev.map((Map<String, dynamic> f) => Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: HelmPalette.borderLight),
                  ),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              f['titre']?.toString() ?? f['title']?.toString() ?? 'Fiche',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: HelmPalette.graphite900),
                            ),
                            Text(
                              'Créée par : ${f['teacherName'] ?? '—'} · '
                              '${pedaDate(f['createdAt']?.toString() ?? f['adminDate']?.toString())}',
                              style: const TextStyle(
                                  fontSize: 9.5, color: HelmPalette.graphite500),
                            ),
                          ],
                        ),
                      ),
                      PedaButton(
                        label: 'Dupliquer',
                        small: true,
                        busy: _busy,
                        onPressed: () => _duplicateFiche(context, f),
                      ),
                    ],
                  ),
                )),
        ],
      ),
    );
  }

  Future<void> _duplicateFiche(BuildContext context, Map<String, dynamic> source) async {
    final String? yearId = pedaAcademicYearId(ref);
    if (yearId == null) return;
    setState(() => _busy = true);
    try {
      await widget.api.duplicateFicheToYear(
        source['id']?.toString() ?? '',
        <String, dynamic>{
          'targetAcademicYearId': yearId,
          'targetTeacherId': widget.profile?.teacherId ?? pedaUserId(ref),
          'targetClassId': _classId,
        },
      );
      if (mounted) pedaToast(context, 'Fiche dupliquée vers l\u2019année courante');
      if (context.mounted) Navigator.of(context).pop();
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Éditeur de fiche — en-tête par type + sections I / II / III / RETENONS.
  /// ⭐ 2026-12-15 — les champs du web stockent du HTML (RichTextEditor) :
  ///    chargement → pedaHtmlToPlain (fin des « balises et écritures
  ///    bizarres » dans les fiches déjà remplies) ; enregistrement →
  ///    pedaPlainToHtml (lisible des deux côtés).
  Future<void> _ficheEditor(BuildContext context, Map<String, dynamic>? existing) async {
    final TextEditingController titreCtrl =
        TextEditingController(text: existing?['titre']?.toString() ?? existing?['title']?.toString() ?? '');
    final TextEditingController themeCtrl =
        TextEditingController(text: pedaHtmlToPlain(existing?['theme']?.toString() ?? existing?['THEME']?.toString() ?? ''));
    final TextEditingController compCtrl =
        TextEditingController(text: pedaHtmlToPlain(existing?['competence']?.toString() ?? ''));
    final TextEditingController objectifsCtrl =
        TextEditingController(text: pedaHtmlToPlain(existing?['objectifs']?.toString() ?? ''));
    final TextEditingController deroulementCtrl =
        TextEditingController(text: pedaHtmlToPlain(existing?['deroulement']?.toString() ?? ''));
    final TextEditingController strategieCtrl =
        TextEditingController(text: pedaHtmlToPlain(existing?['strategie']?.toString() ?? existing?['methodes']?.toString() ?? ''));
    final TextEditingController evaluationCtrl =
        TextEditingController(text: pedaHtmlToPlain(existing?['evaluationPrevue']?.toString() ?? existing?['evaluation']?.toString() ?? ''));
    final TextEditingController retenonsCtrl =
        TextEditingController(text: pedaHtmlToPlain(existing?['retenons']?.toString() ?? ''));
    final TextEditingController materielCtrl =
        TextEditingController(text: pedaHtmlToPlain(existing?['materiel']?.toString() ?? existing?['moyensDidactiques']?.toString() ?? ''));
    String sheetType = existing?['sheetType']?.toString() ?? 'MATH';
    final String? yearId = pedaAcademicYearId(ref);
    await pedaSheet<void>(
      context,
      title: existing == null ? 'Nouvelle fiche pédagogique' : 'Modifier la fiche',
      full: true,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          children: <Widget>[
            Text(
              'Type de fiche pédagogique',
              style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite700),
            ),
            const SizedBox(height: 6),
            PedaChipMulti(
              options: <(String, String)>[
                for (final MapEntry<String, String> e in _sheetTypeLabels.entries)
                  (e.key, e.key),
              ],
              selected: <String>{sheetType},
              onToggle: (String id) => setModal(() => sheetType = id),
            ),
            const SizedBox(height: 10),
            PedaField(
              label: 'Titre de la fiche *',
              controller: titreCtrl,
              hint: 'Ex : Additions posées avec retenue',
            ),
            const SizedBox(height: 10),
            PedaField(
              label: 'Thème / DOSSIER N°',
              controller: themeCtrl,
              hint: 'Ex : Les nombres de 0 à 99',
            ),
            const SizedBox(height: 10),
            PedaRichField(
              label: 'Compétence visée',
              controller: compCtrl,
              minLines: 2,
              maxLines: 5,
            ),
            const SizedBox(height: 10),
            PedaRichField(
              label: 'Objectifs pédagogiques',
              controller: objectifsCtrl,
              minLines: 3,
              maxLines: 8,
            ),
            const SizedBox(height: 12),
            Text(
              'I- Éléments de planification',
              style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  color: HelmPalette.navy700),
            ),
            const SizedBox(height: 6),
            PedaRichField(
              label: 'Stratégie d\u2019enseignement / apprentissage / évaluation',
              controller: strategieCtrl,
              minLines: 3,
              maxLines: 8,
            ),
            const SizedBox(height: 8),
            PedaRichField(
              label: 'Matériel',
              controller: materielCtrl,
              minLines: 2,
              maxLines: 5,
            ),
            const SizedBox(height: 12),
            Text(
              'II- Déroulement',
              style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  color: HelmPalette.navy700),
            ),
            const SizedBox(height: 6),
            PedaRichField(
              label: 'Consignes et résultats attendus',
              controller: deroulementCtrl,
              minLines: 5,
              maxLines: 12,
              hint: 'N° / Consignes / Résultats attendus — une ligne par étape',
            ),
            const SizedBox(height: 12),
            Text(
              'III- Retour et projection',
              style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  color: HelmPalette.navy700),
            ),
            const SizedBox(height: 6),
            PedaRichField(
              label: 'Évaluation',
              controller: evaluationCtrl,
              minLines: 3,
              maxLines: 8,
            ),
            const SizedBox(height: 8),
            Text(
              'RETENONS',
              style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFFB45309)),
            ),
            const SizedBox(height: 6),
            PedaRichField(
              label: 'La leçon à retenir de la séance…',
              controller: retenonsCtrl,
              minLines: 3,
              maxLines: 8,
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                PedaButton(
                  label: 'Annuler',
                  small: true,
                  bg: const Color(0xFFF1F5F9),
                  fg: HelmPalette.graphite700,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                const SizedBox(width: 8),
                PedaButton(
                  label: existing == null ? 'Créer la fiche' : 'Mettre à jour',
                  busy: _busy,
                  onPressed: () async {
                    if (titreCtrl.text.trim().isEmpty) {
                      pedaToast(ctx, 'Titre obligatoire', error: true);
                      return;
                    }
                    setState(() => _busy = true);
                    try {
                      final Map<String, dynamic> body = <String, dynamic>{
                        'sheetType': sheetType,
                        'titre': titreCtrl.text.trim(),
                        'title': titreCtrl.text.trim(),
                        'theme': themeCtrl.text.trim(),
                        'THEME': themeCtrl.text.trim(),
                        // ⭐ Champs riches = HTML sûr (parité RichTextEditor web).
                        'competence': pedaPlainToHtmlRich(compCtrl.text.trim()),
                        'objectifs': pedaPlainToHtmlRich(objectifsCtrl.text.trim()),
                        'strategie': pedaPlainToHtmlRich(strategieCtrl.text.trim()),
                        'methodes': pedaPlainToHtmlRich(strategieCtrl.text.trim()),
                        'deroulement': pedaPlainToHtmlRich(deroulementCtrl.text.trim()),
                        'evaluationPrevue': pedaPlainToHtmlRich(evaluationCtrl.text.trim()),
                        'evaluation': pedaPlainToHtmlRich(evaluationCtrl.text.trim()),
                        'retenons': pedaPlainToHtmlRich(retenonsCtrl.text.trim()),
                        'materiel': pedaPlainToHtmlRich(materielCtrl.text.trim()),
                        'moyensDidactiques': pedaPlainToHtmlRich(materielCtrl.text.trim()),
                      };
                      if (existing == null) {
                        await widget.api.createFiche(<String, dynamic>{
                          ...body,
                          'academicYearId': yearId,
                          'teacherId': widget.profile?.teacherId ?? pedaUserId(ref),
                          'classId': _classId,
                          'cahierJournalId': widget.journalId,
                        });
                        if (mounted) pedaToast(context, 'Fiche créée');
                      } else {
                        await widget.api.updateFiche(
                            existing['id']?.toString() ?? '', body);
                        if (mounted) pedaToast(context, 'Fiche mise à jour');
                      }
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      _load();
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

  Future<void> _submitFiche(BuildContext context, Map<String, dynamic> f) async {
    final bool ok = await pedaConfirm(
      context,
      title: 'Soumettre cette fiche au directeur ?',
      message: 'Le directeur sera notifié (email + WhatsApp + SMS).',
      confirmLabel: 'Soumettre',
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await widget.api.submitFiche(f['id']?.toString() ?? '');
      if (mounted) pedaToast(context, 'Fiche soumise au directeur');
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteFiche(BuildContext context, Map<String, dynamic> f) async {
    final bool ok = await pedaConfirm(
      context,
      title: 'Supprimer la fiche',
      message: 'Supprimer définitivement « ${f['titre'] ?? f['title'] ?? 'cette fiche'} » ?',
      confirmLabel: 'Supprimer',
      danger: true,
    );
    if (!ok) return;
    try {
      await widget.api.deleteFiche(f['id']?.toString() ?? '');
      if (mounted) pedaToast(context, 'Fiche supprimée');
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    }
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// SOUS-ONGLET CATALOGUE (CatalogueTab.tsx) — arbre classe→année→trimestre→mois
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyCatalogueTab extends ConsumerStatefulWidget {
  const PedagogyCatalogueTab({super.key, required this.api});

  final PedagogyApi2 api;

  @override
  ConsumerState<PedagogyCatalogueTab> createState() =>
      _PedagogyCatalogueTabState();
}

class _PedagogyCatalogueTabState extends ConsumerState<PedagogyCatalogueTab> {
  bool _loading = true;
  Map<String, dynamic>? _catalogue;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final String? userId = pedaUserId(ref);
    if (userId == null) {
      setState(() => _loading = false);
      return;
    }
    final Map<String, dynamic>? res =
        await widget.api.getRaw('/pedagogy-space/catalogue', <String, dynamic>{'teacherId': userId})
            .then((dynamic d) => d is Map<String, dynamic> ? d : null);
    if (!mounted) return;
    setState(() {
      _catalogue = res;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const PedaCenterLoader(message: 'Chargement du catalogue…');
    }
    final List<Map<String, dynamic>> classes =
        _catalogue?['classes'] is List
            ? (_catalogue!['classes'] as List).whereType<Map<String, dynamic>>().toList()
            : const <Map<String, dynamic>>[];
    final List<Map<String, dynamic>> filtered = _search.trim().isEmpty
        ? classes
        : classes
            .where((Map<String, dynamic> c) =>
                (c['className']?.toString() ?? '')
                    .toLowerCase()
                    .contains(_search.trim().toLowerCase()))
            .toList();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          // ⭐ 2026-12-14 — PANNEAU UNIQUE (recherche + arbre dans une carte).
          PedaPanel(
            title: 'Catalogue',
            controls: TextField(
              onChanged: (String v) => setState(() => _search = v),
              decoration: InputDecoration(
                hintText: 'Rechercher une classe par nom (ex: CP1, CE2, 6ème...)',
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
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: HelmPalette.borderLight),
                ),
              ),
            ),
            child: filtered.isEmpty
                ? const PedaEmptyState(
                    message: 'Catalogue vide — Aucune classe ni cahier journal ou '
                        'fiche pédagogique trouvé.',
                    icon: Icons.folder_off_outlined,
                  )
                : Column(
                    children: <Widget>[
                      ...filtered.map(_classSection),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _classSection(Map<String, dynamic> c) {
    final String className = c['className']?.toString() ?? 'Classe';
    final List<Map<String, dynamic>> years = c['academicYears'] is List
        ? (c['academicYears'] as List).whereType<Map<String, dynamic>>().toList()
        : const <Map<String, dynamic>>[];
    int journals = 0;
    int fiches = 0;
    for (final Map<String, dynamic> y in years) {
      final List<Map<String, dynamic>> trimesters = y['trimesters'] is List
          ? (y['trimesters'] as List).whereType<Map<String, dynamic>>().toList()
          : const <Map<String, dynamic>>[];
      for (final Map<String, dynamic> t in trimesters) {
        final List<Map<String, dynamic>> months = t['months'] is List
            ? (t['months'] as List).whereType<Map<String, dynamic>>().toList()
            : const <Map<String, dynamic>>[];
        for (final Map<String, dynamic> m in months) {
          final List<Map<String, dynamic>> weeks = m['weeks'] is List
              ? (m['weeks'] as List).whereType<Map<String, dynamic>>().toList()
              : const <Map<String, dynamic>>[];
          for (final Map<String, dynamic> w in weeks) {
            if (w['cahierJournal'] != null) journals++;
            if (w['fiches'] is List) fiches += (w['fiches'] as List).length;
          }
        }
      }
    }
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
              const Icon(Icons.folder_rounded,
                  size: 17, color: Color(0xFFB45309)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  className,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.graphite900),
                ),
              ),
            ],
          ),
          Text(
            '${years.length} année(s) · $journals semaine(s) · $fiches fiche(s)',
            style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: HelmPalette.navy700),
          ),
          const SizedBox(height: 8),
          ...years.map((Map<String, dynamic> y) =>
              _yearSection(className, y, isCurrentYear: '${y['academicYear']?['id'] ?? ''}' == (pedaAcademicYearId(ref) ?? ''))),
        ],
      ),
    );
  }

  Widget _yearSection(String className, Map<String, dynamic> y,
      {required bool isCurrentYear}) {
    final String yearLabel = y['academicYear']?['label']?.toString() ??
        y['academicYearLabel']?.toString() ??
        'Année';
    final List<Map<String, dynamic>> trimesters = y['trimesters'] is List
        ? (y['trimesters'] as List).whereType<Map<String, dynamic>>().toList()
        : const <Map<String, dynamic>>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('📂 $yearLabel',
            style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w900,
                color: Color(0xFF3730A3))),
        const SizedBox(height: 4),
        ...trimesters.expand((Map<String, dynamic> t) sync* {
          final List<Map<String, dynamic>> months = t['months'] is List
              ? (t['months'] as List).whereType<Map<String, dynamic>>().toList()
              : const <Map<String, dynamic>>[];
          for (final Map<String, dynamic> m in months) {
            final List<Map<String, dynamic>> weeks = m['weeks'] is List
                ? (m['weeks'] as List).whereType<Map<String, dynamic>>().toList()
                : const <Map<String, dynamic>>[];
            for (final Map<String, dynamic> w in weeks) {
              final Map<String, dynamic>? cj =
                  w['cahierJournal'] is Map<String, dynamic>
                      ? w['cahierJournal'] as Map<String, dynamic>
                      : null;
              final List<Map<String, dynamic>> fiches = w['fiches'] is List
                  ? (w['fiches'] as List).whereType<Map<String, dynamic>>().toList()
                  : const <Map<String, dynamic>>[];
              final String weekLabel =
                  w['weekStartDate']?.toString() ?? w['weekStart']?.toString() ?? '';
              yield Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Semaine du ${pedaDate(weekLabel)}',
                        style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite700),
                      ),
                      if (cj != null) ...<Widget>[
                        const SizedBox(height: 4),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                'Cahier journal — ${cj['status'] ?? 'Brouillon'}',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                    color: HelmPalette.graphite700),
                              ),
                            ),
                            // ⭐ 2026-12-15 — PARITÉ WEB (CatalogueTab
                            //    l.245-268) : bouton « Réutiliser » → copie du
                            //    cahier journal en Brouillon pour l'année
                            //    courante (masqué sur l'année courante).
                            if (!isCurrentYear)
                              PedaIconBtn(
                                icon: Icons.copy_rounded,
                                size: 24,
                                iconSize: 12,
                                color: const Color(0xFF1D4ED8),
                                bg: const Color(0xFFEFF6FF),
                                tooltip: 'Réutiliser',
                                onPressed: () => _reuseJournal(cj['id'].toString()),
                              ),
                            PedaIconBtn(
                              icon: Icons.picture_as_pdf_outlined,
                              size: 24,
                              iconSize: 12,
                              color: const Color(0xFFDC2626),
                              bg: const Color(0xFFFFF1F2),
                              tooltip: 'PDF',
                              onPressed: () => pedaPdfShare(context, 'Cahier Journal', '/pedagogy-space/cahier-journal/'
                                      '${cj['id']}/export?format=pdf'),
                            ),
                          ],
                        ),
                      ],
                      ...fiches.map((Map<String, dynamic> f) => Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Row(
                              children: <Widget>[
                                Expanded(
                                  child: Text(
                                    'Fiche — ${f['titre'] ?? f['title'] ?? '—'} '
                                    '(${f['status'] ?? 'Brouillon'})',
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 9.5,
                                        color: HelmPalette.graphite700),
                                  ),
                                ),
                                // ⭐ PARITÉ WEB (CatalogueTab l.282-302) :
                                //    « Réutiliser » fiche → dupliquée en
                                //    Brouillon pour l'année courante.
                                if (!isCurrentYear)
                                  PedaIconBtn(
                                    icon: Icons.copy_rounded,
                                    size: 24,
                                    iconSize: 12,
                                    color: const Color(0xFF1D4ED8),
                                    bg: const Color(0xFFEFF6FF),
                                    tooltip: 'Réutiliser',
                                    onPressed: () => _reuseFiche(f['id'].toString()),
                                  ),
                                PedaIconBtn(
                                  icon: Icons.picture_as_pdf_outlined,
                                  size: 24,
                                  iconSize: 12,
                                  color: const Color(0xFFDC2626),
                                  bg: const Color(0xFFFFF1F2),
                                  tooltip: 'PDF',
                                  onPressed: () => pedaPdfShare(context, 'Fiche pédagogique', '/pedagogy-space/fiches/'
                                          '${f['id']}/export-pdf'),
                                ),
                              ],
                            ),
                          )),
                    ],
                  ),
                ),
              );
            }
          }
        }),
      ],
    );
  }

  /// ⭐ 2026-12-15 — PARITÉ WEB (CatalogueTab l.245-268) : « Réutiliser ce
  ///    cahier journal pour l'année courante ? » → POST duplicate-to-year
  ///    {targetAcademicYearId, targetTeacherId} → Brouillon dans l'onglet
  ///    Cahier Journal.
  Future<void> _reuseJournal(String journalId) async {
    final bool ok = await pedaConfirm(
      context,
      title: 'Réutiliser ce cahier journal',
      message: 'Réutiliser ce cahier journal pour l\'année courante ? '
          'Une copie sera créée en Brouillon — vous pourrez la modifier '
          'puis la soumettre au directeur.',
      confirmLabel: 'Réutiliser',
    );
    if (!ok) return;
    final String? yearId = pedaAcademicYearId(ref);
    final String? teacherId = pedaUserId(ref);
    if (yearId == null || teacherId == null) return;
    try {
      await widget.api.postRaw(
          '/pedagogy-space/cahier-journal/$journalId/duplicate-to-year',
          <String, dynamic>{
            'targetAcademicYearId': yearId,
            'targetTeacherId': teacherId,
          });
      if (!mounted) return;
      pedaToast(context, '✅ Cahier journal réutilisé — Statut : Brouillon');
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    }
  }

  /// ⭐ PARITÉ WEB (CatalogueTab l.282-302) : duplication d'une fiche vers
  ///    l'année courante (statut Brouillon).
  Future<void> _reuseFiche(String ficheId) async {
    final bool ok = await pedaConfirm(
      context,
      title: 'Réutiliser cette fiche',
      message: 'Réutiliser cette fiche pédagogique pour l\'année courante ? '
          'Une copie sera créée en Brouillon.',
      confirmLabel: 'Réutiliser',
    );
    if (!ok) return;
    final String? yearId = pedaAcademicYearId(ref);
    final String? teacherId = pedaUserId(ref);
    if (yearId == null || teacherId == null) return;
    try {
      await widget.api.postRaw('/pedagogy-space/fiches/$ficheId/duplicate-to-year',
          <String, dynamic>{
            'targetAcademicYearId': yearId,
            'targetTeacherId': teacherId,
          });
      if (!mounted) return;
      pedaToast(context, '✅ Fiche réutilisée — Statut : Brouillon');
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    }
  }
}
