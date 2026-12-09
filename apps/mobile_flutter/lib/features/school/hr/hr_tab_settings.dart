import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Paramètres » (SettingsWorkspace web).
//   • GET /hr/payroll/rates/active?tenantId=   → barèmes de paie actifs
//   • GET /hr/contracts/settings?tenantId=     → paramètres des contrats
//   • PUT /hr/contracts/settings               → édition des règles de contrat
//     (motifs CDD, durées max, renouvellements, indemnité de fin de contrat…)
// ═══════════════════════════════════════════════════════════════════════════

class HrSettingsTab extends ConsumerStatefulWidget {
  const HrSettingsTab({super.key});

  @override
  ConsumerState<HrSettingsTab> createState() => _HrSettingsTabState();
}

class _HrSettingsTabState extends ConsumerState<HrSettingsTab> {
  HrRepository? _repo;
  bool _loading = true;
  HrPayrollRates? _rates;
  Map<String, dynamic>? _contractSettings;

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
      final HrPayrollRates? rates = await _repo!.payrollRates(tenantId);
      final Map<String, dynamic>? cs =
          await _repo!.contractSettings(tenantId);
      if (!mounted) return;
      setState(() {
        _rates = rates;
        _contractSettings = cs;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _pct(num? v) {
    if (v == null) return '—';
    final num n = v <= 1 ? v * 100 : v;
    return '${n % 1 == 0 ? n.toInt().toString() : n.toStringAsFixed(1)} %';
  }

  // ── Édition des paramètres de contrat (PUT /hr/contracts/settings) ──
  Future<void> _openEditSettings() async {
    await hrShowSheet(
      context,
      builder: (_) => _ContractSettingsSheet(
        settings: _contractSettings,
        onSubmit: (Map<String, dynamic> payload) async {
          await _repo!.contractSettingsUpdate(payload);
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Paramètres des contrats enregistrés.');
          _load();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          const ShimmerBox(width: double.infinity, height: 170, radius: 14),
          const SizedBox(height: 10),
          const ShimmerBox(width: double.infinity, height: 130, radius: 14),
        ],
      );
    }
    final Map<String, dynamic> cs = _contractSettings ?? const <String, dynamic>{};
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Barèmes de paie ──
          HrSectionHeader(title: 'Barèmes de paie actifs'),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: _rates == null
                ? const Text(
                    'Aucun barème actif — configurez les taux (CNSS, ITS, '
                    'ancienneté) depuis le module RH > Paramètres du web.',
                    style: TextStyle(
                        fontSize: 11.5, color: HelmPalette.graphite500),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      HrInfoRow(
                          label: 'CNSS employeur',
                          value: _pct(_rates!.cnssEmployerRate)),
                      HrInfoRow(
                          label: 'CNSS salarié',
                          value: _pct(_rates!.cnssEmployeeRate)),
                      HrInfoRow(label: 'ITS (1re tranche)', value: _pct(_rates!.its1Rate)),
                      if (_rates!.its2Rate != null)
                        HrInfoRow(label: 'ITS (2e tranche)', value: _pct(_rates!.its2Rate)),
                      if (_rates!.seniorityRate != null)
                        HrInfoRow(label: 'Prime ancienneté', value: _pct(_rates!.seniorityRate)),
                    ],
                  ),
          ),
          const SizedBox(height: 14),

          // ── Paramètres des contrats ──
          HrSectionHeader(title: 'Paramètres des contrats'),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: cs.isEmpty
                ? const Text(
                    'Aucun paramètre de contrat exposé — période d\u2019essai, '
                    'durées types et modèles se règlent dans RH > Paramètres '
                    'du web.',
                    style: TextStyle(
                        fontSize: 11.5, color: HelmPalette.graphite500),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      if (cs['trialPeriodDays'] != null)
                        HrInfoRow(
                            label: 'Période d\u2019essai',
                            value: '${cs['trialPeriodDays']} jours'),
                      if (cs['defaultContractType'] != null)
                        HrInfoRow(
                            label: 'Type par défaut',
                            value: '${cs['defaultContractType']}'),
                      if (cs['annualLeaveDays'] != null)
                        HrInfoRow(
                            label: 'Congé annuel',
                            value: '${cs['annualLeaveDays']} jours'),
                      if (cs['noticePeriodDays'] != null)
                        HrInfoRow(
                            label: 'Préavis',
                            value: '${cs['noticePeriodDays']} jours'),
                      if (cs['cddDureeMaxMois'] != null)
                        HrInfoRow(
                            label: 'Durée max CDD',
                            value: '${cs['cddDureeMaxMois']} mois'),
                      if (cs['cddRenouvellementsMax'] != null)
                        HrInfoRow(
                            label: 'Renouvellements CDD',
                            value: '${cs['cddRenouvellementsMax']}'),
                      if (cs['indemniteFinContratPct'] != null)
                        HrInfoRow(
                            label: 'Indemnité fin de contrat',
                            value: _pct(_toNum(cs['indemniteFinContratPct']))),
                      if (cs['cddMotifs'] is List &&
                          (cs['cddMotifs'] as List).isNotEmpty)
                        HrInfoRow(
                            label: 'Motifs CDD',
                            value:
                                '${(cs['cddMotifs'] as List).length} motifs paramétrés'),
                    ],
                  ),
          ),
          const SizedBox(height: 14),
          FadeSlideIn(
            child: GradientButton(
              label: 'Modifier les règles de contrat',
              icon: Icons.rule_outlined,
              height: 44,
              onPressed: cs.isEmpty ? null : _openEditSettings,
            ),
          ),
          const SizedBox(height: 14),
          const HrEmptyState(
            message:
                'Les barèmes de paie (CNSS, ITS, ancienneté) sont gérés par '
                'l\u2019administration depuis le web — cette vue reflète la '
                'configuration active de votre établissement.',
            icon: Icons.info_outline,
          ),
        ],
      ),
    );
  }

  static num _toNum(dynamic v) =>
      v is num ? v : (num.tryParse('$v') ?? 0);
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « règles de contrat » (UpdateHrContractSettingsDto).
// ─────────────────────────────────────────────────────────────────────────────
class _ContractSettingsSheet extends StatefulWidget {
  const _ContractSettingsSheet({required this.settings, required this.onSubmit});

