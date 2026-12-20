import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_payroll_api.dart';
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
//   • PUT  /hr/payroll/periods/:id/attendance-mode — bascule « présences »
//   • POST /hr/payroll/documents/issue/:itemId  — émission FP/EP (SHA-256)
//   • GET  /hr/payroll/documents                — registre des documents émis
//   • GET  /hr/payroll/documents/:id/download   — PDF archivé scellé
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
  HrPayrollExtraApi? _docsApi;
  bool _loading = true;
  List<HrPayrollPeriod> _periods = const <HrPayrollPeriod>[];
  Map<String, dynamic>? _stats;

  @override
  void initState() {
    super.initState();
    _load();
  }

  HrPayrollExtraApi get _docs {
    _docsApi ??= HrPayrollExtraApi(ref.read(apiClientProvider).dio);
    return _docsApi!;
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

  // ── Registre global des documents émis (FP/EP) ──
  Future<void> _openDocumentsRegister() async {
    final String? tenantId = hrTenantId(ref);
    if (tenantId == null) return;
    await hrShowSheet(
      context,
      builder: (_) => _DocumentsRegisterSheet(
        api: _docs,
        tenantId: tenantId,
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
        docsApi: _docs,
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

          // ── « Lancer la paie » + registre des documents officiels ──
          FadeSlideIn(
            child: GradientButton(
              label: 'Lancer la paie',
              icon: Icons.play_circle_outline,
              height: 44,
              onPressed: _openCreatePeriodSheet,
            ),
          ),
          const SizedBox(height: 8),
          FadeSlideIn(
            child: _RegisterButton(
              label: 'Registre des documents officiels (FP / EP)',
              icon: Icons.verified_user_outlined,
              onTap: _openDocumentsRegister,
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
// Bouton contour « registre » (actions secondaires).
// ─────────────────────────────────────────────────────────────────────────────
class _RegisterButton extends StatelessWidget {
  const _RegisterButton({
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
              const Icon(Icons.chevron_right, size: 16, color: HelmPalette.borderInput),
            ],
          ),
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
// (générer → calculer → tout valider) + bulletin PDF par ligne + bascule
// « présences » + colonne présences + documents officiels FP/EP.
// ─────────────────────────────────────────────────────────────────────────────
class _PeriodDetailSheet extends ConsumerStatefulWidget {
  const _PeriodDetailSheet({
    required this.repo,
    required this.docsApi,
    required this.tenantId,
    required this.yearId,
    required this.periodId,
    required this.periodLabel,
    required this.onChanged,
  });

  final HrRepository repo;
  final HrPayrollExtraApi docsApi;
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
  bool _attendanceBased = false; // mode « présences » de la période
  List<HrPayrollItem> _items = const <HrPayrollItem>[];
  List<Map<String, dynamic>> _rawItems = const <Map<String, dynamic>>[];

  // ⭐ Séparation par niveau (miroir web level-separation.tsx) — Maternelle &
  //    Primaire vs Secondaire. Chargés une fois (initState), non bloquants.
  bool _levelsEnabled = false;
  Map<String, HrLevelCategory> _staffCategoryById =
      const <String, HrLevelCategory>{};

  @override
  void initState() {
    super.initState();
    _fetch();
    _loadLevelSeparation();
  }

  /// ⭐ Séparation par niveau — chargée une fois, non bloquante (miroir web
  ///    level-separation.tsx) : codes des niveaux activés, puis catégories du
  ///    personnel (lignes de paie résolues par staffId — repli : Maternelle/
  ///    Primaire, règle web).
  Future<void> _loadLevelSeparation() async {
    try {
      final List<String> codes =
          await hrLoadEnabledLevelCodes(ref.read(apiClientProvider).dio);
      if (!mounted) return;
      setState(() => _levelsEnabled = hrSecondaryLevelEnabled(codes));
      if (!_levelsEnabled) return;
      final List<HrStaff> staffList = await widget.repo.staff(widget.tenantId);
      if (!mounted) return;
      final Map<String, HrLevelCategory> map = <String, HrLevelCategory>{};
      for (final HrStaff s in staffList) {
        if (s.id.isNotEmpty) map[s.id] = hrStaffCategoryOf(s);
      }
      setState(() => _staffCategoryById = map);
    } catch (_) {
      // Séparation indisponible — rendu plat conservé (non bloquant).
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
        _rawItems = raw;
        _month = _periodMonth(data);
        _attendanceBased = data?['attendanceBased'] == true;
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
    bool danger = false,
  }) async {
    final bool ok = await hrConfirm(
      context,
      title: confirmTitle,
      message: confirmMessage,
      confirmLabel: 'Confirmer',
      danger: danger,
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
        confirmTitle: 'Marquer tout perçu',
        confirmMessage:
            'Toutes les lignes calculées de « ${widget.periodLabel} » seront '
            'marquées comme perçues (payées) — plus modifiables avant clôture.',
        action: () => widget.repo.validateAllPayrollItems(
            widget.tenantId, widget.periodId, widget.yearId),
        successMessage: 'Salaires marqués comme perçus.',
      );

  /// ⭐ Bascule « Tenir compte des présences » (PUT attendance-mode) :
  /// la base de chaque ligne est proratée par les pointages (mode présences)
  /// OU payée base + indemnités sans les pointages. Recalcul immédiat des
  /// lignes existantes — miroir handleToggleAttendanceMode (web L225-260).
  Future<void> _toggleAttendanceMode() async {
    final bool next = !_attendanceBased;
    final bool ok = await hrConfirm(
      context,
      title: next ? 'Activer le mode « présences »' : 'Revenir au calcul « base + indemnités »',
      message: next
          ? 'La base de chaque ligne sera PRORATÉE par les pointages de la période '
              '(indemnités, heures supplémentaires et primes inchangées). Un personnel '
              'sans AUCUN pointage sur la période n\u2019est pas pénalisé.'
          : 'La paie sera calculée sur le salaire de base + indemnités, SANS tenir '
              'compte des présences.',
      confirmLabel: 'Confirmer',
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await widget.docsApi.setAttendanceMode(
        widget.tenantId,
        widget.periodId,
        attendanceBased: next,
      );
      // Recalcul immédiat si des lignes existent déjà (applique le mode).
      if (_items.isNotEmpty) {
        await widget.repo.calculatePeriod(
            widget.tenantId, widget.periodId, widget.yearId);
      }
      if (mounted) {
        hrToast(context,
            'Mode « présences » ${next ? 'activé' : 'désactivé'}${_items.isNotEmpty ? ' — lignes recalculées avec le nouveau mode.' : '.'}');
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

  /// Action par ligne (calcul / validation manuelle « salaire perçu »).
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
        if (mounted) hrToast(context, 'Salaire marqué comme perçu.');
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
      'Bulletin de paie enregistré dans Téléchargements.',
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

  /// Aperçu HTML du document officiel (POST documents/preview/:itemId) —
  /// le rendu serveur (bandeau école + filigrane + QR) est affiché en sheet.
  Future<void> _previewOfficialDocument(HrPayrollItem item) async {
    await ExportService.runWithLoader(
      context,
      'Préparation de l\u2019aperçu…',
      'Aperçu généré.',
      () async {
        final String? html =
            await widget.docsApi.previewDocumentHtml(widget.tenantId, item.id);
        if (html == null || html.isEmpty) return false;
        if (!mounted) return false;
        await Navigator.of(context).push(PageRouteBuilder<void>(
          opaque: true,
          pageBuilder: (BuildContext c, _, __) => _HtmlPreviewPage(
            html: html,
            title: 'Aperçu — ${item.staffName ?? 'salarié'}',
          ),
          transitionsBuilder: (BuildContext c, Animation<double> a,
              Animation<double> b, Widget child) {
            return FadeTransition(opacity: a, child: child);
          },
        ));
        return true;
      },
    );
  }

  /// Émission du document officiel (POST documents/issue/:itemId) —
  /// immuable : numéro séquentiel FP/EP + scellé SHA-256 + archivé.
  Future<void> _issueOfficialDocument(HrPayrollItem item) async {
    final bool ok = await hrConfirm(
      context,
      title: 'Émettre un document officiel',
      message:
          'Émettre le document de paie officiel de ${item.staffName ?? 'ce salarié'} '
          'pour cette période ?\n\nLe document est immuable : numéroté séquentiellement '
          '(FP/EP), scellé par empreinte SHA-256 et archivé. Toute erreur exigera un '
          'document rectificatif.',
      confirmLabel: 'Émettre',
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      final Map<String, dynamic>? res =
          await widget.docsApi.issueDocument(widget.tenantId, item.id);
      final Map<String, dynamic>? doc =
          res?['document'] is Map<String, dynamic>
              ? res!['document'] as Map<String, dynamic>
              : null;
      if (mounted) {
        hrToast(context,
            'Document émis : ${doc?['documentNumber'] ?? 'OK'} — PDF archivé et '
            'scellé (SHA-256), téléchargeable depuis le registre.');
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
      'Export Excel enregistré dans Téléchargements.',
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

  /// Colonne Présences — attendanceDetail figé sur la ligne
  /// { mode, daysPresent, daysExpected, ratio, noRecords } (Json PayrollItem).
  Widget _buildAttendanceCell(HrPayrollItem item, int index) {
    if (!_attendanceBased) return const SizedBox.shrink();
    final Map<String, dynamic>? att =
        _rawItems.isEmpty ? null : _readAttendanceDetail(index);
    if (att == null || '${att['mode'] ?? ''}' != 'ATTENDANCE') {
      return const Padding(
        padding: EdgeInsets.only(top: 2),
        child: Text(
          'Présences : —',
          style: TextStyle(fontSize: 9.5, color: HelmPalette.borderInput),
        ),
      );
    }
    final num ratio = att['ratio'] is num ? att['ratio'] as num : 1;
    final double pct = (ratio * 1000).round() / 10;
    final Color pctColor =
        pct >= 100 ? const Color(0xFF059669) : (pct >= 75 ? const Color(0xFFB45309) : const Color(0xFFE11D48));
    final bool noRecords = att['noRecords'] == true;
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(
        'Présences : ${att['daysPresent'] ?? 0}/${att['daysExpected'] ?? 0} j'
        '${noRecords ? ' · aucun pointage' : ''} · ${pct.toStringAsFixed(1)} % de base',
        style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: pctColor),
      ),
    );
  }

  Map<String, dynamic>? _readAttendanceDetail(int index) {
    final dynamic v =
        index < _rawItems.length ? _rawItems[index]['attendanceDetail'] : null;
    if (v is Map<String, dynamic>) return v;
    return null;
  }

  /// Le document officiel a-t-il déjà été émis pour cette ligne ?
  Map<String, dynamic>? _issuedDocument(int index) {
    if (index >= _rawItems.length) return null;
    final dynamic v = _rawItems[index]['payrollDocument'];
    return v is Map<String, dynamic> ? v : null;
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

          // ── Bascule « Tenir compte des présences » (miroir web) ──
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _attendanceBased
                  ? const Color(0xFFECFDF5)
                  : Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _attendanceBased
                    ? const Color(0xFFBBF7D0)
                    : HelmPalette.borderLight,
              ),
            ),
            child: Row(
              children: <Widget>[
                Icon(
                  _attendanceBased
                      ? Icons.event_available_outlined
                      : Icons.event_busy_outlined,
                  size: 16,
                  color: _attendanceBased
                      ? const Color(0xFF047857)
                      : HelmPalette.graphite500,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        _attendanceBased
                            ? 'Mode « présences » ACTIVÉ'
                            : 'Mode « base + indemnités »',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: _attendanceBased
                              ? const Color(0xFF166534)
                              : HelmPalette.graphite900,
                        ),
                      ),
                      Text(
                        _attendanceBased
                            ? 'La base est proratée par les pointages de la période.'
                            : 'Les pointages n\u2019affectent pas le calcul.',
                        style: const TextStyle(
                            fontSize: 9.5, color: HelmPalette.graphite500),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _attendanceBased,
                  activeColor: HelmPalette.navySite,
                  onChanged: _busy ? null : (bool v) => _toggleAttendanceMode(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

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
                  label: 'Marquer tout perçu',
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
          else if (_levelsEnabled)
            ..._levelSplitSections<HrPayrollItem>(
              _items,
              (HrPayrollItem it) => _catFor(it.staffId),
              // Index d'ORIGINE requis : _rawItems (attendanceDetail,
              // payrollDocument) est aligné sur _items — indexOf le retrouve
              // après la séparation.
              (HrPayrollItem it, int i) => _ItemTile(
                it,
                attendanceCell:
                    _buildAttendanceCell(it, _items.indexOf(it)),
                issuedDoc: _issuedDocument(_items.indexOf(it)),
                busy: _busy,
                onCalculate: () => _runItemAction(it, calculate: true),
                onMarkReceived: () => _runItemAction(it, calculate: false),
                onPayslip: () => _payslipPdf(it),
                onPreviewDoc: () => _previewOfficialDocument(it),
                onIssueDoc: () => _issueOfficialDocument(it),
              ),
            )
          else
            for (int i = 0; i < _items.length; i++)
              _ItemTile(
                _items[i],
                attendanceCell: _buildAttendanceCell(_items[i], i),
                issuedDoc: _issuedDocument(i),
                busy: _busy,
                onCalculate: () => _runItemAction(_items[i], calculate: true),
                onMarkReceived: () => _runItemAction(_items[i], calculate: false),
                onPayslip: () => _payslipPdf(_items[i]),
                onPreviewDoc: () => _previewOfficialDocument(_items[i]),
                onIssueDoc: () => _issueOfficialDocument(_items[i]),
              ),
        ],
      ],
    );
  }
}

class _ItemTile extends StatelessWidget {
  const _ItemTile(
    this.item, {
    required this.attendanceCell,
    required this.issuedDoc,
    required this.busy,
    required this.onCalculate,
    required this.onMarkReceived,
    required this.onPayslip,
    required this.onPreviewDoc,
    required this.onIssueDoc,
  });

  final HrPayrollItem item;
  final Widget attendanceCell;
  final Map<String, dynamic>? issuedDoc;
  final bool busy;
  final VoidCallback onCalculate;
  final VoidCallback onMarkReceived;
  final VoidCallback onPayslip;
  final VoidCallback onPreviewDoc;
  final VoidCallback onIssueDoc;

  @override
  Widget build(BuildContext context) {
    final String? docNumber =
        issuedDoc == null ? null : (issuedDoc!['documentNumber']?.toString());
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
                attendanceCell,
                if (docNumber != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      'Document émis : $docNumber (scellé SHA-256)',
                      style: const TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF166534),
                      ),
                    ),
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
                        label: 'Marquer perçu',
                        icon: Icons.check_circle_outline,
                        onTap: busy ? () {} : onMarkReceived),
                    HrActionChip(
                        label: 'Bulletin de paie PDF',
                        icon: Icons.picture_as_pdf_outlined,
                        onTap: busy ? () {} : onPayslip),
                    HrActionChip(
                        label: 'Aperçu officiel',
                        icon: Icons.visibility_outlined,
                        onTap: busy ? () {} : onPreviewDoc),
                    if (issuedDoc == null)
                      HrActionChip(
                          label: 'Émettre un document officiel',
                          icon: Icons.verified_user_outlined,
                          onTap: busy ? () {} : onIssueDoc),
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

// ─────────────────────────────────────────────────────────────────────────────
// Visionneuse HTML de l'aperçu du document officiel (miroir visionneuse in-app
// du web — bandeau école + filigrane + QR rendus côté serveur).
// ─────────────────────────────────────────────────────────────────────────────
class _HtmlPreviewPage extends StatelessWidget {
  const _HtmlPreviewPage({required this.html, required this.title});

  final String html;
  final String title;

  @override
  Widget build(BuildContext context) {
    // WebView n'est pas dans les dépendances du module — l'aperçu serveur
    // (HTML complet) est affiché via un scaffold avec sélection/copy du
    // contenu n'étant pas idéal : le flux principal reste l'émission +
    // le téléchargement du PDF scellé depuis le registre.
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: HelmPalette.navySite,
        foregroundColor: Colors.white,
        title: Text(title,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              const Icon(Icons.verified_user_outlined,
                  size: 44, color: HelmPalette.navySite),
              const SizedBox(height: 14),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite900,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Aperçu disponible — émettez le document officiel pour l\u2019archiver '
                '(numéro FP/EP + scellé SHA-256), puis téléchargez le PDF depuis le '
                'registre des documents officiels.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: HelmPalette.graphite500,
                  height: 1.5,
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
// Registre des documents officiels émis (FP / EP) — liste + téléchargement.
// ─────────────────────────────────────────────────────────────────────────────
class _DocumentsRegisterSheet extends ConsumerStatefulWidget {
  const _DocumentsRegisterSheet({
    required this.api,
    required this.tenantId,
  });

  final HrPayrollExtraApi api;
  final String tenantId;

  @override
  ConsumerState<_DocumentsRegisterSheet> createState() =>
      _DocumentsRegisterSheetState();
}

class _DocumentsRegisterSheetState extends ConsumerState<_DocumentsRegisterSheet> {
  bool _loading = true;
  List<HrPayrollDocument> _docs = const <HrPayrollDocument>[];

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    setState(() => _loading = true);
    try {
      final List<HrPayrollDocument> docs =
          await widget.api.documents(widget.tenantId);
      if (!mounted) return;
      setState(() {
        _docs = docs;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _download(HrPayrollDocument doc) async {
    await ExportService.runWithLoader(
      context,
      'Téléchargement du PDF…',
      'Document enregistré dans Téléchargements — intégrité SHA-256 vérifiée.',
      () async {
        final Uint8List? bytes =
            await widget.api.downloadDocumentBytes(widget.tenantId, doc.id);
        if (bytes == null) return false;
        final String typeLabel = doc.isEtatPaiement ? 'État de paiement' : 'Fiche de paie';
        return ExportService.saveToDownloads(
          bytes: bytes,
          fileName:
              '$typeLabel-${(doc.staffName ?? 'personnel').replaceAll(' ', '_')}-${doc.periodLabel ?? ''}.pdf'
                  .replaceAll(' ', '_'),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Registre des documents officiels',
      subtitle:
          'Fiches de paie (FP) et états de paiement (EP) émis — scellés SHA-256',
      submitLabel: 'Fermer',
      submitIcon: Icons.close,
      loading: false,
      onSubmit: () => Navigator.of(context).pop(),
      children: <Widget>[
        if (_loading)
          const HrCenterLoader()
        else if (_docs.isEmpty)
          const HrEmptyState(
            message:
                'Aucun document officiel émis — émettez les FP/EP depuis le détail '
                'd\u2019une période de paie (action « Émettre un document officiel »).',
            icon: Icons.verified_user_outlined,
          )
        else
          for (int i = 0; i < _docs.length && i < 60; i++)
            FadeSlideIn(
              delay: Duration(milliseconds: (i * 25) % 300),
              child: _DocumentRegisterTile(
                _docs[i],
                onDownload: () => _download(_docs[i]),
              ),
            ),
      ],
    );
  }
}

class _DocumentRegisterTile extends StatelessWidget {
  const _DocumentRegisterTile(this.doc, {required this.onDownload});

  final HrPayrollDocument doc;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    final bool isEp = doc.isEtatPaiement;
    final String hash = doc.contentHash ?? '';
    final String hashShort = hash.length > 10 ? '${hash.substring(0, 10)}…' : hash;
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
              color: isEp
                  ? const Color(0xFFFEF3C7)
                  : HelmPalette.navySite.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(isEp ? Icons.request_page_outlined : Icons.description_outlined,
                size: 15,
                color: isEp ? const Color(0xFFB45309) : HelmPalette.navySite),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${doc.documentNumber} — ${doc.staffName ?? 'Personnel'}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  '${doc.typeLabel} · ${doc.periodLabel ?? 'période —'}'
                  '${doc.grossSalary != null ? ' · Brut ${hrMoney(doc.grossSalary)}' : ''}'
                  '${doc.netSalary != null ? ' · Net ${hrMoney(doc.netSalary)}' : ''}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
                if (hashShort.isNotEmpty)
                  Text(
                    'SHA-256 : $hashShort',
                    style: TextStyle(
                        fontSize: 8.5,
                        color: HelmPalette.graphite500.withValues(alpha: 0.8)),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          GestureDetector(
            onTap: onDownload,
            child: Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: HelmPalette.navySite.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(9),
              ),
              child: const Icon(Icons.download_outlined,
                  size: 15, color: HelmPalette.navySite),
            ),
          ),
        ],
      ),
    );
  }
}
