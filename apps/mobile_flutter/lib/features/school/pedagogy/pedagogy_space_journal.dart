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
  final TextEditingController _obsCtrl = TextEditingController();
  String? _journalId;
  String? _signature;

  static DateTime _mondayOf(DateTime d) =>
      DateTime(d.year, d.month, d.day).subtract(Duration(days: d.weekday - 1));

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
        _cellContent
          ..clear()
          ..addAll(<String, String>{
            for (final MapEntry<String, dynamic> e
                in (j?['entries'] is Map<String, dynamic>
                    ? j!['entries'] as Map<String, dynamic>
                    : <String, dynamic>{}).entries)
              e.key: e.value?.toString() ?? '',
          });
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
                  'Effectif : ${_currentClass?.studentsCount ?? 0} élèves · '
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

  /// Grille journal : matière en ligne, jours en colonnes (cellules éditables).
  Widget _journalGrid(bool locked) {
    final bool isMaternelle =
        '${_journal?['schoolLevelCode'] ?? ''}'.toUpperCase().contains('MATERN') ||
            (_currentClass?.className ?? '').toUpperCase().contains('MAT');
    // Matières groupées : maternelle = domaines ; sinon liste plate.
    final List<String> subjects = <String>[];
    for (final Map<String, dynamic> s in _subjectsAvail) {
      final String n = s['name']?.toString() ?? s['subjectName']?.toString() ?? '';
      if (n.isNotEmpty && !subjects.contains(n)) subjects.add(n);
    }
    return SizedBox(
      height: 430,
      child: SingleChildScrollView(
        scrollDirection: Axis.vertical,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 620),
            child: Column(
            children: <Widget>[
              Container(
                color: const Color(0xFFF8FAFC),
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: <Widget>[
                    const SizedBox(
                      width: 130,
                      child: Text('Matières',
                          style: TextStyle(
                              fontSize: 8.5,
                              fontWeight: FontWeight.w900,
                              color: HelmPalette.graphite700)),
                    ),
                    for (final String d in _dayLabels)
                      Expanded(
                        child: Text(d,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                fontSize: 8.5,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF3730A3))),
                      ),
                  ],
                ),
              ),
              for (final String subj in subjects)
                Container(
                  height: 46,
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: HelmPalette.borderLight)),
                  ),
                  child: Row(
                    children: <Widget>[
                      SizedBox(
                        width: 130,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 5, right: 3),
                          child: Text(
                            subj,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 2,
                            style: const TextStyle(
                                fontSize: 8,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.graphite700),
                          ),
                        ),
                      ),
                      for (int d = 0; d < 5; d++)
                        Expanded(child: _journalCell(subj, d, locked, isMaternelle)),
                    ],
                  ),
                ),
            ],
          ),
        ),
        ),
      ),
    );
  }

  /// Cellule journal — texte de séance + badge fiche préparée/à préparer.
  Widget _journalCell(String subj, int dayIdx, bool locked, bool isMaternelle) {
    final String key = '${_dayLabels[dayIdx]}|$subj';
    final String text = _cellContent[key] ?? '';
    final bool ficheReady = _ficheReadyFor(subj, _dayLabels[dayIdx]);
    return Container(
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        border: Border(
            right: BorderSide(color: HelmPalette.borderLight.withValues(alpha: 0.5)),
            top: BorderSide(color: HelmPalette.borderLight.withValues(alpha: 0.3))),
      ),
      child: Column(
        children: <Widget>[
          Expanded(
            child: InkWell(
              onTap: locked ? null : () => _editCell(context, key, subj, dayIdx),
              child: Center(
                child: Text(
                  text.isEmpty ? '+ ajouter' : text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 7.5,
                      fontWeight: FontWeight.w600,
                      color: text.isEmpty
                          ? const Color(0xFFCBD5E1)
                          : HelmPalette.graphite700),
                ),
              ),
            ),
          ),
          if (!isMaternelle && text.isNotEmpty)
            GestureDetector(
              onTap: () => setState(() => _subTab = 'fiches'),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
                decoration: BoxDecoration(
                  color: ficheReady
                      ? const Color(0xFFDCFCE7)
                      : const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  ficheReady ? '✓ fiche prête' : 'fiche à préparer +',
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
      final dynamic dayInfo = mp[day] ?? mp[day.toLowerCase()];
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
            PedaField(
              label: 'Séance de la journée',
              controller: ctrl,
              maxLines: 4,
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
                    setState(() => _cellContent[key] = ctrl.text.trim());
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
          'entries': <String, dynamic>{
            for (final MapEntry<String, String> e in _cellContent.entries)
              if (e.value.trim().isNotEmpty) e.key: e.value.trim(),
          },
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
        'entries': <String, dynamic>{
          for (final MapEntry<String, String> e in _cellContent.entries)
            if (e.value.trim().isNotEmpty) e.key: e.value.trim(),
        },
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
              'Thème : ${f['competence'] ?? f['theme']}',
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
  Future<void> _ficheEditor(BuildContext context, Map<String, dynamic>? existing) async {
    final TextEditingController titreCtrl =
        TextEditingController(text: existing?['titre']?.toString() ?? existing?['title']?.toString() ?? '');
    final TextEditingController themeCtrl =
        TextEditingController(text: existing?['theme']?.toString() ?? existing?['THEME']?.toString() ?? '');
    final TextEditingController compCtrl =
        TextEditingController(text: existing?['competence']?.toString() ?? '');
    final TextEditingController objectifsCtrl =
        TextEditingController(text: existing?['objectifs']?.toString() ?? '');
    final TextEditingController deroulementCtrl =
        TextEditingController(text: existing?['deroulement']?.toString() ?? '');
    final TextEditingController strategieCtrl =
        TextEditingController(text: existing?['strategie']?.toString() ?? '');
    final TextEditingController evaluationCtrl =
        TextEditingController(text: existing?['evaluationPrevue']?.toString() ?? '');
    final TextEditingController retenonsCtrl =
        TextEditingController(text: existing?['retenons']?.toString() ?? '');
    final TextEditingController materielCtrl =
        TextEditingController(text: existing?['materiel']?.toString() ?? '');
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
            PedaField(
              label: 'Compétence visée',
              controller: compCtrl,
              maxLines: 2,
            ),
            const SizedBox(height: 10),
            PedaField(
              label: 'Objectifs pédagogiques',
              controller: objectifsCtrl,
              maxLines: 3,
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
            PedaField(
              label: 'Stratégie d\u2019enseignement / apprentissage / évaluation',
              controller: strategieCtrl,
              maxLines: 3,
            ),
            const SizedBox(height: 8),
            PedaField(
              label: 'Matériel',
              controller: materielCtrl,
              maxLines: 2,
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
            PedaField(
              label: 'Consignes et résultats attendus',
              controller: deroulementCtrl,
              maxLines: 5,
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
            PedaField(
              label: 'Évaluation',
              controller: evaluationCtrl,
              maxLines: 3,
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
            PedaField(
              label: 'La leçon à retenir de la séance…',
              controller: retenonsCtrl,
              maxLines: 3,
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
                        'competence': compCtrl.text.trim(),
                        'objectifs': objectifsCtrl.text.trim(),
                        'strategie': strategieCtrl.text.trim(),
                        'deroulement': deroulementCtrl.text.trim(),
                        'evaluationPrevue': evaluationCtrl.text.trim(),
                        'retenons': retenonsCtrl.text.trim(),
                        'materiel': materielCtrl.text.trim(),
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
          ...years.map((Map<String, dynamic> y) => _yearSection(className, y)),
        ],
      ),
    );
  }

  Widget _yearSection(String className, Map<String, dynamic> y) {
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
}
