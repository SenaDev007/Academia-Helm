import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_cnss_api.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « CNSS & Cotisations » (CnssWorkspace web, 11 sous-
// onglets : Tableau de bord | Personnel | Fiche | Vacataires | CNSS | IRPP |
// VPS | AIB | États financiers | Toutes déclarations | Paramètres).
//   • POST /hr/taxes/declarations/sync-all        — sync auto à l'ouverture
//   • POST /hr/taxes/declarations/ist/generate    — IRPP + VPS (décl. IST)
//   • POST /hr/taxes/declarations/cnss/generate   — CNSS trimestrielle
//   • POST /hr/taxes/declarations/aib/generate    — AIB
//   • PUT  /hr/taxes/declarations/:id/status      — Générer → Soumettre →
//     Marquer payée (statut PAID exposé, comme TaxDeclarations web)
//   • GET  /hr/taxes/declarations/:id/pdf         — PDF de déclaration
//   • GET  /hr/taxes/dashboard | staff-fiscal | payroll/payslips | settings
//   • Exports Excel conservés : états financiers, bulletins, personnel fiscal
//   • CNSS mensuelle (hr/cnss/*) : déclarations, barèmes, exports (conservés)
// ═══════════════════════════════════════════════════════════════════════════

class HrCnssTab extends ConsumerStatefulWidget {
  const HrCnssTab({super.key});

  @override
  ConsumerState<HrCnssTab> createState() => _HrCnssTabState();
}

class _HrCnssTabState extends ConsumerState<HrCnssTab> {
  HrRepository? _repo;
  HrCnssApi? _taxApi;
  bool _loading = true;
  bool _synced = false;
  String _subTab = 'dashboard';

  // Tableau de bord
  HrTaxDashboard? _dash;

  // Déclarations par type (IST = IRPP + VPS ; CNSS trimestrielle ; AIB).
  List<HrTaxDeclRow> _istDecls = const <HrTaxDeclRow>[];
  List<HrTaxDeclRow> _cnssQuarterly = const <HrTaxDeclRow>[];
  List<HrTaxDeclRow> _aibDecls = const <HrTaxDeclRow>[];
  List<HrTaxDeclRow> _allDecls = const <HrTaxDeclRow>[];

  // Personnel / Vacataires (états de paiement).
  List<HrStaffFiscalRow> _staffFiscal = const <HrStaffFiscalRow>[];
  List<HrPayslipRow> _payslips = const <HrPayslipRow>[];
  String _payslipStaffType = 'PERMANENT';
  String _period = _currentPeriod();

  // Fiche (page de garde) — ⭐ 2026-12-14 : éditable (parité web R1-R4).
  Map<String, dynamic>? _reportHeader;

  // États financiers : sous-onglet statements | notes (parité web
  // FINANCIAL_SUBTABS) — les notes annexes SYSCOHADA se chargent dans la vue.
  String _finSubTab = 'statements';

  // CNSS mensuelle (contenu existant conservé).
  List<HrCnssDeclaration> _declarations = const <HrCnssDeclaration>[];
  Map<String, dynamic>? _rates;
  HrCnssSummary? _summary;

  // Paramètres fiscaux.
  Map<String, dynamic>? _taxSettings;

  static String _currentPeriod() {
    final DateTime now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}';
  }

  @override
  void initState() {
    super.initState();
    _syncOnOpen();
  }

  HrCnssApi get _taxes {
    _taxApi ??= HrCnssApi(ref.read(apiClientProvider).dio);
    return _taxApi!;
  }

  /// Sync automatique à l'ouverture (miroir web : sync-all non bloquant,
  /// les sous-onglets fonctionnent aussi sans sync) puis chargement.
  Future<void> _syncOnOpen() async {
    setState(() => _loading = true);
    final String? tenantId = hrTenantId(ref);
    final String? yearId = hrAcademicYearId(ref);
    if (tenantId != null && tenantId.isNotEmpty && yearId != null && yearId.isNotEmpty) {
      try {
        await _taxes.syncAll(tenantId, yearId);
      } catch (_) {
        // Non bloquant — comme le web.
      }
    }
    if (mounted) setState(() => _synced = true);
    await _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? tenantId = hrTenantId(ref);
      final String? yearId = hrAcademicYearId(ref);
      if (tenantId == null || tenantId.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _repo ??= HrRepository(ref.read(apiClientProvider).dio);
      // Déclarations fiscales (par type — miroir des vues web).
      if (yearId != null && yearId.isNotEmpty) {
        _istDecls = await _taxes.declarations(yearId, type: 'IST');
        _cnssQuarterly = await _taxes.declarations(yearId, type: 'CNSS');
        _aibDecls = await _taxes.declarations(yearId, type: 'AIB');
        _allDecls = await _taxes.declarations(yearId);
        _dash = await _taxes.dashboard(yearId);
        _reportHeader = await _taxes.reportHeader(yearId);
        _taxSettings = await _taxes.settings();
        _payslips =
            await _taxes.payslips(yearId, _period, staffType: _payslipStaffType);
      }
      // Annuaire fiscal.
      _staffFiscal = await _taxes.staffFiscal(tenantId);
      // CNSS mensuelle (contenu existant).
      _declarations = await _repo!.cnssDeclarations(tenantId);
      _rates = await _repo!.cnssRates(tenantId, 'BJ');
      _summary = await _repo!.cnssExportSummary(tenantId);
      if (!mounted) return;
      setState(() => _loading = false);
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  // ── Workflow des déclarations fiscales ──

  Future<void> _generateIst({required bool forVps}) async {
    final String? tenantId = hrTenantId(ref);
    final String? yearId = hrAcademicYearId(ref);
    if (tenantId == null || yearId == null || yearId.isEmpty) {
      hrToast(context, 'Aucune année académique active.', error: true);
      return;
    }
    try {
      await _taxes.generateIst(tenantId, yearId, _period);
      if (mounted) {
        hrToast(context, forVps ? 'Déclaration VPS générée' : 'Déclaration IRPP générée');
      }
      await _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) {
        hrToast(context, 'Erreur lors de la génération.', error: true);
      }
    }
  }

  Future<void> _generateCnssQuarterly() async {
    final String? tenantId = hrTenantId(ref);
    final String? yearId = hrAcademicYearId(ref);
    if (tenantId == null || yearId == null || yearId.isEmpty) {
      hrToast(context, 'Aucune année académique active.', error: true);
      return;
    }
    try {
      await _taxes.generateCnss(tenantId, yearId, _period);
      if (mounted) hrToast(context, 'Déclaration CNSS trimestrielle générée');
      await _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) {
        hrToast(context, 'Erreur lors de la génération.', error: true);
      }
    }
  }

  Future<void> _generateAib() async {
    final String? tenantId = hrTenantId(ref);
    final String? yearId = hrAcademicYearId(ref);
    if (tenantId == null || yearId == null || yearId.isEmpty) {
      hrToast(context, 'Aucune année académique active.', error: true);
      return;
    }
    try {
      await _taxes.generateAib(tenantId, yearId, _period);
      if (mounted) hrToast(context, 'Déclaration AIB générée');
      await _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) {
        hrToast(context, 'Erreur lors de la génération.', error: true);
      }
    }
  }

  Future<void> _submitDecl(HrTaxDeclRow d) async {
    try {
      await _taxes.updateStatus(d.id, status: 'SUBMITTED');
      if (mounted) hrToast(context, 'Déclaration soumise');
      await _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors de la soumission.', error: true);
    }
  }

  Future<void> _markPaid(HrTaxDeclRow d) async {
    try {
      await _taxes.updateStatus(d.id, status: 'PAID');
      if (mounted) hrToast(context, 'Déclaration marquée payée');
      await _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors du paiement.', error: true);
    }
  }

  /// PDF d'une déclaration (types IST / CNSS / AIB — voir taxes.controller).
  Future<void> _declPdf(HrTaxDeclRow d, String label) async {
    await ExportService.runWithLoader(
      context,
      'Génération du PDF…',
      'Déclaration enregistrée dans Téléchargements.',
      () async {
        final Uint8List? bytes = await _taxes.declarationPdfBytes(d.id);
        if (bytes == null) return false;
        return ExportService.saveToDownloads(
          bytes: bytes,
          fileName: 'declaration-${d.type.toLowerCase()}-${d.period ?? 'period'}.pdf',
        );
      },
    );
  }

  // ── États de paiement (Personnel / Vacataires) ──

  Future<void> _generatePayslips() async {
    final String? tenantId = hrTenantId(ref);
    final String? yearId = hrAcademicYearId(ref);
    if (tenantId == null || yearId == null || yearId.isEmpty) {
      hrToast(context, 'Aucune année académique active.', error: true);
      return;
    }
    try {
      await _taxes.generatePayslips(tenantId, yearId, _period,
          staffType: _payslipStaffType);
      if (mounted) hrToast(context, 'Fiches fiscales générées pour $_period.');
      await _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) {
        hrToast(context, 'Erreur lors de la génération.', error: true);
      }
    }
  }

  Future<void> _pickPeriod() async {
    final List<String> periods = <String>[
      for (int y = DateTime.now().year - 1; y <= DateTime.now().year + 1; y++)
        for (int m = 1; m <= 12; m++) '$y-${m.toString().padLeft(2, '0')}'
    ];
    await hrShowSheet(
      context,
      builder: (_) => _PeriodPickerSheet(
        periods: periods,
        current: _period,
        onPick: (String p) {
          setState(() => _period = p);
          _load();
        },
      ),
    );
  }

  // ── Exports Excel (conservés) ──

  Future<void> _exportCsv() async {
    final String? tenantId = hrTenantId(ref);
    if (tenantId == null) return;
    await ExportService.runWithLoader(
      context,
      'Génération du fichier…',
      'Export CNSS enregistré dans Téléchargements.',
      () => ExportService.downloadAndShare(
        context,
        ref,
        client: ref.read(apiClientProvider),
        method: 'GET',
        path: '/hr/cnss/export/csv',
        query: <String, dynamic>{'tenantId': tenantId},
        fallbackFileName:
            'cnss-salaries-declares-${DateTime.now().toIso8601String().substring(0, 10)}.csv',
        shareText: 'Salariés déclarés CNSS (Academia Helm)',
      ),
    );
  }

  Future<void> _exportStaffFiscalExcel() async {
    final String? tenantId = hrTenantId(ref);
    if (tenantId == null) return;
    await ExportService.runWithLoader(
      context,
      'Génération du fichier Excel…',
      'Export Excel enregistré dans Téléchargements.',
      () => ExportService.downloadAndShare(
        context,
        ref,
        client: ref.read(apiClientProvider),
        method: 'GET',
        path: '/hr/taxes/export/staff-fiscal',
        query: <String, dynamic>{'tenantId': tenantId},
        fallbackFileName: 'personnel_fiscal.xlsx',
        shareText: 'Personnel fiscal (Academia Helm)',
      ),
    );
  }

  Future<void> _exportPayslipsExcel() async {
    final String? yearId = hrAcademicYearId(ref);
    if (yearId == null || yearId.isEmpty) {
      hrToast(context, 'Aucune année académique active.', error: true);
      return;
    }
    await ExportService.runWithLoader(
      context,
      'Génération du fichier Excel…',
      'Export Excel enregistré dans Téléchargements.',
      () => ExportService.downloadAndShare(
        context,
        ref,
        client: ref.read(apiClientProvider),
        method: 'GET',
        path: '/hr/taxes/export/payslips',
        query: <String, dynamic>{'academicYearId': yearId, 'period': _period},
        fallbackFileName: 'paie_$_period.xlsx',
        shareText: 'États de paiement — $_period (Academia Helm)',
      ),
    );
  }

  Future<void> _exportStatementExcel(String type) async {
    final String? yearId = hrAcademicYearId(ref);
    if (yearId == null || yearId.isEmpty) {
      hrToast(context, 'Aucune année académique active.', error: true);
      return;
    }
    await ExportService.runWithLoader(
      context,
      'Génération du fichier Excel…',
      'Export Excel enregistré dans Téléchargements.',
      () => ExportService.downloadAndShare(
        context,
        ref,
        client: ref.read(apiClientProvider),
        method: 'GET',
        path: '/hr/taxes/export/financial-statements',
        query: <String, dynamic>{'academicYearId': yearId, 'type': type},
        fallbackFileName: '$type.xlsx',
        shareText:
            '${kStatementTypes.firstWhere((({String value, String label}) t) => t.value == type, orElse: () => (value: type, label: type)).label} (Academia Helm)',
      ),
    );
  }

  Future<void> _exportStatementPdf(String type) async {
    final String? yearId = hrAcademicYearId(ref);
    if (yearId == null || yearId.isEmpty) {
      hrToast(context, 'Aucune année académique active.', error: true);
      return;
    }
    await ExportService.runWithLoader(
      context,
      'Génération du PDF…',
      'État financier enregistré dans Téléchargements.',
      () => ExportService.downloadAndShare(
        context,
        ref,
        client: ref.read(apiClientProvider),
        method: 'GET',
        path: '/hr/taxes/financial-statements-pdf',
        query: <String, dynamic>{'academicYearId': yearId, 'type': type},
        fallbackFileName: '$type.pdf',
        shareText: 'État financier (Academia Helm)',
      ),
    );
  }

  // ── Paramètres fiscaux (barèmes éditables — miroir TaxSettingsPanel) ──

  Future<void> _editTaxSettings() async {
    await hrShowSheet(
      context,
      builder: (_) => _TaxSettingsSheet(
        settings: _taxSettings,
        onSubmit: (Map<String, dynamic> patch) async {
          await _taxes.updateSettings(patch);
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Paramètres fiscaux enregistrés.');
          _load();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _CnssSubTabBar(
          active: _subTab,
          onSelect: (String id) {
            setState(() => _subTab = id);
            // Vacataires / permanents : les états de paiement suivent le
            // sous-onglet ouvert (PERMANENT dans « Personnel », VACATAIRE
            // dans « Vacataires » — miroir PayrollManagement web).
            final String wanted =
                id == 'vacataires' ? 'VACATAIRE' : (id == 'staff' ? 'PERMANENT' : _payslipStaffType);
            if ((id == 'vacataires' || id == 'staff') &&
                _payslipStaffType != wanted) {
              setState(() => _payslipStaffType = wanted);
              _load();
            }
          },
        ),
        const SizedBox(height: 12),
        Expanded(child: _buildSubTab()),
      ],
    );
  }

  Widget _buildSubTab() {
    switch (_subTab) {
      case 'staff':
        return _buildStaffTab();
      case 'fiche':
        return _buildFicheTab();
      case 'vacataires':
        return _buildPayslipsTab(isVacataires: true);
      case 'cnss':
        return _buildCnssTab();
      case 'irpp':
        return _buildIstDeclTab(kind: 'irpp');
      case 'vps':
        return _buildIstDeclTab(kind: 'vps');
      case 'aib':
        return _buildAibTab();
      case 'financial':
        return _buildFinancialTab();
      case 'declarations':
        return _buildAllDeclarationsTab();
      case 'settings':
        return _buildSettingsTab();
      default:
        return _buildDashboardTab();
    }
  }

  Widget _loaderWrap(Widget child) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 6; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 62, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    return child;
  }

  // ════════════════════════════════════════════════════════════════════════
  // Sous-onglet « Tableau de bord » (TaxDashboard web — stats réelles).
  // ════════════════════════════════════════════════════════════════════════
  Widget _buildDashboardTab() {
    return _loaderWrap(
      RefreshIndicator(
        onRefresh: _syncOnOpen,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: <Widget>[
            FadeSlideIn(
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _synced
                      ? const Color(0xFFECFDF5)
                      : const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: _synced
                          ? const Color(0xFFBBF7D0)
                          : const Color(0xFFFDE68A)),
                ),
                child: Row(
                  children: <Widget>[
                    Icon(
                      _synced
                          ? Icons.check_circle_outline
                          : Icons.sync_outlined,
                      size: 15,
                      color: _synced
                          ? const Color(0xFF166534)
                          : const Color(0xFF92400E),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _synced
                            ? 'Déclarations synchronisées depuis la paie à l\u2019ouverture.'
                            : 'Synchronisation des déclarations en cours…',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: _synced
                              ? const Color(0xFF166534)
                              : const Color(0xFF92400E),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            HrSectionHeader(title: 'Statistiques fiscales'),
            if (_dash == null)
              const HrEmptyState(
                message:
                    'Tableau de bord indisponible — sélectionnez une année académique '
                    'active puis actualisez.',
                icon: Icons.dashboard_outlined,
              )
            else ...<Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: HrStatCard(
                      label: 'Masse salariale',
                      value: hrMoney(_dash!.masseSalariale),
                      icon: Icons.savings_outlined,
                      bg: const Color(0xFFECFDF5),
                      fg: const Color(0xFF047857),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: HrStatCard(
                      label: 'Charges fiscales',
                      value: hrMoney(_dash!.totalTax),
                      icon: Icons.receipt_long_outlined,
                      bg: const Color(0xFFFEF3C7),
                      fg: const Color(0xFFB45309),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: HrStatCard(
                      label: 'CNSS (2 parts)',
                      value: hrMoney(_dash!.cnssOuvriere + _dash!.cnssPatronale),
                      icon: Icons.shield_outlined,
                      bg: const Color(0xFFF5F3FF),
                      fg: const Color(0xFF6D28D9),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: HrStatCard(
                      label: 'Effectif',
                      value: '${_dash!.effectifTotal}',
                      sub:
                          '${_dash!.permanents} permanents · ${_dash!.vacataires} vacataires',
                      icon: Icons.groups_2,
                      bg: const Color(0xFFEFF6FF),
                      fg: HelmPalette.navy700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: HrStatCard(
                      label: 'Déclarations',
                      value: '${_dash!.declarationsCount}',
                      sub: '${_dash!.pendingDeclarations} brouillon(s)',
                      icon: Icons.account_balance_outlined,
                      bg: const Color(0xFFFFF7ED),
                      fg: const Color(0xFF9A3412),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: HrStatCard(
                      label: 'Net versé',
                      value: hrMoney(_dash!.netVerse),
                      icon: Icons.payments_outlined,
                      bg: const Color(0xFFECFDF5),
                      fg: const Color(0xFF047857),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════════════
  // Sous-onglet « Personnel » — annuaire fiscal + états de paiement
  // (StaffFiscalManagement + PayrollManagement web).
  // ════════════════════════════════════════════════════════════════════════
  Widget _buildStaffTab() {
    return _loaderWrap(
      RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: <Widget>[
            HrSectionHeader(title: 'Annuaire fiscal'),
            FadeSlideIn(
              child: _CnssOutlinedButton(
                label: 'Export Excel — personnel fiscal',
                icon: Icons.table_view_outlined,
                onTap: _exportStaffFiscalExcel,
              ),
            ),
            const SizedBox(height: 10),
            if (_staffFiscal.isEmpty)
              const HrEmptyState(
                message:
                    'Aucun personnel fiscal — l\u2019annuaire se remplit depuis les fiches '
                    'du personnel (statut contractuel + n° CNSS).',
                icon: Icons.people_outline,
              )
            else
              for (int i = 0; i < _staffFiscal.length && i < 60; i++)
                FadeSlideIn(
                  delay: Duration(milliseconds: (i * 25) % 300),
                  child: _StaffFiscalTile(_staffFiscal[i]),
                ),
            const SizedBox(height: 14),
            HrSectionHeader(title: 'États de paiement'),
            _buildPeriodControls(),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Expanded(
                  child: _CnssOutlinedButton(
                    label: 'Générer les fiches',
                    icon: Icons.bolt_outlined,
                    onTap: _generatePayslips,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _CnssOutlinedButton(
                    label: 'Bulletins (Excel)',
                    icon: Icons.table_view_outlined,
                    onTap: _exportPayslipsExcel,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_payslips.isEmpty)
              const HrEmptyState(
                message:
                    'Aucun état de paiement pour cette période — générez les fiches '
                    'puis exportez l\u2019état Excel.',
                icon: Icons.request_page_outlined,
              )
            else
              for (int i = 0; i < _payslips.length && i < 60; i++)
                FadeSlideIn(
                  delay: Duration(milliseconds: (i * 25) % 300),
                  child: _PayslipTile(_payslips[i]),
                ),
          ],
        ),
      ),
    );
  }

  Widget _buildPeriodControls() {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            onTap: _pickPeriod,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Icon(Icons.calendar_month, size: 13, color: HelmPalette.navySite),
                  const SizedBox(width: 5),
                  Text(
                    'Période : $_period',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.graphite900,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        HrActionChip(
          label: 'Permanents',
          icon: Icons.badge_outlined,
          onTap: _payslipStaffType == 'PERMANENT'
              ? () {}
              : () {
                  setState(() => _payslipStaffType = 'PERMANENT');
                  _load();
                },
        ),
        HrActionChip(
          label: 'Vacataires',
          icon: Icons.timelapse_outlined,
          onTap: _payslipStaffType == 'VACATAIRE'
              ? () {}
              : () {
                  setState(() => _payslipStaffType = 'VACATAIRE');
                  _load();
                },
        ),
      ],
    );
  }

  // ════════════════════════════════════════════════════════════════════════
  // Sous-onglet « Vacataires » (VacatairesView — staffType VACATAIRE).
  // ════════════════════════════════════════════════════════════════════════
  Widget _buildPayslipsTab({required bool isVacataires}) {
    return _loaderWrap(
      RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: <Widget>[
            HrSectionHeader(
              title: isVacataires
                  ? 'État des vacataires'
                  : 'États de paiement — permanents',
            ),
            if (isVacataires)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  'Les vacataires sont les prestataires et le personnel non déclaré '
                  'à la CNSS (règle fiscale PERMANENT / VACATAIRE du serveur).',
                  style: const TextStyle(
                      fontSize: 10.5, color: HelmPalette.graphite500, height: 1.5),
                ),
              ),
            _buildPeriodControls(),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Expanded(
                  child: _CnssOutlinedButton(
                    label: 'Générer (vacataires)',
                    icon: Icons.bolt_outlined,
                    onTap: () {
                      setState(() => _payslipStaffType = 'VACATAIRE');
                      _generatePayslips();
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _CnssOutlinedButton(
                    label: 'Export Excel',
                    icon: Icons.table_view_outlined,
                    onTap: _exportPayslipsExcel,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_payslips.isEmpty)
              const HrEmptyState(
                message:
                    'Aucun état pour cette période — générez les fiches fiscales des '
                    'vacataires puis exportez l\u2019Excel.',
                icon: Icons.request_page_outlined,
              )
            else
              for (int i = 0; i < _payslips.length && i < 60; i++)
                FadeSlideIn(
                  delay: Duration(milliseconds: (i * 25) % 300),
                  child: _PayslipTile(_payslips[i]),
                ),
          ],
        ),
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════════════
  // Sous-onglet « Fiche » — ⭐ 2026-12-14 (parité web ReportHeader.tsx) :
  // page de garde + fiches R1-R4 ÉDITABLES (avant : lecture seule).
  // ════════════════════════════════════════════════════════════════════════
  Widget _buildFicheTab() {
    return _loaderWrap(
      RefreshIndicator(
        onRefresh: _load,
        child: _FicheEditor(
          key: ValueKey<String>('fiche-${_reportHeader.hashCode}'),
          yearId: hrAcademicYearId(ref) ?? '',
          initialData: _reportHeader,
          onChanged: _load,
        ),
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════════════
  // Sous-onglet « CNSS » — CNSS trimestrielle (taxes) + CNSS mensuelle
  // (contenu existant conservé : déclarations, barèmes, exports).
  // ════════════════════════════════════════════════════════════════════════
  Widget _buildCnssTab() {
    return _loaderWrap(
      RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: <Widget>[
            HrSectionHeader(title: 'CNSS trimestrielle (fiscale)'),
            _DeclGenerateBar(
              label: 'Générer la déclaration trimestrielle',
              period: _period,
              onPeriod: _pickPeriod,
              onGenerate: _generateCnssQuarterly,
            ),
            const SizedBox(height: 8),
            if (_cnssQuarterly.isEmpty)
              const HrEmptyState(
                message:
                    'Aucune déclaration CNSS trimestrielle — générez-la depuis la paie '
                    'du trimestre (sync automatique à l\u2019ouverture).',
                icon: Icons.account_balance_outlined,
              )
            else
              for (final HrTaxDeclRow d in _cnssQuarterly)
                _TaxDeclTile(
                  d: d,
                  amountLabel: 'Cotisation totale',
                  onPdf: () => _declPdf(d, 'Déclaration CNSS trimestrielle'),
                  onSubmit: () => _submitDecl(d),
                  onPaid: () => _markPaid(d),
                ),

            const SizedBox(height: 16),

            // ── CNSS mensuelle (contenu existant conservé) ──
            HrSectionHeader(title: 'Barèmes actifs (CNSS mensuelle)'),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: _rates == null
                  ? const Text(
                      'Aucun barème CNSS actif — configurez les taux depuis le '
                      'module RH > CNSS du web.',
                      style: TextStyle(
                          fontSize: 11.5, color: HelmPalette.graphite500),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(_rateLine('pensionRate', 'Pension')),
                        Text(_rateLine('riskRate', 'Risques professionnels')),
                        Text(_rateLine('familyRate', 'Prestations familiales')),
                        Text(_rateLine('employerRate', 'Part employeur')),
                        Text(_rateLine('employeeRate', 'Part salarié')),
                      ],
                    ),
            ),
            const SizedBox(height: 12),
            FadeSlideIn(
              child: _CnssOutlinedButton(
                label: 'Export Excel CNSS',
                icon: Icons.table_view_outlined,
                onTap: _exportCsv,
              ),
            ),
            if (_summary != null) ...<Widget>[
              const SizedBox(height: 10),
              FadeSlideIn(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: HelmPalette.navySite.withValues(alpha: 0.04),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                        color: HelmPalette.navySite.withValues(alpha: 0.12)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Salariés déclarés : ${_summary!.declaredCount}'
                        '${_summary!.frequencyLabel != null ? ' · Fréquence ${_summary!.frequencyLabel}' : ''}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite900,
                        ),
                      ),
                      if (_summary!.nextDueDate != null)
                        Text(
                          'Prochaine échéance : ${hrDate(_summary!.nextDueDate)}',
                          style: const TextStyle(
                              fontSize: 10, color: HelmPalette.graphite500),
                        ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            HrSectionHeader(title: 'Déclarations mensuelles'),
            if (_declarations.isEmpty)
              const HrEmptyState(
                message:
                    'Aucune déclaration CNSS mensuelle — créez la déclaration d\u2019un '
                    'mois depuis le module Paie ; les montants se synchronisent '
                    'automatiquement.',
                icon: Icons.account_balance_outlined,
              )
            else
              for (int i = 0; i < _declarations.length; i++)
                FadeSlideIn(
                  delay: Duration(milliseconds: (i * 30) % 300),
                  child: _LegacyCnssTile(
                    d: _declarations[i],
                    onFinalize: () => _finalizeLegacy(_declarations[i]),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  String _rateLine(String key, String label) {
    final dynamic v = _rates?[key];
    if (v is num) return '$label : ${v.toStringAsFixed(1)} %';
    return '$label : —';
  }

  // ── Finalisation d'une déclaration mensuelle (conservé) ──
  Future<void> _finalizeLegacy(HrCnssDeclaration d) async {
    final bool ok = await hrConfirm(
      context,
      title: 'Finaliser la déclaration',
      message:
          'La déclaration ${d.periodLabel ?? ''} sera verrouillée et prête à '
          'être transmise à la CNSS.',
      confirmLabel: 'Finaliser',
    );
    if (!ok) return;
    try {
      await _repo!.finalizeCnssDeclaration(hrTenantId(ref) ?? '', d.id,
          status: 'SUBMITTED');
      if (mounted) hrToast(context, 'Déclaration finalisée.');
      _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors de la finalisation.', error: true);
    }
  }

  // ════════════════════════════════════════════════════════════════════════
  // Sous-onglets « IRPP » / « VPS » — déclaration IST (data.irpp / data.vps).
  // ════════════════════════════════════════════════════════════════════════
  Widget _buildIstDeclTab({required String kind}) {
    final bool isVps = kind == 'vps';
    final String label = isVps ? 'VPS — Versement Préventif à la Source' : 'IRPP — Impôt sur le Revenu';
    return _loaderWrap(
      RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: <Widget>[
            HrSectionHeader(title: label),
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                isVps
                    ? 'La VPS est portée par la déclaration IST du mois (taux des '
                        'paramètres fiscaux) — miroir web VpsDeclarationView.'
                    : 'L\u2019IRPP est la somme des ITS retenus sur les lignes de paie du '
                        'mois (barème progressif par statut contractuel) — miroir web '
                        'IrppDeclarationView.',
                style: const TextStyle(
                    fontSize: 10.5, color: HelmPalette.graphite500, height: 1.5),
              ),
            ),
            _DeclGenerateBar(
              label: isVps ? 'Générer la déclaration VPS' : 'Générer la déclaration IRPP',
              period: _period,
              onPeriod: _pickPeriod,
              onGenerate: () => _generateIst(forVps: isVps),
            ),
            const SizedBox(height: 10),
            if (_istDecls.isEmpty)
              const HrEmptyState(
                message:
                    'Aucune déclaration IST générée — lancez la génération du mois '
                    '(les données proviennent de la paie calculée).',
                icon: Icons.receipt_long_outlined,
              )
            else
              for (final HrTaxDeclRow d in _istDecls)
                _IstDeclTile(
                  d: d,
                  kind: kind,
                  onPdf: () => _declPdf(d, isVps ? 'Déclaration VPS (IST)' : 'Déclaration IRPP (IST)'),
                  onSubmit: () => _submitDecl(d),
                  onPaid: () => _markPaid(d),
                ),
          ],
        ),
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════════════
  // Sous-onglet « AIB » (AibDeclarationView web).
  // ════════════════════════════════════════════════════════════════════════
  Widget _buildAibTab() {
    return _loaderWrap(
      RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: <Widget>[
            HrSectionHeader(title: 'AIB — Avis d\u2019Imposition à la Base'),
            _DeclGenerateBar(
              label: 'Générer la déclaration AIB',
              period: _period,
              onPeriod: _pickPeriod,
              onGenerate: _generateAib,
            ),
            const SizedBox(height: 10),
            if (_aibDecls.isEmpty)
              const HrEmptyState(
                message:
                    'Aucune déclaration AIB générée — lancez la génération du mois '
                    '(bases achats / prestations à zéro par défaut).',
                icon: Icons.receipt_outlined,
              )
            else
              for (final HrTaxDeclRow d in _aibDecls)
                _TaxDeclTile(
                  d: d,
                  amountLabel: 'Montant AIB',
                  onPdf: () => _declPdf(d, 'Déclaration AIB'),
                  onSubmit: () => _submitDecl(d),
                  onPaid: () => _markPaid(d),
                ),
          ],
        ),
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════════════
  // Sous-onglet « États financiers » (FinancialStatements web — 4 états +
  // exports Excel/PDF conservés).
  // ════════════════════════════════════════════════════════════════════════
  Widget _buildFinancialTab() {
    return _loaderWrap(
      RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: <Widget>[
            HrSectionHeader(title: 'États financiers SYSCOHADA'),
            _finSubChips(),
            if (_finSubTab != 'notes') ...<Widget>[
            for (final ({String value, String label}) t in kStatementTypes)
              FadeSlideIn(
                child: Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: HelmPalette.borderLight),
                  ),
                  child: Row(
                    children: <Widget>[
                      const Icon(Icons.description_outlined,
                          size: 15, color: HelmPalette.navySite),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          t.label,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite900,
                          ),
                        ),
                      ),
                      HrActionChip(
                          label: 'Excel',
                          icon: Icons.table_view_outlined,
                          onTap: () => _exportStatementExcel(t.value)),
                      const SizedBox(width: 4),
                      HrActionChip(
                          label: 'PDF',
                          icon: Icons.picture_as_pdf_outlined,
                          onTap: () => _exportStatementPdf(t.value)),
                    ],
                  ),
                ),
              ),
            ] else
              _NotesAnnexesView(
                yearId: hrAcademicYearId(ref) ?? '',
              ),
          ],
        ),
      ),
    );
  }

  /// Sous-navigation « Bilan / CR / TFT » | « Notes annexes (36) » — miroir
  /// des FINANCIAL_SUBTABS du web (cnss/page.tsx L61-64).
  Widget _finSubChips() {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: HelmPalette.mist,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          for (final (String id, String label) in const <(String, String)>[
            ('statements', 'Bilan / CR / TFT'),
            ('notes', 'Notes annexes (36)'),
          ])
            Expanded(
              child: GestureDetector(
                onTap: () => setState(() => _finSubTab = id),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  decoration: BoxDecoration(
                    color: _finSubTab == id ? HelmPalette.navySite : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: _finSubTab == id
                          ? Colors.white
                          : HelmPalette.graphite500,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════════════
  // Sous-onglet « Toutes déclarations » (TaxDeclarations web — workflow
  // Générer → Soumettre → Marquer payée).
  // ════════════════════════════════════════════════════════════════════════
  Widget _buildAllDeclarationsTab() {
    return _loaderWrap(
      RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: <Widget>[
            HrSectionHeader(
              title: 'Toutes déclarations',
              trailing: Text(
                '${_allDecls.length} déclaration(s)',
                style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
              ),
            ),
            if (_allDecls.isEmpty)
              const HrEmptyState(
                message:
                    'Aucune déclaration fiscale — les déclarations IST/IRPP-VPS, CNSS '
                    'et AIB sont générées depuis la paie puis suivies ici.',
                icon: Icons.account_balance_outlined,
              )
            else
              for (final HrTaxDeclRow d in _allDecls)
                _TaxDeclTile(
                  d: d,
                  amountLabel: 'Montant dû',
                  onPdf: () => _declPdf(d, 'Déclaration ${d.type}'),
                  onSubmit: () => _submitDecl(d),
                  onPaid: () => _markPaid(d),
                ),
          ],
        ),
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════════════
  // Sous-onglet « Paramètres » — barèmes fiscaux (éditables, miroir
  // TaxSettingsPanel web).
  // ════════════════════════════════════════════════════════════════════════
  Widget _buildSettingsTab() {
    final Map<String, dynamic> ts = _taxSettings ?? const <String, dynamic>{};
    return _loaderWrap(
      RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: <Widget>[
            HrSectionHeader(title: 'Paramètres fiscaux'),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: ts.isEmpty
                  ? const Text(
                      'Aucun paramètre fiscal — ouvrez la feuille d\u2019édition pour '
                      'initialiser les barèmes.',
                      style: TextStyle(
                          fontSize: 11.5, color: HelmPalette.graphite500),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'CNSS — Cotisations sécurité sociale',
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                            color: HelmPalette.graphite500,
                            letterSpacing: 1.1,
                          ),
                        ),
                        HrInfoRow(
                            label: 'Familiales',
                            value: _pct(ts['cnssFamilialesRate'])),
                        HrInfoRow(
                            label: 'Risques pro.',
                            value: _pct(ts['cnssRisquesRate'])),
                        HrInfoRow(
                            label: 'Vieillesse',
                            value: _pct(ts['cnssVieillesseRate'])),
                        HrInfoRow(
                            label: 'Part patronale',
                            value: _pct(ts['cnssPatronaleRate'])),
                        HrInfoRow(
                            label: 'Part ouvrière',
                            value: _pct(ts['cnssOuvriereRate'])),
                        const SizedBox(height: 8),
                        Text(
                          'IST — Impôt sur Salaires',
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                            color: HelmPalette.graphite500,
                            letterSpacing: 1.1,
                          ),
                        ),
                        HrInfoRow(label: 'VPS', value: _pct(ts['istVpsRate'])),
                        HrInfoRow(
                            label: 'IRPP',
                            value: _pct(ts['istIrppRate'])),
                        const SizedBox(height: 8),
                        Text(
                          'AIB — Abattement Impôt Bénéfices',
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                            color: HelmPalette.graphite500,
                            letterSpacing: 1.1,
                          ),
                        ),
                        HrInfoRow(
                            label: 'AIB achats',
                            value: _pct(ts['aibAchatsRate'])),
                        HrInfoRow(
                            label: 'AIB prestations',
                            value: _pct(ts['aibPrestationsRate'])),
                        const SizedBox(height: 8),
                        HrInfoRow(
                            label: 'Périodicité IST',
                            value: '${ts['istFrequency'] ?? '—'}'),
                        HrInfoRow(
                            label: 'Périodicité CNSS',
                            value: '${ts['cnssFrequency'] ?? '—'}'),
                        HrInfoRow(
                            label: 'Périodicité AIB',
                            value: '${ts['aibFrequency'] ?? '—'}'),
                      ],
                    ),
            ),
            const SizedBox(height: 12),
            FadeSlideIn(
              child: GradientButton(
                label: 'Modifier les barèmes fiscaux',
                icon: Icons.edit_note_outlined,
                height: 44,
                onPressed: _editTaxSettings,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _pct(dynamic v) {
    if (v == null) return '—';
    final num n = v is num ? v : (num.tryParse('$v') ?? 0);
    return '${n % 1 == 0 ? n.toInt().toString() : n.toStringAsFixed(1)} %';
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Barre de sous-onglets CNSS (11 entrées — miroir MAIN_TABS web).
// ─────────────────────────────────────────────────────────────────────────────
class _CnssSubTabBar extends StatelessWidget {
  const _CnssSubTabBar({required this.active, required this.onSelect});

  final String active;
  final ValueChanged<String> onSelect;

  static const List<({String id, String label, IconData icon})> kSubTabs =
      <({String id, String label, IconData icon})>[
    (id: 'dashboard', label: 'Tableau de bord', icon: Icons.dashboard_outlined),
    (id: 'staff', label: 'Personnel', icon: Icons.people_outline),
    (id: 'fiche', label: 'Fiche', icon: Icons.badge_outlined),
    (id: 'vacataires', label: 'Vacataires', icon: Icons.timelapse_outlined),
    (id: 'cnss', label: 'CNSS', icon: Icons.shield_outlined),
    (id: 'irpp', label: 'IRPP', icon: Icons.percent_outlined),
    (id: 'vps', label: 'VPS', icon: Icons.bar_chart_outlined),
    (id: 'aib', label: 'AIB', icon: Icons.receipt_outlined),
    (id: 'financial', label: 'États financiers', icon: Icons.description_outlined),
    (id: 'declarations', label: 'Toutes déclarations', icon: Icons.account_balance_outlined),
    (id: 'settings', label: 'Paramètres', icon: Icons.settings_outlined),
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
// Bouton contour (exports / actions secondaires du sous-onglet).
// ─────────────────────────────────────────────────────────────────────────────
class _CnssOutlinedButton extends StatelessWidget {
  const _CnssOutlinedButton({
    required this.label,
    required this.icon,
    required this.onTap,
  });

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
            children: <Widget>[
              Icon(icon, size: 16, color: HelmPalette.navySite),
              const SizedBox(width: 6),
              Expanded(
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
// Barre « Générer » commune (période + bouton génération).
// ─────────────────────────────────────────────────────────────────────────────
class _DeclGenerateBar extends StatelessWidget {
  const _DeclGenerateBar({
    required this.label,
    required this.period,
    required this.onPeriod,
    required this.onGenerate,
  });

  final String label;
  final String period;
  final VoidCallback onPeriod;
  final VoidCallback onGenerate;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            onTap: onPeriod,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Icon(Icons.calendar_month, size: 13, color: HelmPalette.navySite),
                  const SizedBox(width: 5),
                  Text(
                    'Période : $period',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.graphite900,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        GradientButton(
          label: label,
          icon: Icons.bolt_outlined,
          height: 44,
          onPressed: onGenerate,
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile de déclaration fiscale générique — statut + workflow
// (Soumettre si DRAFT · Marquer payée si SUBMITTED · PDF si supporté).
// ─────────────────────────────────────────────────────────────────────────────
class _TaxDeclTile extends StatelessWidget {
  const _TaxDeclTile({
    required this.d,
    required this.amountLabel,
    required this.onPdf,
    required this.onSubmit,
    required this.onPaid,
  });

  final HrTaxDeclRow d;
  final String amountLabel;
  final VoidCallback onPdf;
  final VoidCallback onSubmit;
  final VoidCallback onPaid;

  @override
  Widget build(BuildContext context) {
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
                child: const Icon(Icons.account_balance_outlined,
                    size: 15, color: HelmPalette.navySite),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${kTaxTypeLabels[d.type] ?? d.type} — ${d.period ?? 'période —'}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite900,
                      ),
                    ),
                    Text(
                      '$amountLabel : ${hrMoney(d.totalAmount)}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 9.5, color: HelmPalette.graphite500),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              hrBadge(kTaxStatusBadges, d.status),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              if (d.isDraft)
                HrActionChip(
                    label: 'Soumettre',
                    icon: Icons.send_outlined,
                    onTap: onSubmit),
              if (d.isSubmitted)
                HrActionChip(
                    label: 'Marquer payée',
                    icon: Icons.payments_outlined,
                    onTap: onPaid),
              HrActionChip(
                  label: 'PDF de la déclaration',
                  icon: Icons.picture_as_pdf_outlined,
                  onTap: onPdf),
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile de déclaration IST (IRPP / VPS extraits de data).
// ─────────────────────────────────────────────────────────────────────────────
class _IstDeclTile extends StatelessWidget {
  const _IstDeclTile({
    required this.d,
    required this.kind,
    required this.onPdf,
    required this.onSubmit,
    required this.onPaid,
  });

  final HrTaxDeclRow d;
  final String kind;
  final VoidCallback onPdf;
  final VoidCallback onSubmit;
  final VoidCallback onPaid;

  @override
  Widget build(BuildContext context) {
    final bool isVps = kind == 'vps';
    final num amount = isVps ? d.vps : d.irpp;
    final String rateKey = isVps ? 'vpsRate' : 'irppRate';
    final num rate = cN(d.data[rateKey]);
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
                child: Icon(
                  isVps ? Icons.bar_chart_outlined : Icons.percent_outlined,
                  size: 15,
                  color: HelmPalette.navySite,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${isVps ? 'VPS' : 'IRPP'} — ${d.period ?? 'période —'}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite900,
                      ),
                    ),
                    Text(
                      '${isVps ? 'VPS' : 'IRPP'} : ${hrMoney(amount)}'
                      '${rate > 0 ? ' (taux ${rate.toStringAsFixed(1)} %)' : ''}'
                      ' · IST total : ${hrMoney(d.istTotal > 0 ? d.istTotal : d.totalAmount)}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 9.5, color: HelmPalette.graphite500),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              hrBadge(kTaxStatusBadges, d.status),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              if (d.isDraft)
                HrActionChip(
                    label: 'Soumettre',
                    icon: Icons.send_outlined,
                    onTap: onSubmit),
              if (d.isSubmitted)
                HrActionChip(
                    label: 'Marquer payée',
                    icon: Icons.payments_outlined,
                    onTap: onPaid),
              HrActionChip(
                  label: 'PDF de la déclaration',
                  icon: Icons.picture_as_pdf_outlined,
                  onTap: onPdf),
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile de l'annuaire fiscal (PERMANENT / VACATAIRE + n° CNSS).
// ─────────────────────────────────────────────────────────────────────────────
class _StaffFiscalTile extends StatelessWidget {
  const _StaffFiscalTile(this.row);

  final HrStaffFiscalRow row;

  @override
  Widget build(BuildContext context) {
    final bool permanent = row.isPermanent;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: permanent
                  ? const Color(0xFFEFF6FF)
                  : const Color(0xFFF3E8FF),
              shape: BoxShape.circle,
            ),
            child: Icon(
              permanent ? Icons.badge_outlined : Icons.timelapse_outlined,
              size: 14,
              color: permanent ? HelmPalette.navy700 : const Color(0xFF6D28D9),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  row.displayName ?? 'Personnel',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  [
                    row.position,
                    row.matricule,
                    row.cnssNumber != null && row.cnssNumber!.isNotEmpty
                        ? 'CNSS ${row.cnssNumber}'
                        : 'Sans n° CNSS',
                    'Salaire ${hrMoney(row.salary)}',
                  ].join(' · '),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          HrStatusBadge(
            label: permanent ? 'PERMANENT' : 'VACATAIRE',
            bg: permanent
                ? const Color(0xFFDBEAFE)
                : const Color(0xFFF3E8FF),
            fg: permanent ? HelmPalette.navy800 : const Color(0xFF6D28D9),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile d'état de paiement / fiche fiscale.
// ─────────────────────────────────────────────────────────────────────────────
class _PayslipTile extends StatelessWidget {
  const _PayslipTile(this.row);

  final HrPayslipRow row;

  @override
  Widget build(BuildContext context) {
    final bool isEp = (row.documentType ?? '').toUpperCase() == 'ETAT_DE_PAIEMENT';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: isEp
                  ? const Color(0xFFFEF3C7)
                  : HelmPalette.navySite.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              isEp ? Icons.request_page_outlined : Icons.description_outlined,
              size: 15,
              color: isEp ? const Color(0xFFB45309) : HelmPalette.navySite,
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  row.staffName ?? 'Personnel',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  '${row.period ?? '—'} · Brut ${hrMoney(row.salaireBrut)}'
                  ' · CNSS ${hrMoney(row.cnssOuvriere + row.cnssPatronale)}'
                  ' · IRPP ${hrMoney(row.irpp)}'
                  ' · Net ${hrMoney(row.netAPayer)}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          HrStatusBadge(
            label: isEp ? 'EP' : 'FP',
            bg: isEp
                ? const Color(0xFFFEF3C7)
                : const Color(0xFFDBEAFE),
            fg: isEp ? const Color(0xFF92400E) : HelmPalette.navy800,
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile de déclaration CNSS mensuelle (contenu existant conservé).
// ─────────────────────────────────────────────────────────────────────────────
class _LegacyCnssTile extends StatelessWidget {
  const _LegacyCnssTile({required this.d, required this.onFinalize});

  final HrCnssDeclaration d;
  final VoidCallback onFinalize;

  @override
  Widget build(BuildContext context) {
    final bool canFinalize =
        d.status.toUpperCase() == 'DRAFT' || d.status.toUpperCase() == 'GENERATED';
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
            decoration: BoxDecoration(
              color: HelmPalette.navySite.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(Icons.account_balance_outlined,
                size: 15, color: HelmPalette.navySite),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  d.periodLabel ?? 'Déclaration CNSS',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  '${d.employeesCount} salarié(s) · Base ${hrMoney(d.base)} · '
                  'Employeur ${hrMoney(d.employerShare)}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
                if (canFinalize)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: HrActionChip(
                        label: 'Finaliser',
                        icon: Icons.check_circle_outline,
                        onTap: onFinalize),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          hrBadge(kCnssStatusBadges, d.status.toUpperCase()),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sélecteur de période YYYY-MM (feuille).
// ─────────────────────────────────────────────────────────────────────────────
class _PeriodPickerSheet extends StatefulWidget {
  const _PeriodPickerSheet({
    required this.periods,
    required this.current,
    required this.onPick,
  });

  final List<String> periods;
  final String current;
  final ValueChanged<String> onPick;

  @override
  State<_PeriodPickerSheet> createState() => _PeriodPickerSheetState();
}

class _PeriodPickerSheetState extends State<_PeriodPickerSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final List<String> filtered = widget.periods
        .where((String p) => p.contains(_query.trim()))
        .toList();
    return HrSheetShell(
      title: 'Choisir la période',
      subtitle: 'Mois de paie (AAAA-MM) des déclarations et états',
      submitLabel: 'Fermer',
      submitIcon: Icons.close,
      loading: false,
      onSubmit: () => Navigator.of(context).pop(),
      children: <Widget>[
        TextField(
          onChanged: (String v) => setState(() => _query = v),
          decoration: InputDecoration(
            hintText: 'Ex. : ${widget.current} — filtrer…',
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
        SizedBox(
          height: 320,
          child: ListView(
            children: <Widget>[
              for (final String p in filtered)
                ListTile(
                  dense: true,
                  leading: Icon(
                    p == widget.current
                        ? Icons.check_circle
                        : Icons.calendar_month,
                    size: 16,
                    color: p == widget.current
                        ? const Color(0xFF166534)
                        : HelmPalette.graphite500,
                  ),
                  title: Text(
                    p,
                    style: const TextStyle(
                        fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                  onTap: () {
                    Navigator.of(context).pop();
                    widget.onPick(p);
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « barèmes fiscaux » (PUT /hr/taxes/settings — miroir
// TaxSettingsPanel : CNSS, IST/VPS/IRPP, AIB + périodicités).
// ─────────────────────────────────────────────────────────────────────────────
class _TaxSettingsSheet extends StatefulWidget {
  const _TaxSettingsSheet({required this.settings, required this.onSubmit});

  final Map<String, dynamic>? settings;
  final Future<void> Function(Map<String, dynamic> patch) onSubmit;

  @override
  State<_TaxSettingsSheet> createState() => _TaxSettingsSheetState();
}

class _TaxSettingsSheetState extends State<_TaxSettingsSheet> {
  static const List<String> kRateKeys = <String>[
    'cnssFamilialesRate',
    'cnssRisquesRate',
    'cnssVieillesseRate',
    'cnssPatronaleRate',
    'cnssOuvriereRate',
    'istVpsRate',
    'istIrppRate',
    'aibAchatsRate',
    'aibPrestationsRate',
  ];

  static const Map<String, String> kRateLabels = <String, String>{
    'cnssFamilialesRate': 'Cotisations familiales (%)',
    'cnssRisquesRate': 'Risques professionnels (%)',
    'cnssVieillesseRate': 'Assurance vieillesse (%)',
    'cnssPatronaleRate': 'Part patronale (%)',
    'cnssOuvriereRate': 'Part ouvrière (%)',
    'istVpsRate': 'VPS — Versement patronal (%)',
    'istIrppRate': 'IRPP (%) — 0 = calcul auto barème',
    'aibAchatsRate': 'AIB sur achats marchandises (%)',
    'aibPrestationsRate': 'AIB sur prestations services (%)',
  };

  late final Map<String, TextEditingController> _controllers =
      <String, TextEditingController>{
    for (final String k in kRateKeys)
      k: TextEditingController(
        text: widget.settings?[k] == null ? '' : '${widget.settings![k]}',
      ),
  };

  late final TextEditingController _istFreq = TextEditingController(
      text: '${widget.settings?['istFrequency'] ?? 'MENSUELLE'}');
  late final TextEditingController _cnssFreq = TextEditingController(
      text: '${widget.settings?['cnssFrequency'] ?? 'TRIMESTRIELLE'}');
  late final TextEditingController _aibFreq = TextEditingController(
      text: '${widget.settings?['aibFrequency'] ?? 'MENSUELLE'}');
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final Map<String, dynamic> patch = <String, dynamic>{
        for (final String k in kRateKeys)
          if (_controllers[k]!.text.trim().isNotEmpty)
            k: num.tryParse(_controllers[k]!.text.trim().replaceAll(',', '.')) ?? 0,
        'istFrequency': _istFreq.text.trim(),
        'cnssFrequency': _cnssFreq.text.trim(),
        'aibFrequency': _aibFreq.text.trim(),
      };
      await widget.onSubmit(patch);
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
          _error = 'Erreur lors de l\u2019enregistrement des barèmes.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Barèmes fiscaux',
      subtitle: 'CNSS · IST (VPS / IRPP) · AIB — taux appliqués aux déclarations',
      submitLabel: 'Enregistrer les barèmes',
      submitIcon: Icons.save_outlined,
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
        for (final String k in kRateKeys)
          HrField(
            label: kRateLabels[k] ?? k,
            controller: _controllers[k]!,
            keyboardType: TextInputType.number,
          ),
        HrField(label: 'Périodicité IST', controller: _istFreq, hint: 'MENSUELLE'),
        HrField(label: 'Périodicité CNSS', controller: _cnssFreq, hint: 'TRIMESTRIELLE'),
        HrField(label: 'Périodicité AIB', controller: _aibFreq, hint: 'MENSUELLE'),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ⭐ 2026-12-14 — Fiche ÉDITABLE (page de garde + R1-R4) — miroir du
// ReportHeader.tsx web : 5 sections, PUT /hr/taxes/report-header.
// ═══════════════════════════════════════════════════════════════════════════

class _FicheEditor extends ConsumerStatefulWidget {
  const _FicheEditor({
    super.key,
    required this.yearId,
    required this.initialData,
    required this.onChanged,
  });

  final String yearId;
  final Map<String, dynamic>? initialData;
  final VoidCallback onChanged;

  @override
  ConsumerState<_FicheEditor> createState() => _FicheEditorState();
}

class _FicheEditorState extends ConsumerState<_FicheEditor> {
  HrCnssApi? _apiRef;
  HrCnssApi get _api => _apiRef ??= HrCnssApi(ref.read(apiClientProvider).dio);

  String _section = 'garde';
  bool _saving = false;
  final Map<String, TextEditingController> _c =
      <String, TextEditingController>{};
  final Set<String> _jsonWarn = <String>{};

  static const List<(String, String)> _sections = <(String, String)>[
    ('garde', 'Page de garde'),
    ('r1', 'R1 — Identification'),
    ('r2', 'R2 — Activité'),
    ('r3', 'R3 — Dirigeants'),
    ('r4', 'R4 — Notes applicables'),
  ];

  // Champs numériques (cast int/double à l'enregistrement — miroir web :
  // parseInt / parseFloat).
  static const Map<String, bool> _numeric = <String, bool>{
    'dureeExerciceMois': false,
    'nombreEmployes': false,
    'nbEtablissementsPays': false,
    'nbEtablissementsHorsPays': false,
    'nbSalaries': false,
    'chiffreAffaires': true,
  };

  // Champs JSON (listes) — zones multi-lignes, comme le web (textarea JSON).
  static const List<String> _jsonFields = <String>[
    'dirigeants',
    'membresConseil',
    'commissairesComptes',
    'notesApplicables',
  ];

  @override
  void initState() {
    super.initState();
    _seed();
  }

  @override
  void dispose() {
    for (final TextEditingController c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _seed() {
    final Map<String, dynamic> d =
        widget.initialData ?? const <String, dynamic>{};
    final Set<String> fields =
        _sectionFields.values.expand((final List<String> l) => l).toSet();
    for (final String f in fields) {
      _c[f] = TextEditingController(text: _textOf(f, d[f]));
    }
  }

  String _textOf(String field, dynamic v) {
    if (v == null) return '';
    if (_jsonFields.contains(field)) {
      try {
        return const JsonEncoder.withIndent('  ').convert(v);
      } catch (_) {
        return '$v';
      }
    }
    return '$v';
  }

  dynamic _valueOf(String field) {
    final String raw = _c[field]!.text.trim();
    if (_jsonFields.contains(field)) {
      if (raw.isEmpty) return const <dynamic>[];
      try {
        return jsonDecode(raw);
      } catch (_) {
        _jsonWarn.add(field);
        return widget.initialData?[field]; // valeur inchangée (web : try/catch)
      }
    }
    if (_numeric.containsKey(field)) {
      final num? n = num.tryParse(raw.replaceAll(RegExp(r'\s'), ''));
      if (n == null) return 0;
      return _numeric[field]! ? n.toDouble() : n.toInt();
    }
    return raw;
  }

  Future<void> _save() async {
    if (_saving || widget.yearId.isEmpty) return;
    setState(() => _saving = true);
    try {
      final Map<String, dynamic> data = <String, dynamic>{
        for (final String f in _c.keys) f: _valueOf(f),
      };
      await _api.updateReportHeader(widget.yearId, data);
      if (!mounted) return;
      setState(_jsonWarn.clear);
      hrToast(context, 'Fiche enregistrée — utilisée par les PDF et exports.');
      widget.onChanged();
    } catch (e) {
      if (mounted) {
        hrToast(context,
            e is ApiException ? e.message : 'Enregistrement impossible. Réessayez.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: <Widget>[
        HrSectionHeader(title: 'Fiche des états financiers (R1-R4)'),
        SizedBox(
          height: 34,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _sections.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (BuildContext ctx, int i) {
              final bool active = _sections[i].$1 == _section;
              return GestureDetector(
                onTap: () => setState(() => _section = _sections[i].$1),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: active ? HelmPalette.navySite : Colors.white,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                        color: active
                            ? HelmPalette.navySite
                            : HelmPalette.borderLight),
                  ),
                  child: Text(
                    _sections[i].$2,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: active ? Colors.white : HelmPalette.graphite500,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              ..._sectionFields[_section]!.map(
                (final String f) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: HrField(
                    label: _labels[f] ?? f,
                    controller: _c[f]!,
                    maxLines: _jsonFields.contains(f) ? 5 : 1,
                    keyboardType: _numeric.containsKey(f)
                        ? TextInputType.number
                        : TextInputType.text,
                  ),
                ),
              ),
              if (_jsonWarn.isNotEmpty)
                Text(
                  'JSON invalide pour : ${_jsonWarn.join(', ')} — valeur(s) '
                  'précédente(s) conservée(s).',
                  style: const TextStyle(
                      fontSize: 10.5, color: HelmPalette.crimson600),
                ),
              const SizedBox(height: 4),
              FilledButton.icon(
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.save_outlined, size: 16),
                label: Text(_saving ? 'Enregistrement…' : 'Enregistrer',
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                style: FilledButton.styleFrom(
                  backgroundColor: HelmPalette.navySite,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 11),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static const Map<String, List<String>> _sectionFields =
      <String, List<String>>{
    'garde': <String>[
      'centreDepot',
      'denominationSociale',
      'sigleUsuel',
      'exerciceClosLe',
      'dureeExerciceMois',
    ],
    'r1': <String>[
      'adresse',
      'numeroIF',
      'greffe',
      'numeroRC',
      'numeroCCSS',
      'numeroTelephone',
      'adresseGeoComplete',
      'formeJuridique',
      'capitalSocial',
      'nombreEmployes',
      'referentielBancaire',
    ],
    'r2': <String>[
      'regimeFiscal',
      'paysSiegeSocial',
      'nbEtablissementsPays',
      'nbEtablissementsHorsPays',
      'premiereAnneeExercice',
      'activiteDesignation',
      'activiteLocalisation',
      'nbSalaries',
      'chiffreAffaires',
      'partsMarche',
      'exportations',
    ],
    'r3': <String>['dirigeants', 'membresConseil', 'commissairesComptes'],
    'r4': <String>['notesApplicables'],
  };

  static const Map<String, String> _labels = <String, String>{
    'centreDepot': 'Centre de dépôt',
    'denominationSociale': 'Dénomination sociale',
    'sigleUsuel': 'Sigle usuel',
    'exerciceClosLe': 'Exercice clos le (ex. 31 décembre 2026)',
    'dureeExerciceMois': 'Durée exercice (mois)',
    'adresse': 'Adresse',
    'numeroIF': 'N° identification fiscale (IFU)',
    'greffe': 'Greffe',
    'numeroRC': 'N° Registre du commerce (RC)',
    'numeroCCSS': 'N° Caisse sociale (CCSS)',
    'numeroTelephone': 'N° Téléphone',
    'adresseGeoComplete': 'Adresse géographique complète',
    'formeJuridique': 'Forme juridique',
    'capitalSocial': 'Capital social',
    'nombreEmployes': 'Nombre d\u2019employés',
    'referentielBancaire': 'Référentiel bancaire',
    'regimeFiscal': 'Régime fiscal',
    'paysSiegeSocial': 'Pays du siège social',
    'nbEtablissementsPays': 'Nb établissements dans le pays',
    'nbEtablissementsHorsPays': 'Nb établissements hors pays',
    'premiereAnneeExercice': '1ère année d\u2019exercice',
    'activiteDesignation': 'Désignation de l\u2019activité',
    'activiteLocalisation': 'Localisation de l\u2019activité',
    'nbSalaries': 'Nombre de salariés',
    'chiffreAffaires': 'Chiffre d\u2019affaires',
    'partsMarche': 'Parts de marché',
    'exportations': 'Exportations',
    'dirigeants': 'Dirigeants (JSON : nom, prénoms, qualité, N° IF, adresse)',
    'membresConseil': 'Membres du Conseil d\u2019Administration (JSON)',
    'commissairesComptes': 'Commissaires aux comptes (JSON)',
    'notesApplicables': 'Notes applicables (JSON — liste des notes)',
  };
}

// ═══════════════════════════════════════════════════════════════════════════
// ⭐ 2026-12-14 — Notes annexes SYSCOHADA (36) — miroir FinancialNotes.tsx :
// sélecteur NOTE 1…36 (tri numérique), lignes éditables Montant N / N-1
// (PUT /hr/taxes/financial-notes/:id). Colonnes custom (metadata) :
// lecture seule — identique au web (DTO serveur : amountN + amountN1).
// ═══════════════════════════════════════════════════════════════════════════

class _NotesAnnexesView extends ConsumerStatefulWidget {
  const _NotesAnnexesView({required this.yearId});

  final String yearId;

  @override
  ConsumerState<_NotesAnnexesView> createState() => _NotesAnnexesViewState();
}

class _NotesAnnexesViewState extends ConsumerState<_NotesAnnexesView> {
  HrCnssApi? _apiRef;
  HrCnssApi get _api => _apiRef ??= HrCnssApi(ref.read(apiClientProvider).dio);

  bool _loading = true;
  List<Map<String, dynamic>> _notes = const <Map<String, dynamic>>[];
  String _code = '';
  // Éditions en cours : lineId → {amountN, amountN1}.
  final Map<String, Map<String, num>> _edits = <String, Map<String, num>>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.yearId.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    try {
      final List<Map<String, dynamic>> rows =
          await _api.financialNotes(widget.yearId);
      if (!mounted) return;
      setState(() {
        _notes = rows;
        _loading = false;
        if (_code.isEmpty && _codes.isNotEmpty) _code = _codes.first;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<String> get _codes {
    final List<String> all = _notes
        .map((final Map<String, dynamic> n) => '${n['noteCode'] ?? ''}')
        .where((final String s) => s.isNotEmpty)
        .toSet()
        .toList();
    int numOf(String s) =>
        int.tryParse(s.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    all.sort((final String a, final String b) {
      final int d = numOf(a) - numOf(b);
      return d != 0 ? d : a.compareTo(b);
    });
    return all;
  }

  List<Map<String, dynamic>> _linesOf(String code) {
    final List<Map<String, dynamic>> lines = _notes
        .where(
            (final Map<String, dynamic> n) => '${n['noteCode'] ?? ''}' == code)
        .toList();
    lines.sort((final Map<String, dynamic> a, final Map<String, dynamic> b) {
      final num sa = num.tryParse('${a['sortOrder'] ?? 0}') ?? 0;
      final num sb = num.tryParse('${b['sortOrder'] ?? 0}') ?? 0;
      return sa.compareTo(sb);
    });
    return lines;
  }

  String get _currentTitle {
    final List<Map<String, dynamic>> lines = _linesOf(_code);
    return lines.isEmpty ? '' : '${lines.first['noteTitle'] ?? ''}';
  }

  List<String> _customColumns(Map<String, dynamic> line) {
    final dynamic meta = line['metadata'];
    if (meta is! Map<String, dynamic>) return const <String>[];
    final dynamic cols = meta['columns'];
    return cols is List
        ? cols.map((final dynamic c) => '$c').toList()
        : const <String>[];
  }

  String _lineId(Map<String, dynamic> line) => '${line['id'] ?? ''}';

  num _cellNum(Map<String, dynamic> line, String key) {
    final dynamic edited = _edits[_lineId(line)]?[key];
    if (edited != null) return edited;
    final num? v = num.tryParse('${line[key] ?? ''}');
    return v ?? 0;
  }

  Future<void> _saveLine(Map<String, dynamic> line) async {
    final String id = _lineId(line);
    final Map<String, num>? e = _edits[id];
    if (e == null || id.isEmpty) return;
    try {
      await _api.updateFinancialNoteLine(id, e['amountN'], e['amountN1']);
      if (!mounted) return;
      hrToast(context, 'Ligne enregistrée.');
      // Optimiste : applique localement puis nettoie le marqueur d'édition.
      line['amountN'] = e['amountN'] ?? 0;
      line['amountN1'] = e['amountN1'] ?? 0;
      setState(() => _edits.remove(id));
    } catch (err) {
      if (mounted) {
        hrToast(context,
            err is ApiException ? err.message : 'Enregistrement impossible.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    if (_codes.isEmpty) {
      return const HrEmptyState(
        message:
            'Notes annexes indisponibles pour cette année — elles sont créées '
            'avec les états financiers (RH > CNSS > États financiers).',
        icon: Icons.article_outlined,
      );
    }
    final List<Map<String, dynamic>> lines = _linesOf(_code);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SizedBox(
          height: 44,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _codes.length,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (BuildContext ctx, int i) {
              final String c = _codes[i];
              final bool active = c == _code;
              final bool hasCols =
                  lines.isNotEmpty && _customColumns(lines.first).isNotEmpty;
              return GestureDetector(
                onTap: () => setState(() => _code = c),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: active ? HelmPalette.navySite : Colors.white,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                        color: active
                            ? HelmPalette.navySite
                            : HelmPalette.borderLight),
                  ),
                  child: Row(
                    children: <Widget>[
                      Text(c,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: active
                                ? Colors.white
                                : HelmPalette.graphite700,
                          )),
                      if (hasCols) const SizedBox(width: 4),
                      if (hasCols)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: HelmPalette.goldSite.withValues(alpha: 0.25),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Text('cols',
                              style: TextStyle(
                                  fontSize: 8, color: HelmPalette.goldText)),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Text(
          _currentTitle.isEmpty ? _code : '$_code — $_currentTitle',
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            color: HelmPalette.graphite900,
          ),
        ),
        const SizedBox(height: 8),
        for (final Map<String, dynamic> line in lines)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _edits[_lineId(line)] != null
                    ? HelmPalette.goldSite
                    : HelmPalette.borderLight,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text('${line['lineLabel'] ?? ''}',
                    style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: HelmPalette.graphite900)),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextFormField(
                        initialValue: _cellNum(line, 'amountN') == 0
                            ? ''
                            : '${_cellNum(line, 'amountN')}',
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Année N',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (final String v) => setState(() {
                          _edits.putIfAbsent(
                              _lineId(line), () => <String, num>{})['amountN'] =
                              num.tryParse(v) ?? 0;
                        }),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextFormField(
                        initialValue: _cellNum(line, 'amountN1') == 0
                            ? ''
                            : '${_cellNum(line, 'amountN1')}',
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Année N-1',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (final String v) => setState(() {
                          _edits.putIfAbsent(
                              _lineId(line), () => <String, num>{})['amountN1'] =
                              num.tryParse(v) ?? 0;
                        }),
                      ),
                    ),
                    const SizedBox(width: 8),
                    // Bouton d'enregistrement — actif seulement quand la
                    // ligne est modifiée (miroir web : Save en dernière colonne).
                    IconButton(
                      onPressed: _edits[_lineId(line)] == null
                          ? null
                          : () => _saveLine(line),
                      icon: Icon(
                        Icons.save_outlined,
                        size: 20,
                        color: _edits[_lineId(line)] != null
                            ? HelmPalette.emeraldDeep
                            : HelmPalette.graphite500,
                      ),
                      tooltip: 'Enregistrer',
                    ),
                  ],
                ),
                if (_customColumns(line).isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Colonnes spécifiques : ${_customColumns(line).join(', ')} '
                      '(saisie depuis le web)',
                      style: const TextStyle(
                          fontSize: 10, color: HelmPalette.graphite500),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

