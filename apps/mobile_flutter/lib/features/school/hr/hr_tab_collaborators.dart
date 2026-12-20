import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_collaborators_api.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';
import 'hr_staff_list_pdf.dart'; // seule exportation publique : buildHrStaffListPdf

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Collaborateurs » (CollaboratorsWorkspace web).
// Sous-onglets miroir web : Personnel | Liste du personnel | Contrats |
// Historique | Organigramme.
//
//   • GET    /hr/staff                       — annuaire (+ contrat actif)
//   • POST   /hr/staff                       — nouveau collaborateur / wizard
//   • PUT    /hr/staff/:id                   — édition de la fiche
//   • DELETE /hr/staff/:id                   — archivage (comme le web)
//   • POST   /hr/staff/:id/terminate         — débauchage tracé
//   • POST   /hr/staff/:id/reactivate        — réactivation
//   • POST   /hr/staff/:id/generate-credentials
//   • POST   /hr/staff/:id/upload-photo · upload-document (+ validate)
//   • POST   /hr/staff/:id/termination/generate-pdf?type=…  (4 documents)
//   • GET    /hr/contracts · /hr/contracts/alerts · …/staff/:id/cdd-chain
//   • POST   /hr/contracts/:id/renew · close-cdd · requalify · generate-pdf
//   • GET    /hr/evaluations · /hr/evaluations/trainings (historique)
//   • POST   /hr/staff/sync-departments (organigramme)
//   • POST   /hr/contracts/onboarding/complete|abort · :id/sign-manual
//   • Export « Liste du personnel (PDF) » — natif package:pdf
// ═══════════════════════════════════════════════════════════════════════════

class HrCollaboratorsTab extends ConsumerStatefulWidget {
  const HrCollaboratorsTab({super.key});

  @override
  ConsumerState<HrCollaboratorsTab> createState() => _HrCollaboratorsTabState();
}

class _HrCollaboratorsTabState extends ConsumerState<HrCollaboratorsTab> {
  HrRepository? _repo;
  HrCollaboratorsApi? _api;
  bool _loading = true;
  List<HrStaff> _staff = const <HrStaff>[];
  String _query = '';
  String? _statusFilter; // null = tous
  String _subTab = 'staff'; // staff | list | contracts | history | org

  // Données des sous-onglets secondaires.
  List<HrContract> _contracts = const <HrContract>[];
  List<HrContractAlert> _alerts = const <HrContractAlert>[];
  List<HrEvaluationItem> _evaluations = const <HrEvaluationItem>[];
  List<HrTrainingItem> _trainings = const <HrTrainingItem>[];
  num? _indemnitePct; // Settings indemnité fin de contrat (défaut 6)
  bool _secondaryLoading = false;
  String _contractFilter = 'ALL';

