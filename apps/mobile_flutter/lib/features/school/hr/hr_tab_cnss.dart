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
// Module RH — Onglet « CNSS & Cotisations » (CnssWorkspace web).
//   • GET  /hr/cnss/declarations?tenantId=   — déclarations
//   • GET  /hr/cnss/rates/active             — barèmes actifs
//   • GET  /hr/cnss/export                   — synthèse (effectif, échéance)
//   • GET  /hr/cnss/export/csv               — fichier CSV salariés déclarés
//   • POST /hr/cnss/declarations             — nouvelle déclaration mensuelle
//   • PUT  /hr/cnss/declarations/:id/finalize — finalisation
// ═══════════════════════════════════════════════════════════════════════════

class HrCnssTab extends ConsumerStatefulWidget {
  const HrCnssTab({super.key});

  @override
  ConsumerState<HrCnssTab> createState() => _HrCnssTabState();
}

class _HrCnssTabState extends ConsumerState<HrCnssTab> {
  HrRepository? _repo;
  bool _loading = true;
  List<HrCnssDeclaration> _declarations = const <HrCnssDeclaration>[];
  Map<String, dynamic>? _rates;
  HrCnssSummary? _summary;

  @override
  void initState() {
    super.initState();
    _load();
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
      final List<HrCnssDeclaration> decls =
          await _repo!.cnssDeclarations(tenantId);
      final Map<String, dynamic>? rates =
          await _repo!.cnssRates(tenantId, 'BJ');
      final HrCnssSummary? summary =
          await _repo!.cnssExportSummary(tenantId);
      if (!mounted) return;
      setState(() {
        _declarations = decls;
        _rates = rates;
        _summary = summary;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _rateLine(String key, String label) {
    final dynamic v = _rates?[key];
    if (v is num) return '$label : ${v.toStringAsFixed(1)} %';
    return '$label : —';
  }

  // ── Export CSV (binaire avec BOM UTF-8, compatible Excel FR) ──
  Future<void> _exportCsv() async {
    final String? tenantId = hrTenantId(ref);
    if (tenantId == null) return;
    await ExportService.runWithLoader(
      context,
      'Génération du fichier…',
      'Export CNSS partagé.',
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

  // ── Nouvelle déclaration mensuelle (POST cnss/declarations) ──
  Future<void> _openCreateDeclarationSheet() async {
    final String? tenantId = hrTenantId(ref);
    final String? yearId = hrAcademicYearId(ref);
    if (tenantId == null || _repo == null) return;
    await hrShowSheet(
      context,
      builder: (_) => _DeclarationFormSheet(
        yearId: yearId,
        onSubmit: (String month) async {
          await _repo!.createCnssDeclaration(<String, dynamic>{
            'academicYearId': yearId,
            'periodStart': '$month-01',
            'periodEnd': month,
          });
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Déclaration créée — synchronisez depuis la paie.');
          _load();
        },
      ),
    );
  }

  // ── Finalisation d'une déclaration ──
  Future<void> _finalize(HrCnssDeclaration d) async {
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

  @override
  Widget build(BuildContext context) {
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
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Barèmes actifs ──
          HrSectionHeader(title: 'Barèmes actifs'),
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
          const SizedBox(height: 14),

          // ── Exports ──
          FadeSlideIn(
            child: Row(
              children: <Widget>[
                Expanded(
                  child: GradientButton(
                    label: 'Export Excel CNSS',
                    icon: Icons.table_view_outlined,
                    height: 44,
                    onPressed: _exportCsv,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Material(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      onTap: _exportCsv,
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        height: 44,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                              color: HelmPalette.navySite.withValues(alpha: 0.35)),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            const Icon(Icons.download_outlined,
                                size: 16, color: HelmPalette.navySite),
                            const SizedBox(width: 6),
                            const Text(
                              'Export CSV',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.navySite,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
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
          const SizedBox(height: 14),

          // ── Déclarations ──
          HrSectionHeader(
            title: 'Déclarations',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '${_declarations.length} déclaration(s)',
                  style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
                ),
                const SizedBox(width: 8),
                HrActionChip(
                  label: 'Nouvelle déclaration',
                  icon: Icons.add_circle_outline,
                  onTap: _openCreateDeclarationSheet,
                ),
              ],
            ),
          ),
          if (_declarations.isEmpty)
            const HrEmptyState(
              message:
                  'Aucune déclaration CNSS — créez la déclaration d\u2019un mois '
                  'avec « Nouvelle déclaration » ; les montants se synchronisent '
                  'depuis la paie générée.',
              icon: Icons.account_balance_outlined,
            )
          else
            for (int i = 0; i < _declarations.length; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 40) % 400),
                child: _DeclarationTile(
                  d: _declarations[i],
                  onFinalize: () => _finalize(_declarations[i]),
                ),
              ),
        ],
      ),
    );
  }
}

class _DeclarationTile extends StatelessWidget {
  const _DeclarationTile({required this.d, required this.onFinalize});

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
// Feuille « nouvelle déclaration » — mois de paie (YYYY-MM).
// ─────────────────────────────────────────────────────────────────────────────
class _DeclarationFormSheet extends StatefulWidget {
  const _DeclarationFormSheet({required this.yearId, required this.onSubmit});

  final String? yearId;
  final Future<void> Function(String month) onSubmit;

  @override
  State<_DeclarationFormSheet> createState() => _DeclarationFormSheetState();
}

class _DeclarationFormSheetState extends State<_DeclarationFormSheet> {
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
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit('$_year-${_month.toString().padLeft(2, '0')}');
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
          _error = 'Erreur lors de la création de la déclaration.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<int> years = <int>[
      for (int y = DateTime.now().year - 3; y <= DateTime.now().year + 1; y++) y
    ];
    return HrSheetShell(
      title: 'Nouvelle déclaration CNSS',
      subtitle: 'Rattachée au mois de paie — montants synchronisés depuis la paie',
      submitLabel: 'Créer la déclaration',
      submitIcon: Icons.account_balance_outlined,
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
          label: 'Mois',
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
      ],
    );
  }
}
