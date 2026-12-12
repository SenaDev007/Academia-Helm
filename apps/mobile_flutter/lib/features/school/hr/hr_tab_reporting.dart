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
// Module RH — Onglet « Rapports » (ReportingWorkspace + module Taxes web).
//   • GET /hr/overview/analytics                  — analytics RH consolidés
//   • GET /hr/taxes/declarations                 — déclarations IST/CNSS/AIB…
//   • GET /hr/taxes/declarations/:id/pdf         — PDF d'une déclaration
//   • GET /hr/taxes/financial-statements-pdf     — états financiers (4 types)
//   • GET /hr/taxes/export/financial-statements  — Excel d'un état financier
//   • GET /hr/taxes/export/financial-notes       — Excel des notes annexes
//   • GET /hr/taxes/export/payslips              — Excel bulletins de paie
//   • GET /hr/taxes/export/staff-fiscal          — Excel personnel fiscal
// ═══════════════════════════════════════════════════════════════════════════

class HrReportingTab extends ConsumerStatefulWidget {
  const HrReportingTab({super.key});

  @override
  ConsumerState<HrReportingTab> createState() => _HrReportingTabState();
}

class _HrReportingTabState extends ConsumerState<HrReportingTab> {
  HrRepository? _repo;
  bool _loading = true;
  Map<String, dynamic>? _analytics;
  List<HrTaxDeclaration> _declarations = const <HrTaxDeclaration>[];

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
      final Map<String, dynamic>? analytics =
          await _repo!.overviewAnalytics(tenantId, yearId ?? '');
      final List<HrTaxDeclaration> declarations =
          await _repo!.taxDeclarations(yearId ?? '');
      if (!mounted) return;
      setState(() {
        _analytics = analytics;
        _declarations = declarations;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Liste générique de séries « label: valeur » depuis la réponse analytics.
  List<(String, num)> _series(List<String> keys) {
    for (final String k in keys) {
      final dynamic v = _analytics?[k];
      if (v is List) {
        return v
            .whereType<Map<String, dynamic>>()
            .map(((Map<String, dynamic> row) {
          final String label = '${row['label'] ?? row['name'] ?? row['month'] ?? '—'}';
          final num value = row['value'] is num
              ? row['value'] as num
              : (row['count'] is num
                  ? row['count'] as num
                  : (row['total'] is num ? row['total'] as num : 0));
          return (label, value);
        }))
            .toList();
      }
      if (v is Map<String, dynamic>) {
        return v.entries.map(((MapEntry<String, dynamic> e) {
          final num value = e.value is num
              ? e.value as num
              : (num.tryParse('${e.value}') ?? 0);
          return (e.key, value);
        })).toList();
      }
    }
    return const <(String, num)>[];
  }

  // ── Exports (feuille de génération + partage système) ──
  Future<void> _download({
    required String loaderLabel,
    required String successLabel,
    required String path,
    required Map<String, dynamic> query,
    required String fallbackFileName,
    required String shareText,
  }) async {
    final String? tenantId = hrTenantId(ref);
    if (tenantId == null) return;
    await ExportService.runWithLoader(
      context,
      loaderLabel,
      successLabel,
      () => ExportService.downloadAndShare(
        context,
        ref,
        client: ref.read(apiClientProvider),
        method: 'GET',
        path: path,
        query: query,
        fallbackFileName: fallbackFileName,
        shareText: shareText,
      ),
    );
  }

  Future<void> _declarationPdf(HrTaxDeclaration d) => _download(
        loaderLabel: 'Génération du PDF…',
        successLabel: 'Déclaration enregistrée dans Téléchargements.',
        path: '/hr/taxes/declarations/${d.id}/pdf',
        query: <String, dynamic>{},
        fallbackFileName: '${d.type}_${d.period ?? 'declaration'}.pdf',
        shareText:
            'Déclaration ${kTaxTypeLabels[d.type.toUpperCase()] ?? d.type} — ${d.period ?? ''}',
      );

  Future<void> _statementPdf(String type, String label) => _download(
        loaderLabel: 'Génération du PDF…',
        successLabel: 'État financier enregistré dans Téléchargements.',
        path: '/hr/taxes/financial-statements-pdf',
        query: <String, dynamic>{
          'academicYearId': hrAcademicYearId(ref) ?? '',
          'type': type,
        },
        fallbackFileName: '$type.pdf',
        shareText: 'État financier — $label (Academia Helm)',
      );

  Future<void> _exportPayslipsExcel() async {
    final String? yearId = hrAcademicYearId(ref);
    if (yearId == null || yearId.isEmpty) {
      hrToast(context, 'Aucune année académique active.', error: true);
      return;
    }
    final int nowMonth = DateTime.now().month;
    final int nowYear = DateTime.now().year;
    await hrShowSheet(
      context,
      builder: (_) => _PeriodPickSheet(
        onSubmit: (String period) async {
          Navigator.of(context).pop();
          await _download(
            loaderLabel: 'Génération du fichier Excel…',
            successLabel: 'Export Excel enregistré dans Téléchargements.',
            path: '/hr/taxes/export/payslips',
            query: <String, dynamic>{'academicYearId': yearId, 'period': period},
            fallbackFileName: 'paie_$period.xlsx',
            shareText: 'Bulletins de paie — $period (Academia Helm)',
          );
        },
        initialMonth: nowMonth,
        initialYear: nowYear,
      ),
    );
  }

  Future<void> _exportStaffFiscalExcel() => _download(
        loaderLabel: 'Génération du fichier Excel…',
        successLabel: 'Export Excel enregistré dans Téléchargements.',
        path: '/hr/taxes/export/staff-fiscal',
        query: <String, dynamic>{},
        fallbackFileName: 'personnel_fiscal.xlsx',
        shareText: 'Personnel — données fiscales (Academia Helm)',
      );

  /// Excel d'un état financier (GET /hr/taxes/export/financial-statements).
  Future<void> _exportStatementExcel(String type, String label) => _download(
        loaderLabel: 'Génération du fichier Excel…',
        successLabel: 'Export Excel enregistré dans Téléchargements.',
        path: '/hr/taxes/export/financial-statements',
        query: <String, dynamic>{
          'academicYearId': hrAcademicYearId(ref) ?? '',
          'type': type,
        },
        fallbackFileName: '$type.xlsx',
        shareText: 'État financier — $label (Academia Helm)',
      );

  /// Excel des notes annexes (GET /hr/taxes/export/financial-notes).
  Future<void> _exportFinancialNotesExcel() => _download(
        loaderLabel: 'Génération du fichier Excel…',
        successLabel: 'Export Excel enregistré dans Téléchargements.',
        path: '/hr/taxes/export/financial-notes',
        query: <String, dynamic>{'academicYearId': hrAcademicYearId(ref) ?? ''},
        fallbackFileName: 'notes_annexes.xlsx',
        shareText: 'Notes annexes aux états financiers (Academia Helm)',
      );

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 4; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 150, radius: 14),
            const SizedBox(height: 10),
          ],
        ],
      );
    }
    final List<(String, num)> byRole =
        _series(<String>['staffByRoleType', 'byRoleType', 'staffByRole']);
    final List<(String, num)> byDepartment =
        _series(<String>['staffByDepartment', 'byDepartment']);
    final List<(String, num)> attendance =
        _series(<String>['attendanceRateByMonth', 'attendanceByMonth']);

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          HrSectionHeader(title: 'Effectifs par catégorie'),
          _SeriesCard(series: byRole, unit: ''),
          const SizedBox(height: 14),

          HrSectionHeader(title: 'Effectifs par département'),
          _SeriesCard(series: byDepartment, unit: ''),
          const SizedBox(height: 14),

          HrSectionHeader(title: 'Présence par mois'),
          _SeriesCard(series: attendance, unit: '%'),
          const SizedBox(height: 14),

          // ── Déclarations fiscales + PDF ──
          HrSectionHeader(
            title: 'Déclarations fiscales',
            trailing: Text(
              '${_declarations.length}',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),
          if (_declarations.isEmpty)
            const HrEmptyState(
              message:
                  'Aucune déclaration pour cette année — elles sont générées '
                  'automatiquement depuis la paie (IST, CNSS, AIB).',
              icon: Icons.receipt_long_outlined,
            )
          else
            for (int i = 0; i < _declarations.length && i < 12; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 40) % 400),
                child: _DeclarationRow(
                  d: _declarations[i],
                  onPdf: () => _declarationPdf(_declarations[i]),
                ),
              ),
          const SizedBox(height: 14),

          // ── États financiers ──
          HrSectionHeader(title: 'États financiers (PDF)'),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (int i = 0; i < kStatementTypes.length; i++)
                  FadeSlideIn(
                    delay: Duration(milliseconds: (i * 40) % 320),
                    child: HrActionChip(
                      label: kStatementTypes[i].label,
                      icon: Icons.picture_as_pdf_outlined,
                      onTap: () => _statementPdf(
                          kStatementTypes[i].value, kStatementTypes[i].label),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // ── États financiers (Excel) + notes annexes ──
          HrSectionHeader(title: 'États financiers & notes (Excel)'),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (int i = 0; i < kStatementTypes.length; i++)
                  FadeSlideIn(
                    delay: Duration(milliseconds: (i * 40) % 320),
                    child: HrActionChip(
                      label: kStatementTypes[i].label,
                      icon: Icons.table_view_outlined,
                      onTap: () => _exportStatementExcel(
                          kStatementTypes[i].value, kStatementTypes[i].label),
                    ),
                  ),
                FadeSlideIn(
                  delay: const Duration(milliseconds: 160),
                  child: HrActionChip(
                    label: 'Notes annexes',
                    icon: Icons.description_outlined,
                    onTap: _exportFinancialNotesExcel,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // ── Exports Excel ──
          HrSectionHeader(title: 'Exports Excel'),
          FadeSlideIn(
            child: Row(
              children: <Widget>[
                Expanded(
                  child: GradientButton(
                    label: 'Bulletins de paie (Excel)',
                    icon: Icons.table_view_outlined,
                    height: 44,
                    onPressed: _exportPayslipsExcel,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Material(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      onTap: _exportStaffFiscalExcel,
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
                              'Personnel fiscal',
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
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sélecteur de période (mois + année) pour l'export Excel des bulletins.
// ─────────────────────────────────────────────────────────────────────────────
class _PeriodPickSheet extends StatefulWidget {
  const _PeriodPickSheet({
    required this.onSubmit,
    required this.initialMonth,
    required this.initialYear,
  });

  final int initialMonth;
  final int initialYear;
  final ValueChanged<String> onSubmit;

  @override
  State<_PeriodPickSheet> createState() => _PeriodPickSheetState();
}

class _PeriodPickSheetState extends State<_PeriodPickSheet> {
  late int _month = widget.initialMonth;
  late int _year = widget.initialYear;

  @override
  Widget build(BuildContext context) {
    final List<int> years = <int>[
      for (int y = DateTime.now().year - 3; y <= DateTime.now().year + 1; y++) y
    ];
    return HrSheetShell(
      title: 'Export Excel des bulletins',
      subtitle: 'Choisissez le mois de paie à exporter',
      submitLabel: 'Générer l\u2019export',
      submitIcon: Icons.table_view_outlined,
      loading: false,
      onSubmit: () => widget
          .onSubmit('$_year-${_month.toString().padLeft(2, '0')}'),
      children: <Widget>[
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

// ─────────────────────────────────────────────────────────────────────────────
// Rangée déclaration fiscale + bouton PDF.
// ─────────────────────────────────────────────────────────────────────────────
class _DeclarationRow extends StatelessWidget {
  const _DeclarationRow({required this.d, required this.onPdf});

  final HrTaxDeclaration d;
  final VoidCallback onPdf;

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
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: HelmPalette.navySite.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(Icons.receipt_long_outlined,
                size: 15, color: HelmPalette.navySite),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  kTaxTypeLabels[d.type.toUpperCase()] ?? d.type,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  'Période ${d.period ?? '—'}${d.amountDue > 0 ? ' · ${hrMoney(d.amountDue)}' : ''}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          hrBadge(kTaxStatusBadges, d.status.toUpperCase()),
          const SizedBox(width: 6),
          HrActionChip(
              label: 'PDF',
              icon: Icons.picture_as_pdf_outlined,
              onTap: onPdf),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Carte de série analytique (barres horizontales — identique au look initial).
// ─────────────────────────────────────────────────────────────────────────────
class _SeriesCard extends StatelessWidget {
  const _SeriesCard({required this.series, this.unit = ''});

  final List<(String, num)> series;
  final String unit;

  @override
  Widget build(BuildContext context) {
    num maxVal = 1;
    for (final (String, num) s in series) {
      if (s.$2 > maxVal) maxVal = s.$2;
    }
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: series.isEmpty
          ? const Text(
              'Aucune donnée analytique pour cette année.',
              style: TextStyle(fontSize: 11.5, color: HelmPalette.graphite500),
            )
          : Column(
              children: <Widget>[
                for (final (String, num) s in series)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: <Widget>[
                        SizedBox(
                          width: 108,
                          child: Text(
                            s.$1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: HelmPalette.graphite500,
                            ),
                          ),
                        ),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: (s.$2 / maxVal).clamp(0.0, 1.0),
                              minHeight: 8,
                              backgroundColor: HelmPalette.mist,
                              valueColor: const AlwaysStoppedAnimation<Color>(
                                  HelmPalette.navySite),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 58,
                          child: Text(
                            '${s.$2}${unit.isEmpty ? '' : ' $unit'}',
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.graphite900,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}
