import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Tableau de bord » (HROverview.tsx web).
//   • GET /hr/overview/dashboard
//   KPIs : Effectif Total (+ ens./admin), En attente signature (contrats),
//   Masse Salariale (dernier mois validé), Charges Sociales (CNSS estimées)
//   + Évolution de la masse salariale (6 derniers mois) + Alertes ORION RH.
//
// ⭐ 2026-12-09 — PARITÉ WEB ↔ MOBILE : les 4 « Actions Rapides » du web
//   (HROverview.tsx L269-274 — Générer la paie / Déclaration CNSS /
//   Nouveau Recrutement / Gérer les indemnités) sont des CARTES D'ACTION
//   ici : chacune ouvre une feuille de création rapide DANS l'onglet
//   (les 4 mêmes endpoints d'écriture que les onglets spécialisés) :
//   • POST /hr/payroll/periods      — créer la période de paie du mois
//   • POST /hr/cnss/declarations    — créer la déclaration CNSS du mois
//   • POST /hr/recruitment/jobs     — publier une offre d'emploi
//   • POST /hr/allowances/types     — créer un type d'indemnité
// ═══════════════════════════════════════════════════════════════════════════

class HrOverviewTab extends ConsumerStatefulWidget {
  const HrOverviewTab({super.key});

  @override
  ConsumerState<HrOverviewTab> createState() => _HrOverviewTabState();
}