  // ⭐ Séparation par niveau (miroir web level-separation.tsx) — Maternelle &
  //    Primaire vs Secondaire. Chargés une fois, non bloquants.
  bool _levelsEnabled = false;
  Map<String, HrLevelCategory> _staffCategoryById =
      const <String, HrLevelCategory>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  HrCollaboratorsApi get _collabApi {
    _api ??= HrCollaboratorsApi(ref.read(apiClientProvider).dio);
    return _api!;
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? tenantId = hrTenantId(ref);
      if (tenantId == null || tenantId.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _repo ??= HrRepository(ref.read(apiClientProvider).dio);
      final List<HrStaff> staff = await _repo!.staff(tenantId);
      if (!mounted) return;
      setState(() {
        _staff = staff;
        _loading = false;
      });
      // ⭐ Séparation par niveau — carte staffId → catégorie (non bloquant,
      //    miroir web level-separation.tsx ; sans niveau → Maternelle/Primaire).
      final Map<String, HrLevelCategory> categories =
          <String, HrLevelCategory>{};
      for (final HrStaff s in staff) {
        if (s.id.isNotEmpty) categories[s.id] = hrStaffCategoryOf(s);
      }
      _staffCategoryById = categories;
      hrLoadEnabledLevelCodes(ref.read(apiClientProvider).dio).then((List<String> codes) {
        if (!mounted) return;
        setState(() => _levelsEnabled = hrSecondaryLevelEnabled(codes));
      });
      // Sections secondaires (non bloquantes) — chargées après l'annuaire.
      _loadSecondary();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Contrats + alertes + historique + barème indemnité (lecture silencieuse).
  Future<void> _loadSecondary() async {
    final String? tenantId = hrTenantId(ref);
    if (tenantId == null || _repo == null) return;
    setState(() => _secondaryLoading = true);
    try {
      final List<HrContract> contracts = await _repo!.contracts(tenantId);
      final List<HrContractAlert> alerts = await _collabApi.contractAlerts(tenantId);
      List<HrEvaluationItem> evals = const <HrEvaluationItem>[];
      List<HrTrainingItem> trainings = const <HrTrainingItem>[];
      try {
        evals = await _collabApi.evaluations(tenantId);
      } catch (_) {}
      try {
        trainings = await _collabApi.trainings(tenantId);
      } catch (_) {}
      final Map<String, dynamic>? settings = await _repo!.contractSettings(tenantId);
      if (!mounted) return;
      setState(() {
        _contracts = contracts;
        _alerts = alerts;
        _evaluations = evals;
        _trainings = trainings;
        final dynamic pct = settings?['indemniteFinContratPct'];
        _indemnitePct = pct is num ? pct : (num.tryParse('$pct') ?? 6);
        _secondaryLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _secondaryLoading = false);
    }
  }

  // ── Séparation par niveau (miroir web level-separation.tsx) ──
  HrLevelCategory _catFor(String? staffId) => staffId == null
      ? HrLevelCategory.maternelPrimaire
      : (_staffCategoryById[staffId] ?? HrLevelCategory.maternelPrimaire);

  /// Sections « Personnel Maternelle / Primaire » puis « Personnel du
  /// Secondaire » — en-tête omis si le groupe est vide ; les tuiles restent
  /// strictement identiques au rendu plat.
  List<Widget> _levelSplitSections<T>(
    List<T> items,
    HrLevelCategory Function(T item) categoryOf,
    Widget Function(T item, int index) tileOf,
  ) {
    final ({List<T> maternelPrimaire, List<T> secondaire}) group =
        hrSplitByLevel<T>(items, categoryOf);
    return <Widget>[
      if (group.maternelPrimaire.isNotEmpty) ...<Widget>[
        HrLevelSectionHeader(
          category: HrLevelCategory.maternelPrimaire,
          count: group.maternelPrimaire.length,
        ),
        for (int i = 0; i < group.maternelPrimaire.length; i++)
          tileOf(group.maternelPrimaire[i], i),
      ],
      if (group.secondaire.isNotEmpty) ...<Widget>[
        HrLevelSectionHeader(
          category: HrLevelCategory.secondaire,
          count: group.secondaire.length,
        ),
        for (int i = 0; i < group.secondaire.length; i++)
          tileOf(group.secondaire[i], i),
      ],
    ];
  }

  List<HrStaff> get _filtered {
    Iterable<HrStaff> out = _staff;
    if (_statusFilter != null) {
      out = out.where((HrStaff s) => s.status == _statusFilter);
    }
    if (_query.trim().isNotEmpty) {
      final String q = _query.trim().toLowerCase();
      out = out.where((HrStaff s) =>
          s.fullName.toLowerCase().contains(q) ||
          (s.position ?? '').toLowerCase().contains(q) ||
          (s.employeeNumber ?? '').toLowerCase().contains(q) ||
          (s.department ?? '').toLowerCase().contains(q));
    }
    return out.toList();
  }

  // ── Export « Liste du personnel (PDF) » — natif package:pdf ──
  Future<void> _exportStaffListPdf() async {
    if (_staff.isEmpty) {
      hrToast(context, 'Aucun collaborateur à exporter.', error: true);
      return;
    }
    final String schoolName =
        ref.read(authControllerProvider).tenant?.name ?? 'Établissement';
    final String yearLabel =
        ref.read(authControllerProvider).tenant?.academicYearName ?? 'en cours';
    final List<HrStaff> snapshot = List<HrStaff>.of(_filtered);
    await ExportService.runWithLoader(
      context,
      'Génération du PDF…',
      'Liste du personnel enregistrée dans Téléchargements.',
      () async {
        final Uint8List bytes = await buildHrStaffListPdf(
            schoolName: schoolName,
            yearLabel: yearLabel,
            staff: snapshot,
            // ⭐ Écoles mixtes : sections « Maternelle / Primaire » puis
            //    « Secondaire » dans le PDF (miroir web StaffListPDF).
            levelsEnabled: _levelsEnabled);
        return ExportService.saveToDownloads(
          bytes: bytes,
          fileName: 'liste-personnel-${DateTime.now().toIso8601String().substring(0, 10)}.pdf',
        );
      },
    );
  }

  // ── Actions CRUD ──
  Future<void> _openCreateSheet() async {
    await hrShowSheet(
      context,
      builder: (_) => _StaffFormSheet(
        yearId: hrAcademicYearId(ref),
        onSubmit: (Map<String, dynamic> payload) async {
          await _repo!.createStaff(payload);
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Collaborateur créé avec succès.');
          _load();
        },
      ),
    );
  }

  Future<void> _openDetail(HrStaff staff) async {
    await hrShowSheet(
      context,
      builder: (_) => _StaffDetailSheet(
        staff: staff,
        repo: _repo!,
        api: _collabApi,
        tenantId: hrTenantId(ref) ?? '',
        yearId: hrAcademicYearId(ref),
        onChanged: () {
          _load();
          Navigator.of(context).pop();
        },
      ),
    );
  }

  // ── Wizard d'onboarding (7 étapes — miroir OnboardingWizard.tsx) ──
  Future<void> _openOnboardingWizard() async {
    await hrShowSheet(
      context,
      builder: (_) => _OnboardingWizardSheet(
        repo: _repo!,
        api: _collabApi,
        tenantId: hrTenantId(ref) ?? '',
        yearId: hrAcademicYearId(ref),
        onDone: () {
          _load();
          Navigator.of(context).pop();
        },
      ),
    );
  }

  // ── Sous-onglet Contrats ──
  List<HrContract> get _filteredContracts {
    Iterable<HrContract> out = _contracts;
    if (_contractFilter != 'ALL') {
      out = out.where((HrContract c) => c.status.toUpperCase() == _contractFilter);
    }
    return out.toList();
  }

  Future<void> _renewCdd(HrContract c) async {
    await hrShowSheet(
      context,
      builder: (_) => _RenewCddSheet(
        contract: c,
        onSubmit: (String start, String end, String motif) async {
          final Map<String, dynamic>? res = await _collabApi.renewCdd(
            hrTenantId(ref) ?? '',
            c.id,
            startDate: start,
            endDate: end,
            cddMotif: motif,
          );
          if (mounted) Navigator.of(context).pop();
          if (res?['depasseSeuil'] == true) {
            hrToast(context, 'CDD renouvelé — alerte conformité : ${res?['alerte'] ?? 'seuil dépassé'}.', error: true);
          } else {
            hrToast(context, 'CDD renouvelé — chaîne conservée.');
          }
          _loadSecondary();
        },
      ),
    );
  }

  Future<void> _closeCdd(HrContract c) async {
    await hrShowSheet(
      context,
      builder: (_) => _CloseCddSheet(
        contract: c,
        tauxPct: _indemnitePct ?? 6,
        onSubmit: (num? brut, num? ajuste, String note) async {
          final Map<String, dynamic>? res = await _collabApi.closeCdd(
            hrTenantId(ref) ?? '',
            c.id,
            note: note.isEmpty ? null : note,
            remunerationBruteOverride: brut,
            montantAjuste: ajuste,
          );
          if (mounted) Navigator.of(context).pop();
          final Map<String, dynamic>? indem =
              res?['indemnite'] is Map<String, dynamic>
                  ? res!['indemnite'] as Map<String, dynamic>
                  : null;
          if (indem != null) {
            hrToast(context,
                'CDD clôturé — indemnité enregistrée : ${hrMoney(n(indem['montantFinal']))} '
                '(${n(indem['tauxPct'])} % de ${hrMoney(n(indem['base']))}).');
          } else {
            hrToast(context, 'CDD clôturé — indemnité enregistrée.');
          }
          _loadSecondary();
        },
      ),
    );
  }

  Future<void> _requalify(HrContract c) async {
    await hrShowSheet(
      context,
      builder: (_) => _RequalifySheet(
        contract: c,
        onSubmit: (Map<String, dynamic> payload) async {
          await _collabApi.requalify(hrTenantId(ref) ?? '', c.id,
              newContractType: payload['newContractType'] as String,
              statutContractuel: payload['statutContractuel'] as String,
              justification: payload['justification'] as String,
              endDate: payload['endDate'] as String?,
              cddMotif: payload['cddMotif'] as String?,
              baseSalary: payload['baseSalary'] as num?);
          if (mounted) Navigator.of(context).pop();
          hrToast(context,
              'Dossier requalifié — le dossier est désormais ${payload['newContractType']}.');
          _loadSecondary();
        },
      ),
    );
  }

  Future<void> _showCddChain(HrContract c) async {
    final String? staffId = c.staffId;
    if (staffId == null || staffId.isEmpty) {
      hrToast(context, 'Chaîne CDD indisponible — personnel introuvable.', error: true);
      return;
    }
    final HrCddChainInfo? chain =
        await _collabApi.cddChain(hrTenantId(ref) ?? '', staffId);
    if (!mounted) return;
    await hrShowSheet(
      context,
      builder: (_) => _CddChainSheet(info: chain, staffName: c.staffName ?? 'personnel'),
    );
  }

  Future<void> _generateContractPdf(HrContract c) async {
    await ExportService.runWithLoader(
      context,
      'Génération du PDF…',
      'Contrat enregistré dans Téléchargements.',
      () async {
        final Uint8List? bytes =
            await _collabApi.contractPdfBytes(hrTenantId(ref) ?? '', c.id);
        if (bytes == null) return false;
        return ExportService.saveToDownloads(
          bytes: bytes,
          fileName:
              'Contrat-${(c.staffName ?? 'personnel').replaceAll(' ', '_')}-${DateTime.now().toIso8601String().substring(0, 10)}.pdf',
        );
      },
    );
  }

  // ── Organigramme : synchronisation des départements ──
  Future<void> _syncDepartments() async {
    setState(() => _secondaryLoading = true);
    try {
      await _collabApi.syncDepartments(hrTenantId(ref) ?? '');
      if (mounted) hrToast(context, 'Départements synchronisés !');
      await _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors de la synchronisation.', error: true);
    } finally {
      if (mounted) setState(() => _secondaryLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // ── Barre de sous-onglets (miroir SUB_TABS web) ──
        _SubTabBar(
          active: _subTab,
          onSelect: (String id) => setState(() => _subTab = id),
        ),
        const SizedBox(height: 12),
        Expanded(child: _buildSubTab()),
      ],
    );
  }

  Widget _buildSubTab() {
    switch (_subTab) {
      case 'list':
        return _buildListTab();
      case 'contracts':
        return _buildContractsTab();
      case 'history':
        return _buildHistoryTab();
      case 'org':
        return _buildOrgTab();
      default:
        return _buildStaffTab();
    }
  }

  // ════════════════════════════════════════════════════════════════════════
  // Sous-onglet « Personnel » — annuaire (contenu existant conservé).
  // ════════════════════════════════════════════════════════════════════════
  Widget _buildStaffTab() {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 7; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 62, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    final List<HrStaff> filtered = _filtered;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          HrSectionHeader(
            title: 'Annuaire du personnel',
            trailing: Text(
              '${filtered.length}/${_staff.length}',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),

          // ── Actions CRUD + wizard + export ──
          FadeSlideIn(
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                GradientButton(
                  label: 'Assistant d\u2019embauche (7 étapes)',
                  icon: Icons.work_history_outlined,
                  height: 44,
                  onPressed: _openOnboardingWizard,
                ),
                const SizedBox(width: 0),
                GradientButton(
                  label: 'Nouveau collaborateur',
                  icon: Icons.person_add_alt_1,
                  height: 44,
                  onPressed: _openCreateSheet,
                ),
                _OutlinedAction(
                  label: 'Exporter la liste (PDF)',
                  icon: Icons.picture_as_pdf_outlined,
                  onTap: _exportStaffListPdf,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // ── Recherche ──
          TextField(
            onChanged: (String v) => setState(() => _query = v),
            decoration: InputDecoration(
              hintText: 'Rechercher un collaborateur, un poste, un matricule…',
              prefixIcon: const Icon(Icons.search, size: 18),
              isDense: true,
              filled: true,
              fillColor: Colors.white,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: HelmPalette.borderLight),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: HelmPalette.borderLight),
              ),
            ),
            style: const TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 10),

          // ── Filtre statut ──
          HrFilterRow(
            label: 'STATUT',
            selectedId: _statusFilter,
            onSelect: (String id) =>
                setState(() => _statusFilter = id.isEmpty ? null : id),
            options: const <(String, String)>[
              ('', 'Tous'),
              ('ACTIVE', 'Actifs'),
              ('PENDING_SIGNATURE', 'À signer'),
              ('SUSPENDED', 'Suspendus'),
              ('TERMINATED', 'Sortis'),
            ],
          ),
          const SizedBox(height: 6),

          if (filtered.isEmpty)
            const HrEmptyState(
              message:
                  'Aucun collaborateur trouvé — appuyez sur « Nouveau collaborateur » '
                  'ou lancez l\u2019assistant d\u2019embauche pour créer le premier dossier.',
              icon: Icons.people_outline,
            )
          else if (_levelsEnabled)
            ..._levelSplitSections<HrStaff>(
              filtered,
              (HrStaff s) => hrStaffCategoryOf(s),
              (HrStaff s, int i) => FadeSlideIn(
                delay: Duration(milliseconds: (i * 40) % 400),
                child: _StaffTile(
                  s,
                  onOpen: () => _openDetail(s),
                ),
              ),
            )
          else
            for (int i = 0; i < filtered.length; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 40) % 400),
                child: _StaffTile(
                  filtered[i],
                  onOpen: () => _openDetail(filtered[i]),
                ),
              ),
        ],
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════════════
  // Sous-onglet « Liste du personnel » — export PDF (StaffListPDF web).
  // ════════════════════════════════════════════════════════════════════════
  Widget _buildListTab() {
    if (_loading) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: CircularProgressIndicator(strokeWidth: 2.4),
        ),
      );
    }
    final List<HrStaff> filtered = _filtered;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          HrSectionHeader(
            title: 'Liste du personnel',
            trailing: Text(
              '${filtered.length} collaborateur(s)',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),
          FadeSlideIn(
            child: GradientButton(
              label: 'Exporter la liste (PDF)',
              icon: Icons.picture_as_pdf_outlined,
              height: 44,
              onPressed: _exportStaffListPdf,
            ),
          ),
          const SizedBox(height: 14),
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
                HrInfoRow(label: 'Effectif', value: '${_staff.length} dossiers'),
                HrInfoRow(
                    label: 'Actifs',
                    value:
                        '${_staff.where((HrStaff s) => s.status == 'ACTIVE').length}'),
                HrInfoRow(
                    label: 'Enseignants',
                    value:
                        '${_staff.where((HrStaff s) => s.roleType == 'TEACHER').length}'),
                HrInfoRow(
                    label: 'Administratif',
                    value:
                        '${_staff.where((HrStaff s) => s.roleType == 'ADMIN').length}'),
                HrInfoRow(
                    label: 'Sortis',
                    value:
                        '${_staff.where((HrStaff s) => s.status == 'TERMINATED').length}'),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (_levelsEnabled)
            ..._levelSplitSections<HrStaff>(
              filtered,
              (HrStaff s) => hrStaffCategoryOf(s),
              (HrStaff s, int i) => FadeSlideIn(
                delay: Duration(milliseconds: (i * 30) % 360),
                child: _StaffTile(
                  s,
                  onOpen: () => _openDetail(s),
                ),
              ),
            )
          else
            for (int i = 0; i < filtered.length; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 30) % 360),
                child: _StaffTile(
                  filtered[i],
                  onOpen: () => _openDetail(filtered[i]),
                ),
              ),
        ],
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════════════
  // Sous-onglet « Contrats » — alertes conformité + actions avancées
  // (Renouveler le CDD, Clôturer le CDD + indemnité 6 %, requalifier,
  // chaîne CDD, PDF — miroir ContractsWorkspace.tsx).
  // ════════════════════════════════════════════════════════════════════════
  Widget _buildContractsTab() {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 5; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 62, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    final List<HrContract> contracts = _filteredContracts;
    return RefreshIndicator(
      onRefresh: () async => _loadSecondary(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Bandeau d'alertes de conformité (§8 — jamais masqué) ──
          if (_alerts.isNotEmpty)
            FadeSlideIn(
              child: Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFFEF3C7)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        const Icon(Icons.warning_amber_rounded,
                            size: 15, color: Color(0xFFB45309)),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Conformité contrats — ${_alerts.length} alerte${_alerts.length > 1 ? 's' : ''}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF92400E),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    for (final HrContractAlert a in _alerts.take(8))
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          '• ${a.title} — ${a.message}',
                          style: const TextStyle(
                              fontSize: 10.5, color: Color(0xFF92400E)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          HrSectionHeader(
            title: 'Contrats',
            trailing: Text(
              '${contracts.length}/${_contracts.length}',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),
          HrFilterRow(
            label: 'STATUT DU CONTRAT',
            selectedId: _contractFilter,
            onSelect: (String id) => setState(() => _contractFilter = id),
            options: const <(String, String)>[
              ('ALL', 'Tous'),
              ('ACTIVE', 'Actifs'),
              ('PENDING', 'À signer'),
              ('DRAFT', 'Brouillons'),
              ('EXPIRED', 'Expirés'),
              ('TERMINATED', 'Résiliés'),
            ],
          ),
          const SizedBox(height: 6),
          if (contracts.isEmpty)
            const HrEmptyState(
              message:
                  'Aucun contrat pour ce filtre — créez un contrat depuis la fiche '
                  'd\u2019un collaborateur (Personnel) ou relancez l\u2019assistant d\u2019embauche.',
              icon: Icons.work_outline,
            )
          else if (_levelsEnabled)
            ..._levelSplitSections<HrContract>(
              contracts,
              (HrContract c) => _catFor(c.staffId),
              (HrContract c, int i) => FadeSlideIn(
                delay: Duration(milliseconds: (i * 30) % 360),
                child: _ContractTile(
                  c: c,
                  onRenew: () => _renewCdd(c),
                  onClose: () => _closeCdd(c),
                  onRequalify: () => _requalify(c),
                  onChain: () => _showCddChain(c),
                  onPdf: () => _generateContractPdf(c),
                ),
              ),
            )
          else
            for (int i = 0; i < contracts.length; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 30) % 360),
                child: _ContractTile(
                  c: contracts[i],
                  onRenew: () => _renewCdd(contracts[i]),
                  onClose: () => _closeCdd(contracts[i]),
                  onRequalify: () => _requalify(contracts[i]),
                  onChain: () => _showCddChain(contracts[i]),
                  onPdf: () => _generateContractPdf(contracts[i]),
                ),
              ),
        ],
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════════════
  // Sous-onglet « Historique » — fusion contrats + évaluations + formations
  // (miroir historyEntries de CollaboratorsWorkspace.tsx).
  // ════════════════════════════════════════════════════════════════════════
  List<HrHistoryEntry> _buildHistoryEntries() {
    final List<HrHistoryEntry> entries = <HrHistoryEntry>[];
    for (final HrContract c in _contracts) {
      if (c.staffName == null || c.staffName!.isEmpty) continue;
      final String status = c.status.toUpperCase();
      entries.add(HrHistoryEntry(
        type: 'contract',
        staffName: c.staffName!,
        action:
            'Contrat ${kContractStatusBadges[status]?.label ?? status} — ${c.contractType ?? '—'}',
        dateISO: c.startDate,
        details: c.baseSalary == null
            ? null
            : 'Salaire : ${hrMoney(c.baseSalary)}',
      ));
    }
    for (final HrEvaluationItem e in _evaluations) {
      // ⭐ score (num?) : capture locale pour la promotion null-safe — un
      // champ d'un autre objet n'est jamais promu.
      final num? score = e.score;
      entries.add(HrHistoryEntry(
        type: 'evaluation',
        staffName: e.staffName ?? 'Collaborateur',
        action:
            'Évaluation${score != null ? ' — score ${score.toStringAsFixed(0)}/100' : ''}',
        dateISO: e.createdAt,
        details: e.comments,
      ));
    }
    for (final HrTrainingItem t in _trainings) {
      entries.add(HrHistoryEntry(
        type: 'training',
        staffName: t.staffName ?? 'Collaborateur',
        action: 'Formation — ${t.title ?? 'session'}',
        dateISO: t.dateCompleted,
        details: t.provider,
      ));
    }
    DateTime _ts(HrHistoryEntry e) {
      final DateTime? d = DateTime.tryParse(e.dateISO ?? '');
      return d ?? DateTime.fromMillisecondsSinceEpoch(0);
    }
    entries.sort((HrHistoryEntry a, HrHistoryEntry b) => _ts(b).compareTo(_ts(a)));
    return entries;
  }

  Widget _buildHistoryTab() {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 5; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 62, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    final List<HrHistoryEntry> entries = _buildHistoryEntries();
    return RefreshIndicator(
      onRefresh: () async => _loadSecondary(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          HrSectionHeader(
            title: 'Historique du personnel',
            trailing: Text(
              '${entries.length} événement(s)',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),
          if (entries.isEmpty)
            const HrEmptyState(
              message:
                  'Aucun événement enregistré — contrats signés, évaluations et '
                  'formations apparaissent ici dès leur création.',
              icon: Icons.history,
            )
          else
            for (int i = 0; i < entries.length && i < 80; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 30) % 360),
                child: _HistoryTile(entries[i]),
              ),
        ],
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════════════
  // Sous-onglet « Organigramme » — direction → catégories → départements
  // (miroir org_chart de CollaboratorsWorkspace.tsx) + sync départements.
  // ════════════════════════════════════════════════════════════════════════
  HrStaff? get _directorStaff {
    for (final HrStaff s in _staff) {
      if (s.roleType.toUpperCase() == 'DIRECTOR') return s;
    }
    for (final HrStaff s in _staff) {
      if ((s.position ?? '').toLowerCase().contains('direct')) return s;
    }
    return null;
  }

  static String _categoryOf(HrStaff s) {
    switch (s.roleType.toUpperCase()) {
      case 'TEACHER':
        return 'PEDAGOGICAL';
      case 'ADMIN':
        return 'ADMIN';
      case 'SUPPORT':
        return 'SUPPORT';
      default:
        return 'OTHER';
    }
  }

  static String _categoryLabel(String cat) {
    switch (cat) {
      case 'PEDAGOGICAL':
        return 'Corps pédagogique';
      case 'ADMIN':
        return 'Administration';
      case 'SUPPORT':
        return 'Personnel d\u2019appui';
      default:
        return 'Autres';
    }
  }

  static IconData _categoryIcon(String cat) {
    switch (cat) {
      case 'PEDAGOGICAL':
        return Icons.school_outlined;
      case 'ADMIN':
        return Icons.manage_accounts_outlined;
      case 'SUPPORT':
        return Icons.cleaning_services_outlined;
      default:
        return Icons.category_outlined;
    }
  }

  Widget _buildOrgTab() {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 5; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 62, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    final HrStaff? director = _directorStaff;
    final List<String> cats = <String>[];
    final Map<String, List<HrStaff>> byCat = <String, List<HrStaff>>{};
    for (final HrStaff s in _staff) {
      if (identical(s, director)) continue;
      final String cat = _categoryOf(s);
      if (!byCat.containsKey(cat)) {
        byCat[cat] = <HrStaff>[];
        cats.add(cat);
      }
      byCat[cat]!.add(s);
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          HrSectionHeader(title: 'Organigramme'),
          FadeSlideIn(
            child: Row(
              children: <Widget>[
                Expanded(
                  child: _OutlinedAction(
                    label: 'Synchroniser les départements',
                    icon: Icons.sync_outlined,
                    onTap: _secondaryLoading ? () {} : _syncDepartments,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (_staff.isEmpty)
            const HrEmptyState(
              message:
                  'Aucun collaborateur pour construire l\u2019organigramme.',
              icon: Icons.account_tree_outlined,
            )
          else ...<Widget>[
            // ── Direction (couronne) ──
            if (director != null)
              FadeSlideIn(
                child: Column(
                  children: <Widget>[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFBEB),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFFFCD34D), width: 1.6),
                      ),
                      child: Row(
                        children: <Widget>[
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: HelmPalette.navySite.withValues(alpha: 0.08),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.workspace_premium_outlined,
                                size: 18, color: Color(0xFFB45309)),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  director.fullName,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: HelmPalette.graphite900,
                                  ),
                                ),
                                Text(
                                  director.position ?? 'Direction',
                                  style: const TextStyle(
                                      fontSize: 10, color: Color(0xFF92400E)),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.emoji_events_outlined,
                              size: 16, color: Color(0xFFD97706)),
                        ],
                      ),
                    ),
                    Container(width: 1.4, height: 18, color: HelmPalette.borderInput),
                  ],
                ),
              ),
            // ── Catégories → départements → membres ──
            for (int ci = 0; ci < cats.length; ci++) ...<Widget>[
              FadeSlideIn(
                delay: Duration(milliseconds: (ci * 40) % 240),
                child: Row(
                  children: <Widget>[
                    Expanded(child: Container(height: 1, color: HelmPalette.borderLight)),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: HelmPalette.navySite.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(_categoryIcon(cats[ci]),
                              size: 13, color: HelmPalette.navySite),
                          const SizedBox(width: 5),
                          Text(
                            '${_categoryLabel(cats[ci])} (${byCat[cats[ci]]!.length})',
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.navySite,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(child: Container(height: 1, color: HelmPalette.borderLight)),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              _DepartmentsColumn(members: byCat[cats[ci]]!, onOpen: _openDetail),
              const SizedBox(height: 12),
            ],
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Barre de sous-onglets (Personnel | Liste | Contrats | Historique |
// Organigramme) — style des chips du module.
// ─────────────────────────────────────────────────────────────────────────────
class _SubTabBar extends StatelessWidget {
  const _SubTabBar({required this.active, required this.onSelect});

  final String active;
  final ValueChanged<String> onSelect;

  static const List<({String id, String label, IconData icon})> kSubTabs =
      <({String id, String label, IconData icon})>[
    (id: 'staff', label: 'Personnel', icon: Icons.people_outline),
    (id: 'list', label: 'Liste du personnel', icon: Icons.article_outlined),
    (id: 'contracts', label: 'Contrats', icon: Icons.work_outline),
    (id: 'history', label: 'Historique', icon: Icons.history),
    (id: 'org', label: 'Organigramme', icon: Icons.account_tree_outlined),
  ];

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: kSubTabs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (BuildContext context, int i) {
          final ({String id, String label, IconData icon}) tab = kSubTabs[i];
          final bool isActive = tab.id == active;
          return Material(
            color: isActive ? HelmPalette.navySite : Colors.white,
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              onTap: () => onSelect(tab.id),
              borderRadius: BorderRadius.circular(18),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: isActive
                        ? HelmPalette.navySite
                        : HelmPalette.navySite.withValues(alpha: 0.25),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(tab.icon,
                        size: 13,
                        color: isActive ? Colors.white : HelmPalette.graphite700),
                    const SizedBox(width: 5),
                    Text(
                      tab.label,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                        color: isActive ? Colors.white : HelmPalette.graphite700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bouton contour (export / actions secondaires).
// ─────────────────────────────────────────────────────────────────────────────
class _OutlinedAction extends StatelessWidget {
  const _OutlinedAction({required this.label, required this.icon, required this.onTap});

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.35)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 16, color: HelmPalette.navySite),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navySite,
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
// Tuile collaborateur (tap → fiche détail).
// ─────────────────────────────────────────────────────────────────────────────
class _StaffTile extends StatelessWidget {
  const _StaffTile(this.staff, {required this.onOpen});

  final HrStaff staff;
  final VoidCallback onOpen;

  IconData get _roleIcon {
    switch (staff.roleType.toUpperCase()) {
      case 'TEACHER':
        return Icons.school_outlined;
      case 'ADMIN':
      case 'ADMINISTRATIF':
        return Icons.badge_outlined;
      case 'SUPPORT':
        return Icons.cleaning_services_outlined;
      default:
        return Icons.person_outline;
    }
  }

  @override
  Widget build(BuildContext context) {
    final Map<String, ({String label, Color bg, Color fg})> badges =
        kStaffStatusBadges;
    final ({String label, Color bg, Color fg}) b =
        badges[staff.status] ??
            (label: staff.status, bg: kPayrollStatusBadges['DRAFT']!.bg, fg: kPayrollStatusBadges['DRAFT']!.fg);
    return GestureDetector(
      onTap: onOpen,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: HelmPalette.borderLight),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: HelmPalette.navySite.withValues(alpha: 0.07),
                shape: BoxShape.circle,
              ),
              child: Icon(_roleIcon, size: 16, color: HelmPalette.navySite),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    staff.fullName.isEmpty ? 'Collaborateur' : staff.fullName,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.graphite900,
                    ),
                  ),
                  Text(
                    [
                      staff.position,
                      staff.department,
                      staff.employeeNumber,
                    ].where((String? v) => v != null && v.isNotEmpty).join(' · '),
                    style: const TextStyle(
                        fontSize: 9.5, color: HelmPalette.graphite500),
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (staff.statutContractuel != null &&
                      staff.statutContractuel!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        'Statut : ${kStatutContractuelLabels[staff.statutContractuel] ?? staff.statutContractuel}',
                        style: TextStyle(
                          fontSize: 9,
                          color: HelmPalette.graphite500.withValues(alpha: 0.9),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            HrStatusBadge(label: b.label, bg: b.bg, fg: b.fg),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile contrat (sous-onglet Contrats) — actions avancées selon le type/statut.
// ─────────────────────────────────────────────────────────────────────────────
class _ContractTile extends StatelessWidget {
  const _ContractTile({
    required this.c,
    required this.onRenew,
    required this.onClose,
    required this.onRequalify,
    required this.onChain,
    required this.onPdf,
  });

  final HrContract c;
  final VoidCallback onRenew;
  final VoidCallback onClose;
  final VoidCallback onRequalify;
  final VoidCallback onChain;
  final VoidCallback onPdf;

  bool get _isCdd => (c.contractType ?? '').toUpperCase() == 'CDD';
  bool get _canAct => c.status.toUpperCase() == 'ACTIVE';

  @override
  Widget build(BuildContext context) {
    final String status = c.status.toUpperCase();
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: HelmPalette.navySite.withValues(alpha: 0.07),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(Icons.work_outline,
                    size: 15, color: HelmPalette.navySite),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      c.staffName ?? 'Personnel',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite900,
                      ),
                    ),
                    Text(
                      '${kContractTypeLabels[c.contractType] ?? (c.contractType ?? '—')}'
                      ' · du ${hrDate(c.startDate)}'
                      '${c.endDate == null ? '' : ' au ${hrDate(c.endDate)}'}'
                      '${c.baseSalary == null ? '' : ' · ${hrMoney(c.baseSalary)}'}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 9.5, color: HelmPalette.graphite500),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              hrBadge(kContractStatusBadges, status),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              if (_isCdd && _canAct)
                HrActionChip(
                    label: 'Renouveler le CDD',
                    icon: Icons.autorenew_outlined,
                    onTap: onRenew),
              if (_isCdd && _canAct)
                HrActionChip(
                    label: 'Clôturer le CDD',
                    icon: Icons.task_alt_outlined,
                    onTap: onClose),
              if (c.staffId != null && c.staffId!.isNotEmpty)
                HrActionChip(
                    label: 'Chaîne CDD',
                    icon: Icons.link_outlined,
                    onTap: onChain),
              HrActionChip(
                  label: 'Générer le PDF',
                  icon: Icons.picture_as_pdf_outlined,
                  onTap: onPdf),
              if ((status == 'ACTIVE' || status == 'PENDING') && _canAct)
                HrActionChip(
                    label: 'Requalifier',
                    icon: Icons.change_circle_outlined,
                    onTap: onRequalify),
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile d'historique (contrat / évaluation / formation).
// ─────────────────────────────────────────────────────────────────────────────
class _HistoryTile extends StatelessWidget {
  const _HistoryTile(this.entry);

  final HrHistoryEntry entry;

  @override
  Widget build(BuildContext context) {
    final ({IconData icon, Color bg, Color fg, String typeLabel}) meta;
    switch (entry.type) {
      case 'evaluation':
        meta = (
          icon: Icons.fact_check_outlined,
          bg: const Color(0xFFFEF3C7),
          fg: const Color(0xFF92400E),
          typeLabel: 'ÉVALUATION',
        );
        break;
      case 'training':
        meta = (
          icon: Icons.model_training_outlined,
          bg: const Color(0xFFDCFCE7),
          fg: const Color(0xFF166534),
          typeLabel: 'FORMATION',
        );
        break;
      default:
        meta = (
          icon: Icons.work_outline,
          bg: HelmPalette.navySite.withValues(alpha: 0.08),
          fg: HelmPalette.navySite,
          typeLabel: 'CONTRAT',
        );
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(color: meta.bg, shape: BoxShape.circle),
            child: Icon(meta.icon, size: 15, color: meta.fg),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  entry.staffName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  entry.action,
                  style: TextStyle(
                      fontSize: 10, color: meta.fg, fontWeight: FontWeight.w700),
                ),
                Text(
                  [hrDate(entry.dateISO), entry.details]
                      .where((String? v) => v != null && v.isNotEmpty && v != '—')
                      .join(' · '),
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          HrStatusBadge(
              label: meta.typeLabel, bg: meta.bg.withValues(alpha: 0.6), fg: meta.fg),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Colonne des départements d'une catégorie (organigramme).
// ─────────────────────────────────────────────────────────────────────────────
class _DepartmentsColumn extends StatelessWidget {
  const _DepartmentsColumn({required this.members, required this.onOpen});

  final List<HrStaff> members;
  final void Function(HrStaff) onOpen;

  @override
  Widget build(BuildContext context) {
    final Map<String, List<HrStaff>> byDept = <String, List<HrStaff>>{};
    for (final HrStaff m in members) {
      final String dept = (m.department ?? '').trim().isNotEmpty
          ? m.department!
          : ((m.position ?? '').trim().isNotEmpty ? m.position! : 'Non classé');
      byDept.putIfAbsent(dept, () => <HrStaff>[]).add(m);
    }
    final List<String> depts = byDept.keys.toList()..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (final String dept in depts) ...<Widget>[
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: <Widget>[
                Container(width: 10, height: 1.2, color: HelmPalette.borderInput),
                const SizedBox(width: 6),
                const Icon(Icons.business_center_outlined,
                    size: 12, color: HelmPalette.graphite500),
                const SizedBox(width: 4),
                Text(
                  '$dept (${byDept[dept]!.length})',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite700,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 16),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final HrStaff m in byDept[dept]!)
                  Material(
                    color: HelmPalette.navySite.withValues(alpha: 0.04),
                    borderRadius: BorderRadius.circular(10),
                    child: InkWell(
                      onTap: () => onOpen(m),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        width: 120,
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: HelmPalette.borderLight),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              m.fullName.isEmpty ? 'Collaborateur' : m.fullName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.graphite900,
                              ),
                            ),
                            Text(
                              m.position ?? 'Général',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 8.5, color: HelmPalette.graphite500),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « renouveler le CDD » (POST contracts/:id/renew).
// ─────────────────────────────────────────────────────────────────────────────
class _RenewCddSheet extends StatefulWidget {
  const _RenewCddSheet({required this.contract, required this.onSubmit});

  final HrContract contract;
  final Future<void> Function(String start, String end, String motif) onSubmit;

  @override
  State<_RenewCddSheet> createState() => _RenewCddSheetState();
}

class _RenewCddSheetState extends State<_RenewCddSheet> {
  late final TextEditingController _start = TextEditingController(
      text: DateTime.now().toIso8601String().substring(0, 10));
  late final TextEditingController _end = TextEditingController();
  final TextEditingController _motif = TextEditingController();
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    if (_start.text.trim().isEmpty || _end.text.trim().isEmpty) {
      setState(() => _error =
          'Les dates de début et de fin du renouvellement sont obligatoires.');
      return;
    }
    if (_motif.text.trim().isEmpty) {
      setState(() => _error = 'Indiquez le motif du CDD renouvelé.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(_start.text.trim(), _end.text.trim(), _motif.text.trim());
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Renouvellement impossible. Réessayez.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Renouveler le CDD',
      subtitle:
          '${widget.contract.staffName ?? 'Personnel'} — un nouveau contrat est créé, la chaîne est conservée',
      submitLabel: 'Renouveler le CDD',
      submitIcon: Icons.autorenew_outlined,
      loading: _loading,
      onSubmit: _submit,
      children: <Widget>[
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(_error!,
                style: const TextStyle(
                    fontSize: 11.5,
                    color: HelmPalette.crimson600,
                    fontWeight: FontWeight.w700)),
          ),
        HrDateField(label: 'Date de début', controller: _start),
        HrDateField(label: 'Nouvelle date de fin', controller: _end),
        HrField(
          label: 'Motif du CDD',
          controller: _motif,
          hint: 'Surcroît d\u2019activité, Remplacement, Fin de besoin…',
        ),
        Text(
          'Au-delà du seuil de durée cumulée paramétré, la relation devient un CDI '
          'de plein droit — une alerte de conformité est levée le cas échéant.',
          style: TextStyle(
            fontSize: 10.5,
            color: HelmPalette.graphite500,
            height: 1.5,
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « clôturer le CDD » (POST contracts/:id/close-cdd) — estimation
// de l'indemnité de fin de contrat (taux paramétrable, défaut 6 %) avec
// ajustement manuel — miroir modal web (ContractsWorkspace L767-829).
// ─────────────────────────────────────────────────────────────────────────────
class _CloseCddSheet extends StatefulWidget {
  const _CloseCddSheet({
    required this.contract,
    required this.tauxPct,
    required this.onSubmit,
  });

  final HrContract contract;
  final num tauxPct;
  final Future<void> Function(num? brut, num? ajuste, String note) onSubmit;

  @override
  State<_CloseCddSheet> createState() => _CloseCddSheetState();
}

class _CloseCddSheetState extends State<_CloseCddSheet> {
  final TextEditingController _brut = TextEditingController();
  final TextEditingController _ajuste = TextEditingController();
  final TextEditingController _note = TextEditingController();

  num get _months {
    final DateTime? start = DateTime.tryParse(widget.contract.startDate ?? '');
    final DateTime? end = DateTime.tryParse(widget.contract.endDate ?? '');
    if (start == null || end == null) return 1;
    final int days = end.difference(start).inDays;
    return (days / 30.44).round().clamp(1, 600);
  }

  num get _estimation {
    final num base = widget.contract.baseSalary ?? 0;
    return (base * _months * widget.tauxPct / 100).round();
  }

  Future<void> _submit() async {
    final num? brut =
        _brut.text.trim().isEmpty ? null : num.tryParse(_brut.text.replaceAll(RegExp(r'[\s,]'), ''));
    final num? ajuste =
        _ajuste.text.trim().isEmpty ? null : num.tryParse(_ajuste.text.replaceAll(RegExp(r'[\s,]'), ''));
    setState(() {});
    try {
      await widget.onSubmit(brut, ajuste, _note.text.trim());
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) {
        hrToast(context, 'Clôture impossible. Réessayez.', error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Clôturer le CDD',
      subtitle:
          '${widget.contract.staffName ?? 'Personnel'} — l\u2019indemnité de fin de contrat est enregistrée',
      submitLabel: 'Clôturer le CDD',
      submitIcon: Icons.task_alt_outlined,
      loading: false,
      onSubmit: _submit,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: HelmPalette.navySite.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(12),
            border:
                Border.all(color: HelmPalette.navySite.withValues(alpha: 0.12)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Estimation indicative',
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  color: HelmPalette.graphite500,
                  letterSpacing: 1.1,
                ),
              ),
              const SizedBox(height: 6),
              HrInfoRow(label: 'Durée', value: '${_months} mois'),
              HrInfoRow(label: 'Taux', value: '${widget.tauxPct} %'),
              HrInfoRow(label: 'Indemnité estimée', value: hrMoney(_estimation)),
            ],
          ),
        ),
        HrField(
          label: 'Rémunération brute versée (override)',
          controller: _brut,
          keyboardType: TextInputType.number,
          hint: 'Somme des bruts — vide = estimation serveur',
        ),
        HrField(
          label: 'Montant ajusté (FCFA)',
          controller: _ajuste,
          keyboardType: TextInputType.number,
          hint: 'Vide = montant calculé',
        ),
        HrField(
          label: 'Note',
          controller: _note,
          maxLines: 2,
          hint: 'Observation tracée (facultatif)',
        ),
        Text(
          'La clôture referme la chaîne CDD (plus de renouvellement possible) et '
          'prépare le débauchage du collaborateur.',
          style: TextStyle(
            fontSize: 10.5,
            color: HelmPalette.graphite500,
            height: 1.5,
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « requalification » (POST contracts/:id/requalify) — vacataire →
// salarié déclaré / non déclaré / prestataire (§10 CDC).
// ─────────────────────────────────────────────────────────────────────────────
class _RequalifySheet extends StatefulWidget {
  const _RequalifySheet({required this.contract, required this.onSubmit});

  final HrContract contract;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_RequalifySheet> createState() => _RequalifySheetState();
}

class _RequalifySheetState extends State<_RequalifySheet> {
  String _newType = 'CDD';
  String _statut = 'SALARIE_DECLARE';
  late final TextEditingController _endDate = TextEditingController(
      text: widget.contract.endDate?.substring(0, 10) ?? '');
  late final TextEditingController _motif = TextEditingController();
  late final TextEditingController _salary = TextEditingController(
      text: widget.contract.baseSalary == null
          ? ''
          : '${widget.contract.baseSalary!.round()}');
  final TextEditingController _justification = TextEditingController();
  bool _loading = false;
  String? _error;

  bool get _isPrestation => _newType == 'PRESTATION';
  bool get _isCdd => _newType == 'CDD';

  Future<void> _submit() async {
    if (_justification.text.trim().length < 10) {
      setState(() => _error =
          'La justification de la requalification est obligatoire (min. 10 caractères).');
      return;
    }
    if (_isCdd && _endDate.text.trim().isEmpty) {
      setState(() => _error = 'Indiquez la date de fin du nouveau CDD.');
      return;
    }
    if (_isCdd && _motif.text.trim().isEmpty) {
      setState(() => _error = 'Indiquez le motif du nouveau CDD.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(<String, dynamic>{
        'newContractType': _newType,
        'statutContractuel': _isPrestation ? 'PRESTATAIRE_SERVICE' : _statut,
        'justification': _justification.text.trim(),
        if (_isCdd) 'endDate': _endDate.text.trim(),
        if (_isCdd) 'cddMotif': _motif.text.trim(),
        if (_salary.text.trim().isNotEmpty)
          'baseSalary': num.tryParse(_salary.text.replaceAll(RegExp(r'[\s,]'), '')),
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Requalification impossible. Réessayez.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Requalifier le dossier',
      subtitle:
          '${widget.contract.staffName ?? 'Personnel'} — ${kContractTypeLabels[widget.contract.contractType] ?? widget.contract.contractType ?? 'hérité'} → nouveau cadre légal',
      submitLabel: 'Requalifier',
      submitIcon: Icons.change_circle_outlined,
      loading: _loading,
      onSubmit: _submit,
      children: <Widget>[
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(_error!,
                style: const TextStyle(
                    fontSize: 11.5,
                    color: HelmPalette.crimson600,
                    fontWeight: FontWeight.w700)),
          ),
        HrSelectField(
          label: 'Nouveau type de contrat',
          value: _newType,
          options: const <(String, String)>[
            ('CDD', 'CDD'),
            ('CDI', 'CDI'),
            ('PRESTATION', 'Prestation de service'),
          ],
          onChanged: (String? v) => setState(() => _newType = v ?? 'CDD'),
        ),
        if (!_isPrestation)
          HrSelectField(
            label: 'Statut contractuel',
            value: _statut,
            options: const <(String, String)>[
              ('SALARIE_DECLARE', 'Salarié déclaré'),
              ('SALARIE_NON_DECLARE', 'Salarié non déclaré'),
            ],
            onChanged: (String? v) => setState(() => _statut = v ?? 'SALARIE_DECLARE'),
          ),
        if (_isCdd) ...<Widget>[
          HrDateField(label: 'Date de fin du CDD', controller: _endDate),
          HrField(
            label: 'Motif du CDD',
            controller: _motif,
            hint: 'Surcroît d\u2019activité, Remplacement…',
          ),
        ],
        HrField(
          label: 'Salaire de base (FCFA)',
          controller: _salary,
          keyboardType: TextInputType.number,
        ),
        HrField(
          label: 'Justification',
          controller: _justification,
          maxLines: 3,
          hint: 'Justification de la décision (tracée et consultable)',
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « chaîne CDD » (GET contracts/staff/:id/cdd-chain).
// ─────────────────────────────────────────────────────────────────────────────
class _CddChainSheet extends StatelessWidget {
  const _CddChainSheet({required this.info, required this.staffName});

  final HrCddChainInfo? info;
  final String staffName;

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Chaîne CDD — $staffName',
      subtitle: 'Renouvellements et durée cumulée (seuil CDI de plein droit)',
      submitLabel: 'Fermer',
      submitIcon: Icons.check,
      loading: false,
      onSubmit: () => Navigator.of(context).pop(),
      children: <Widget>[
        if (info == null)
          const HrEmptyState(
            message:
                'Chaîne CDD indisponible — aucun CDD enregistré pour ce personnel.',
            icon: Icons.link_off_outlined,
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
                HrInfoRow(label: 'Chaînes', value: '${info!.chainCount}'),
                HrInfoRow(
                    label: 'Renouvellements',
                    value: '${info!.renouvellements}'),
                HrInfoRow(
                    label: 'Durée cumulée', value: '${info!.dureeCumuleeMois} mois'),
                HrInfoRow(label: 'Seuil paramétré', value: '${info!.seuilMois} mois'),
                HrInfoRow(
                    label: 'Conformité',
                    value: info!.depasseSeuil
                        ? 'Seuil dépassé — CDI de plein droit'
                        : 'Conforme'),
              ],
            ),
          ),
        if (info != null && info!.depasseSeuil)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              'La durée cumulée des CDD dépasse le seuil paramétré — la relation '
              'devient un CDI de plein droit : requalifiez le dossier.',
              style: const TextStyle(
                  fontSize: 11,
                  color: HelmPalette.crimson600,
                  fontWeight: FontWeight.w700),
            ),
          ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// WIZARD D'ONBOARDING — 7 étapes (miroir OnboardingWizard.tsx) :
// 1 Identité · 2 Emploi · 3 Documents · 4 Contrat · 5 Aperçu · 6 Signatures ·
// 7 Résumé. Brouillon ONBOARDING_DRAFT, abandon = purge serveur.
// ─────────────────────────────────────────────────────────────────────────────
class _OnboardingWizardSheet extends StatefulWidget {
  const _OnboardingWizardSheet({
    required this.repo,
    required this.api,
    required this.tenantId,
    required this.yearId,
    required this.onDone,
  });

  final HrRepository repo;
  final HrCollaboratorsApi api;
  final String tenantId;
  final String? yearId;
  final VoidCallback onDone;

  @override
  State<_OnboardingWizardSheet> createState() => _OnboardingWizardSheetState();
}

class _OnboardingWizardSheetState extends State<_OnboardingWizardSheet> {
  int _step = 1;
  bool _busy = false;
  String? _error;
  String? _staffId;
  String? _contractId;
  String? _signed; // info de signature

  // Étape 1 — Identité
  final TextEditingController _firstName = TextEditingController();
  final TextEditingController _lastName = TextEditingController();
  final TextEditingController _email = TextEditingController();
  final TextEditingController _phone = TextEditingController();
  final TextEditingController _birthDate = TextEditingController();
  final TextEditingController _nationality = TextEditingController();
  final TextEditingController _address = TextEditingController();
  String _gender = 'F';

  // Étape 2 — Emploi
  final TextEditingController _position = TextEditingController();
  final TextEditingController _department = TextEditingController();
  final TextEditingController _hireDate = TextEditingController(
      text: DateTime.now().toIso8601String().substring(0, 10));
  final TextEditingController _qualifications = TextEditingController();
  String _roleType = 'TEACHER';
  String? _statutContractuel = 'SALARIE_DECLARE';

  // Étape 3 — Documents
  final List<Map<String, String>> _uploadedDocs = <Map<String, String>>[];

  // Étape 4 — Contrat
  final TextEditingController _cStart = TextEditingController(
      text: DateTime.now().toIso8601String().substring(0, 10));
  final TextEditingController _cEnd = TextEditingController();
  final TextEditingController _cSalary = TextEditingController();
  final TextEditingController _cMotif = TextEditingController();
  String _contractType = 'CDI';
  String _paymentMode = 'BANK';

  // Étape 6 — Signatures
  String _signatureMode = 'manuel'; // manuel | differe
  bool _sendEmail = true;

  final ImagePicker _picker = ImagePicker();

  static const List<String> kStepLabels = <String>[
    'Identité', 'Emploi', 'Documents', 'Contrat', 'Aperçu', 'Signatures', 'Résumé',
  ];

  void _fail(Object e) {
    if (mounted) {
      setState(() {
        _busy = false;
        _error = e is ApiException ? e.message : 'L\u2019opération a échoué. Réessayez.';
      });
    }
  }

  // ── Étape 1 : création du brouillon (ONBOARDING_DRAFT) ou mise à jour ──
  Future<void> _saveStep1() async {
    if (_firstName.text.trim().isEmpty || _lastName.text.trim().isEmpty) {
      setState(() => _error = 'Le prénom et le nom sont obligatoires.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final Map<String, dynamic> identity = <String, dynamic>{
        'firstName': _firstName.text.trim(),
        'lastName': _lastName.text.trim(),
        'email': _email.text.trim().isEmpty ? null : _email.text.trim(),
        'phone': _phone.text.trim().isEmpty ? null : _phone.text.trim(),
        'gender': _gender,
        'birthDate': _birthDate.text.trim().isEmpty ? null : _birthDate.text.trim(),
        'nationality': _nationality.text.trim().isEmpty ? null : _nationality.text.trim(),
        'address': _address.text.trim().isEmpty ? null : _address.text.trim(),
      };
      if (_staffId != null) {
        await widget.api.updateStaff(_staffId!, identity);
      } else {
        final Map<String, dynamic>? res =
            await widget.api.createOnboardingDraft(widget.tenantId, identity);
        if (!mounted) return;
        setState(() => _staffId = res?['id'] as String?);
        if (_staffId == null || _staffId!.isEmpty) {
          setState(() => _error = 'Création du brouillon impossible. Réessayez.');
          return;
        }
      }
      setState(() {
        _busy = false;
        _step = 2;
      });
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    }
  }

  // ── Étape 2 : emploi + statut contractuel ──
  Future<void> _saveStep2() async {
    if (_position.text.trim().isEmpty) {
      setState(() => _error = 'Indiquez le poste occupé.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.updateStaff(_staffId!, <String, dynamic>{
        'position': _position.text.trim(),
        'department': _department.text.trim().isEmpty ? null : _department.text.trim(),
        'roleType': _roleType,
        'hireDate': _hireDate.text.trim().isEmpty ? null : _hireDate.text.trim(),
        'qualifications': _qualifications.text.trim().isEmpty
            ? null
            : _qualifications.text.trim(),
        'statutContractuel': _statutContractuel,
      });
      if (!mounted) return;
      setState(() {
        _busy = false;
        _step = 3;
      });
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    }
  }

  // ── Étape 3 : documents (data URL — même pattern que la photo) ──
  Future<void> _pickDocument(String documentType) async {
    try {
      final XFile? file = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        imageQuality: 85,
      );
      if (file == null || _staffId == null) return;
      setState(() => _busy = true);
      final List<int> bytes = await file.readAsBytes();
      final String dataUrl = 'data:image/jpeg;base64,${base64Encode(bytes)}';
      await widget.api.uploadDocument(
        widget.tenantId,
        _staffId!,
        documentType: documentType,
        fileName: file.name,
        fileDataUrl: dataUrl,
        mimeType: 'image/jpeg',
        fileSize: bytes.length,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _uploadedDocs.add(<String, String>{
          'type': documentType,
          'name': file.name,
        });
      });
      hrToast(context, 'Document « $documentType » téléversé.');
    } on ApiException catch (e) {
      _fail(e);
    } catch (_) {
      _fail('Impossible d\u2019accéder à la galerie. Réessayez.');
    }
  }

  // ── Étape 4 : création du contrat du brouillon ──
  Future<void> _saveStep4() async {
    final bool isPrestation = _statutContractuel == 'PRESTATAIRE_SERVICE';
    final num? salary =
        num.tryParse(_cSalary.text.replaceAll(RegExp(r'[\s,]'), ''));
    if (salary == null || salary <= 0) {
      setState(() => _error = 'Indiquez le salaire / montant de base.');
      return;
    }
    if (!isPrestation &&
        _contractType == 'CDD' &&
        _cEnd.text.trim().isEmpty) {
      setState(() => _error = 'Indiquez la date de fin du CDD.');
      return;
    }
    if (!isPrestation &&
        _contractType == 'CDD' &&
        _cMotif.text.trim().isEmpty) {
      setState(() => _error = 'Indiquez le motif du CDD.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Brouillon corrigé : le contrat DRAFT non signé est supprimé puis recréé.
      if (_contractId != null) {
        await widget.api.deleteContract(_contractId!);
        _contractId = null;
      }
      final Map<String, dynamic> body = <String, dynamic>{
        'staffId': _staffId,
        'contractType': isPrestation ? 'PRESTATION' : _contractType,
        'startDate': _cStart.text.trim(),
        if (isPrestation || _contractType == 'CDD')
          'endDate': _cEnd.text.trim().isEmpty ? null : _cEnd.text.trim(),
        'baseSalary': salary,
        'paymentMode': _paymentMode,
        'statutContractuel': _statutContractuel,
        'status': 'DRAFT',
        'academicYearId': widget.yearId,
        if (!isPrestation && _contractType == 'CDD') 'cddMotif': _cMotif.text.trim(),
      };
      final Map<String, dynamic>? res = await widget.api.createContract(body);
      if (!mounted) return;
      setState(() {
        _contractId = res?['id'] as String?;
        _busy = false;
        _step = 5;
      });
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    }
  }

  // ── Étape 6 : signature manuelle OU différée (email de signature) ──
  Future<void> _saveStep6() async {
    if (_contractId == null) {
      setState(() => _error = 'Aucun contrat à signer.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_signatureMode == 'manuel') {
        await widget.api.signManual(
          widget.tenantId,
          _contractId!,
          employeeName: '${_firstName.text.trim()} ${_lastName.text.trim()}'.trim(),
        );
        if (!mounted) return;
        setState(() {
          _signed = 'Signature manuelle enregistrée (mention MANUSCRITE_PAPIER)';
          _busy = false;
          _step = 7;
        });
        hrToast(context, 'Signature manuelle enregistrée.');
      } else {
        await widget.api.completeOnboarding(
          widget.tenantId,
          _staffId!,
          _contractId!,
          sendEmail: _sendEmail,
          asyncSign: true,
        );
        if (!mounted) return;
        setState(() {
          _signed = 'Email de signature envoyé — en attente de signature à distance';
          _busy = false;
          _step = 7;
        });
        hrToast(context, 'Email de signature envoyé.');
      }
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    }
  }

  // ── Étape 7 : finalisation (contrat déjà signé manuellement) ──
  Future<void> _complete() async {
    if (_signatureMode != 'manuel' || _contractId == null) {
      // Mode différé : l'email de signature a déjà été envoyé à l'étape 6 —
      // il ne reste qu'à fermer le wizard.
      if (mounted) {
        hrToast(context,
            'En attente de signature à distance — l\u2019embauche sera finalisée '
            'automatiquement après signature de l\u2019employé.');
        widget.onDone();
      }
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.completeOnboarding(
        widget.tenantId,
        _staffId!,
        _contractId!,
        sendEmail: _sendEmail,
      );
      if (!mounted) return;
      hrToast(context, 'Embauche finalisée — collaborateur actif.');
      widget.onDone();
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    }
  }

  // ── Abandon : purge serveur du brouillon (rien ne reste) ──
  Future<void> _abort() async {
    if (_staffId == null) {
      Navigator.of(context).pop();
      return;
    }
    final bool ok = await hrConfirm(
      context,
      title: 'Abandonner l\u2019embauche',
      message:
          'Le brouillon sera INTÉGRALEMENT supprimé (fiche, contrats, documents, '
          'indemnités, candidature). Aucune trace ne sera conservée.',
      confirmLabel: 'Abandonner',
      danger: true,
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await widget.api.abortOnboarding(widget.tenantId, _staffId!);
      if (mounted) {
        hrToast(context, 'Embauche abandonnée — rien n\u2019a été enregistré.');
        Navigator.of(context).pop();
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        hrToast(context, e.message, error: true);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        hrToast(context,
            'L\u2019abandon n\u2019a pas pu être appliqué — le brouillon est conservé.',
            error: true);
      }
    }
  }

  Future<void> _next() async {
    setState(() => _error = null);
    switch (_step) {
      case 1:
        await _saveStep1();
        break;
      case 2:
        await _saveStep2();
        break;
      case 3:
        setState(() => _step = 4);
        break;
      case 4:
        await _saveStep4();
        break;
      case 5:
        setState(() => _step = 6);
        break;
      case 6:
        await _saveStep6();
        break;
      case 7:
        await _complete();
        break;
    }
  }

  void _back() {
    if (_step > 1) setState(() => _step -= 1);
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Assistant d\u2019embauche — étape $_step/7 · ${kStepLabels[_step - 1]}',
      subtitle: _staffId == null
          ? 'Le brouillon n\u2019est enregistré qu\u2019après l\u2019étape 1 — abandon possible à tout moment'
          : 'Brouillon en cours (${_uploadedDocs.length} document(s) téléversé(s))',
      submitLabel: _step == 7
          ? 'Finaliser l\u2019embauche'
          : (_step == 3 ? 'Continuer' : 'Suivant'),
      submitIcon: _step == 7 ? Icons.celebration_outlined : Icons.arrow_forward,
      loading: _busy,
      onSubmit: _busy ? () {} : _next,
      footerExtras: Row(
        children: <Widget>[
          if (_step > 1)
            Expanded(
              child: _OutlinedAction(
                label: 'Précédent',
                icon: Icons.arrow_back,
                onTap: _busy ? () {} : _back,
              ),
            ),
          if (_step > 1) const SizedBox(width: 8),
          Expanded(
            child: _OutlinedAction(
              label: 'Abandonner (purge)',
              icon: Icons.delete_outline,
              onTap: _busy ? () {} : _abort,
            ),
          ),
        ],
      ),
      children: <Widget>[
        // ── Indicateur d'étapes (stepper 7 pastilles) ──
        _StepIndicator(current: _step, labels: kStepLabels),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 4),
            child: Text(
              _error!,
              style: const TextStyle(
                  fontSize: 11.5,
                  color: HelmPalette.crimson600,
                  fontWeight: FontWeight.w700),
            ),
          ),
        const SizedBox(height: 10),
        _buildStep(),
      ],
    );
  }

  Widget _buildStep() {
    switch (_step) {
      case 1:
        return _stepIdentity();
      case 2:
        return _stepEmployment();
      case 3:
        return _stepDocuments();
      case 4:
        return _stepContract();
      case 5:
        return _stepPreview();
      case 6:
        return _stepSignatures();
      default:
        return _stepSummary();
    }
  }

  Widget _stepIdentity() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(child: HrField(label: 'Prénom', controller: _firstName)),
            const SizedBox(width: 10),
            Expanded(child: HrField(label: 'Nom', controller: _lastName)),
          ],
        ),
        HrField(label: 'E-mail', controller: _email, keyboardType: TextInputType.emailAddress),
        HrField(label: 'Téléphone', controller: _phone, keyboardType: TextInputType.phone),
        HrSelectField(
          label: 'Sexe',
          value: _gender,
          options: const <(String, String)>[
            ('F', 'Féminin'),
            ('M', 'Masculin'),
          ],
          onChanged: (String? v) => setState(() => _gender = v ?? 'F'),
        ),
        HrDateField(label: 'Date de naissance', controller: _birthDate),
        HrField(label: 'Nationalité', controller: _nationality, hint: 'Ex. : Béninoise'),
        HrField(label: 'Adresse', controller: _address, maxLines: 2),
      ],
    );
  }

  Widget _stepEmployment() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        HrField(label: 'Poste', controller: _position, hint: 'Ex. : Enseignant CM2'),
        HrField(label: 'Département', controller: _department, hint: 'Ex. : Primaire'),
        HrSelectField(
          label: 'Catégorie',
          value: _roleType,
          options: const <(String, String)>[
            ('TEACHER', 'Enseignant'),
            ('ADMIN', 'Administratif'),
            ('SUPPORT', 'Personnel d\u2019appui'),
            ('DIRECTOR', 'Direction'),
            ('OTHER', 'Autre'),
          ],
          onChanged: (String? v) => setState(() => _roleType = v ?? 'TEACHER'),
        ),
        HrDateField(label: 'Date d\u2019embauche', controller: _hireDate),
        HrField(
          label: 'Qualifications',
          controller: _qualifications,
          maxLines: 2,
          hint: 'Diplômes, spécialités…',
        ),
        HrSelectField(
          label: 'Statut contractuel (RH Bénin)',
          value: _statutContractuel,
          options: const <(String, String)>[
            ('SALARIE_DECLARE', 'Salarié déclaré'),
            ('SALARIE_NON_DECLARE', 'Salarié non déclaré'),
            ('PRESTATAIRE_SERVICE', 'Prestataire de service'),
          ],
          onChanged: (String? v) => setState(() {
            _statutContractuel = v;
            _contractType = v == 'PRESTATAIRE_SERVICE' ? 'PRESTATION' : 'CDI';
          }),
        ),
        Text(
          'Le statut contractuel détermine le document de paie (fiche FP ou état '
          'EP) et le calcul fiscal — il est miroité sur le contrat à l\u2019étape 4.',
          style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500, height: 1.5),
        ),
      ],
    );
  }

  Widget _stepDocuments() {
    const List<(String, String)> docTypes = <(String, String)>[
      ('CNI', 'Pièce d\u2019identité (CNI)'),
      ('DIPLOME', 'Diplôme'),
      ('CV', 'CV'),
      ('EXTRAIT_NAISSANCE', 'Extrait de naissance'),
      ('AUTRE', 'Autre document'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          'Téléversez les pièces du dossier (images de la galerie — compressées '
          'automatiquement). Facultatif : vous pouvez continuer sans document.',
          style: TextStyle(fontSize: 11, color: HelmPalette.graphite500, height: 1.5),
        ),
        const SizedBox(height: 8),
        for (final (String, String) t in docTypes)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    t.$2,
                    style: const TextStyle(
                        fontSize: 11.5, fontWeight: FontWeight.w700,
                        color: HelmPalette.graphite700),
                  ),
                ),
                const SizedBox(width: 8),
                Material(
                  color: HelmPalette.navySite.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: _busy ? () {} : () => _pickDocument(t.$1),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          const Icon(Icons.upload_file_outlined,
                              size: 13, color: HelmPalette.navySite),
                          const SizedBox(width: 4),
                          Text(
                            _uploadedDocs.any((Map<String, String> d) => d['type'] == t.$1)
                                ? 'Téléversé'
                                : 'Choisir',
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.navySite,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _stepContract() {
    final bool isPrestation = _statutContractuel == 'PRESTATAIRE_SERVICE';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        HrSelectField(
          label: 'Type de contrat',
          value: isPrestation ? 'PRESTATION' : _contractType,
          options: isPrestation
              ? const <(String, String)>[('PRESTATION', 'Prestation de service')]
              : const <(String, String)>[
                  ('CDI', 'CDI'),
                  ('CDD', 'CDD'),
                ],
          // ⭐ onChanged non nullable côté HrSelectField : no-op en mode
          // prestation (une seule option, non modifiable).
          onChanged: isPrestation
              ? (String? _) {}
              : (String? v) => setState(() => _contractType = v ?? 'CDI'),
        ),
        HrDateField(label: 'Date de début', controller: _cStart),
        if (_contractType == 'CDD' || isPrestation)
          HrDateField(label: 'Date de fin', controller: _cEnd),
        if (_contractType == 'CDD' && !isPrestation)
          HrField(
            label: 'Motif du CDD',
            controller: _cMotif,
            hint: 'Surcroît d\u2019activité, Remplacement…',
          ),
        HrField(
          label: isPrestation ? 'Montant prestation (FCFA)' : 'Salaire de base (FCFA)',
          controller: _cSalary,
          keyboardType: TextInputType.number,
        ),
        HrSelectField(
          label: 'Mode de paiement',
          value: _paymentMode,
          options: const <(String, String)>[
            ('BANK', 'Virement bancaire'),
            ('CASH', 'Espèces'),
            ('MOBILE_MONEY', 'Mobile Money'),
          ],
          onChanged: (String? v) => setState(() => _paymentMode = v ?? 'BANK'),
        ),
        Text(
          'Le contrat est créé au statut DRAFT — il n\u2019est activé qu\u2019après '
          'la signature (étape 6). Revenir en arrière supprime proprement le '
          'brouillon de contrat.',
          style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500, height: 1.5),
        ),
      ],
    );
  }

  Widget _stepPreview() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        children: <Widget>[
          HrInfoRow(label: 'Nom', value:
              '${_firstName.text.trim()} ${_lastName.text.trim()}'.trim()),
          HrInfoRow(label: 'Contact',
              value: [_email.text.trim(), _phone.text.trim()]
                  .where((String s) => s.isNotEmpty)
                  .join(' · ')),
          HrInfoRow(label: 'Poste', value: _position.text.trim()),
          HrInfoRow(label: 'Département', value: _department.text.trim()),
          HrInfoRow(label: 'Catégorie', value: kRoleTypeLabels[_roleType] ?? _roleType),
          HrInfoRow(label: 'Statut C.',
              value: kStatutContractuelLabels[_statutContractuel] ??
                  (_statutContractuel ?? '—')),
          HrInfoRow(label: 'Contrat',
              value: kContractTypeLabels[
                      _statutContractuel == 'PRESTATAIRE_SERVICE'
                          ? 'PRESTATION'
                          : _contractType] ??
                  _contractType),
          HrInfoRow(label: 'Période',
              value: '${hrDate(_cStart.text)} → ${hrDate(_cEnd.text)}'),
          HrInfoRow(label: 'Base',
              value: hrMoney(num.tryParse(
                      _cSalary.text.replaceAll(RegExp(r'[\s,]'), '')) ??
                  0)),
          HrInfoRow(label: 'Documents', value: '${_uploadedDocs.length} pièce(s)'),
        ],
      ),
    );
  }

  Widget _stepSignatures() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        HrSelectField(
          label: 'Mode de signature',
          value: _signatureMode,
          options: const <(String, String)>[
            ('manuel', 'Signature manuscrite sur papier (déclarée)'),
            ('differe', 'Signature électronique à distance (email)'),
          ],
          onChanged: (String? v) => setState(() => _signatureMode = v ?? 'manuel'),
        ),
        SwitchListTile(
          value: _sendEmail,
          onChanged: (bool v) => setState(() => _sendEmail = v),
          activeColor: HelmPalette.navySite,
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Envoyer une copie du contrat par e-mail',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
          ),
        ),
        Text(
          _signatureMode == 'manuel'
              ? 'Le contrat signé sur papier est déclaré : mention MANUSCRITE_PAPIER '
                  'tracée, contrat → ACTIVE, collaborateur → ACTIVE, identifiants créés.'
              : 'Un lien de signature sécurisé est envoyé à l\u2019employé '
                  '(${_email.text.trim()}) — le brouillon reste en attente jusqu\u2019à '
                  'la signature à distance.',
          style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500, height: 1.5),
        ),
      ],
    );
  }

  Widget _stepSummary() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFECFDF5),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFBBF7D0)),
          ),
          child: Row(
            children: <Widget>[
              const Icon(Icons.check_circle_outline,
                  size: 16, color: Color(0xFF166534)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _signed ?? 'Embauche prête à être finalisée.',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF166534),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Column(
            children: <Widget>[
              HrInfoRow(label: 'Collaborateur',
                  value:
                      '${_firstName.text.trim()} ${_lastName.text.trim()}'.trim()),
              HrInfoRow(label: 'Poste', value: _position.text.trim()),
              HrInfoRow(label: 'Contrat',
                  value: kContractTypeLabels[_contractType] ?? _contractType),
              HrInfoRow(label: 'Signature', value: _signed ?? '—'),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Finaliser l\u2019embauche active le collaborateur et envoie (si coché) '
          'la copie du contrat signé par e-mail. Abandonner purge le brouillon.',
          style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500, height: 1.5),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Indicateur d'étapes du wizard (7 pastilles + libellé courant).
// ─────────────────────────────────────────────────────────────────────────────
class _StepIndicator extends StatelessWidget {
  const _StepIndicator({required this.current, required this.labels});

  final int current;
  final List<String> labels;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        for (int i = 0; i < labels.length; i++) ...<Widget>[
          Expanded(
            child: Column(
              children: <Widget>[
                Container(
                  height: 5,
                  decoration: BoxDecoration(
                    color: i < current
                        ? HelmPalette.navySite
                        : (i + 1 == current
                            ? HelmPalette.navySite.withValues(alpha: 0.65)
                            : HelmPalette.borderLight),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  labels[i],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 7.5,
                    fontWeight: i + 1 == current ? FontWeight.w800 : FontWeight.w600,
                    color: i + 1 == current
                        ? HelmPalette.navySite
                        : HelmPalette.graphite500,
                  ),
                ),
              ],
            ),
          ),
          if (i < labels.length - 1) const SizedBox(width: 4),
        ],
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Fiche détail ENRICHIE — 4 onglets internes : Infos · Documents · Contrats ·
// Carrière (miroir staff/[id]/page.tsx L230-607).
// ─────────────────────────────────────────────────────────────────────────────
class _StaffDetailSheet extends ConsumerStatefulWidget {
  const _StaffDetailSheet({
    required this.staff,
    required this.repo,
    required this.api,
    required this.tenantId,
    required this.yearId,
    required this.onChanged,
  });

  final HrStaff staff;
  final HrRepository repo;
  final HrCollaboratorsApi api;
  final String tenantId;
  final String? yearId;
  final VoidCallback onChanged;

  @override
  ConsumerState<_StaffDetailSheet> createState() => _StaffDetailSheetState();
}

class _StaffDetailSheetState extends ConsumerState<_StaffDetailSheet> {
  final ImagePicker _picker = ImagePicker();
  bool _busy = false;
  String _innerTab = 'infos'; // infos | documents | contracts | career
  List<HrStaffDocument> _documents = const <HrStaffDocument>[];
  List<HrEvaluationItem> _evaluations = const <HrEvaluationItem>[];
  List<HrTrainingItem> _trainings = const <HrTrainingItem>[];
  List<HrContract> _contracts = const <HrContract>[];
  bool _detailLoading = false;

  bool get _isTerminated =>
      widget.staff.status.toUpperCase() == 'TERMINATED' ||
      (widget.staff.terminationType ?? '').isNotEmpty;

  void _setBusy(bool v) {
    if (mounted) setState(() => _busy = v);
  }

  void _fail(Object e) {
    if (mounted) {
      hrToast(context,
          e is ApiException ? e.message : 'L\u2019opération a échoué. Réessayez.',
          error: true);
    }
  }

  /// Contrats du personnel (filtrés par staffId) + évaluations + formations.
  Future<void> _loadDetail() async {
    setState(() => _detailLoading = true);
    try {
      final List<HrStaffDocument> docs =
          await widget.api.staffDocuments(widget.tenantId, widget.staff.id);
      List<HrEvaluationItem> evals = const <HrEvaluationItem>[];
      List<HrTrainingItem> trainings = const <HrTrainingItem>[];
      try {
        evals = await widget.api.evaluations(widget.tenantId);
      } catch (_) {}
      try {
        trainings = await widget.api.trainings(widget.tenantId);
      } catch (_) {}
      final List<HrContract> all = await widget.repo.contracts(widget.tenantId);
      if (!mounted) return;
      setState(() {
        _documents = docs;
        _evaluations = evals
            .where((HrEvaluationItem e) =>
                e.staffId == widget.staff.id ||
                (e.staffName ?? '') == widget.staff.fullName)
            .toList();
        _trainings = trainings
            .where((HrTrainingItem t) =>
                t.staffId == widget.staff.id ||
                (t.staffName ?? '') == widget.staff.fullName)
            .toList();
        _contracts = all
            .where((HrContract c) =>
                c.staffId == widget.staff.id ||
                (c.staffName ?? '') == widget.staff.fullName)
            .toList();
        _detailLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _detailLoading = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _loadDetail();
  }

  // ── Édition ──
  Future<void> _edit() async {
    await hrShowSheet(
      context,
      builder: (_) => _StaffFormSheet(
        staff: widget.staff,
        yearId: widget.yearId,
        onSubmit: (Map<String, dynamic> payload) async {
          await widget.repo.updateStaff(widget.staff.id, payload);
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Fiche mise à jour.');
          widget.onChanged();
        },
      ),
    );
  }

  // ── Photo (galerie → JPEG compressé → data URL) ──
  Future<void> _pickPhoto() async {
    try {
      final XFile? file = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 600,
        imageQuality: 80,
      );
      if (file == null) return;
      _setBusy(true);
      final List<int> bytes = await file.readAsBytes();
      final String dataUrl = 'data:image/jpeg;base64,${base64Encode(bytes)}';
      await widget.repo.uploadStaffPhoto(widget.staff.id, dataUrl);
      if (mounted) hrToast(context, 'Photo enregistrée.');
    } on ApiException catch (e) {
      if (mounted) {
        hrToast(context, e.message, error: true);
      }
    } catch (_) {
      if (mounted) {
        hrToast(context, 'Impossible d\u2019accéder à la galerie. Réessayez.', error: true);
      }
    } finally {
      _setBusy(false);
    }
  }

  // ── Document du dossier (data URL — wizard étape 3, réutilisable ici) ──
  Future<void> _pickDocument(String documentType) async {
    try {
      final XFile? file = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        imageQuality: 85,
      );
      if (file == null) return;
      _setBusy(true);
      final List<int> bytes = await file.readAsBytes();
      final String dataUrl = 'data:image/jpeg;base64,${base64Encode(bytes)}';
      await widget.api.uploadDocument(
        widget.tenantId,
        widget.staff.id,
        documentType: documentType,
        fileName: file.name,
        fileDataUrl: dataUrl,
        mimeType: 'image/jpeg',
        fileSize: bytes.length,
      );
      if (mounted) hrToast(context, 'Document téléversé.');
      await _loadDetail();
    } on ApiException catch (e) {
      _fail(e);
    } catch (_) {
      _fail('Impossible d\u2019accéder à la galerie. Réessayez.');
    } finally {
      _setBusy(false);
    }
  }

  // ── Validation d'un document (VALIDATED / REJECTED) ──
  Future<void> _validateDocument(HrStaffDocument doc, bool validated) async {
    _setBusy(true);
    try {
      await widget.api.validateDocument(
        widget.tenantId,
        widget.staff.id,
        doc.id,
        validationStatus: validated ? 'VALIDATED' : 'REJECTED',
      );
      if (mounted) {
        hrToast(context, validated ? 'Document validé.' : 'Document rejeté.');
      }
      await _loadDetail();
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    } finally {
      _setBusy(false);
    }
  }

  // ── Contact e-mail (mailto: — application e-mail externe) ──
  Future<void> _contactEmail() async {
    final String email = (widget.staff.email ?? '').trim();
    if (email.isEmpty) {
      hrToast(context, 'Aucune adresse e-mail', error: true);
      return;
    }
    final Uri uri = Uri(
      scheme: 'mailto',
      path: email,
      queryParameters: <String, String>{
        'subject': 'RH — ${widget.staff.fullName}',
      },
    );
    try {
      if (!await canLaunchUrl(uri)) {
        if (mounted) {
          hrToast(context, 'Aucune application e-mail disponible.', error: true);
        }
        return;
      }
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      if (mounted) {
        hrToast(context, 'Impossible d\u2019ouvrir l\u2019application e-mail.',
            error: true);
      }
    }
  }

  // ── Identifiants de connexion ──
  Future<void> _generateCredentials() async {
    final bool ok = await hrConfirm(
      context,
      title: 'Générer les identifiants',
      message: 'Un compte de connexion (e-mail + mot de passe) sera créé pour '
          '${widget.staff.fullName} et les identifiants envoyés par e-mail.',
      confirmLabel: 'Générer',
    );
    if (!ok) return;
    _setBusy(true);
    try {
      await widget.repo.generateCredentials(widget.staff.id);
      if (mounted) hrToast(context, 'Identifiants générés et envoyés par e-mail.');
    } on ApiException catch (e) {
      _fail(e);
    } finally {
      _setBusy(false);
    }
  }

  // ── Contrat : création ──
  Future<void> _createContract() async {
    await hrShowSheet(
      context,
      builder: (_) => _ContractFormSheet(
        staff: widget.staff,
        yearId: widget.yearId,
        onSubmit: (Map<String, dynamic> payload) async {
          await widget.repo.createContract(payload);
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Contrat créé.');
          widget.onChanged();
        },
      ),
    );
  }

  // ── Contrat : résiliation ──
  Future<void> _terminateContract() async {
    await hrShowSheet(
      context,
      builder: (_) => _ContractTerminateSheet(
        contractId: widget.staff.contractId!,
        onSubmit: (String reason, String? date, String? type) async {
          await widget.repo.terminateContract(
            widget.staff.contractId!,
            reason: reason,
            terminatedAt: date,
            terminationType: type,
          );
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Contrat résilié.');
          widget.onChanged();
        },
      ),
    );
  }

  // ── Contrat : PDF ──
  Future<void> _contractPdf() async {
    await ExportService.runWithLoader(
      context,
      'Génération du PDF…',
      'Contrat enregistré dans Téléchargements.',
      () => ExportService.downloadAndShare(
        context,
        ref,
        client: ref.read(apiClientProvider),
        method: 'GET',
        path: '/hr/contracts/${widget.staff.contractId}/pdf',
        query: <String, dynamic>{'tenantId': widget.tenantId},
        fallbackFileName: 'contrat-${widget.staff.fullName.replaceAll(' ', '_')}.pdf',
        shareText: 'Contrat de ${widget.staff.fullName} (Academia Helm)',
      ),
    );
  }

  // ── Débauchage tracé (POST staff/:id/terminate) ──
  Future<void> _terminateStaff() async {
    await hrShowSheet(
      context,
      builder: (_) => _TerminateStaffSheet(
        onSubmit: (Map<String, dynamic> body) async {
          await widget.repo.terminateStaff(widget.staff.id, body);
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Sortie du personnel enregistrée.');
          widget.onChanged();
        },
      ),
    );
  }

  // ── Réactivation ──
  Future<void> _reactivate() async {
    final bool ok = await hrConfirm(
      context,
      title: 'Réactiver le collaborateur',
      message: '${widget.staff.fullName} redeviendra actif dans l\u2019effectif.',
      confirmLabel: 'Réactiver',
    );
    if (!ok) return;
    _setBusy(true);
    try {
      await widget.repo.reactivateStaff(widget.staff.id);
      if (mounted) hrToast(context, 'Collaborateur réactivé.');
      widget.onChanged();
    } on ApiException catch (e) {
      _fail(e);
      _setBusy(false);
    }
  }

  // ── Archivage (DELETE soft — comme le web) ──
  Future<void> _archive() async {
    final bool ok = await hrConfirm(
      context,
      title: 'Désactiver ce dossier',
      message: '${widget.staff.fullName} sera archivé (statut inactif). '
          'L\u2019historique de paie et les contrats sont conservés.',
      confirmLabel: 'Désactiver',
      danger: true,
    );
    if (!ok) return;
    _setBusy(true);
    try {
      await widget.repo.archiveStaff(widget.staff.id);
      if (mounted) hrToast(context, 'Dossier archivé.');
      widget.onChanged();
    } on ApiException catch (e) {
      _fail(e);
      _setBusy(false);
    }
  }

  // ── Document de rupture (POST generate-pdf → PDF hébergé → partage) ──
  Future<void> _terminationPdf(String type) async {
    await ExportService.runWithLoader(
      context,
      'Génération du PDF…',
      'Document enregistré dans Téléchargements.',
      () async {
        final Uint8List? bytes = await widget.repo.terminationDocumentBytes(
          widget.tenantId,
          widget.staff.id,
          type: type,
        );
        if (bytes == null) return false;
        return ExportService.saveToDownloads(
          bytes: bytes,
          fileName: 'rupture-$type-${widget.staff.fullName.replaceAll(' ', '_')}.pdf',
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final HrStaff s = widget.staff;
    final ({String label, Color bg, Color fg}) badge = kStaffStatusBadges[s.status] ??
        (label: s.status, bg: kPayrollStatusBadges['DRAFT']!.bg, fg: kPayrollStatusBadges['DRAFT']!.fg);
    return HrSheetShell(
      title: s.fullName.isEmpty ? 'Collaborateur' : s.fullName,
      subtitle: [
        s.position,
        s.department,
        s.employeeNumber,
      ].where((String? v) => v != null && v.isNotEmpty).join(' · '),
      submitLabel: _busy ? 'Traitement…' : 'Fermer la fiche',
      submitIcon: Icons.check,
      loading: false,
      onSubmit: () => Navigator.of(context).pop(),
      children: <Widget>[
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            HrStatusBadge(label: badge.label, bg: badge.bg, fg: badge.fg),
            if (s.contractId != null && (s.contractStatus ?? '').isNotEmpty)
              hrBadge(kContractStatusBadges, s.contractStatus!.toUpperCase()),
          ],
        ),
        const SizedBox(height: 10),

        // ── Onglets internes de la fiche (miroir web 4 onglets) ──
        _DetailTabBar(
          active: _innerTab,
          onSelect: (String id) => setState(() => _innerTab = id),
        ),
        const SizedBox(height: 10),
        _buildInnerTab(s),
      ],
    );
  }

  Widget _buildInnerTab(HrStaff s) {
    switch (_innerTab) {
      case 'documents':
        return _buildDocumentsTab();
      case 'contracts':
        return _buildContractsInnerTab();
      case 'career':
        return _buildCareerTab();
      default:
        return _buildInfosTab(s);
    }
  }

  // ── Onglet Infos (contenu existant conservé + actions) ──
  Widget _buildInfosTab(HrStaff s) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Column(
            children: <Widget>[
              HrInfoRow(label: 'Poste', value: s.position ?? '—'),
              HrInfoRow(label: 'Département', value: s.department ?? '—'),
              HrInfoRow(label: 'Catégorie', value: kRoleTypeLabels[s.roleType] ?? s.roleType),
              HrInfoRow(label: 'E-mail', value: s.email ?? '—'),
              HrInfoRow(label: 'Téléphone', value: s.phone ?? '—'),
              HrInfoRow(label: 'Embauche', value: hrDate(s.hireDate)),
              HrInfoRow(label: 'Salaire', value: s.salary == null ? '—' : hrMoney(s.salary)),
              HrInfoRow(label: 'Statut C.', value: s.statutContractuel == null
                  ? '—'
                  : (kStatutContractuelLabels[s.statutContractuel!] ?? s.statutContractuel!)),
              if (s.contractId != null)
                HrInfoRow(label: 'Contrat', value: kContractTypeLabels[s.contractType] ?? (s.contractType ?? '—')),
            ],
          ),
        ),
        const SizedBox(height: 14),
        HrSectionHeader(title: 'Actions'),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            HrActionChip(label: 'Modifier', icon: Icons.edit_outlined, onTap: _edit),
            HrActionChip(label: 'Photo', icon: Icons.add_a_photo_outlined, onTap: _pickPhoto),
            HrActionChip(
                label: 'Contacter par e-mail',
                icon: Icons.mail_outline,
                onTap: _contactEmail),
            if (s.contractId == null || s.contractStatus == 'TERMINATED')
              HrActionChip(label: 'Nouveau contrat', icon: Icons.work_outline, onTap: _createContract)
            else ...<Widget>[
              HrActionChip(label: 'PDF du contrat', icon: Icons.picture_as_pdf_outlined, onTap: _contractPdf),
              HrActionChip(
                  label: 'Résilier le contrat',
                  icon: Icons.link_off_outlined,
                  danger: true,
                  onTap: _terminateContract),
            ],
            HrActionChip(
                label: 'Générer identifiants',
                icon: Icons.key_outlined,
                onTap: _generateCredentials),
            if (!_isTerminated)
              HrActionChip(
                  label: 'Débaucher',
                  icon: Icons.exit_to_app_outlined,
                  danger: true,
                  onTap: _terminateStaff),
            if (!_isTerminated)
              HrActionChip(
                  label: 'Désactiver',
                  icon: Icons.archive_outlined,
                  danger: true,
                  onTap: _archive)
            else
              HrActionChip(
                  label: 'Réactiver',
                  icon: Icons.restore_outlined,
                  onTap: _reactivate),
          ],
        ),
        if (_isTerminated) ...<Widget>[
          const SizedBox(height: 14),
          HrSectionHeader(title: 'Documents de rupture'),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final MapEntry<String, String> e in kTerminationDocLabels.entries)
                HrActionChip(
                  label: e.value,
                  icon: Icons.picture_as_pdf_outlined,
                  onTap: () => _terminationPdf(e.key),
                ),
            ],
          ),
        ],
      ],
    );
  }

  // ── Onglet Documents (upload + validation — miroir web) ──

  /// ⭐ 2026-12-14 (parité web staff/[id] « Demander un document ») —
  /// envoi par le backend d'un email contenant un lien de téléversement au
  /// collaborateur (résolution candidateId côté serveur).
  Future<void> _requestDocByEmail() async {
    if (_busy) return;
    _setBusy(true);
    try {
      final Map<String, dynamic>? res =
          await widget.api.requestDocumentUpload(widget.tenantId, widget.staff.id);
      if (!mounted) return;
      final String dest = (widget.staff.email ?? '').isNotEmpty
          ? widget.staff.email!
          : 'l\u2019adresse du destinataire';
      hrToast(context,
          'Un email a été envoyé à $dest avec le lien de téléversement.');
      await _loadDetail();
    } catch (e) {
      _fail(e);
    } finally {
      _setBusy(false);
    }
  }

  Widget _buildDocumentsTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            HrActionChip(
                label: 'Pièce d\u2019identité',
                icon: Icons.badge_outlined,
                onTap: _busy ? () {} : () => _pickDocument('CNI')),
            HrActionChip(
                label: 'Diplôme',
                icon: Icons.school_outlined,
                onTap: _busy ? () {} : () => _pickDocument('DIPLOME')),
            HrActionChip(
                label: 'CV',
                icon: Icons.description_outlined,
                onTap: _busy ? () {} : () => _pickDocument('CV')),
            HrActionChip(
                label: 'Autre',
                icon: Icons.upload_file_outlined,
                onTap: _busy ? () {} : () => _pickDocument('AUTRE')),
            HrActionChip(
                label: 'Demander un document',
                icon: Icons.mark_email_unread_outlined,
                onTap: _busy ? () {} : _requestDocByEmail),
          ],
        ),
        const SizedBox(height: 12),
        if (_detailLoading)
          const HrCenterLoader()
        else if (_documents.isEmpty)
          const HrEmptyState(
            message:
                'Aucun document dans le dossier — téléversez une pièce (image de '
                'la galerie) puis validez-la.',
            icon: Icons.folder_shared_outlined,
          )
        else
          for (int i = 0; i < _documents.length; i++)
            _DocumentTile(
              doc: _documents[i],
              busy: _busy,
              onValidate: () => _validateDocument(_documents[i], true),
              onReject: () => _validateDocument(_documents[i], false),
            ),
      ],
    );
  }

  // ── Onglet Contrats (chaîne complète + création) ──
  Widget _buildContractsInnerTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            HrActionChip(
                label: 'Nouveau contrat',
                icon: Icons.work_outline,
                onTap: _createContract),
            if (widget.staff.contractId != null &&
                widget.staff.contractStatus != 'TERMINATED') ...<Widget>[
              HrActionChip(
                  label: 'PDF du contrat',
                  icon: Icons.picture_as_pdf_outlined,
                  onTap: _contractPdf),
              HrActionChip(
                  label: 'Résilier le contrat',
                  icon: Icons.link_off_outlined,
                  danger: true,
                  onTap: _terminateContract),
            ],
          ],
        ),
        const SizedBox(height: 12),
        if (_detailLoading)
          const HrCenterLoader()
        else if (_contracts.isEmpty)
          const HrEmptyState(
            message:
                'Aucun contrat enregistré pour ce collaborateur — créez-en un '
                'ou lancez l\u2019assistant d\u2019embauche.',
            icon: Icons.work_outline,
          )
        else
          for (final HrContract c in _contracts)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          kContractTypeLabels[c.contractType] ?? (c.contractType ?? 'Contrat'),
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite900,
                          ),
                        ),
                      ),
                      hrBadge(kContractStatusBadges, c.status.toUpperCase()),
                    ],
                  ),
                  Text(
                    'du ${hrDate(c.startDate)}'
                    '${c.endDate == null ? '' : ' au ${hrDate(c.endDate)}'}'
                    '${c.baseSalary == null ? '' : ' · ${hrMoney(c.baseSalary)}'}',
                    style: const TextStyle(
                        fontSize: 9.5, color: HelmPalette.graphite500),
                  ),
                ],
              ),
            ),
      ],
    );
  }

  // ── Onglet Carrière (évaluations + formations) ──
  Widget _buildCareerTab() {
    if (_detailLoading) return const HrCenterLoader();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        HrSectionHeader(
            title: 'Évaluations',
            trailing: Text(
              '${_evaluations.length}',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            )),
        if (_evaluations.isEmpty)
          const HrEmptyState(
            message: 'Aucune évaluation enregistrée pour ce collaborateur.',
            icon: Icons.fact_check_outlined,
          )
        else
          for (final HrEvaluationItem e in _evaluations)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          'Évaluation du ${hrDate(e.createdAt)}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite900,
                          ),
                        ),
                      ),
                      if (e.score != null)
                        HrStatusBadge(
                            label: '${e.score!.toStringAsFixed(0)}/100',
                            bg: const Color(0xFFFEF3C7),
                            fg: const Color(0xFF92400E)),
                    ],
                  ),
                  if (e.comments != null && e.comments!.isNotEmpty)
                    Text(e.comments!,
                        style: const TextStyle(
                            fontSize: 10, color: HelmPalette.graphite500)),
                ],
              ),
            ),
        const SizedBox(height: 12),
        HrSectionHeader(
            title: 'Formations',
            trailing: Text(
              '${_trainings.length}',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            )),
        if (_trainings.isEmpty)
          const HrEmptyState(
            message: 'Aucune formation enregistrée pour ce collaborateur.',
            icon: Icons.model_training_outlined,
          )
        else
          for (final HrTrainingItem t in _trainings)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.model_training_outlined,
                      size: 15, color: Color(0xFF166534)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          t.title ?? 'Formation',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite900,
                          ),
                        ),
                        Text(
                          [hrDate(t.dateCompleted), t.provider]
                              .where((String? v) => v != null && v.isNotEmpty && v != '—')
                              .join(' · '),
                          style: const TextStyle(
                              fontSize: 9.5, color: HelmPalette.graphite500),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Onglets internes de la fiche (Infos · Documents · Contrats · Carrière).
// ─────────────────────────────────────────────────────────────────────────────
class _DetailTabBar extends StatelessWidget {
  const _DetailTabBar({required this.active, required this.onSelect});

  final String active;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final List<({String id, String label})> tabs = const <({String id, String label})>[
      (id: 'infos', label: 'Infos'),
      (id: 'documents', label: 'Documents'),
      (id: 'contracts', label: 'Contrats'),
      (id: 'career', label: 'Carrière'),
    ];
    return SizedBox(
      height: 32,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        shrinkWrap: true,
        itemCount: tabs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (BuildContext context, int i) {
          final bool isActive = tabs[i].id == active;
          return Material(
            color: isActive ? HelmPalette.navySite : Colors.white,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              onTap: () => onSelect(tabs[i].id),
              borderRadius: BorderRadius.circular(16),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: isActive
                        ? HelmPalette.navySite
                        : HelmPalette.borderLight,
                  ),
                ),
                child: Center(
                  child: Text(
                    tabs[i].label,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                      color: isActive ? Colors.white : HelmPalette.graphite700,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile document du dossier + validation (VALIDATED / REJECTED / PENDING).
// ─────────────────────────────────────────────────────────────────────────────
class _DocumentTile extends StatelessWidget {
  const _DocumentTile({
    required this.doc,
    required this.busy,
    required this.onValidate,
    required this.onReject,
  });

  final HrStaffDocument doc;
  final bool busy;
  final VoidCallback onValidate;
  final VoidCallback onReject;

  static const Map<String, ({String label, Color bg, Color fg})> kDocBadges =
      <String, ({String label, Color bg, Color fg})>{
    'PENDING': (label: 'À valider', bg: Color(0xFFFEF3C7), fg: Color(0xFF92400E)),
    'VALIDATED': (label: 'Validé', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
    'REJECTED': (label: 'Rejeté', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
  };

  @override
  Widget build(BuildContext context) {
    final ({String label, Color bg, Color fg}) b = kDocBadges[doc.validationStatus] ??
        (label: doc.validationStatus, bg: const Color(0xFFF1F5F9), fg: const Color(0xFF475569));
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(Icons.folder_shared_outlined,
                  size: 15, color: HelmPalette.navySite),
              const SizedBox(width: 7),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      doc.documentType ?? 'Document',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite900,
                      ),
                    ),
                    Text(
                      [doc.fileName, hrDate(doc.createdAt)]
                          .where((String? v) => v != null && v.isNotEmpty)
                          .join(' · '),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 9.5, color: HelmPalette.graphite500),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              HrStatusBadge(label: b.label, bg: b.bg, fg: b.fg),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              if (doc.validationStatus != 'VALIDATED')
                HrActionChip(
                    label: 'Valider',
                    icon: Icons.check_circle_outline,
                    onTap: busy ? () {} : onValidate),
              if (doc.validationStatus != 'REJECTED')
                HrActionChip(
                    label: 'Rejeter',
                    icon: Icons.cancel_outlined,
                    danger: true,
                    onTap: busy ? () {} : onReject),
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille de création / édition d'un collaborateur (champs essentiels).
// ─────────────────────────────────────────────────────────────────────────────
class _StaffFormSheet extends StatefulWidget {
  const _StaffFormSheet({
    required this.onSubmit,
    this.staff,
    this.yearId,
  });

  final HrStaff? staff;
  final String? yearId;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_StaffFormSheet> createState() => _StaffFormSheetState();
}

class _StaffFormSheetState extends State<_StaffFormSheet> {
  late final TextEditingController _firstName =
      TextEditingController(text: widget.staff?.firstName ?? '');
  late final TextEditingController _lastName =
      TextEditingController(text: widget.staff?.lastName ?? '');
  late final TextEditingController _email =
      TextEditingController(text: widget.staff?.email ?? '');
  late final TextEditingController _phone =
      TextEditingController(text: widget.staff?.phone ?? '');
  late final TextEditingController _position =
      TextEditingController(text: widget.staff?.position ?? '');
  late final TextEditingController _department =
      TextEditingController(text: widget.staff?.department ?? '');
  late final TextEditingController _hireDate =
      TextEditingController(text: widget.staff?.hireDate?.substring(0, 10) ?? '');
  late final TextEditingController _salary = TextEditingController(
      text: widget.staff?.salary == null ? '' : '${widget.staff!.salary!.round()}');
  /// Valeurs initiales — `late` obligatoire pour lire [widget] dans les
  /// initialiseurs. Repli sur une option valide du catalogue si la fiche
  /// porte une valeur hors liste (ex. catégorie PROMOTEUR auto-créée côté
  /// serveur) : le payload reste conforme au DTO backend (@IsIn).
  static String _pickInitial(
      List<(String, String)> options, String? value, String fallback) =>
      options.any(((String, String) o) => o.$1 == value) ? value! : fallback;

  late String _roleType = _pickInitial(_roleOptions, widget.staff?.roleType, 'TEACHER');
  late String _contractType =
      _pickInitial(_contractOptions, widget.staff?.contractType, 'CDI');
  late String? _statutContractuel = widget.staff?.statutContractuel;
  bool _loading = false;
  String? _error;

  static const List<(String, String)> _roleOptions = <(String, String)>[
    ('TEACHER', 'Enseignant'),
    ('ADMIN', 'Administratif'),
    ('SUPPORT', 'Personnel d\'appui'),
    ('DIRECTOR', 'Direction'),
    ('OTHER', 'Autre'),
  ];

  static const List<(String, String)> _contractOptions = <(String, String)>[
    ('CDI', 'CDI'),
    ('CDD', 'CDD'),
    ('VACATAIRE', 'Vacataire'),
    ('STAGE', 'Stage'),
    ('CONSULTANT', 'Consultant'),
    ('PRESTATION', 'Prestation de service'),
  ];

  Future<void> _submit() async {
    if (_firstName.text.trim().isEmpty || _lastName.text.trim().isEmpty) {
      setState(() => _error = 'Le prénom et le nom sont obligatoires.');
      return;
    }
    final num? salary =
        num.tryParse(_salary.text.replaceAll(RegExp(r'[\s,]'), ''));
    setState(() {
      _loading = true;
      _error = null;
    });
    final Map<String, dynamic> payload = <String, dynamic>{
      'firstName': _firstName.text.trim(),
      'lastName': _lastName.text.trim(),
      'email': _email.text.trim().isEmpty ? null : _email.text.trim(),
      'phone': _phone.text.trim().isEmpty ? null : _phone.text.trim(),
      'position': _position.text.trim().isEmpty ? null : _position.text.trim(),
      'department': _department.text.trim().isEmpty ? null : _department.text.trim(),
      'roleType': _roleType,
      'contractType': _contractType,
      'hireDate': _hireDate.text.trim().isEmpty ? null : _hireDate.text.trim(),
      'salary': salary,
      if (widget.staff == null) 'statutContractuel': _statutContractuel,
    };
    if (widget.staff == null) payload['status'] = 'ACTIVE';
    try {
      await widget.onSubmit(payload);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur lors de l\'enregistrement. Réessayez.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: widget.staff == null ? 'Nouveau collaborateur' : 'Modifier la fiche',
      subtitle: widget.staff == null
          ? 'Dossier du personnel — champs essentiels (le reste se complète sur le web)'
          : '${widget.staff!.fullName} · ${widget.staff!.employeeNumber ?? 'sans matricule'}',
      submitLabel: widget.staff == null ? 'Créer le collaborateur' : 'Enregistrer les modifications',
      submitIcon: widget.staff == null ? Icons.person_add_alt_1 : Icons.save_outlined,
      loading: _loading,
      onSubmit: _submit,
      children: <Widget>[
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              _error!,
              style: const TextStyle(
                  fontSize: 11.5,
                  color: HelmPalette.crimson600,
                  fontWeight: FontWeight.w700),
            ),
          ),
        Row(
          children: <Widget>[
            Expanded(child: HrField(label: 'Prénom', controller: _firstName)),
            const SizedBox(width: 10),
            Expanded(child: HrField(label: 'Nom', controller: _lastName)),
          ],
        ),
        HrField(label: 'E-mail professionnel', controller: _email, keyboardType: TextInputType.emailAddress),
        HrField(label: 'Téléphone', controller: _phone, keyboardType: TextInputType.phone),
        HrField(label: 'Poste', controller: _position, hint: 'Ex. : Enseignant CM2'),
        HrField(label: 'Département', controller: _department, hint: 'Ex. : Primaire'),
        HrSelectField(
          label: 'Catégorie',
          value: _roleType,
          options: _roleOptions,
          onChanged: (String? v) => setState(() => _roleType = v ?? 'TEACHER'),
        ),
        HrSelectField(
          label: 'Type de contrat',
          value: _contractType,
          options: _contractOptions,
          onChanged: (String? v) => setState(() => _contractType = v ?? 'CDI'),
        ),
        HrDateField(label: 'Date d\'embauche', controller: _hireDate),
        HrField(label: 'Salaire mensuel (FCFA)', controller: _salary, keyboardType: TextInputType.number),
        if (widget.staff == null)
          HrSelectField(
            label: 'Statut contractuel (RH Bénin)',
            value: _statutContractuel,
            options: const <(String, String)>[
              ('SALARIE_DECLARE', 'Salarié déclaré'),
              ('SALARIE_NON_DECLARE', 'Salarié non déclaré'),
              ('PRESTATAIRE_SERVICE', 'Prestataire de service'),
            ],
            onChanged: (String? v) => setState(() => _statutContractuel = v),
          ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « création de contrat » (CreateContractDto).
// ─────────────────────────────────────────────────────────────────────────────
class _ContractFormSheet extends StatefulWidget {
  const _ContractFormSheet({
    required this.staff,
    required this.yearId,
    required this.onSubmit,
  });

  final HrStaff staff;
  final String? yearId;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_ContractFormSheet> createState() => _ContractFormSheetState();
}

class _ContractFormSheetState extends State<_ContractFormSheet> {
  final TextEditingController _start = TextEditingController(
      text: DateTime.now().toIso8601String().substring(0, 10));
  final TextEditingController _end = TextEditingController();
  late final TextEditingController _salary = TextEditingController(
      text: widget.staff.salary == null ? '' : '${widget.staff.salary!.round()}');
  String _type = 'CDI';
  String _paymentMode = 'BANK';
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    if (_start.text.trim().isEmpty) {
      setState(() => _error = 'La date de début est obligatoire.');
      return;
    }
    final num? salary =
        num.tryParse(_salary.text.replaceAll(RegExp(r'[\s,]'), ''));
    if (salary == null || salary <= 0) {
      setState(() => _error = 'Indiquez le salaire de base du contrat.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(<String, dynamic>{
        'staffId': widget.staff.id,
        'contractType': _type,
        'startDate': _start.text.trim(),
        'endDate': _end.text.trim().isEmpty ? null : _end.text.trim(),
        'baseSalary': salary,
        'paymentMode': _paymentMode,
        'statutContractuel': widget.staff.statutContractuel,
        'status': 'PENDING',
        'academicYearId': widget.yearId,
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur lors de la création du contrat.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Nouveau contrat',
      subtitle: '${widget.staff.fullName} — le contrat devient actif après signature',
      submitLabel: 'Créer le contrat',
      submitIcon: Icons.work_outline,
      loading: _loading,
      onSubmit: _submit,
      children: <Widget>[
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(_error!,
                style: const TextStyle(
                    fontSize: 11.5,
                    color: HelmPalette.crimson600,
                    fontWeight: FontWeight.w700)),
          ),
        HrSelectField(
          label: 'Type de contrat',
          value: _type,
          options: const <(String, String)>[
            ('CDI', 'CDI'),
            ('CDD', 'CDD'),
            ('VACATAIRE', 'Vacataire'),
            ('STAGE', 'Stage'),
            ('CONSULTANT', 'Consultant'),
            ('PRESTATION', 'Prestation de service'),
          ],
          onChanged: (String? v) => setState(() => _type = v ?? 'CDI'),
        ),
        HrDateField(label: 'Date de début', controller: _start),
        HrDateField(label: 'Date de fin (CDD)', controller: _end),
        HrField(label: 'Salaire de base (FCFA)', controller: _salary, keyboardType: TextInputType.number),
        HrSelectField(
          label: 'Mode de paiement',
          value: _paymentMode,
          options: const <(String, String)>[
            ('BANK', 'Virement bancaire'),
            ('CASH', 'Espèces'),
            ('MOBILE_MONEY', 'Mobile Money'),
          ],
          onChanged: (String? v) => setState(() => _paymentMode = v ?? 'BANK'),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « résiliation de contrat » (TerminateContractDto).
// ─────────────────────────────────────────────────────────────────────────────
class _ContractTerminateSheet extends StatefulWidget {
  const _ContractTerminateSheet({required this.contractId, required this.onSubmit});

  final String contractId;
  final Future<void> Function(String reason, String? date, String? type) onSubmit;

  @override
  State<_ContractTerminateSheet> createState() => _ContractTerminateSheetState();
}

class _ContractTerminateSheetState extends State<_ContractTerminateSheet> {
  final TextEditingController _reason = TextEditingController();
  final TextEditingController _date = TextEditingController(
      text: DateTime.now().toIso8601String().substring(0, 10));
  String _type = 'END_OF_CONTRACT';
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    if (_reason.text.trim().length < 5) {
      setState(() => _error = 'Indiquez le motif de la résiliation (min. 5 caractères).');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(_reason.text.trim(), _date.text.trim(), _type);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur lors de la résiliation.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Résilier le contrat',
      subtitle: 'La résiliation est tracée — le statut du collaborateur suit',
      submitLabel: 'Résilier',
      submitIcon: Icons.link_off_outlined,
      loading: _loading,
      onSubmit: _submit,
      children: <Widget>[
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(_error!,
                style: const TextStyle(
                    fontSize: 11.5,
                    color: HelmPalette.crimson600,
                    fontWeight: FontWeight.w700)),
          ),
        HrSelectField(
          label: 'Type de résiliation',
          value: _type,
          options: const <(String, String)>[
            ('RESIGNATION', 'Démission'),
            ('DISMISSAL', 'Licenciement'),
            ('MUTUAL_AGREEMENT', 'Rupture conventionnelle'),
            ('END_OF_CONTRACT', 'Fin de contrat'),
            ('OTHER', 'Autre'),
          ],
          onChanged: (String? v) => setState(() => _type = v ?? 'END_OF_CONTRACT'),
        ),
        HrDateField(label: 'Date de résiliation', controller: _date),
        HrField(
          label: 'Motif',
          controller: _reason,
          maxLines: 3,
          hint: 'Ex. : fin de besoin pédagogique…',
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « débauchage » du collaborateur (POST staff/:id/terminate).
// ─────────────────────────────────────────────────────────────────────────────
class _TerminateStaffSheet extends StatefulWidget {
  const _TerminateStaffSheet({required this.onSubmit});

  final Future<void> Function(Map<String, dynamic> body) onSubmit;

  @override
  State<_TerminateStaffSheet> createState() => _TerminateStaffSheetState();
}

class _TerminateStaffSheetState extends State<_TerminateStaffSheet> {
  final TextEditingController _details = TextEditingController();
  final TextEditingController _date = TextEditingController(
      text: DateTime.now().toIso8601String().substring(0, 10));
  String _type = 'END_OF_CONTRACT';
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(<String, dynamic>{
        'terminationType': _type,
        'terminationDetails': <String, dynamic>{'reason': _details.text.trim()},
        'lastWorkingDate': _date.text.trim(),
        'noticePeriodDays': 30,
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur lors de la sortie du personnel.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Débaucher le collaborateur',
      subtitle: 'Procédure tracée RH Bénin — motif et date de sortie',
      submitLabel: 'Confirmer la sortie',
      submitIcon: Icons.exit_to_app_outlined,
      loading: _loading,
      onSubmit: _submit,
      children: <Widget>[
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(_error!,
                style: const TextStyle(
                    fontSize: 11.5,
                    color: HelmPalette.crimson600,
                    fontWeight: FontWeight.w700)),
          ),
        HrSelectField(
          label: 'Motif de sortie',
          value: _type,
          options: const <(String, String)>[
            ('RESIGNATION', 'Démission'),
            ('DISMISSAL', 'Licenciement'),
            ('MUTUAL_AGREEMENT', 'Rupture conventionnelle'),
            ('END_OF_CONTRACT', 'Fin de contrat'),
            ('OTHER', 'Autre'),
          ],
          onChanged: (String? v) => setState(() => _type = v ?? 'END_OF_CONTRACT'),
        ),
        HrDateField(label: 'Dernier jour travaillé', controller: _date),
        HrField(
          label: 'Détails',
          controller: _details,
          maxLines: 3,
          hint: 'Observations (facultatif)',
        ),
      ],
    );
  }
}
