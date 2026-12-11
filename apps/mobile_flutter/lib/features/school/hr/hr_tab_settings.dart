import 'package:dio/dio.dart';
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
//   • GET  /hr/payroll/rates/active?countryCode=&roleType= — barème paie actif
//     (monthlyBaseSalary, hourlyRate, overtimeMultiplier, effectiveFrom)
//   • POST /hr/payroll/rates — UPSERT du barème (UpsertPayrollRateDto :
//     countryCode, roleType, monthlyBaseSalary, hourlyRate, overtimeMultiplier,
//     effectiveFrom [, effectiveTo]) — barèmes ÉDITABLES (miroir web
//     SettingsWorkspace L60-84 ; voir note d'écart serveur ci-dessous).
//   • GET  /hr/contracts/settings?tenantId=   → paramètres des contrats
//   • PUT  /hr/contracts/settings             → édition des règles de contrat
//     (motifs CDD, durées max, renouvellements, indemnité de fin de contrat…)
//
// ⚠️ Écart serveur documenté : le web envoie { cnssEmployeeRate,
//    cnssEmployerRate, taxRate } sur POST /hr/payroll/rates, mais le
//    UpsertPayrollRateDto NestJS (forbidNonWhitelisted) n'accepte QUE
//    countryCode/roleType/monthlyBaseSalary/hourlyRate/overtimeMultiplier/
//    effectiveFrom/effectiveTo. Le mobile suit le DTO réel — les taux CNSS/ITS
//    restent pilotés par payroll_fiscal_rates + barèmes fiscaux (RH > CNSS >
//    Paramètres, PUT /hr/taxes/settings).
// ═══════════════════════════════════════════════════════════════════════════

/// Barème de paie actif brut (GET /hr/payroll/rates/active — champs réels du
/// modèle PayrollRate ; remplace la lecture CNSS/ITS inexistante).
class HrPayrollRateRow {
  final String? countryCode;
  final String? roleType;
  final String? grade;
  final num monthlyBaseSalary;
  final num hourlyRate;
  final num? overtimeMultiplier;
  final String? effectiveFrom;
  final String? effectiveTo;

  const HrPayrollRateRow({
    this.countryCode,
    this.roleType,
    this.grade,
    required this.monthlyBaseSalary,
    required this.hourlyRate,
    this.overtimeMultiplier,
    this.effectiveFrom,
    this.effectiveTo,
  });

  factory HrPayrollRateRow.fromJson(Map<String, dynamic> json) => HrPayrollRateRow(
        countryCode: wS(json['countryCode']),
        roleType: wS(json['roleType']),
        grade: wS(json['grade']),
        monthlyBaseSalary: wN(json['monthlyBaseSalary']),
        hourlyRate: wN(json['hourlyRate']),
        overtimeMultiplier:
            json['overtimeMultiplier'] == null ? null : wN(json['overtimeMultiplier']),
        effectiveFrom: wS(json['effectiveFrom']),
        effectiveTo: wS(json['effectiveTo']),
      );
}