class _HrOverviewTabState extends ConsumerState<HrOverviewTab> {
  HrRepository? _repo;
  bool _loading = true;
  HrSnapshot? _snapshot;
  List<PayrollEvolutionPoint> _evolution = const <PayrollEvolutionPoint>[];
  List<Map<String, dynamic>> _orionAlerts = const <Map<String, dynamic>>[];
  int _maxEvolution = 1;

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
      final Map<String, dynamic>? data = await _repo!.overviewDashboard(
          tenantId, yearId ?? '');
      if (!mounted) return;
      final Map<String, dynamic> snap = data?['snapshot'] is Map<String, dynamic>
          ? data!['snapshot'] as Map<String, dynamic>
          : const <String, dynamic>{};
      final List<PayrollEvolutionPoint> evolution =
          _asPoints(data?['evolution']);
      num maxVal = 1;
      for (final PayrollEvolutionPoint p in evolution) {
        if (p.total > maxVal) maxVal = p.total;
      }
      setState(() {
        _snapshot = HrSnapshot.fromJson(snap);
        _evolution = evolution;
        _maxEvolution = maxVal <= 0 ? 1 : maxVal.toInt();
        _orionAlerts = data?['orionAlerts'] is List
            ? (data!['orionAlerts'] as List)
                .whereType<Map<String, dynamic>>()
                .toList()
            : const <Map<String, dynamic>>[];
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<PayrollEvolutionPoint> _asPoints(dynamic raw) {
    final List<dynamic> list = raw is List ? raw : const <dynamic>[];
    return list
        .whereType<Map<String, dynamic>>()
        .map(PayrollEvolutionPoint.fromJson)
        .toList();
  }

  // ══════════════════════════════════════════════════════════════════════
  // ⭐ 2026-12-09 — ACTIONS RAPIDES (miroir HROverview.tsx L269-274) :
  //    feuilles de création rapide consommant les MÊMES endpoints que les
  //    onglets spécialisés (paie, CNSS, recrutement, indemnités).
  // ══════════════════════════════════════════════════════════════════════

  // 1. Générer la paie — création rapide de la période mensuelle
  //    (POST /hr/payroll/periods — payload identique à hr_tab_payroll).
  Future<void> _quickPayrollPeriod() async {
    final String? yearId = hrAcademicYearId(ref);
    await hrShowSheet(
      context,
      builder: (_) => _QuickPayrollPeriodSheet(
        onSubmit: (int month, int year) async {
          if (yearId == null || yearId.isEmpty) {
            throw const ApiException(message: 'Aucune année académique active.');
          }
          final DateTime start = DateTime(year, month, 1);
          final DateTime end = DateTime(year, month + 1, 0, 23, 59, 59);
          await _repo!.createPayrollPeriod(<String, dynamic>{
            'name': '${kMonthNames[month - 1]} $year',
            'month': '$year-${month.toString().padLeft(2, '0')}',
            'periodType': 'MONTHLY',
            'startDate': start.toIso8601String(),
            'endDate': end.toIso8601String(),
            'academicYearId': yearId,
          });
          if (mounted) {
            Navigator.of(context).pop();
            hrToast(context,
                'Période de paie « ${kMonthNames[month - 1]} $year » créée — '
                'ouvrez l\u2019onglet Paie pour générer et calculer les lignes.');
          }
          _load();
        },
      ),
    );
  }

  // 2. Déclaration CNSS — création rapide du mois choisi
  //    (POST /hr/cnss/declarations — payload identique à hr_tab_cnss).
  Future<void> _quickCnssDeclaration() async {
    final String? yearId = hrAcademicYearId(ref);
    await hrShowSheet(
      context,
      builder: (_) => _QuickMonthSheet(
        title: 'Déclaration CNSS',
        subtitle: 'Créer la déclaration du mois — elle se synchronise depuis la paie',
        submitLabel: 'Créer la déclaration',
        submitIcon: Icons.shield_outlined,
        onSubmit: (int month, int year) async {
          if (yearId == null || yearId.isEmpty) {
            throw const ApiException(message: 'Aucune année académique active.');
          }
          final String monthKey = '$year-${month.toString().padLeft(2, '0')}';
          await _repo!.createCnssDeclaration(<String, dynamic>{
            'academicYearId': yearId,
            'periodStart': '$monthKey-01',
            'periodEnd': monthKey,
          });
          if (mounted) {
            Navigator.of(context).pop();
            hrToast(context,
                'Déclaration CNSS ${kMonthNames[month - 1]} $year créée — '
                'synchronisez depuis la paie puis transmettez-la.');
          }
          _load();
        },
      ),
    );
  }

  // 3. Nouveau Recrutement — publication rapide d'une offre
  //    (POST /hr/recruitment/jobs — payload identique à hr_tab_recruitment,
  //    statut « PUBLIÉE » : visible immédiatement sur le portail carrière).
  Future<void> _quickJobOffer() async {
    await hrShowSheet(
      context,
      builder: (_) => _QuickJobSheet(
        onSubmit: (Map<String, dynamic> payload) async {
          await _repo!.createJob(payload);
          if (mounted) {
            Navigator.of(context).pop();
            hrToast(context,
                'Offre « ${payload['title'] ?? ''} » publiée — visible sur le '
                'portail carrière. Ouvrez l\u2019onglet Recrutement pour suivre '
                'les candidatures.');
          }
        },
      ),
    );
  }

  // 4. Gérer les indemnités — création rapide d'un type d'indemnité
  //    (POST /hr/allowances/types — payload identique à hr_tab_allowances).
  Future<void> _quickAllowanceType() async {
    await hrShowSheet(
      context,
      builder: (_) => _QuickAllowanceTypeSheet(
        onSubmit: (Map<String, dynamic> payload) async {
          await _repo!.createAllowanceType(payload);
          if (mounted) {
            Navigator.of(context).pop();
            hrToast(context,
                'Type d\u2019indemnité « ${payload['name'] ?? ''} » créé — '
                'affectez-le aux collaborateurs depuis l\u2019onglet Indemnités.');
          }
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
          for (int i = 0; i < 4; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 74, radius: 14),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    final HrSnapshot snap = _snapshot ??
        const HrSnapshot(
          totalStaff: 0,
          totalTeachers: 0,
          totalAdmin: 0,
          monthlyPayroll: 0,
          cnssCharges: 0,
          leaveCount: 0,
          pendingSignatureContracts: 0,
        );
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── KPIs (mapping exact HROverview.tsx) ──
          Row(
            children: <Widget>[
              Expanded(
                child: HrStatCard(
                  label: 'Effectif Total',
                  value: '${snap.totalStaff}',
                  sub: '${snap.totalTeachers} ens. · ${snap.totalAdmin} admin',
                  icon: Icons.groups_2,
                  bg: const Color(0xFFEFF6FF),
                  fg: HelmPalette.navy700,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'En attente signature',
                  value: '${snap.pendingSignatureContracts}',
                  sub: 'Contrats non signés',
                  icon: Icons.draw_outlined,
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
                  label: 'Masse Salariale',
                  value: hrMoney(snap.monthlyPayroll),
                  sub: 'Dernier mois validé',
                  icon: Icons.payments_outlined,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'Charges Sociales',
                  value: hrMoney(snap.cnssCharges),
                  sub: 'Cotisations CNSS estimées',
                  icon: Icons.shield_outlined,
                  bg: const Color(0xFFF5F3FF),
                  fg: const Color(0xFF6D28D9),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // ── ⭐ Actions Rapides (miroir HROverview.tsx L261-291) ──
          HrSectionHeader(title: 'Actions Rapides'),
          Row(
            children: <Widget>[
              Expanded(
                child: _QuickActionCard(
                  label: 'Générer la paie',
                  icon: Icons.payments_outlined,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                  onTap: _quickPayrollPeriod,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _QuickActionCard(
                  label: 'Déclaration CNSS',
                  icon: Icons.shield_outlined,
                  bg: const Color(0xFFF5F3FF),
                  fg: const Color(0xFF6D28D9),
                  onTap: _quickCnssDeclaration,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: _QuickActionCard(
                  label: 'Nouveau Recrutement',
                  icon: Icons.work_outline,
                  bg: const Color(0xFFEFF6FF),
                  fg: HelmPalette.navy700,
                  onTap: _quickJobOffer,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _QuickActionCard(
                  label: 'Gérer les indemnités',
                  icon: Icons.card_membership_outlined,
                  bg: const Color(0xFFFFF7ED),
                  fg: const Color(0xFF9A3412),
                  onTap: _quickAllowanceType,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // ── Évolution de la masse salariale (6 derniers mois) ──
          HrSectionHeader(title: 'Évolution de la masse salariale'),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: _evolution.isEmpty
                ? const Text(
                    'Aucune paie validée pour l\u2019instant — l\u2019historique '
                    'se remplira au fil des périodes clôturées.',
                    style: TextStyle(
                        fontSize: 11.5, color: HelmPalette.graphite500),
                  )
                : Column(
                    children: <Widget>[
                      for (final PayrollEvolutionPoint p in _evolution)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            children: <Widget>[
                              SizedBox(
                                width: 64,
                                child: Text(
                                  p.month ?? '—',
                                  style: const TextStyle(
                                      fontSize: 9.5,
                                      color: HelmPalette.graphite500,
                                      fontWeight: FontWeight.w700),
                                ),
                              ),
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: LinearProgressIndicator(
                                    value: (p.total / _maxEvolution)
                                        .clamp(0.0, 1.0),
                                    minHeight: 8,
                                    backgroundColor: HelmPalette.mist,
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                        HelmPalette.navySite),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 96,
                                child: Text(
                                  hrMoney(p.total),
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
          ),
          const SizedBox(height: 16),

          // ── Congés en cours (compteur du snapshot) ──
          HrSectionHeader(title: 'Congés & absences en cours'),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.event_busy,
                      size: 17, color: HelmPalette.navy700),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${snap.leaveCount} demande(s) de congé enregistrée(s)',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.graphite900,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ── Alertes ORION RH ──
          HrSectionHeader(title: 'Cockpit ORION & alertes IA'),
          if (_orionAlerts.isEmpty)
            const HrEmptyState(
              message:
                  'Aucune alerte ORION — la vigilance RH (contrats, fin de '
                  'période d\u2019essai, anniversaires de contrat) s\u2019affiche ici.',
              icon: Icons.psychology_alt_outlined,
            )
          else
            ..._orionAlerts.take(5).map(_OrionAlertTile.new),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ⭐ 2026-12-09 — Carte d'action rapide (miroir des « Links » d'action web :
// icône + libellé + chevron, fond pastillé).
// ─────────────────────────────────────────────────────────────────────────────
class _QuickActionCard extends StatelessWidget {
  const _QuickActionCard({
    required this.label,
    required this.icon,
    required this.bg,
    required this.fg,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color bg;
  final Color fg;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 16, color: fg),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                    height: 1.25,
                  ),
                ),
              ),
              Icon(Icons.chevron_right, size: 15, color: fg),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille rapide « période de paie » (mois + année) — POST /hr/payroll/periods.
// ─────────────────────────────────────────────────────────────────────────────
class _QuickPayrollPeriodSheet extends StatefulWidget {
  const _QuickPayrollPeriodSheet({required this.onSubmit});

  final Future<void> Function(int month, int year) onSubmit;

  @override
  State<_QuickPayrollPeriodSheet> createState() =>
      _QuickPayrollPeriodSheetState();
}

class _QuickPayrollPeriodSheetState extends State<_QuickPayrollPeriodSheet> {
  int _month = DateTime.now().month;
  int _year = DateTime.now().year;
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(_month, _year);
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
          _error = 'Erreur lors de la création de la période de paie.';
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
      title: 'Générer la paie',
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
            'La période couvre ${kMonthNames[_month - 1]} $_year du 1er au '
            'dernier jour du mois. Le lot de paie et les déclarations '
            'CNSS/IST s\u2019y rattachent.',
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
// Feuille rapide « mois » générique (CNSS) — POST /hr/cnss/declarations.
// ─────────────────────────────────────────────────────────────────────────────
class _QuickMonthSheet extends StatefulWidget {
  const _QuickMonthSheet({
    required this.title,
    required this.subtitle,
    required this.submitLabel,
    required this.submitIcon,
    required this.onSubmit,
  });

  final String title;
  final String subtitle;
  final String submitLabel;
  final IconData submitIcon;
  final Future<void> Function(int month, int year) onSubmit;

  @override
  State<_QuickMonthSheet> createState() => _QuickMonthSheetState();
}

class _QuickMonthSheetState extends State<_QuickMonthSheet> {
  int _month = DateTime.now().month;
  int _year = DateTime.now().year;
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(_month, _year);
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
          _error = 'Erreur lors de la création.';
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
      title: widget.title,
      subtitle: widget.subtitle,
      submitLabel: widget.submitLabel,
      submitIcon: widget.submitIcon,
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

// ─────────────────────────────────────────────────────────────────────────────
// Feuille rapide « offre d'emploi » — POST /hr/recruitment/jobs (PUBLIÉE).
// ─────────────────────────────────────────────────────────────────────────────
class _QuickJobSheet extends StatefulWidget {
  const _QuickJobSheet({required this.onSubmit});

  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_QuickJobSheet> createState() => _QuickJobSheetState();
}

class _QuickJobSheetState extends State<_QuickJobSheet> {
  final TextEditingController _title = TextEditingController();
  final TextEditingController _department = TextEditingController();
  final TextEditingController _description = TextEditingController();
  String _contractType = 'CDI';
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    if (_title.text.trim().isEmpty) {
      setState(() => _error = 'L\u2019intitulé du poste est obligatoire.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(<String, dynamic>{
        'title': _title.text.trim(),
        'department': _department.text.trim().isEmpty
            ? null
            : _department.text.trim(),
        'description':
            _description.text.trim().isEmpty ? null : _description.text.trim(),
        'contractType': _contractType,
        'status': 'PUBLIÉE',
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
          _error = 'Erreur lors de la publication de l\u2019offre.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Nouveau Recrutement',
      subtitle: 'Publier une offre — visible immédiatement sur le portail carrière',
      submitLabel: 'Publier l\u2019offre',
      submitIcon: Icons.campaign_outlined,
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
          label: 'Intitulé du poste',
          controller: _title,
          hint: 'Ex. : Enseignant des matières scientifiques',
        ),
        HrField(label: 'Département', controller: _department, hint: 'Ex. : Secondaire'),
        HrSelectField(
          label: 'Type de contrat',
          value: _contractType,
          options: const <(String, String)>[
            ('CDI', 'CDI'),
            ('CDD', 'CDD'),
            ('VACATAIRE', 'Vacataire'),
            ('STAGE', 'Stage'),
            ('CONSULTANT', 'Consultant'),
            ('PRESTATION', 'Prestation de service'),
          ],
          onChanged: (String? v) => setState(() => _contractType = v ?? 'CDI'),
        ),
        HrField(
          label: 'Description / missions',
          controller: _description,
          maxLines: 4,
          hint: 'Missions principales, profil recherché…',
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille rapide « type d'indemnité » — POST /hr/allowances/types.
// ─────────────────────────────────────────────────────────────────────────────
class _QuickAllowanceTypeSheet extends StatefulWidget {
  const _QuickAllowanceTypeSheet({required this.onSubmit});

  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_QuickAllowanceTypeSheet> createState() =>
      _QuickAllowanceTypeSheetState();
}

class _QuickAllowanceTypeSheetState extends State<_QuickAllowanceTypeSheet> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _code = TextEditingController();
  final TextEditingController _amount = TextEditingController();
  bool _taxable = false;
  bool _cnss = false;
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    if (_name.text.trim().isEmpty) {
      setState(() => _error = 'Le libellé de l\u2019indemnité est obligatoire.');
      return;
    }
    final num? amount =
        num.tryParse(_amount.text.trim().replaceAll(',', '.'));
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(<String, dynamic>{
        'name': _name.text.trim(),
        'code': _code.text.trim().isEmpty
            ? _name.text.trim().toUpperCase().replaceAll(RegExp(r'\s+'), '_')
            : _code.text.trim().toUpperCase(),
        'defaultAmount': amount ?? 0,
        'isTaxable': _taxable,
        'isCnss': _cnss,
        'isFixed': true,
        'isActive': true,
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
          _error = 'Erreur lors de la création du type d\u2019indemnité.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Gérer les indemnités',
      subtitle: 'Créer un type d\u2019indemnité — puis affectez-le aux collaborateurs',
      submitLabel: 'Créer le type',
      submitIcon: Icons.card_membership_outlined,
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
          label: 'Libellé',
          controller: _name,
          hint: 'Ex. : Prime de rentrée',
        ),
        HrField(
          label: 'Code (optionnel)',
          controller: _code,
          hint: 'Ex. : PRIME_RENTREE — dérivé du libellé sinon',
        ),
        HrField(
          label: 'Montant par défaut (F)',
          controller: _amount,
          keyboardType: TextInputType.number,
        ),
        SwitchListTile(
          value: _taxable,
          onChanged: (bool v) => setState(() => _taxable = v),
          activeColor: HelmPalette.navySite,
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Imposable (ITS)',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
          ),
        ),
        SwitchListTile(
          value: _cnss,
          onChanged: (bool v) => setState(() => _cnss = v),
          activeColor: HelmPalette.navySite,
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Soumis à cotisation CNSS',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}

class _OrionAlertTile extends StatelessWidget {
  const _OrionAlertTile(this.alert);

  final Map<String, dynamic> alert;

  @override
  Widget build(BuildContext context) {
    final String title = '${alert['title'] ?? alert['type'] ?? 'Alerte'}';
    final String message = '${alert['message'] ?? alert['description'] ?? ''}';
    final String severity =
        '${alert['severity'] ?? alert['level'] ?? 'INFO'}'.toUpperCase();
    final Color fg = severity == 'CRITICAL' || severity == 'HIGH'
        ? const Color(0xFFBE123C)
        : severity == 'MEDIUM' || severity == 'WARNING'
            ? const Color(0xFFB45309)
            : HelmPalette.navy700;
    final Color bg = severity == 'CRITICAL' || severity == 'HIGH'
        ? const Color(0xFFFFF1F2)
        : severity == 'MEDIUM' || severity == 'WARNING'
            ? const Color(0xFFFEF3C7)
            : const Color(0xFFEFF6FF);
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
              color: bg,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(Icons.insights, size: 15, color: fg),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                if (message.isNotEmpty)
                  Text(
                    message,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 9.5, color: HelmPalette.graphite500),
                  ),
              ],
            ),
          ),
          HrStatusBadge(label: severity, bg: bg, fg: fg),
        ],
      ),
    );
  }
}
