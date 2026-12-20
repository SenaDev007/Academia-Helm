import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/helm_palette.dart';
import '../../../shared/format/name_format.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'students_controller.dart';
import 'students_repository.dart';
import 'students_models.dart';
import 'students_widgets.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Admissions » — réplique de AdmissionsContent.tsx (+ AdmissionForm).
//
//  • 4 stats (Total, En attente, Acceptés, Taux de conversion — CONVERTED).
//  • Sous-onglets Liste | Paramétrage (admissions publiques : activation +
//    dates d'ouverture/clôture — PUT /settings/academic-years/:id).
//  • Toolbar : recherche, filtres niveau + classe officielle, tri 4 voies,
//    bouton « Nouveau Dossier » (AdmissionForm).
//  • Filter chips avec compteurs + multi-sélection et 4 actions en lot
//    (Soumettre / Accepter / Accepter et inscrire / Convertir).
//  • Table Candidat|Niveau|Classe officielle|Date|Statut|Actions.
//  • Workflow complet par statut : Soumettre, Accepter/Refuser (decide),
//    Accepter et inscrire directement, Remettre en examen, Convertir,
//    Reprendre, Supprimer — avec modals de confirmation identiques au web.
//  • Modal détail : informations + pièces justificatives (valider/refuser/
//    supprimer) + entretiens (créer, terminer, supprimer).
// ═══════════════════════════════════════════════════════════════════════════

class StudentsAdmissionsTab extends ConsumerStatefulWidget {
  const StudentsAdmissionsTab({super.key});

  @override
  ConsumerState<StudentsAdmissionsTab> createState() =>
      _StudentsAdmissionsTabState();
}

class _StudentsAdmissionsTabState extends ConsumerState<StudentsAdmissionsTab> {
  late final TextEditingController _searchCtrl = TextEditingController();
  String _subTab = 'list'; // 'list' | 'settings'
  String _sortBy = 'name-asc';
  String _levelFilter = '';
  String _classFilter = '';
  final Set<String> _selected = <String>{};
  List<SchoolLevelOption> _levels = const <SchoolLevelOption>[];

  // Paramétrage (chargé à l'ouverture du sous-onglet).
  AdmissionSettings? _settings;
  bool _settingsLoading = false;
  bool _settingsSaving = false;

  // Détail (le sheet détail charge ses propres données).
  Admission? _detail;
  bool _quickDocsLoading = false;
  bool _busy = false;

  // Formulaire création/édition.
  Admission? _editing;

  static const List<({String id, String label})> _filterTabs =
      <({String id, String label})>[
    (id: 'ALL', label: 'Tous'),
    (id: 'PENDING', label: 'Brouillons'),
    (id: 'SUBMITTED', label: 'Soumis'),
    (id: 'UNDER_REVIEW', label: 'En examen'),
    (id: 'ACCEPTED', label: 'Acceptés'),
    (id: 'CONVERTED', label: 'Inscrits'),
    (id: 'REJECTED', label: 'Refusés'),
  ];