// ─── Helpers JSON (préfixe w — sans collision avec hr_repository.dart) ──────
String? wS(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

num wN(dynamic v) =>
    v is num ? v : (v is String ? num.tryParse(v.replaceAll(',', '.')) ?? 0 : 0);

/// Complément API « Paramètres » — barème paie (lecture silencieuse, écriture
/// [ApiException] FR, mêmes conventions que HrRepository).
class HrSettingsApi {
  HrSettingsApi(this._dio);

  final Dio _dio;

  /// GET /hr/payroll/rates/active — barème actif pour un pays + un rôle.
  Future<HrPayrollRateRow?> activeRate(
    String tenantId, {
    String countryCode = 'BJ',
    String roleType = 'TEACHER',
  }) async {
    final dynamic data = await _getRaw('/hr/payroll/rates/active',
        query: <String, dynamic>{
          'tenantId': tenantId,
          'countryCode': countryCode,
          'roleType': roleType,
        });
    // La réponse peut être l'objet directement ou enveloppé ({ rate } / { data }).
    Map<String, dynamic>? row;
    if (data is Map<String, dynamic>) {
      row = data['rate'] is Map<String, dynamic>
          ? data['rate'] as Map<String, dynamic>
          : (data['data'] is Map<String, dynamic>
              ? data['data'] as Map<String, dynamic>
              : data);
    }
    if (row == null) return null;
    return HrPayrollRateRow.fromJson(row);
  }

  /// POST /hr/payroll/rates — UPSERT du barème (UpsertPayrollRateDto réel).
  Future<Map<String, dynamic>?> upsertRate(
    String tenantId, {
    required String countryCode,
    required String roleType,
    required num monthlyBaseSalary,
    required num hourlyRate,
    num? overtimeMultiplier,
    required String effectiveFrom,
  }) =>
      _write('POST', '/hr/payroll/rates', <String, dynamic>{
        'countryCode': countryCode,
        'roleType': roleType,
        'monthlyBaseSalary': monthlyBaseSalary,
        'hourlyRate': hourlyRate,
        if (overtimeMultiplier != null) 'overtimeMultiplier': overtimeMultiplier,
        'effectiveFrom': effectiveFrom,
      }, <String, dynamic>{'tenantId': tenantId});

  // ── Helpers privés ──
  Future<Map<String, dynamic>?> _write(
    String method,
    String path, [
    Object? body,
    Map<String, dynamic> query = const <String, dynamic>{},
  ]) async {
    try {
      final Response<dynamic> res = await _dio.request<dynamic>(
        path,
        data: body,
        queryParameters: _clean(query),
        options: Options(method: method),
      );
      return res.data is Map<String, dynamic> ? res.data as Map<String, dynamic> : null;
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<dynamic> _getRaw(String path,
      {Map<String, dynamic> query = const <String, dynamic>{}}) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(
        path,
        queryParameters: _clean(query),
      );
      return res.data;
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> _clean(Map<String, dynamic> query) {
    final Map<String, dynamic> out = <String, dynamic>{};
    query.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }
}

class HrSettingsTab extends ConsumerStatefulWidget {
  const HrSettingsTab({super.key});

  @override
  ConsumerState<HrSettingsTab> createState() => _HrSettingsTabState();
}

class _HrSettingsTabState extends ConsumerState<HrSettingsTab> {
  HrRepository? _repo;
  HrSettingsApi? _api;
  bool _loading = true;
  HrPayrollRateRow? _rate; // barème paie actif (données réelles)
  HrPayrollRates? _rates; // lecture héritée (CNSS/ITS si exposées)
  Map<String, dynamic>? _contractSettings;
  String _roleType = 'TEACHER';

  @override
  void initState() {
    super.initState();
    _load();
  }

  HrSettingsApi get _settingsApi {
    _api ??= HrSettingsApi(ref.read(apiClientProvider).dio);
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
      final HrPayrollRateRow? rate =
          await _settingsApi.activeRate(tenantId, roleType: _roleType);
      final HrPayrollRates? legacyRates = await _repo!.payrollRates(tenantId);
      final Map<String, dynamic>? cs =
          await _repo!.contractSettings(tenantId);
      if (!mounted) return;
      setState(() {
        _rate = rate;
        _rates = legacyRates;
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

  String _ratePerHour(num base, num? hourly) {
    if (hourly != null && hourly > 0) return hrMoney(hourly);
    return hrMoney(base / 173.33);
  }

  // ── Édition des barèmes de paie (POST /hr/payroll/rates — UPSERT) ──
  Future<void> _openEditRates() async {
    await hrShowSheet(
      context,
      builder: (_) => _PayrollRatesSheet(
        rate: _rate,
        initialRoleType: _roleType,
        onSubmit: (Map<String, dynamic> payload) async {
          await _settingsApi.upsertRate(
            hrTenantId(ref) ?? '',
            countryCode: payload['countryCode'] as String? ?? 'BJ',
            roleType: payload['roleType'] as String? ?? 'TEACHER',
            monthlyBaseSalary: payload['monthlyBaseSalary'] as num,
            hourlyRate: payload['hourlyRate'] as num,
            overtimeMultiplier: payload['overtimeMultiplier'] as num?,
            effectiveFrom: payload['effectiveFrom'] as String,
          );
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Barèmes de paie enregistrés.');
          _load();
        },
      ),
    );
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
          // ── Barèmes de paie (ÉDITABLES — données réelles PayrollRate) ──
          HrSectionHeader(title: 'Barèmes de paie actifs'),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: _rate == null
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Aucun barème actif pour ce rôle — créez-le avec '
                        '« Modifier les barèmes » (le moteur de paie applique '
                        'alors le taux horaire et le multiplicateur paramétrés).',
                        style: TextStyle(
                            fontSize: 11.5, color: HelmPalette.graphite500),
                      ),
                      const SizedBox(height: 10),
                      HrFilterRow(
                        label: 'RÔLE',
                        selectedId: _roleType,
                        onSelect: (String id) {
                          setState(() => _roleType = id);
                          _load();
                        },
                        options: const <(String, String)>[
                          ('TEACHER', 'Enseignant'),
                          ('ADMIN', 'Administratif'),
                          ('SUPPORT', 'Appui'),
                          ('DIRECTOR', 'Direction'),
                        ],
                      ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      HrFilterRow(
                        label: 'RÔLE',
                        selectedId: _roleType,
                        onSelect: (String id) {
                          setState(() => _roleType = id);
                          _load();
                        },
                        options: const <(String, String)>[
                          ('TEACHER', 'Enseignant'),
                          ('ADMIN', 'Administratif'),
                          ('SUPPORT', 'Appui'),
                          ('DIRECTOR', 'Direction'),
                        ],
                      ),
                      const SizedBox(height: 8),
                      HrInfoRow(
                          label: 'Salaire de base mensuel',
                          value: hrMoney(_rate!.monthlyBaseSalary)),
                      HrInfoRow(
                          label: 'Taux horaire (173,33 h)',
                          value: _ratePerHour(
                              _rate!.monthlyBaseSalary, _rate!.hourlyRate)),
                      if (_rate!.overtimeMultiplier != null)
                        HrInfoRow(
                            label: 'Majoration heures sup.',
                            value: '× ${_rate!.overtimeMultiplier!.toStringAsFixed(1)}'),
                      HrInfoRow(
                          label: 'En vigueur depuis',
                          value: hrDate(_rate!.effectiveFrom)),
                      if (_rates != null) ...<Widget>[
                        const SizedBox(height: 8),
                        HrInfoRow(
                            label: 'CNSS employeur (hérité)',
                            value: _pct(_rates!.cnssEmployerRate)),
                        HrInfoRow(
                            label: 'CNSS salarié (hérité)',
                            value: _pct(_rates!.cnssEmployeeRate)),
                        HrInfoRow(
                            label: 'ITS 1re tranche (hérité)',
                            value: _pct(_rates!.its1Rate)),
                      ],
                    ],
                  ),
          ),
          const SizedBox(height: 12),
          FadeSlideIn(
            child: GradientButton(
              label: 'Modifier les barèmes de paie',
              icon: Icons.edit_note_outlined,
              height: 44,
              onPressed: _openEditRates,
            ),
          ),

          const SizedBox(height: 16),

          // ── Paramètres des contrats (déjà éditables — conservé) ──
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
                'Les taux CNSS et ITS réels proviennent de payroll_fiscal_rates et '
                'des barèmes fiscaux (RH > CNSS & Cotisations > Paramètres) — le '
                'barème ci-dessus pilote le taux horaire et les heures supplémentaires.',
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
// Feuille « barèmes de paie » — UPSERT réel (UpsertPayrollRateDto : countryCode,
// roleType, monthlyBaseSalary, hourlyRate, overtimeMultiplier, effectiveFrom).
// ─────────────────────────────────────────────────────────────────────────────
class _PayrollRatesSheet extends StatefulWidget {
  const _PayrollRatesSheet({
    required this.rate,
    required this.initialRoleType,
    required this.onSubmit,
  });

  final HrPayrollRateRow? rate;
  final String initialRoleType;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_PayrollRatesSheet> createState() => _PayrollRatesSheetState();
}

class _PayrollRatesSheetState extends State<_PayrollRatesSheet> {
  late String _roleType = widget.initialRoleType;
  late final TextEditingController _base = TextEditingController(
      text: widget.rate == null || widget.rate!.monthlyBaseSalary == 0
          ? ''
          : '${widget.rate!.monthlyBaseSalary.round()}');
  late final TextEditingController _hourly = TextEditingController(
      text: widget.rate == null || widget.rate!.hourlyRate == 0
          ? ''
          : '${_trimNum(widget.rate!.hourlyRate)}');
  late final TextEditingController _overtime = TextEditingController(
      text: widget.rate?.overtimeMultiplier == null
          ? '1.5'
          : '${_trimNum(widget.rate!.overtimeMultiplier!)}');
  late final TextEditingController _effective = TextEditingController(
      text: widget.rate?.effectiveFrom?.substring(0, 10) ??
          DateTime.now().toIso8601String().substring(0, 10));
  bool _loading = false;
  String? _error;

  static String _trimNum(num v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  Future<void> _submit() async {
    final num? base =
        num.tryParse(_base.text.replaceAll(RegExp(r'[\s,]'), ''));
    if (base == null || base <= 0) {
      setState(() => _error = 'Indiquez le salaire de base mensuel du barème.');
      return;
    }
    final num? hourly =
        num.tryParse(_hourly.text.replaceAll(RegExp(r'[\s,]'), ''));
    if (hourly == null || hourly <= 0) {
      // Repli : taux horaire dérivé de la base (173,33 h — même convention
      // que le moteur de paie : base ÷ 173,33).
      final num derived = base / 173.33;
      setState(() => _hourly.text = derived.toStringAsFixed(2));
    }
    if (_effective.text.trim().isEmpty) {
      setState(() => _error = 'Indiquez la date d\u2019effet du barème.');
      return;
    }
    final num? overtime = num.tryParse(_overtime.text.replaceAll(',', '.'));
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(<String, dynamic>{
        'countryCode': 'BJ',
        'roleType': _roleType,
        'monthlyBaseSalary': base,
        'hourlyRate': num.tryParse(_hourly.text.replaceAll(RegExp(r'[\s,]'), '')) ?? base / 173.33,
        if (overtime != null) 'overtimeMultiplier': overtime,
        'effectiveFrom': _effective.text.trim(),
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
          _error = 'Erreur lors de l\u2019enregistrement des barèmes.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Barèmes de paie',
      subtitle:
          'UPSERT par rôle — salaire de base, taux horaire et heures supplémentaires',
      submitLabel: 'Enregistrer le barème',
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
        HrSelectField(
          label: 'Rôle concerné',
          value: _roleType,
          options: const <(String, String)>[
            ('TEACHER', 'Enseignant'),
            ('ADMIN', 'Administratif'),
            ('SUPPORT', 'Personnel d\u2019appui'),
            ('DIRECTOR', 'Direction'),
          ],
          onChanged: (String? v) => setState(() => _roleType = v ?? 'TEACHER'),
        ),
        HrField(
          label: 'Salaire de base mensuel (FCFA)',
          controller: _base,
          keyboardType: TextInputType.number,
        ),
        HrField(
          label: 'Taux horaire (FCFA — vide = base ÷ 173,33)',
          controller: _hourly,
          keyboardType: TextInputType.number,
        ),
        HrField(
          label: 'Majoration heures supplémentaires (×)',
          controller: _overtime,
          keyboardType: TextInputType.number,
          hint: 'Ex. : 1.5',
        ),
        HrDateField(label: 'En vigueur depuis', controller: _effective),
        Text(
          'Le barème est versionné : une nouvelle date d\u2019effet crée une '
          'nouvelle période de validité (l\u2019historique de paie est préservé).',
          style: const TextStyle(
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
// Feuille « règles de contrat » (UpdateHrContractSettingsDto) — conservée.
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
