import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Paie » (PayrollWorkspace + page détail payroll/[id]).
//   • GET  /hr/payroll/periods?tenantId=        — périodes (lots)
//   • GET  /hr/payroll/statistics               — stats annuelles
//   • POST /hr/payroll/periods                  — « Lancer la paie »
//   • GET  /hr/payroll/periods/:id              — lignes par salarié
//   • POST /hr/payroll/periods/:id/generate | /calculate | /validate-all
//   • POST /hr/payroll/items/:id/calculate | /manual-validate
//   • GET  /hr/payroll/items/:id/payslip-pdf    — bulletin de paie PDF
//   • GET  /hr/taxes/export/payslips            — export groupé Excel du mois
// ═══════════════════════════════════════════════════════════════════════════

class HrPayrollTab extends ConsumerStatefulWidget {
  const HrPayrollTab({super.key});

  @override
  ConsumerState<HrPayrollTab> createState() => _HrPayrollTabState();
}

class _HrPayrollTabState extends ConsumerState<HrPayrollTab> {
  HrRepository? _repo;
  bool _loading = true;
  List<HrPayrollPeriod> _periods = const <HrPayrollPeriod>[];
  Map<String, dynamic>? _stats;

  @override
  void initState() {
    super.initState();
    _load();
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
      final List<HrPayrollPeriod> periods =
          await _repo!.payrollPeriods(tenantId);
      final Map<String, dynamic>? stats =
          await _repo!.payrollStatistics(tenantId, yearId ?? '');
      if (!mounted) return;
      setState(() {
        _periods = periods;
        _stats = stats;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  num _statValue(List<String> keys) {
    for (final String k in keys) {
      final dynamic v = _stats?[k];
      if (v is num) return v;
      if (v is String && num.tryParse(v) != null) return num.parse(v);
    }
    return 0;
  }

  // ── « Lancer la paie » : création d'une période mensuelle ──
  Future<void> _openCreatePeriodSheet() async {
    final String? tenantId = hrTenantId(ref);
    if (tenantId == null || _repo == null) return;
    await hrShowSheet(
      context,
      builder: (_) => _PeriodFormSheet(
        yearId: hrAcademicYearId(ref),
        onSubmit: (Map<String, dynamic> payload) async {
          await _repo!.createPayrollPeriod(payload);
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Période de paie créée avec succès.');
          _load();
        },
      ),
    );
  }

  // ── Détail d'une période : lignes + actions ──
  Future<void> _openPeriodDetail(HrPayrollPeriod period) async {
    final String? tenantId = hrTenantId(ref);
    if (tenantId == null || _repo == null) return;
    await hrShowSheet(
      context,
      builder: (_) => _PeriodDetailSheet(
        repo: _repo!,
        tenantId: tenantId,
        yearId: hrAcademicYearId(ref) ?? '',
        periodId: period.id,
        periodLabel: period.label ?? period.periodName ?? 'Période de paie',
        onChanged: _load,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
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
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Statistiques annuelles ──
          Row(
            children: <Widget>[
              Expanded(
                child: HrStatCard(
                  label: 'Masse salariale',
                  value: hrMoney(_statValue(<String>[
                    'totalGross',
                    'totalNet',
                    'grossPayroll',
                    'annualPayroll'
                  ])),
                  icon: Icons.savings_outlined,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'CNSS (2 parts)',
                  value: hrMoney(_statValue(<String>[
                    'totalCnss',
                    'cnssTotal',
                    'totalCnssCharges'
                  ])),
                  icon: Icons.shield_outlined,
                  bg: const Color(0xFFF5F3FF),
                  fg: const Color(0xFF6D28D9),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: HrStatCard(
                  label: 'ITS retenu',
                  value: hrMoney(_statValue(<String>['totalITS', 'itsTotal'])),
                  icon: Icons.receipt_long_outlined,
                  bg: const Color(0xFFFEF3C7),
                  fg: const Color(0xFFB45309),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'Périodes',
                  value: '${_periods.length}',
                  icon: Icons.calendar_month,
                  bg: const Color(0xFFEFF6FF),
                  fg: HelmPalette.navy700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // ── « Lancer la paie » ──
          FadeSlideIn(
            child: GradientButton(
              label: 'Lancer la paie',
              icon: Icons.play_circle_outline,
              height: 44,
              onPressed: _openCreatePeriodSheet,
            ),
          ),
          const SizedBox(height: 14),

          HrSectionHeader(title: 'Périodes de paie'),
          if (_periods.isEmpty)
            const HrEmptyState(
              message:
                  'Aucune période de paie créée — appuyez sur « Lancer la paie » '
                  'pour créer le mois, puis générez et calculez les lignes.',
              icon: Icons.request_quote_outlined,
            )
          else
            for (int i = 0; i < _periods.length; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 40) % 400),
                child: _PeriodTile(
                  _periods[i],
                  onOpen: () => _openPeriodDetail(_periods[i]),
                ),
              ),
        ],
      ),
    );
  }
}

class _PeriodTile extends StatelessWidget {
  const _PeriodTile(this.p, {required this.onOpen});

  final HrPayrollPeriod p;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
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
          children: <Widget>[
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: HelmPalette.navySite.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(9),
              ),
              child: const Icon(Icons.request_quote_outlined,
                  size: 15, color: HelmPalette.navySite),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    p.label ?? p.periodName ?? 'Période de paie',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.graphite900,
                    ),
                  ),
                  Text(
                    '${p.employeesCount} salarié(s) · Net ${hrMoney(p.totalNet)}',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 9.5, color: HelmPalette.graphite500),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            hrBadge(kPayrollStatusBadges, p.status.toUpperCase()),
            const SizedBox(width: 4),
            const Icon(Icons.chevron_right, size: 16, color: HelmPalette.borderInput),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « Lancer la paie » — mois + année (dates dérivées comme le web).
// ─────────────────────────────────────────────────────────────────────────────
class _PeriodFormSheet extends StatefulWidget {
  const _PeriodFormSheet({required this.onSubmit, this.yearId});

  final String? yearId;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_PeriodFormSheet> createState() => _PeriodFormSheetState();
}

class _PeriodFormSheetState extends State<_PeriodFormSheet> {
  final DateTime _now = DateTime.now();
  int _month = DateTime.now().month;
  int _year = DateTime.now().year;
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    if (widget.yearId == null || widget.yearId!.isEmpty) {
      setState(() => _error =
          'Aucune année académique active — sélectionnez votre établissement puis réessayez.');
      return;
    }
    final DateTime start = DateTime(_year, _month, 1);
    final DateTime end = DateTime(_year, _month + 1, 0, 23, 59, 59);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(<String, dynamic>{
        'name': '${kMonthNames[_month - 1]} $_year',
        'month': '$_year-${_month.toString().padLeft(2, '0')}',
        'periodType': 'MONTHLY',
        'startDate': start.toIso8601String(),
        'endDate': end.toIso8601String(),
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
          _error = 'Erreur lors de la création de la période.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<int> years = <int>[
      for (int y = _now.year - 3; y <= _now.year + 1; y++) y
    ];
    return HrSheetShell(
      title: 'Lancer la paie',
      subtitle: 'Créer la période mensuelle — puis générez et calculez les lignes',
      submitLabel: 'Créer la période',
      submitIcon: Icons.play_circle_outline,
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
          label: 'Mois de paie',
          value: '$_month',
          options: <(String, String)>[
            for (int i = 1; i <= 12; i++) ('$i', kMonthNames[i - 1]),
          ],
          onChanged: (String? v) => setState(() => _month = int.tryParse(v ?? '') ?? _month),
        ),
        HrSelectField(
          label: 'Année',
          value: '$_year',
          options: <(String, String)>[
            for (final int y in years) ('$y', '$y'),
          ],
          onChanged: (String? v) => setState(() => _year = int.tryParse(v ?? '') ?? _year),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            'La période couvre ${kMonthNames[_month - 1]} $_year du 1er au dernier jour du mois. '
            'Le lot de paie et les déclarations CNSS/IST se rattachent à ce mois.',
            style: const TextStyle(
              fontSize: 10.5,
              color: HelmPalette.graphite500,
              height: 1.5,
            ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Détail d'une période de paie — lignes par salarié + actions de cycle
// (générer → calculer → tout valider) + bulletin PDF par ligne.
// ─────────────────────────────────────────────────────────────────────────────
class _PeriodDetailSheet extends ConsumerStatefulWidget {
  const _PeriodDetailSheet({
    required this.repo,
    required this.tenantId,
    required this.yearId,
    required this.periodId,
    required this.periodLabel,
    required this.onChanged,
  });

  final HrRepository repo;
  final String tenantId;
  final String yearId;
  final String periodId;
  final String periodLabel;
  final VoidCallback onChanged;

  @override
  ConsumerState<_PeriodDetailSheet> createState() => _PeriodDetailSheetState();
}

class _PeriodDetailSheetState extends ConsumerState<_PeriodDetailSheet> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String _status = 'DRAFT';
  String? _month; // YYYY-MM — export groupé Excel des bulletins
  List<HrPayrollItem> _items = const <HrPayrollItem>[];

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final Map<String, dynamic>? data =
          await widget.repo.payrollPeriod(widget.tenantId, widget.periodId);
      if (!mounted) return;
      final List<Map<String, dynamic>> raw = data?['payrolls'] is List
          ? (data!['payrolls'] as List<dynamic>)
              .whereType<Map<String, dynamic>>()
              .toList()
          : const <Map<String, dynamic>>[];
      setState(() {
        _status = '${data?['status'] ?? 'DRAFT'}';
        _items = raw.map(HrPayrollItem.fromJson).toList();
        _month = _periodMonth(data);
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Impossible de charger les lignes de paie.';
        });
      }
    }
  }

  void _fail(Object e) {
    if (mounted) {
      hrToast(context,
          e is ApiException ? e.message : 'L\'opération a échoué. Réessayez.',
          error: true);
    }
  }

  /// Action de cycle au niveau période, avec confirmation pour les étapes
  /// irréversibles (validation / paiement — comme le web).
  Future<void> _runCycleAction({
    required String confirmTitle,
    required String confirmMessage,
    required Future<Map<String, dynamic>?> Function() action,
    required String successMessage,
  }) async {
    final bool ok = await hrConfirm(
      context,
      title: confirmTitle,
      message: confirmMessage,
      confirmLabel: 'Confirmer',
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) hrToast(context, successMessage);
      await _fetch();
      widget.onChanged();
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _generate() => _runCycleAction(
        confirmTitle: 'Générer les lignes',
        confirmMessage:
            'Une ligne de paie sera créée pour chaque salarié éligible de la période '
            '« ${widget.periodLabel} ».',
        action: () => widget.repo.generatePayrolls(
            widget.tenantId, widget.periodId, widget.yearId),
        successMessage: 'Lignes de paie générées.',
      );

  Future<void> _calculate() => _runCycleAction(
        confirmTitle: 'Calculer la paie',
        confirmMessage:
            'Le moteur fiscal calcule CNSS, ITS et net à payer pour toutes les '
            'lignes de la période « ${widget.periodLabel} ».',
        action: () => widget.repo.calculatePeriod(
            widget.tenantId, widget.periodId, widget.yearId),
        successMessage: 'Calcul de la paie effectué.',
      );

  Future<void> _validateAll() => _runCycleAction(
        confirmTitle: 'Tout valider',
        confirmMessage:
            'Toutes les lignes calculées de « ${widget.periodLabel} » seront '
            'marquées VALIDATED — plus modifiables avant paiement.',
        action: () => widget.repo.validateAllPayrollItems(
            widget.tenantId, widget.periodId, widget.yearId),
        successMessage: 'Lignes de paie validées.',
      );

  /// Action par ligne (calcul / validation manuelle).
  Future<void> _runItemAction(
    HrPayrollItem item, {
    required bool calculate,
  }) async {
    setState(() => _busy = true);
    try {
      if (calculate) {
        await widget.repo.calculatePayrollItem(
            widget.tenantId, item.id, widget.yearId);
        if (mounted) hrToast(context, 'Calcul fiscal effectué.');
      } else {
        await widget.repo.manualValidatePayrollItem(
            widget.tenantId, item.id, widget.yearId);
        if (mounted) hrToast(context, 'Ligne validée.');
      }
      await _fetch();
      widget.onChanged();
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Bulletin de paie PDF (GET items/:id/payslip-pdf — régénère si absent).
  Future<void> _payslipPdf(HrPayrollItem item) async {
    await ExportService.runWithLoader(
      context,
      'Génération du PDF…',
      'Bulletin de paie partagé.',
      () => ExportService.downloadAndShare(
        context,
        ref,
        client: ref.read(apiClientProvider),
        method: 'GET',
        path: '/hr/payroll/items/${item.id}/payslip-pdf',
        query: <String, dynamic>{'tenantId': widget.tenantId},
        fallbackFileName:
            'bulletin-paie-${item.staffName?.replaceAll(' ', '_') ?? 'salarié'}.pdf',
        shareText:
            'Bulletin de paie de ${item.staffName ?? 'salarié'} — ${widget.periodLabel}',
      ),
    );
  }

  /// Mois (YYYY-MM) de la période — réponse GET /hr/payroll/periods/:id
  /// (champ `month`, sinon dérivé de `startDate`). Sert à l'export groupé.
  String? _periodMonth(Map<String, dynamic>? data) {
    final dynamic m = data?['month'];
    if (m is String && m.length >= 7) return m.substring(0, 7);
    final dynamic start = data?['startDate'];
    if (start is String && start.length >= 7) return start.substring(0, 7);
    return null;
  }

  /// Export groupé Excel des bulletins du mois
  /// (GET /hr/taxes/export/payslips?academicYearId=&period=YYYY-MM).
  Future<void> _exportMonthExcel() async {
    final String? month = _month;
    if (month == null || month.isEmpty) return;
    final String? yearId = hrAcademicYearId(ref);
    if (yearId == null || yearId.isEmpty) {
      hrToast(context, 'Aucune année académique active.', error: true);
      return;
    }
    await ExportService.runWithLoader(
      context,
      'Génération du fichier Excel…',
      'Export Excel partagé.',
      () => ExportService.downloadAndShare(
        context,
        ref,
        client: ref.read(apiClientProvider),
        method: 'GET',
        path: '/hr/taxes/export/payslips',
        query: <String, dynamic>{'academicYearId': yearId, 'period': month},
        fallbackFileName: 'paie_$month.xlsx',
        shareText: 'Bulletins de paie — $month (Academia Helm)',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: widget.periodLabel,
      subtitle: '${_items.length} ligne(s) de paie · statut ${_status}',
      submitLabel: 'Fermer',
      submitIcon: Icons.close,
      loading: false,
      onSubmit: () => Navigator.of(context).pop(),
      children: <Widget>[
        if (_loading) ...<Widget>[
          const ShimmerBox(width: double.infinity, height: 120, radius: 14),
        ] else ...<Widget>[
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(_error!,
                  style: const TextStyle(
                      fontSize: 11.5,
                      color: HelmPalette.crimson600,
                      fontWeight: FontWeight.w700)),
            ),
          HrSectionHeader(title: 'Cycle de paie'),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              HrActionChip(
                  label: 'Générer les lignes',
                  icon: Icons.dynamic_feed_outlined,
                  onTap: _busy ? () {} : _generate),
              HrActionChip(
                  label: 'Calculer',
                  icon: Icons.calculate_outlined,
                  onTap: _busy ? () {} : _calculate),
              HrActionChip(
                  label: 'Tout valider',
                  icon: Icons.task_alt_outlined,
                  onTap: _busy ? () {} : _validateAll),
              if (_month != null)
                HrActionChip(
                    label: 'Bulletins (Excel)',
                    icon: Icons.table_view_outlined,
                    onTap: _busy ? () {} : _exportMonthExcel),
            ],
          ),
          const SizedBox(height: 14),
          HrSectionHeader(
            title: 'Salariés',
            trailing: Text(
              '${_items.length}',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),
          if (_items.isEmpty)
            const HrEmptyState(
              message: 'Aucune ligne de paie — lancez « Générer les lignes » '
                  'puis « Calculer ».',
              icon: Icons.badge_outlined,
            )
          else
            for (int i = 0; i < _items.length; i++)
              _ItemTile(
                _items[i],
                busy: _busy,
                onCalculate: () => _runItemAction(_items[i], calculate: true),
                onValidate: () => _runItemAction(_items[i], calculate: false),
                onPayslip: () => _payslipPdf(_items[i]),
              ),
        ],
      ],
    );
  }
}

class _ItemTile extends StatelessWidget {
  const _ItemTile(
    this.item, {
    required this.busy,
    required this.onCalculate,
    required this.onValidate,
    required this.onPayslip,
  });

  final HrPayrollItem item;
  final bool busy;
  final VoidCallback onCalculate;
  final VoidCallback onValidate;
  final VoidCallback onPayslip;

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
            child: const Icon(Icons.badge_outlined,
                size: 15, color: HelmPalette.navySite),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  item.staffName ?? 'Salarié',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  '${item.position ?? '—'} · Net ${hrMoney(item.netSalary)}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    HrActionChip(
                        label: 'Calculer',
                        icon: Icons.calculate_outlined,
                        onTap: busy ? () {} : onCalculate),
                    HrActionChip(
                        label: 'Valider',
                        icon: Icons.check_circle_outline,
                        onTap: busy ? () {} : onValidate),
                    HrActionChip(
                        label: 'Bulletin de paie PDF',
                        icon: Icons.picture_as_pdf_outlined,
                        onTap: busy ? () {} : onPayslip),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          hrBadge(kPayrollStatusBadges, item.status.toUpperCase()),
        ],
      ),
    );
  }
}