  final Map<String, dynamic>? settings;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_ContractSettingsSheet> createState() => _ContractSettingsSheetState();
}

class _ContractSettingsSheetState extends State<_ContractSettingsSheet> {
  late final TextEditingController _cddMax = TextEditingController(
      text: widget.settings?['cddDureeMaxMois'] == null
          ? ''
          : '${widget.settings!['cddDureeMaxMois']}');
  late final TextEditingController _renewMax = TextEditingController(
      text: widget.settings?['cddRenouvellementsMax'] == null
          ? ''
          : '${widget.settings!['cddRenouvellementsMax']}');
  late final TextEditingController _endPct = TextEditingController(
      text: widget.settings?['indemniteFinContratPct'] == null
          ? ''
          : '${widget.settings!['indemniteFinContratPct']}');
  late final TextEditingController _motifs = TextEditingController(
      text: widget.settings?['cddMotifs'] is List
          ? (widget.settings!['cddMotifs'] as List).join(', ')
          : '');
  late bool _qualificationTest = widget.settings?['testQualificationEnabled'] == true;
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    final int? cddMax = int.tryParse(_cddMax.text.trim());
    final int? renewMax = int.tryParse(_renewMax.text.trim());
    final num? endPct = num.tryParse(_endPct.text.trim().replaceAll(',', '.'));
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(<String, dynamic>{
        'cddDureeMaxMois': cddMax,
        'cddRenouvellementsMax': renewMax,
        'indemniteFinContratPct': endPct,
        'cddMotifs': _motifs.text
            .split(',')
            .map((String s) => s.trim())
            .where((String s) => s.isNotEmpty)
            .toList(),
        'testQualificationEnabled': _qualificationTest,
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
          _error = 'Erreur lors de l\u2019enregistrement des paramètres.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Règles des contrats',
      subtitle: 'Cadre légal Bénin — CDD, renouvellements, indemnité de fin',
      submitLabel: 'Enregistrer les règles',
      submitIcon: Icons.rule_outlined,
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
        HrField(
          label: 'Durée max d\u2019un CDD (mois)',
          controller: _cddMax,
          keyboardType: TextInputType.number,
        ),
        HrField(
          label: 'Renouvellements CDD autorisés',
          controller: _renewMax,
          keyboardType: TextInputType.number,
        ),
        HrField(
          label: 'Indemnité de fin de contrat (% du brut)',
          controller: _endPct,
          keyboardType: TextInputType.number,
        ),
        HrField(
          label: 'Motifs de CDD (séparés par des virgules)',
          controller: _motifs,
          maxLines: 3,
          hint: 'Surcroît d\u2019activité, Remplacement, Fin de besoin…',
        ),
        SwitchListTile(
          value: _qualificationTest,
          onChanged: (bool v) => setState(() => _qualificationTest = v),
          activeColor: HelmPalette.navySite,
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Test d\u2019aide à la qualification activé',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}