  static const List<({String id, String label})> _sorts =
      <({String id, String label})>[
    (id: 'name-asc', label: 'A → Z'),
    (id: 'name-desc', label: 'Z → A'),
    (id: 'date-recent', label: 'Récent'),
    (id: 'date-old', label: 'Ancien'),
  ];

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _loadLevels();
  }

  Future<void> _loadLevels() async {
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    final List<SchoolLevelOption>? levels = await ctrl.repo.schoolLevels();
    if (!mounted) return;
    setState(() => _levels = levels ?? const <SchoolLevelOption>[]);
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Chargements
  // ─────────────────────────────────────────────────────────────────────────

  Future<void> _loadSettings() async {
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    final String? yearId = await ctrl.currentYearId();
    if (yearId == null || !mounted) return;
    setState(() => _settingsLoading = true);
    final AdmissionSettings? s = await ctrl.repo.admissionSettings(yearId);
    if (!mounted) return;
    setState(() {
      _settingsLoading = false;
      _settings = s ?? const AdmissionSettings();
    });
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Mutations — modals de confirmation identiques au web
  // ─────────────────────────────────────────────────────────────────────────

  Future<bool> _run(Future<String?> Function() action, String success) async {
    setState(() => _busy = true);
    final String? err = await action();
    if (!mounted) return false;
    setState(() => _busy = false);
    if (err != null) {
      showError(context, err);
      return false;
    }
    showSuccess(context, success);
    await ref.read(studentsModuleProvider.notifier).reloadAdmissions();
    return true;
  }

  Future<void> _submitAdmission(String id) async {
    final bool ok = await confirmDialog(
      context,
      title: 'Soumettre le dossier',
      message: 'Soumettre ce dossier pour examen ?',
      confirmLabel: 'Soumettre',
      confirmColor: HelmPalette.navy600,
      icon: Icons.send_outlined,
    );
    if (ok) await _run(
        () => ref.read(studentsModuleProvider.notifier).repo.submitAdmission(id),
        'Dossier soumis pour examen');
  }

  Future<void> _decide(String id, bool accepted) async {
    final bool ok = await confirmDialog(
      context,
      title: accepted ? 'Accepter le dossier' : 'Refuser le dossier',
      message: 'Êtes-vous sûr de vouloir '
          '${accepted ? 'accepter' : 'refuser'} ce dossier d\'admission ?',
      confirmLabel: accepted ? 'Accepter' : 'Refuser',
      confirmColor: accepted ? const Color(0xFF059669) : const Color(0xFFDC2626),
      icon: accepted ? Icons.check_circle_outline : Icons.cancel_outlined,
    );
    if (!ok || !mounted) return;
    await _run(
        () => ref
            .read(studentsModuleProvider.notifier)
            .repo
            .decideAdmission(id, accepted ? 'ACCEPTED' : 'REJECTED',
                'Dossier revu'),
        'Dossier ${accepted ? 'accepté' : 'refusé'}');
  }

  Future<void> _acceptAndEnroll(Admission a) async {
    final bool ok = await confirmDialog(
      context,
      title: 'Accepter et inscrire',
      message:
          'Accepter et inscrire directement ${a.fullName} ? '
          'Cette action va créer le dossier élève, générer le matricule, le '
          'compte financier et le responsable légal.',
      confirmLabel: 'Accepter et inscrire',
      confirmColor: const Color(0xFF059669),
      icon: Icons.how_to_reg_outlined,
    );
    if (ok) await _run(
        () => ref
            .read(studentsModuleProvider.notifier)
            .repo
            .acceptAndEnrollAdmission(a.id, comment: 'Acceptation directe'),
        '${a.fullName} inscrit — matricule et compte financier créés');
  }

  Future<void> _rollback(String id, String target, String success) async {
    final bool ok = await confirmDialog(
      context,
      title: 'Reprendre le dossier',
      message: 'Remettre le dossier au statut '
          '${target == 'UNDER_REVIEW' ? '« En examen »' : '« Soumis »'} ?',
      confirmLabel: 'Confirmer',
      confirmColor: const Color(0xFFB45309),
      icon: Icons.restart_alt,
    );
    if (ok) await _run(
        () => ref
            .read(studentsModuleProvider.notifier)
            .repo
            .rollbackAdmission(id, target),
        success);
  }

  Future<void> _convert(Admission a) async {
    final bool ok = await confirmDialog(
      context,
      title: 'Convertir en élève',
      message:
          'Convertir le dossier de ${a.fullName} en élève ? Le dossier sera '
          'marqué CONVERTED et l\'élève sera rattaché.',
      confirmLabel: 'Convertir',
      confirmColor: const Color(0xFF4F46E5),
      icon: Icons.change_circle_outlined,
    );
    if (ok) await _run(
        () => ref.read(studentsModuleProvider.notifier).repo.convertAdmission(a.id),
        '${a.fullName} converti en élève');
  }

  Future<void> _deleteAdmission(Admission a) async {
    final bool ok = await confirmDialog(
      context,
      title: 'Supprimer le dossier',
      message:
          'Voulez-vous vraiment supprimer le dossier de ${a.fullName} ? '
          'Cette action est irréversible.',
      confirmLabel: 'Supprimer',
      confirmColor: const Color(0xFFDC2626),
      icon: Icons.delete_outline,
    );
    if (ok) await _run(
        () => ref.read(studentsModuleProvider.notifier).repo.deleteAdmission(a.id),
        'Dossier supprimé');
  }

  // ── Lots ──

  Future<void> _batch(String kind) async {
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    final List<Admission> all = ctrl.state.admissions ?? const <Admission>[];
    final List<String> ids = _selected.toList();
    final (String title, String message, String label, Color color) =
        switch (kind) {
      'submit' => (
          'Soumettre en lot',
          'Soumettre ${ids.length} dossier(s) pour examen ?',
          'Soumettre en lot',
          HelmPalette.navy600
        ),
      'accept' => (
          'Accepter en lot',
          'Accepter ${ids.length} dossier(s) ?',
          'Accepter en lot',
          const Color(0xFF059669)
        ),
      'accept-enroll' => (
          'Accepter et inscrire en lot',
          'Accepter et inscrire ${ids.length} dossier(s) ? Matricules, comptes '
              'financiers et responsables légaux seront créés.',
          'Accepter et inscrire',
          const Color(0xFF059669)
        ),
      _ => (
          'Convertir en lot',
          'Convertir ${ids.length} dossier(s) acceptés en élèves ?',
          'Convertir en lot',
          const Color(0xFF4F46E5)
        ),
    };
    final bool ok = await confirmDialog(
      context,
      title: title,
      message: message,
      confirmLabel: label,
      confirmColor: color,
      icon: Icons.done_all_outlined,
    );
    if (!ok || !mounted) return;
    await _run(() async {
      String? err;
      switch (kind) {
        case 'submit':
          err = await ctrl.repo.batchSubmitAdmissions(ids);
          break;
        case 'accept':
          err = await ctrl.repo.batchAcceptAdmissions(ids, comment: 'Acceptation en lot');
          break;
        case 'accept-enroll':
          err = await ctrl.repo
              .batchAcceptAndEnrollAdmissions(ids, comment: 'Acceptation en lot');
          break;
        default:
          err = await ctrl.repo.batchConvertAdmissions(ids);
      }
      if (err == null && mounted) setState(_selected.clear);
      return err;
    }, '$title — terminé');
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Modals de formulaires
  // ─────────────────────────────────────────────────────────────────────────

  Future<void> _openForm([Admission? existing]) async {
    final StudentsState st = ref.read(studentsModuleProvider);
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    final String? yearId = await ctrl.currentYearId();
    if (yearId == null || !mounted) {
      if (mounted) showError(context, 'Année académique introuvable');
      return;
    }
    final List<ClassNode> classes = st.classes ?? const <ClassNode>[];
    final Map<String, dynamic>? result = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => _AdmissionFormSheet(
        yearId: yearId,
        classes: classes,
        levels: _levels,
        existing: existing,
      ),
    );
    if (result == null || !mounted) return;
    final Map<String, dynamic> payload =
        result['payload'] as Map<String, dynamic>;
    final String? err = existing == null
        ? await ctrl.repo.createAdmission(payload)
        : await ctrl.repo.updateAdmission(existing.id, payload);
    if (!mounted) return;
    if (err != null) {
      showError(context, err);
      return;
    }
    showSuccess(context, existing == null
        ? 'Dossier d\'admission créé avec succès'
        : 'Dossier modifié avec succès');
    await ctrl.reloadAdmissions();
  }

  Future<void> _openDetail(Admission a) async {
    setState(() => _detail = a);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => _AdmissionDetailSheet(
        admission: a,
        outerContext: context,
      ),
    );
    if (mounted) setState(() => _detail = null);
  }

  Future<void> _quickViewDocs(Admission a) async {
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    setState(() => _quickDocsLoading = true);
    final List<AdmissionDocument>? docs =
        await ctrl.repo.admissionDocuments(a.id);
    if (!mounted) return;
    setState(() => _quickDocsLoading = false);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (BuildContext ctx) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.86,
          ),
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('Pièces justificatives — ${a.fullName}',
                  style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navy900)),
              const SizedBox(height: 10),
              if (_quickDocsLoading)
                const Center(
                    child: Padding(
                        padding: EdgeInsets.all(14),
                        child: CircularProgressIndicator(strokeWidth: 2)))
              else if (docs == null || docs.isEmpty)
                const Text(
                    'Aucune pièce justificative pour ce dossier.',
                    style: TextStyle(fontSize: 12.5, height: 1.5)),
              for (final AdmissionDocument d in docs ?? const <AdmissionDocument>[])
                Padding(
                  padding: const EdgeInsets.only(bottom: 7),
                  child: Row(
                    children: <Widget>[
                      Icon(
                          d.isValidated
                              ? Icons.verified_outlined
                              : Icons.hourglass_empty,
                          size: 15,
                          color: d.isValidated
                              ? const Color(0xFF059669)
                              : const Color(0xFF92400E)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(d.typeLabel,
                            style: const TextStyle(
                                fontSize: 12, color: HelmPalette.navy900)),
                      ),
                      if (d.fileName != null)
                        Flexible(
                          child: Text(
                            d.fileName!,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 10, color: HelmPalette.graphite500),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
            ),
          ),
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Rendu
  // ─────────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final StudentsState st = ref.watch(studentsModuleProvider);
    final List<Admission> all = st.admissions ?? const <Admission>[];

    final int enAttente = all
        .where((Admission a) =>
            a.status == 'SUBMITTED' || a.status == 'PENDING')
        .length;
    final int accepts =
        all.where((Admission a) => a.status == 'ACCEPTED').length;
    final int converted =
        all.where((Admission a) => a.status == 'CONVERTED').length;
    final int taux =
        all.isEmpty ? 0 : ((converted / all.length) * 100).round();

    // Filtres serveur-standards + tri client (comme le web).
    final String query = _searchCtrl.text.trim().toLowerCase();
    Iterable<Admission> list = all;
    if (_levelFilter.isNotEmpty) {
      list = list.where((Admission a) => a.requestedLevelId == _levelFilter);
    }
    if (_classFilter.isNotEmpty) {
      list = list.where((Admission a) =>
          a.requestedAcademicClassId == _classFilter);
    }
    if (query.isNotEmpty) {
      list = list.where((Admission a) =>
          a.fullName.toLowerCase().contains(query) ||
          (a.admissionNumber ?? '').toLowerCase().contains(query));
    }
    final List<Admission> filtered = list.toList()
      ..sort((Admission a, Admission b) {
        switch (_sortBy) {
          case 'name-desc':
            return b.fullName.toLowerCase().compareTo(a.fullName.toLowerCase());
          case 'date-recent':
            return (b.applicationDate ?? '')
                .compareTo(a.applicationDate ?? '');
          case 'date-old':
            return (a.applicationDate ?? '')
                .compareTo(b.applicationDate ?? '');
          default:
            return a.fullName.toLowerCase().compareTo(b.fullName.toLowerCase());
        }
      });

    final ({String id, String label}) activeFilter = _filterTabs.firstWhere(
      (({String id, String label}) f) => f.id == st.admissionsFilter,
      orElse: () => _filterTabs.first,
    );
    List<Admission> visible = activeFilter.id == 'ALL'
        ? filtered
        : filtered
            .where((Admission a) => a.status == activeFilter.id)
            .toList();

    // Le web expose aussi les statuts fins via les chips — garde-fo :
    // WAITLISTED/DOCS_MISSING restent visibles sous « Tous ».
    final bool batchSubmitVisible =
        visible.any((Admission a) => _selected.contains(a.id) && a.status == 'PENDING');
    final bool batchAcceptVisible = visible.any((Admission a) =>
        _selected.contains(a.id) &&
        (a.status == 'SUBMITTED' || a.status == 'UNDER_REVIEW'));
    final bool batchAcceptEnrollVisible = visible.any((Admission a) =>
        _selected.contains(a.id) &&
        const <String>[
          'PENDING', 'DRAFT', 'SUBMITTED', 'UNDER_REVIEW',
          'MISSING_DOCUMENTS', 'WAITLISTED'
        ].contains(a.status));
    final bool batchConvertVisible = visible.any((Admission a) =>
        _selected.contains(a.id) && a.status == 'ACCEPTED');

    // Classes officielles dédupliquées pour le filtre.
    final List<({String id, String label})> officialClasses =
        <({String id, String label})>[];
    for (final ClassNode cl in st.classes ?? const <ClassNode>[]) {
      if (cl.officialClassId != null &&
          !officialClasses
              .any((({String id, String label}) c) => c.id == cl.officialClassId)) {
        officialClasses
            .add((id: cl.officialClassId!, label: cl.officialClassName ?? cl.name));
      }
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: <Widget>[
        // ── 4 stats ──
        Row(
          children: <Widget>[
            Expanded(child: miniStatNum('Total Demandes', all.length,
                HelmPalette.navy700, const Color(0xFFEFF6FF))),
            const SizedBox(width: 8),
            Expanded(child: miniStatNum('En Attente', enAttente,
                const Color(0xFF92400E), const Color(0xFFFEF3C7))),
            const SizedBox(width: 8),
            Expanded(child: miniStatNum('Acceptés', accepts,
                const Color(0xFF166534), const Color(0xFFDCFCE7))),
            const SizedBox(width: 8),
            Expanded(child: MiniStat('Taux de Conversion', '$taux',
                const Color(0xFF4F46E5), const Color(0xFFEEF2FF),
                suffix: '%')),
          ],
        ),
        const SizedBox(height: 12),

        // ── Toolbar ──
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Column(
            children: <Widget>[
              SearchField(
                controller: _searchCtrl,
                hint: 'Rechercher par nom ou n° dossier...',
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 9),
              LayoutBuilder(
                builder: (BuildContext ctx, BoxConstraints c) {
                  final bool wide = c.maxWidth >= 680;
                  final List<Widget> selects = <Widget>[
                    Expanded(
                      child: HelmSelect(
                        label: 'Niveau',
                        value: _levelFilter,
                        items: <({String value, String label})>[
                          (value: '', label: 'Tous les niveaux'),
                          ..._levels
                              .map((SchoolLevelOption l) =>
                                  (value: l.id, label: l.label))
                              .toList(),
                        ],
                        onChanged: (String? v) => setState(() {
                          _levelFilter = v ?? '';
                          _classFilter = '';
                        }),
                      ),
                    ),
                    Expanded(
                      child: HelmSelect(
                        label: 'Classe officielle',
                        value: _classFilter,
                        enabled: _levelFilter.isNotEmpty,
                        items: <({String value, String label})>[
                          (value: '', label: 'Toutes les classes officielles'),
                          ...officialClasses
                              .where((({String id, String label}) c) =>
                                  _levelFilter.isEmpty ||
                                  _matchesLevel(c.id, st))
                              .map((({String id, String label}) c) =>
                                  (value: c.id, label: c.label))
                              .toList(),
                        ],
                        onChanged: (String? v) =>
                            setState(() => _classFilter = v ?? ''),
                      ),
                    ),
                    Expanded(
                      child: HelmSelect(
                        label: 'Tri',
                        value: _sortBy,
                        items: _sorts.map((e) => (value: e.id, label: e.label)).toList(),
                        onChanged: (String? v) =>
                            setState(() => _sortBy = v ?? 'name-asc'),
                      ),
                    ),
                  ];
                  return Column(
                    children: <Widget>[
                      for (int i = 0; i < selects.length; i += (wide ? 3 : 1))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 9),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              for (int j = i;
                                  j < selects.length &&
                                      j < i + (wide ? 3 : 1);
                                  j++) ...<Widget>[
                                if (j > i) const SizedBox(width: 8),
                                selects[j],
                              ],
                            ],
                          ),
                        ),
                    ],
                  );
                },
              ),
              Row(
                children: <Widget>[
                  const Spacer(),
                  SolidButton(
                    label: 'Nouveau Dossier',
                    icon: Icons.person_add_alt,
                    height: 38,
                    onPressed: () => _openForm(),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Sous-onglets Liste | Paramétrage ──
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: _SubTabBtn(
                  label: 'Liste des admissions',
                  icon: Icons.description_outlined,
                  active: _subTab == 'list',
                  onTap: () => setState(() => _subTab = 'list'),
                ),
              ),
              Expanded(
                child: _SubTabBtn(
                  label: 'Paramétrage',
                  icon: Icons.settings_outlined,
                  active: _subTab == 'settings',
                  onTap: () {
                    setState(() => _subTab = 'settings');
                    _loadSettings();
                  },
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        if (_subTab == 'settings')
          _settingsPanel()
        else ...<Widget>[
          // ── Filter chips avec compteurs ──
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: <Widget>[
              for (final ({String id, String label}) f in _filterTabs)
                FilterChip2(
                  label: f.label,
                  active: st.admissionsFilter == f.id,
                  count: f.id == 'ALL'
                      ? filtered.length
                      : filtered
                          .where((Admission a) => a.status == f.id)
                          .length,
                  onTap: () => ref
                      .read(studentsModuleProvider.notifier)
                      .filterAdmissions(f.id),
                ),
            ],
          ),
          const SizedBox(height: 12),

          // ── Barre d'actions en lot ──
          if (_selected.isNotEmpty) ...<Widget>[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFBFDBFE)),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Text('${_selected.length} sélectionnée(s)',
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900)),
                  PillButton(
                    label: 'Tout désélectionner',
                    compact: true,
                    color: HelmPalette.navy700,
                    bg: Colors.white,
                    border: const Color(0xFFBFDBFE),
                    onPressed: () => setState(_selected.clear),
                  ),
                  if (batchSubmitVisible)
                    PillButton(
                      label: 'Soumettre en lot',
                      icon: Icons.send_outlined,
                      compact: true,
                      color: HelmPalette.navy700,
                      bg: Colors.white,
                      border: const Color(0xFFBFDBFE),
                      onPressed: _busy ? null : () => _batch('submit'),
                    ),
                  if (batchAcceptVisible)
                    PillButton(
                      label: 'Accepter en lot',
                      icon: Icons.check_circle_outline,
                      compact: true,
                      color: const Color(0xFF059669),
                      bg: Colors.white,
                      border: const Color(0xFFBFDBFE),
                      onPressed: _busy ? null : () => _batch('accept'),
                    ),
                  if (batchAcceptEnrollVisible)
                    PillButton(
                      label: 'Accepter et inscrire en lot',
                      icon: Icons.how_to_reg_outlined,
                      compact: true,
                      color: const Color(0xFF059669),
                      bg: Colors.white,
                      border: const Color(0xFFBFDBFE),
                      onPressed: _busy ? null : () => _batch('accept-enroll'),
                    ),
                  if (batchConvertVisible)
                    PillButton(
                      label: 'Convertir en lot',
                      icon: Icons.change_circle_outlined,
                      compact: true,
                      color: const Color(0xFF4F46E5),
                      bg: Colors.white,
                      border: const Color(0xFFBFDBFE),
                      onPressed: _busy ? null : () => _batch('convert'),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          // ── Table ──
          if (st.admissionsLoading && st.admissions == null)
            const ShimmerBox(width: double.infinity, height: 240, radius: 14)
          else
            WebTable(
              emptyMessage:
                  'Aucun dossier d\'admission trouvé\nEssayez de modifier vos '
                  'filtres ou créez un nouveau dossier',
              columns: const <HelmColumn>[
                HelmColumn('Sél.'),
                HelmColumn('Candidat'),
                HelmColumn('Niveau'),
                HelmColumn('Classe officielle'),
                HelmColumn('Date'),
                HelmColumn('Statut'),
                HelmColumn('Actions'),
              ],
              rows: <HelmRowData>[
                for (final Admission a in visible)
                  HelmRowData(
                    onTap: () => _openDetail(a),
                    cells: <Widget>[
                      Checkbox(
                        value: _selected.contains(a.id),
                        onChanged: (_) => setState(() => _selected
                                .contains(a.id)
                            ? _selected.remove(a.id)
                            : _selected.add(a.id)),
                        visualDensity: VisualDensity.compact,
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '${a.lastName.toUpperCase()} ${helmFormatFirstName(a.firstName)}',
                            style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.navy900),
                          ),
                          if (a.admissionNumber != null)
                            Text(
                              a.admissionNumber!,
                              style: const TextStyle(
                                  fontSize: 9.5,
                                  fontFamily: 'monospace',
                                  color: HelmPalette.graphite500),
                            ),
                        ],
                      ),
                      Text(
                        a.requestedLevelLabel ?? 'Non défini',
                        style: const TextStyle(
                            fontSize: 11.5, color: HelmPalette.graphite700),
                      ),
                      Text(
                        a.requestedClassName ?? '—',
                        style: const TextStyle(
                            fontSize: 11.5, color: HelmPalette.graphite700),
                      ),
                      Text(
                        fmtDate(a.applicationDate),
                        style: const TextStyle(
                            fontSize: 11, color: HelmPalette.graphite700),
                      ),
                      statusBadge(a.status, map: kAdmissionBadges),
                      _AdmissionRowActions(
                        a: a,
                        busy: _busy,
                        onView: () => _openDetail(a),
                        onDocs: () => _quickViewDocs(a),
                        onEdit: () => _openForm(a),
                        onSubmit: () => _submitAdmission(a.id),
                        onDecide: _decide,
                        onAcceptEnroll: () => _acceptAndEnroll(a),
                        onRollback: (String t, String s) => _rollback(a.id, t, s),
                        onConvert: () => _convert(a),
                        onDelete: () => _deleteAdmission(a),
                      ),
                    ],
                  ),
              ],
            ),
        ],
      ],
    );
  }

  bool _matchesLevel(String officialClassId, StudentsState st) {
    // all-classes fournit la relation classe physique → officialClass ;
    // on retrouve le niveau de la classe officielle via la première
    // classe physique porteuse.
    for (final ClassNode cl in st.classes ?? const <ClassNode>[]) {
      if (cl.officialClassId == officialClassId) {
        return _levelFilter.isEmpty || cl.levelId == _levelFilter;
      }
    }
    return true;
  }

  // ── Panneau Paramétrage (réplique AdmissionSettingsPanel) ──

  Widget _settingsPanel() {
    final AdmissionSettings s = _settings ?? const AdmissionSettings();
    final DateTime now = DateTime.now();
    final DateTime? open =
        s.admissionOpenDate.isEmpty ? null : DateTime.tryParse(s.admissionOpenDate);
    final DateTime? close = s.admissionCloseDate.isEmpty
        ? null
        : DateTime.tryParse(s.admissionCloseDate);
    String statusText = 'Ouvertes aux soumissions publiques';
    Color statusBg = const Color(0xFFECFDF5);
    Color statusFg = const Color(0xFF065F46);
    Color statusBorder = const Color(0xFFA7F3D0);
    if (!s.admissionEnabled) {
      statusText = 'Désactivées manuellement';
      statusBg = const Color(0xFFFFF1F2);
      statusFg = const Color(0xFF9F1239);
      statusBorder = const Color(0xFFFECDD3);
    } else if (open != null && now.isBefore(open)) {
      statusText = 'Ouverture prévue le ${fmtDate(s.admissionOpenDate)}';
      statusBg = const Color(0xFFFFFBEB);
      statusFg = const Color(0xFF92400E);
      statusBorder = const Color(0xFFFDE68A);
    } else if (close != null && now.isAfter(close)) {
      statusText = 'Clôturées depuis le ${fmtDate(s.admissionCloseDate)}';
      statusBg = const Color(0xFFF1F5F9);
      statusFg = const Color(0xFF334155);
      statusBorder = HelmPalette.borderInput;
    }
    return HelmCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Icon(Icons.settings_outlined,
                        size: 16, color: HelmPalette.graphite700),
                    const SizedBox(width: 8),
                    const Text('Paramétrage des admissions publiques',
                        style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.navy900)),
                  ],
                ),
                const SizedBox(height: 5),
                const Text(
                  'Configurez la période d\'ouverture des admissions sur le '
                  'portail public. Hors de cette période, le portail public '
                  'bloquera les nouvelles soumissions.',
                  style: TextStyle(
                      fontSize: 11, height: 1.45, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          if (_settingsLoading)
            const Center(
                child: Padding(
                    padding: EdgeInsets.all(22),
                    child: CircularProgressIndicator(strokeWidth: 2)))
          else ...<Widget>[
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  // Statut actuel
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: statusBg,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: statusBorder),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Icon(Icons.info_outline, size: 16, color: statusFg),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text('Statut actuel',
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: statusFg)),
                              Text(statusText,
                                  style: TextStyle(
                                      fontSize: 12, color: statusFg)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text('CONTRÔLE MANUEL',
                      style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite500,
                          letterSpacing: 0.3)),
                  const SizedBox(height: 6),
                  CheckboxListTile(
                    value: s.admissionEnabled,
                    onChanged: (bool? v) => setState(() {
                      _settings = AdmissionSettings(
                        admissionEnabled: v ?? true,
                        admissionOpenDate: s.admissionOpenDate,
                        admissionCloseDate: s.admissionCloseDate,
                      );
                    }),
                    controlAffinity: ListTileControlAffinity.leading,
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Admissions activées',
                        style: TextStyle(
                            fontSize: 12.5, fontWeight: FontWeight.w700)),
                    subtitle: const Text(
                        'Décochez pour désactiver immédiatement les admissions '
                        'publiques. Cette option a la priorité sur les dates.',
                        style: TextStyle(fontSize: 10.5, height: 1.4)),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Expanded(
                        child: HelmField(
                          label: 'Date d\'ouverture',
                          hint: 'AAAA-MM-JJ',
                          controller: TextEditingController(
                              text: s.admissionOpenDate),
                          readOnly: true,
                          onTap: () async {
                            final DateTime? picked = await _pickDate(
                                s.admissionOpenDate.isEmpty
                                    ? DateTime.now()
                                    : DateTime.parse(s.admissionOpenDate));
                            if (picked != null) {
                              setState(() {
                                _settings = AdmissionSettings(
                                  admissionEnabled: s.admissionEnabled,
                                  admissionOpenDate:
                                      picked.toIso8601String().substring(0, 10),
                                  admissionCloseDate: s.admissionCloseDate,
                                );
                              });
                            }
                          },
                          suffixIcon: const Icon(Icons.calendar_today,
                              size: 15, color: HelmPalette.graphite500),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: HelmField(
                          label: 'Date de clôture',
                          hint: 'AAAA-MM-JJ',
                          controller: TextEditingController(
                              text: s.admissionCloseDate),
                          readOnly: true,
                          onTap: () async {
                            final DateTime? picked = await _pickDate(
                                s.admissionCloseDate.isEmpty
                                    ? DateTime.now()
                                    : DateTime.parse(s.admissionCloseDate));
                            if (picked != null) {
                              setState(() {
                                _settings = AdmissionSettings(
                                  admissionEnabled: s.admissionEnabled,
                                  admissionOpenDate: s.admissionOpenDate,
                                  admissionCloseDate:
                                      picked.toIso8601String().substring(0, 10),
                                );
                              });
                            }
                          },
                          suffixIcon: const Icon(Icons.calendar_today,
                              size: 15, color: HelmPalette.graphite500),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Laisser vide = ouvertes immédiatement (si activées).',
                    style: TextStyle(
                        fontSize: 10, color: HelmPalette.borderInput),
                  ),
                  const SizedBox(height: 12),
                  SolidButton(
                    label: _settingsSaving
                        ? 'Enregistrement...'
                        : 'Enregistrer les paramètres',
                    icon: Icons.save_outlined,
                    isLoading: _settingsSaving,
                    onPressed: _saveSettings,
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _saveSettings() async {
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    final String? yearId = await ctrl.currentYearId();
    if (yearId == null || !mounted) return;
    setState(() => _settingsSaving = true);
    final String? err =
        await ctrl.repo.saveAdmissionSettings(yearId, _settings!);
    if (!mounted) return;
    setState(() => _settingsSaving = false);
    if (err != null) {
      showError(context, err);
      return;
    }
    showSuccess(
        context, 'Paramètres enregistrés — admissions publiques configurées.');
    await _loadSettings();
  }

  Future<DateTime?> _pickDate(DateTime initial) {
    return showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      locale: const Locale('fr', 'FR'),
    );
  }
}

class _SubTabBtn extends StatelessWidget {
  const _SubTabBtn({
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? HelmPalette.navy600 : Colors.transparent,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(icon,
                  size: 14, color: active ? Colors.white : HelmPalette.graphite700),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: active ? FontWeight.w800 : FontWeight.w600,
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
}

// ─────────────────────────────────────────────────────────────────────────────
// Actions par statut (même grille que le web)
// ─────────────────────────────────────────────────────────────────────────────

class _AdmissionRowActions extends StatelessWidget {
  const _AdmissionRowActions({
    required this.a,
    required this.busy,
    required this.onView,
    required this.onDocs,
    required this.onEdit,
    required this.onSubmit,
    required this.onDecide,
    required this.onAcceptEnroll,
    required this.onRollback,
    required this.onConvert,
    required this.onDelete,
  });

  final Admission a;
  final bool busy;
  final VoidCallback onView;
  final VoidCallback onDocs;
  final VoidCallback onEdit;
  final VoidCallback onSubmit;
  final Future<void> Function(String id, bool accepted) onDecide;
  final VoidCallback onAcceptEnroll;
  final void Function(String target, String success) onRollback;
  final VoidCallback onConvert;
  final VoidCallback onDelete;

  Widget _btn(IconData icon, String tip, Color color, VoidCallback? onTap) {
    return IconButton(
      onPressed: busy ? null : onTap,
      tooltip: tip,
      visualDensity: VisualDensity.compact,
      icon: Icon(icon, size: 17, color: color),
      padding: const EdgeInsets.all(3),
      constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool canEnrollDirect = const <String>[
      'DRAFT', 'PENDING', 'MISSING_DOCUMENTS', 'WAITLISTED'
    ].contains(a.status);
    final bool deletable = a.convertedStudentId == null;
    return Wrap(
      spacing: 2,
      children: <Widget>[
        _btn(Icons.visibility_outlined, 'Voir le détail',
            HelmPalette.graphite700, onView),
        _btn(Icons.description_outlined, 'Voir les pièces justificatives',
            const Color(0xFF7E22CE), onDocs),
        if (a.status != 'CONVERTED' && a.status != 'REJECTED')
          _btn(Icons.edit_outlined, 'Modifier', const Color(0xFFD97706), onEdit),
        if (a.status == 'PENDING')
          _btn(Icons.send_outlined, 'Soumettre pour examen',
              HelmPalette.navy600, onSubmit),
        if (a.status == 'SUBMITTED' || a.status == 'UNDER_REVIEW') ...<Widget>[
          _btn(Icons.check_circle_outline, 'Accepter', const Color(0xFF059669),
              () => onDecide(a.id, true)),
          _btn(Icons.cancel_outlined, 'Refuser', const Color(0xFFDC2626),
              () => onDecide(a.id, false)),
        ],
        if (canEnrollDirect)
          _btn(Icons.how_to_reg_outlined, 'Accepter et inscrire directement',
              const Color(0xFF059669), onAcceptEnroll),
        if (a.status == 'ACCEPTED') ...<Widget>[
          _btn(Icons.restart_alt, 'Remettre en examen', const Color(0xFFD97706),
              () => onRollback('UNDER_REVIEW', 'Dossier remis en examen')),
          _btn(Icons.change_circle_outlined, 'Convertir en élève', const Color(0xFF4F46E5),
              onConvert),
        ],
        if (a.status == 'REJECTED')
          _btn(Icons.restart_alt, 'Reprendre le dossier', const Color(0xFFD97706),
              () => onRollback('SUBMITTED', 'Dossier remis en soumission')),
        deletable
            ? _btn(Icons.delete_outline, 'Supprimer le dossier',
                const Color(0xFFDC2626), onDelete)
            : _btn(Icons.delete_outline,
                'Suppression impossible — l\'élève est déjà inscrit',
                const Color(0xFFCBD5E1), null),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Modal détail — infos + documents + entretiens
// ─────────────────────────────────────────────────────────────────────────────

class _AdmissionDetailSheet extends ConsumerStatefulWidget {
  const _AdmissionDetailSheet({
    required this.admission,
    required this.outerContext,
  });

  final Admission admission;
  /// Contexte de l'onglet — reste monté après la fermeture du sheet,
  /// utilisé pour les SnackBars et le rechargement de la liste.
  final BuildContext outerContext;

  @override
  ConsumerState<_AdmissionDetailSheet> createState() =>
      _AdmissionDetailSheetState();
}

class _AdmissionDetailSheetState extends ConsumerState<_AdmissionDetailSheet> {
  List<AdmissionDocument>? _docs;
  List<AdmissionInterview>? _interviews;
  bool _loading = true;

  // Formulaire d'ajout d'une pièce justificative (parité du web).
  bool _showAddDoc = false;
  bool _uploadingDoc = false;
  String _docType = 'BIRTH_CERTIFICATE';
  PlatformFile? _docFile;
  int? _docSize;
  String? _docMime;
  String? _docDataUrl;

  /// MIME autorisés côté backend (IMAGE_OR_PDF_DATA_URL_PIPE) — miroir
  /// exact de la liste `allowedMime` du web.
  static const Set<String> kAllowedMimes = <String>{
    'image/jpeg', 'image/jpg', 'image/png', 'image/webp', 'image/gif',
    'image/avif', 'application/pdf', 'application/msword',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  };

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final StudentsRepository repo =
        ref.read(studentsModuleProvider.notifier).repo;
    final List<dynamic> res = await Future.wait(<Future<dynamic>>[
      repo.admissionDocuments(widget.admission.id),
      repo.admissionInterviews(widget.admission.id),
    ]);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _docs = res[0] as List<AdmissionDocument>?;
      _interviews = res[1] as List<AdmissionInterview>?;
    });
  }

  /// Notifie sans fermer le sheet (comme le web : le modal détail reste
  /// ouvert après une action document/entretien) puis rafraîchit les listes.
  void _toast(bool ok, String msg) {
    if (ok) {
      showSuccess(widget.outerContext, msg);
    } else {
      showError(widget.outerContext, msg);
    }
    _reload();
    // La liste des admissions du tab doit aussi refléter les statuts fins.
    ref.read(studentsModuleProvider.notifier).reloadAdmissions();
  }

  // ── Ajout d'une pièce justificative (sélecteur natif + data URL base64) ──

  /// Sélection du fichier — images, PDF, Word (.doc/.docx), comme le
  /// `accept` de l'input web ; limite 20 Mo (IMAGE_OR_PDF_DATA_URL_PIPE).
  Future<void> _pickDocument() async {
    try {
      // ⭐ file_picker 13 — API statique, retour non-nullable List<PlatformFile>
      //    (annulation = liste vide) ; octets via readAsBytes() (couvre chemin
      //    local ET URI sans chemin — les getters .bytes/.size n'existent plus).
      final List<PlatformFile> result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const <String>[
          'pdf', 'jpg', 'jpeg', 'png', 'webp', 'gif', 'doc', 'docx',
        ],
      );
      if (result.isEmpty) return;
      final PlatformFile pf = result.single;
      final List<int> bytes = await pf.readAsBytes();
      if (bytes.isEmpty) {
        showError(widget.outerContext, 'Fichier vide ou illisible.');
        return;
      }
      // Limite 20 Mo (alignée sur IMAGE_OR_PDF_DATA_URL_PIPE côté backend).
      const int maxBytes = 20 * 1024 * 1024;
      if (bytes.length > maxBytes) {
        showError(widget.outerContext,
            'Fichier trop volumineux — la taille maximale est de 20 Mo.');
        return;
      }
      final String ext = (pf.extension ?? pf.name.split('.').last)
          .toLowerCase();
      final String mime = _mimeFromExtension(ext);
      if (!kAllowedMimes.contains(mime)) {
        showError(widget.outerContext,
            'Type de fichier non autorisé — formats acceptés : images '
            '(JPEG, PNG, WebP, GIF), PDF, Word (.doc, .docx).');
        return;
      }
      if (!mounted) return;
      setState(() {
        _docFile = pf;
        _docSize = bytes.length;
        _docMime = mime;
        _docDataUrl = 'data:$mime;base64,${base64Encode(bytes)}';
      });
    } catch (e) {
      showError(widget.outerContext, 'Sélection impossible : $e');
    }
  }

  String _mimeFromExtension(String ext) {
    switch (ext) {
      case 'pdf':
        return 'application/pdf';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      case 'gif':
        return 'image/gif';
      case 'avif':
        return 'image/avif';
      case 'doc':
        return 'application/msword';
      case 'docx':
        return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
      default:
        return 'application/octet-stream';
    }
  }

  /// Upload — POST /students/admissions/:id/documents avec le payload JSON
  /// exact du web : { documentType, fileName, fileDataUrl, mimeType, fileSize }.
  Future<void> _uploadDocument() async {
    if (_docDataUrl == null || _docFile == null) return;
    final String fileName = _docFile!.name;
    setState(() => _uploadingDoc = true);
    final StudentsRepository repo =
        ref.read(studentsModuleProvider.notifier).repo;
    final String? err = await repo.createAdmissionDocument(
      admissionId: widget.admission.id,
      documentType: _docType,
      fileName: fileName,
      fileDataUrl: _docDataUrl!,
      mimeType: _docMime ?? 'application/octet-stream',
      fileSize: _docSize ?? 0,
    );
    if (!mounted) return;
    setState(() {
      _uploadingDoc = false;
      if (err == null) {
        _showAddDoc = false;
        _docFile = null;
        _docSize = null;
        _docMime = null;
        _docDataUrl = null;
      }
    });
    _toast(err == null, err ?? 'Document uploadé — $fileName');
  }

  @override
  Widget build(BuildContext context) {
    final Admission a = widget.admission;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        // ⭐ P2 — hauteur réduite du viewInsets pour éviter l'overflow quand
        //    le clavier virtuel s'ouvre (les champs restent accessibles).
        height: MediaQuery.of(context).size.height * 0.88 -
            MediaQuery.of(context).viewInsets.bottom,
        child: Column(
          children: <Widget>[
            Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              decoration: const BoxDecoration(
                border:
                    Border(bottom: BorderSide(color: HelmPalette.borderLight)),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('Dossier ${a.admissionNumber ?? 'N/A'}',
                            style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.navy900)),
                        Text(
                            '${a.lastName.toUpperCase()} ${a.firstName} — '
                            '${kAdmissionBadges[a.status]?.label ?? a.status}',
                            style: const TextStyle(
                                fontSize: 11.5,
                                color: HelmPalette.graphite500)),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    // ── Informations ──
                    const SectionTitle('Informations du candidat'),
                    const SizedBox(height: 9),
                    HelmCard(
                      padding: const EdgeInsets.all(13),
                      child: Column(children: <Widget>[
                        _infoRow('Nom complet',
                            '${a.lastName.toUpperCase()} ${a.firstName}'),
                        _infoRow('Genre', a.genderLabel),
                        _infoRow('Date de naissance',
                            a.dateOfBirth == null || a.dateOfBirth!.isEmpty
                                ? '—'
                                : fmtDate(a.dateOfBirth)),
                        _infoRow('Lieu de naissance', a.birthPlace ?? '—'),
                        _infoRow('Nationalité', a.nationality ?? '—'),
                        _infoRow('Adresse', a.address ?? '—'),
                        _infoRow('Niveau souhaité',
                            a.requestedLevelLabel ?? 'Non défini'),
                        _infoRow('Classe souhaitée', a.requestedClassName ?? '—'),
                        _infoRow('Ancien établissement',
                            a.previousSchool ?? '—'),
                        _infoRow('Niveau précédent', a.previousLevel ?? '—'),
                        _infoRow('Motif du changement', a.changeReason ?? '—'),
                        if (a.convertedStudentId != null)
                          _infoRow('Élève converti', a.convertedStudentId!),
                        const Divider(height: 18),
                        const Text('RESPONSABLE PRINCIPAL',
                            style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.graphite500)),
                        const SizedBox(height: 6),
                        _infoRow('Nom', a.mainGuardianName ?? '—'),
                        _infoRow('Relation', a.mainGuardianRelationship ?? '—'),
                        _infoRow('Téléphone', a.mainGuardianPhone ?? '—'),
                        _infoRow('Email', a.mainGuardianEmail ?? '—'),
                        _infoRow('Profession', a.mainGuardianProfession ?? '—'),
                        _infoRow('Adresse', a.mainGuardianAddress ?? '—'),
                      ]),
                    ),
                    const SizedBox(height: 14),

                    // ── Documents ──
                    Row(
                      children: <Widget>[
                        const Expanded(child: SectionTitle('Pièces justificatives')),
                        if (_docs != null)
                          Text('${_docs!.length} document(s)',
                              style: const TextStyle(
                                  fontSize: 10.5,
                                  color: HelmPalette.graphite500)),
                        PillButton(
                          label: _showAddDoc ? 'Annuler' : '+ Ajouter',
                          icon: _showAddDoc ? Icons.close : Icons.add,
                          compact: true,
                          onPressed: () =>
                              setState(() => _showAddDoc = !_showAddDoc),
                        ),
                      ],
                    ),
                    const SizedBox(height: 9),

                    // ── Formulaire d'ajout d'une pièce (sélecteur de
                    //    fichiers natif — parité du web : type de document +
                    //    fichier image/PDF/Word ≤ 20 Mo, data URL base64) ──
                    if (_showAddDoc) ...<Widget>[
                      Container(
                        padding: const EdgeInsets.all(12),
                        margin: const EdgeInsets.only(bottom: 10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(color: HelmPalette.borderInput),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            HelmSelect(
                              label: 'Type de document',
                              value: _docType,
                              items: const <({String value, String label})>[
                                (value: 'BIRTH_CERTIFICATE',
                                    label: 'Acte de naissance sécurisé'),
                                (value: 'ID_PHOTO',
                                    label: 'Photo d\u2019identité'),
                                (value: 'NPI',
                                    label: 'NPI (Numéro d\u2019Identification Personnelle)'),
                                (value: 'REPORT_CARD',
                                    label: 'Bulletin précédent'),
                                (value: 'SCHOOL_CERTIFICATE',
                                    label: 'Certificat de scolarité'),
                              ],
                              onChanged: (String? v) =>
                                  setState(() => _docType = v ?? 'BIRTH_CERTIFICATE'),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: PillButton(
                                    label: _docFile == null
                                        ? 'Choisir un fichier'
                                        : 'Changer de fichier',
                                    icon: Icons.attach_file,
                                    compact: true,
                                    onPressed: _uploadingDoc
                                        ? null
                                        : _pickDocument,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SolidButton(
                                  label: 'Uploader',
                                  icon: Icons.cloud_upload_outlined,
                                  height: 34,
                                  isLoading: _uploadingDoc,
                                  onPressed: (_docFile == null ||
                                          _uploadingDoc)
                                      ? null
                                      : _uploadDocument,
                                ),
                              ],
                            ),
                            if (_docFile != null) ...<Widget>[
                              const SizedBox(height: 9),
                              Container(
                                padding: const EdgeInsets.all(9),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEFF6FF),
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(
                                      color: const Color(0xFFBFDBFE)),
                                ),
                                child: Row(
                                  children: <Widget>[
                                    const Icon(Icons.insert_drive_file_outlined,
                                        size: 15,
                                        color: HelmPalette.navy600),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: <Widget>[
                                          Text(_docFile!.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: HelmPalette
                                                      .graphite700)),
                                          Text(
                                              '${((_docSize ?? 0) / 1024).round()} Ko · ${_docMime ?? 'Type inconnu'}',
                                              style: const TextStyle(
                                                  fontSize: 9.5,
                                                  color: HelmPalette
                                                      .graphite500)),
                                        ],
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Retirer ce fichier',
                                      visualDensity: VisualDensity.compact,
                                      icon: const Icon(Icons.close,
                                          size: 15,
                                          color: Color(0xFFDC2626)),
                                      onPressed: _uploadingDoc
                                          ? null
                                          : () => setState(() {
                                                _docFile = null;
                                                _docSize = null;
                                                _docMime = null;
                                                _docDataUrl = null;
                                              }),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            const SizedBox(height: 7),
                            const Text(
                              'Formats acceptés : images (JPEG, PNG, WebP, GIF), '
                              'PDF, Word (.doc, .docx) — taille maximale 20 Mo.',
                              style: TextStyle(
                                  fontSize: 9.5, height: 1.4,
                                  color: HelmPalette.graphite500),
                            ),
                          ],
                        ),
                      ),
                    ],

                    if (_loading)
                      const Center(
                          child: Padding(
                              padding: EdgeInsets.all(16),
                              child:
                                  CircularProgressIndicator(strokeWidth: 2)))
                    else if (_docs == null ||
                        _docs!.isEmpty)
                      const EmptyState(message: 'Aucune pièce justificative')
                    else
                      for (final AdmissionDocument d in _docs!)
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(11),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(color: HelmPalette.borderLight),
                          ),
                          child: Row(
                            children: <Widget>[
                              Icon(
                                  d.isValidated
                                      ? Icons.verified_outlined
                                      : Icons.hourglass_empty,
                                  size: 16,
                                  color: d.isValidated
                                      ? const Color(0xFF059669)
                                      : const Color(0xFF92400E)),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(d.typeLabel,
                                        style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: HelmPalette.navy900)),
                                    if (d.fileName != null)
                                      Text(d.fileName!,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              fontSize: 10,
                                              color: HelmPalette.graphite500)),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'Valider',
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.check_circle_outline,
                                    size: 17, color: Color(0xFF059669)),
                                onPressed: () async {
                                  final String? err = await ref
                                      .read(studentsModuleProvider.notifier)
                                      .repo
                                      .validateAdmissionDocument(d.id);
                                  if (context.mounted) {
                                    _toast(err == null,
                                        err ?? 'Document validé');
                                  }
                                },
                              ),
                              IconButton(
                                tooltip: 'Refuser',
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.cancel_outlined,
                                    size: 17, color: Color(0xFFDC2626)),
                                onPressed: () async {
                                  final String? err = await ref
                                      .read(studentsModuleProvider.notifier)
                                      .repo
                                      .rejectAdmissionDocument(
                                          d.id, 'Document refusé');
                                  if (context.mounted) {
                                    _toast(err == null,
                                        err ?? 'Document refusé');
                                  }
                                },
                              ),
                              IconButton(
                                tooltip: 'Supprimer',
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.delete_outline,
                                    size: 17, color: Color(0xFFDC2626)),
                                onPressed: () async {
                                  final String? err = await ref
                                      .read(studentsModuleProvider.notifier)
                                      .repo
                                      .deleteAdmissionDocument(d.id);
                                  if (context.mounted) {
                                    _toast(err == null,
                                        err ?? 'Document supprimé');
                                  }
                                },
                              ),
                            ],
                          ),
                        ),
                    const SizedBox(height: 6),
                    const Text(
                      'Ajout mobile : toucher « + Ajouter » pour joindre une '
                      'pièce depuis le stockage du téléphone (photo, scan PDF, '
                      'Word) — puis valider, refuser ou supprimer chaque '
                      'document, comme sur la plateforme web.',
                      style: TextStyle(
                          fontSize: 10.5, height: 1.45,
                          color: HelmPalette.graphite500),
                    ),
                    const SizedBox(height: 14),

                    // ── Entretiens ──
                    Row(
                      children: <Widget>[
                        const Expanded(child: SectionTitle('Entretiens & Tests')),
                        PillButton(
                          label: 'Ajouter',
                          icon: Icons.add,
                          compact: true,
                          onPressed: () => _addInterviewDialog(context),
                        ),
                      ],
                    ),
                    const SizedBox(height: 9),
                    if (_interviews == null ||
                        _interviews!.isEmpty)
                      const EmptyState(message: 'Aucun entretien planifié')
                    else
                      for (final AdmissionInterview it in _interviews!)
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(11),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(color: HelmPalette.borderLight),
                          ),
                          child: Row(
                            children: <Widget>[
                              Icon(
                                  switch (it.type) {
                                    'TEST' => Icons.quiz_outlined,
                                    'OBSERVATION' => Icons.psychology_outlined,
                                    _ => Icons.record_voice_over_outlined,
                                  },
                                  size: 16,
                                  color: HelmPalette.navy600),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                        '${it.typeLabel}${it.scheduledDate != null && it.scheduledDate!.isNotEmpty ? ' · ${fmtDate(it.scheduledDate)}' : ''}',
                                        style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: HelmPalette.navy900)),
                                    if (it.result != null && it.result!.isNotEmpty)
                                      Text('Résultat : ${it.result}',
                                          style: TextStyle(
                                              fontSize: 10.5,
                                              color: it.result == 'FAVORABLE'
                                                  ? Color(0xFF059669)
                                                  : it.result == 'UNFAVORABLE'
                                                      ? Color(0xFFDC2626)
                                                      : Color(0xFF92400E))),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'Terminer',
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.task_alt,
                                    size: 17, color: Color(0xFF059669)),
                                onPressed: () async {
                                  final String? result =
                                      await _pickInterviewResult(context);
                                  if (result == null) return;
                                  final String? err = await ref
                                      .read(studentsModuleProvider.notifier)
                                      .repo
                                      .completeAdmissionInterview(
                                          it.id, result);
                                  if (context.mounted) {
                                    _toast(err == null,
                                        err ?? 'Entretien terminé');
                                  }
                                },
                              ),
                              IconButton(
                                tooltip: 'Supprimer',
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.delete_outline,
                                    size: 17, color: Color(0xFFDC2626)),
                                onPressed: () async {
                                  final String? err = await ref
                                      .read(studentsModuleProvider.notifier)
                                      .repo
                                      .deleteAdmissionInterview(it.id);
                                  if (context.mounted) {
                                    _toast(err == null,
                                        err ?? 'Entretien supprimé');
                                  }
                                },
                              ),
                            ],
                          ),
                        ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _infoRow(String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              width: 128,
              child: Text(label,
                  style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.graphite500)),
            ),
            Expanded(
              child: Text(value,
                  style: const TextStyle(
                      fontSize: 12.5, color: HelmPalette.navy900)),
            ),
          ],
        ),
      );

  Future<void> _addInterviewDialog(BuildContext context) async {
    String type = 'INTERVIEW';
    final TextEditingController dateCtrl = TextEditingController();
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setState) =>
            AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Planifier un entretien',
              style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                HelmSelect(
                  label: 'Type',
                  value: type,
                  items: const <({String value, String label})>[
                    (value: 'INTERVIEW', label: 'Entretien'),
                    (value: 'TEST', label: 'Test'),
                    (value: 'OBSERVATION', label: 'Observation'),
                  ],
                  onChanged: (String? v) => setState(() => type = v ?? 'INTERVIEW'),
                ),
                const SizedBox(height: 10),
                HelmField(
                  label: 'Date planifiée',
                  hint: 'AAAA-MM-JJ',
                  controller: dateCtrl,
                  readOnly: true,
                  onTap: () async {
                    final DateTime? picked = await showDatePicker(
                      context: ctx,
                      initialDate: DateTime.now(),
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2100),
                      locale: const Locale('fr', 'FR'),
                    );
                    if (picked != null) {
                      dateCtrl.text = picked.toIso8601String().substring(0, 10);
                    }
                  },
                  suffixIcon: const Icon(Icons.calendar_today,
                      size: 15, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Annuler')),
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Planifier',
                    style: TextStyle(fontWeight: FontWeight.w800))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final String? err = await ref
        .read(studentsModuleProvider.notifier)
        .repo
        .createAdmissionInterview(widget.admission.id, type, dateCtrl.text);
    if (context.mounted) {
      _toast(err == null, err ?? 'Entretien planifié');
    }
  }

  Future<String?> _pickInterviewResult(BuildContext context) {
    return showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Résultat de l\'entretien',
            style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: 300,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (final (String value, String label, Color color) in
                  <(String, String, Color)>[
                    ('FAVORABLE', 'Favorable', const Color(0xFF059669)),
                    ('UNFAVORABLE', 'Défavorable', const Color(0xFFDC2626)),
                    ('TO_REVIEW', 'À revoir', const Color(0xFF92400E)),
                  ])
                ListTile(
                  dense: true,
                  leading: Icon(Icons.circle, size: 10, color: color),
                  title: Text(label, style: const TextStyle(fontSize: 13)),
                  onTap: () => Navigator.of(ctx).pop(value),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Formulaire Admission (AdmissionForm.tsx) — création et édition
// ─────────────────────────────────────────────────────────────────────────────

class _AdmissionFormSheet extends StatefulWidget {
  const _AdmissionFormSheet({
    required this.yearId,
    required this.classes,
    required this.levels,
    this.existing,
  });

  final String yearId;
  final List<ClassNode> classes;
  final List<SchoolLevelOption> levels;
  final Admission? existing;

  @override
  State<_AdmissionFormSheet> createState() => _AdmissionFormSheetState();
}

class _AdmissionFormSheetState extends State<_AdmissionFormSheet> {
  late final TextEditingController _lastName =
      TextEditingController(text: widget.existing?.lastName ?? '');
  late final TextEditingController _firstName =
      TextEditingController(text: widget.existing?.firstName ?? '');
  late final TextEditingController _birthDate = TextEditingController(
      text: widget.existing?.dateOfBirth ?? '');
  late final TextEditingController _birthPlace =
      TextEditingController(text: widget.existing?.birthPlace ?? '');
  late final TextEditingController _nationality =
      TextEditingController(text: widget.existing?.nationality ?? '');
  late final TextEditingController _address =
      TextEditingController(text: widget.existing?.address ?? '');
  late final TextEditingController _previousSchool =
      TextEditingController(text: widget.existing?.previousSchool ?? '');
  late final TextEditingController _previousLevel =
      TextEditingController(text: widget.existing?.previousLevel ?? '');
  late final TextEditingController _changeReason =
      TextEditingController(text: widget.existing?.changeReason ?? '');
  late final TextEditingController _guardianName =
      TextEditingController(text: widget.existing?.mainGuardianName ?? '');
  late final TextEditingController _guardianPhone =
      TextEditingController(text: widget.existing?.mainGuardianPhone ?? '');
  late final TextEditingController _guardianEmail =
      TextEditingController(text: widget.existing?.mainGuardianEmail ?? '');
  late final TextEditingController _guardianAddress =
      TextEditingController(text: widget.existing?.mainGuardianAddress ?? '');
  late final TextEditingController _guardianProfession =
      TextEditingController(text: widget.existing?.mainGuardianProfession ?? '');

  String _gender = '';
  String _relationship = 'GUARDIAN';
  String _levelId = '';
  String _classId = '';
  bool _isNewStudent = true;
  String? _error;
  bool _submitting = false;

  @override
  void dispose() {
    _lastName.dispose();
    _firstName.dispose();
    _birthDate.dispose();
    _birthPlace.dispose();
    _nationality.dispose();
    _address.dispose();
    _previousSchool.dispose();
    _previousLevel.dispose();
    _changeReason.dispose();
    _guardianName.dispose();
    _guardianPhone.dispose();
    _guardianEmail.dispose();
    _guardianAddress.dispose();
    _guardianProfession.dispose();
    super.dispose();
  }

  List<({String id, String label})> get _officialClasses {
    final List<({String id, String label})> out = <({String id, String label})>[];
    for (final ClassNode cl in widget.classes) {
      if (cl.officialClassId == null) continue;
      if (_levelId.isNotEmpty) {
        // Filtre par niveau : la classe officielle appartient au niveau
        // sélectionné (relation portée par la première classe physique).
        final SchoolLevelOption? level = widget.levels
            .where((SchoolLevelOption l) => l.id == _levelId)
            .firstOrNull;
        if (level != null && cl.levelLabel != null &&
            cl.levelLabel!.toUpperCase() != level.label.toUpperCase()) {
          continue;
        }
      }
      if (!out
          .any((({String id, String label}) c) => c.id == cl.officialClassId)) {
        out.add((id: cl.officialClassId!, label: cl.officialClassName ?? cl.name));
      }
    }
    return out;
  }

  String? _levelLabelFor(String officialClassId) {
    for (final ClassNode cl in widget.classes) {
      if (cl.officialClassId == officialClassId) {
        return cl.levelLabel;
      }
    }
    return null;
  }

  String? _schoolLevelIdFor(String officialClassId) {
    for (final ClassNode cl in widget.classes) {
      if (cl.officialClassId == officialClassId) {
        return cl.levelId;
      }
    }
    return null;
  }

  Future<void> _submit() async {
    if (_firstName.text.trim().isEmpty || _lastName.text.trim().isEmpty) {
      setState(() =>
          _error = 'Le prénom et le nom du candidat sont obligatoires.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    // Payload web exact (AdmissionForm.handleSubmit) — schoolLevelId =
    // requestedLevelId (le niveau souhaité EST le niveau scolaire) ; sinon
    // le niveau porté par la classe officielle choisie.
    final String? schoolLevelId = _levelId.isNotEmpty
        ? _levelId
        : (_classId.isEmpty ? null : _schoolLevelIdFor(_classId));
    final String isoBirth = _birthDate.text.trim().isEmpty
        ? ''
        : _birthDate.text.trim();
    final Map<String, dynamic> payload = <String, dynamic>{
      'academicYearId': widget.yearId,
      if (schoolLevelId != null && schoolLevelId.isNotEmpty)
        'schoolLevelId': schoolLevelId,
      // ⭐ Standard national des noms — normalisation AVANT écriture.
      'firstName': helmFormatFirstName(_firstName.text),
      'lastName': helmFormatLastName(_lastName.text),
      if (_gender.isNotEmpty) 'gender': _gender,
      if (isoBirth.isNotEmpty) 'dateOfBirth': isoBirth,
      if (_birthPlace.text.trim().isNotEmpty)
        'birthPlace': _birthPlace.text.trim(),
      if (_nationality.text.trim().isNotEmpty)
        'nationality': _nationality.text.trim(),
      if (_address.text.trim().isNotEmpty)
        'address': _address.text.trim(),
      if (_classId.isNotEmpty) ...<String, dynamic>{
        'requestedClassId': _classId,
        'requestedAcademicClassId': _classId,
      },
      'isNewStudent': _isNewStudent,
      if (_previousSchool.text.trim().isNotEmpty)
        'previousSchool': _previousSchool.text.trim(),
      if (_previousLevel.text.trim().isNotEmpty)
        'previousLevel': _previousLevel.text.trim(),
      if (_changeReason.text.trim().isNotEmpty)
        'changeReason': _changeReason.text.trim(),
      if (_guardianName.text.trim().isNotEmpty)
        'mainGuardianName': _guardianName.text.trim(),
      if (_guardianPhone.text.trim().isNotEmpty)
        'mainGuardianPhone': _guardianPhone.text.trim(),
      if (_guardianEmail.text.trim().isNotEmpty)
        'mainGuardianEmail': _guardianEmail.text.trim(),
      if (_relationship.isNotEmpty)
        'mainGuardianRelationship': _relationship,
      if (_guardianAddress.text.trim().isNotEmpty)
        'mainGuardianAddress': _guardianAddress.text.trim(),
      if (_guardianProfession.text.trim().isNotEmpty)
        'mainGuardianProfession': _guardianProfession.text.trim(),
    };
    if (mounted) {
      Navigator.of(context)
          .pop(<String, dynamic>{'payload': payload});
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        // ⭐ P2 — hauteur réduite du viewInsets pour éviter l'overflow quand
        //    le clavier virtuel s'ouvre (les champs restent accessibles).
        height: MediaQuery.of(context).size.height * 0.92 -
            MediaQuery.of(context).viewInsets.bottom,
        child: Column(
          children: <Widget>[
            Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              decoration: const BoxDecoration(
                border:
                    Border(bottom: BorderSide(color: HelmPalette.borderLight)),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          widget.existing == null
                              ? 'Nouveau Dossier d\'Admission'
                              : 'Modifier le Dossier',
                          style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.navy900),
                        ),
                        Text(
                          widget.existing == null
                              ? 'Remplissez les informations du candidat pour '
                                  'initier le cycle de vie.'
                              : '${widget.existing!.lastName.toUpperCase()} '
                                  '${widget.existing!.firstName} — '
                                  '${widget.existing!.admissionNumber ?? 'N/A'}',
                          style: const TextStyle(
                              fontSize: 11, color: HelmPalette.graphite500),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    if (_error != null) ...<Widget>[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFF1F2),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFFECDD3)),
                        ),
                        child: Text(_error!,
                            style: const TextStyle(
                                fontSize: 11.5, color: Color(0xFF9F1239))),
                      ),
                      const SizedBox(height: 12),
                    ],
                    const SectionTitle('Identité du candidat'),
                    const SizedBox(height: 9),
                    Row(
                      children: <Widget>[
                        Expanded(
                            child: HelmField(
                                label: 'Nom *',
                                controller: _lastName,
                                hint: 'Nom de famille')),
                        const SizedBox(width: 10),
                        Expanded(
                            child: HelmField(
                                label: 'Prénom *',
                                controller: _firstName,
                                hint: 'Prénom')),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: HelmSelect(
                            label: 'Genre',
                            value: _gender,
                            items: const <({String value, String label})>[
                              (value: '', label: '— Sélectionner —'),
                              (value: 'M', label: 'Masculin'),
                              (value: 'F', label: 'Féminin'),
                            ],
                            onChanged: (String? v) =>
                                setState(() => _gender = v ?? ''),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: HelmField(
                            label: 'Date de naissance',
                            controller: _birthDate,
                            hint: 'AAAA-MM-JJ',
                            readOnly: true,
                            onTap: () async {
                              final DateTime initial =
                                  DateTime.tryParse(_birthDate.text) ??
                                      DateTime(2012, 9, 1);
                              final DateTime? picked = await showDatePicker(
                                context: context,
                                initialDate: initial,
                                firstDate: DateTime(1990),
                                lastDate: DateTime.now(),
                                locale: const Locale('fr', 'FR'),
                              );
                              if (picked != null) {
                                _birthDate.text =
                                    picked.toIso8601String().substring(0, 10);
                                setState(() {});
                              }
                            },
                            suffixIcon: const Icon(Icons.calendar_today,
                                size: 15, color: HelmPalette.graphite500),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Expanded(
                            child: HelmField(
                                label: 'Lieu de naissance',
                                controller: _birthPlace,
                                hint: 'Ex : Cotonou')),
                        const SizedBox(width: 10),
                        Expanded(
                            child: HelmField(
                                label: 'Nationalité',
                                controller: _nationality,
                                hint: 'Ex : Béninoise')),
                      ],
                    ),
                    const SizedBox(height: 10),
                    HelmField(
                        label: 'Adresse du candidat',
                        controller: _address,
                        hint: 'Ex : Cotonou, Quartier Akpakpa'),
                    const SizedBox(height: 14),
                    const SectionTitle('Souhait de classe'),
                    const SizedBox(height: 9),
                    HelmSelect(
                      label: 'Niveau souhaité',
                      value: _levelId,
                      items: <({String value, String label})>[
                        (value: '', label: '— Sélectionner —'),
                        ...widget.levels
                            .map((SchoolLevelOption l) =>
                                (value: l.id, label: l.label))
                            .toList(),
                      ],
                      onChanged: (String? v) =>
                          setState(() {
                            _levelId = v ?? '';
                            _classId = '';
                          }),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Le niveau souhaité EST le schoolLevelId envoyé au backend '
                      '(requestedLevelId), comme le web.',
                      style: TextStyle(
                          fontSize: 10, height: 1.4,
                          color: HelmPalette.graphite500),
                    ),
                    const SizedBox(height: 10),
                    HelmSelect(
                      label: 'Classe officielle souhaitée',
                      value: _classId,
                      items: <({String value, String label})>[
                        (value: '', label: '— Aucune —'),
                        ..._officialClasses
                            .map((({String id, String label}) c) =>
                                (value: c.id, label: c.label))
                            .toList(),
                      ],
                      onChanged: (String? v) =>
                          setState(() => _classId = v ?? ''),
                    ),
                    const SizedBox(height: 10),
                    CheckboxListTile(
                      value: _isNewStudent,
                      onChanged: (bool? v) =>
                          setState(() => _isNewStudent = v ?? true),
                      controlAffinity: ListTileControlAffinity.leading,
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Nouvel élève',
                          style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700)),
                      subtitle: const Text(
                          'Nouvel élève = frais d\'INSCRIPTION ; ancien élève = '
                          'frais de RÉINSCRIPTION.',
                          style: TextStyle(fontSize: 10.5, height: 1.4)),
                    ),
                    const SizedBox(height: 14),
                    const SectionTitle('École précédente'),
                    const SizedBox(height: 9),
                    Row(
                      children: <Widget>[
                        Expanded(
                            child: HelmField(
                                label: 'Ancien établissement',
                                controller: _previousSchool,
                                hint: 'Nom de l\'école précédente')),
                        const SizedBox(width: 10),
                        Expanded(
                            child: HelmField(
                                label: 'Niveau précédent',
                                controller: _previousLevel,
                                hint: 'Ex : CE1')),
                      ],
                    ),
                    const SizedBox(height: 10),
                    HelmField(
                        label: 'Motif du changement',
                        controller: _changeReason,
                        hint: 'Ex : Déménagement de la famille'),
                    const SizedBox(height: 14),
                    const SectionTitle('Responsable principal'),
                    const SizedBox(height: 9),
                    Row(
                      children: <Widget>[
                        Expanded(
                            child: HelmField(
                                label: 'Nom du responsable',
                                controller: _guardianName,
                                hint: 'Ex : AHOUANSOU Paul')),
                        const SizedBox(width: 10),
                        Expanded(
                          child: HelmSelect(
                            label: 'Relation',
                            value: _relationship,
                            items: const <({String value, String label})>[
                              (value: 'GUARDIAN', label: 'Tuteur'),
                              (value: 'FATHER', label: 'Père'),
                              (value: 'MOTHER', label: 'Mère'),
                              (value: 'OTHER', label: 'Autre'),
                            ],
                            onChanged: (String? v) =>
                                setState(() => _relationship = v ?? 'GUARDIAN'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Expanded(
                            child: HelmField(
                                label: 'Téléphone',
                                controller: _guardianPhone,
                                keyboardType: TextInputType.phone,
                                hint: '+229 ...')),
                        const SizedBox(width: 10),
                        Expanded(
                            child: HelmField(
                                label: 'Email',
                                controller: _guardianEmail,
                                keyboardType: TextInputType.emailAddress)),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Expanded(
                            child: HelmField(
                                label: 'Adresse du responsable',
                                controller: _guardianAddress)),
                        const SizedBox(width: 10),
                        Expanded(
                            child: HelmField(
                                label: 'Profession',
                                controller: _guardianProfession,
                                hint: 'Ex : Comptable')),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: const BoxDecoration(
                color: Color(0xFFF8FAFC),
                border:
                    Border(top: BorderSide(color: HelmPalette.borderLight)),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: PillButton(
                      label: 'Annuler',
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: SolidButton(
                      label: widget.existing == null
                          ? 'Enregistrer le dossier'
                          : 'Modifier le dossier',
                      icon: Icons.save_outlined,
                      isLoading: _submitting,
                      onPressed: _submitting ? null : _submit,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
