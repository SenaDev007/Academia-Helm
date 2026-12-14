import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_exception.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/constants/api_constants.dart';
import '../../core/models/models.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import '../../shared/profile/profile_sheet.dart';
import '../../shared/about/about_sheet.dart';
import '../../shared/widgets/offline_banner.dart';

/// Vue stratégique · Groupe scolaire — transposée de
/// `PromoterStrategicView.tsx` : thème ardoise sombre + or, 6 KPIs
/// consolidés animés, carte par établissement avec entrée directe.
class PromoteurScreen extends ConsumerStatefulWidget {
  const PromoteurScreen({super.key});

  @override
  ConsumerState<PromoteurScreen> createState() => _PromoteurScreenState();
}

class _PromoteurScreenState extends ConsumerState<PromoteurScreen> {
  ConsolidatedKpi? _data;
  bool _loading = true;
  String? _error;
  bool _entering = false;
  String? _enteringTenantId;

  final NumberFormat _fmt = NumberFormat.compact(locale: 'fr');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final dynamic res = await ref
          .read(apiClientProvider)
          .dio
          .get<dynamic>(ApiConstants.consolidatedKpi);
      if (!mounted) return;
      setState(() {
        _data = ConsolidatedKpi.fromJson(
            res.data is Map<String, dynamic> ? res.data as Map<String, dynamic> : const {});
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Impossible de charger les bilans consolidés.';
        _loading = false;
      });
    }
  }

  String _money(num value, String currency) =>
      '${_fmt.format(value)} ${currency == 'XOF' ? 'FCFA' : currency}';

  Future<void> _enterSchool(GroupSchoolKpi school) async {
    setState(() {
      _entering = true;
      _enteringTenantId = school.tenantId;
    });
    final bool ok = await ref
        .read(authControllerProvider.notifier)
        .selectTenant(school.tenantId);
    if (!mounted) return;
    setState(() => _entering = false);
    if (ok) {
      context.go('/school');
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ref.read(authControllerProvider).lastError ??
            "Impossible d'entrer dans l'établissement."),
      ));
    }
  }

  Future<void> _confirmLogout() async {
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Se déconnecter ?',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        content: const Text(
          'Votre session locale sera purgée de cet appareil.',
          style: TextStyle(fontSize: 13),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text(
              'Déconnexion',
              style: TextStyle(color: HelmPalette.crimson600),
            ),
          ),
        ],
      ),
    );
    if (yes == true && mounted) {
      await ref.read(authControllerProvider.notifier).logout();
      if (mounted) context.go('/portal');
    }
  }

  @override
  Widget build(BuildContext context) {
    final AuthState auth = ref.watch(authControllerProvider);
    final String period = _data?.periodLabel ?? '';

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Scaffold(
      backgroundColor: HelmPalette.graphite900,
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[Color(0xFF0F172A), Color(0xFF0A1530)],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: <Widget>[
              // ⭐ Offline-first : bandeau hors-ligne / écritures en attente.
              const OfflineBanner(),
              Expanded(
                child: RefreshIndicator(
                  color: HelmPalette.gold500,
                  backgroundColor: const Color(0xFF111C36),
                  onRefresh: _load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
                    children: <Widget>[
                // ── En-tête identité ──
                Row(
                  children: <Widget>[
                    const HelmLogo(size: 38),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const Text(
                            'Vue stratégique · Groupe scolaire',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${auth.user?.fullName ?? ''} · Promoteur',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.55),
                              fontSize: 11,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    // ⭐ 2026-12-12 — PAGE D'ACCUEIL : accès direct à la
                    //    vitrine depuis l'espace promoteur (aller-retour
                    //    accueil ↔ application, session conservée).
                    _iconAction(Icons.home_outlined, "Page d'accueil",
                        () => context.push('/home')),
                    _iconAction(Icons.person_outline, 'Mon profil',
                        () => showProfileSheet(context)),
                    // ⭐ 2026-12-14 — À propos : éditeur YEHI OR Tech (logo
                    //    officiel + contacts) — même feuille que les tiroirs.
                    _iconAction(Icons.info_outline, 'À propos',
                        () => showAboutSheet(context)),
                    const SizedBox(width: 8),
                    _iconAction(Icons.logout, 'Déconnexion', _confirmLogout),
                  ],
                ),
                if (period.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: HelmPalette.gold500.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: HelmPalette.gold500.withValues(alpha: 0.3)),
                    ),
                    child: Text(
                      'Période : $period',
                      style: const TextStyle(
                        color: HelmPalette.gold400,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),

                // ── KPIs consolidés ──
                if (_loading) ...<Widget>[
                  GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 1.5,
                    children: List<Widget>.filled(
                      6,
                      const ShimmerBox(height: 96, radius: 16),
                    ),
                  ),
                ] else if (_error != null) ...<Widget>[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 30),
                    child: ErrorPanel(message: _error!, onRetry: _load),
                  ),
                ] else ...<Widget>[
                  GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 1.5,
                    children: <Widget>[
                      _kpi(
                        icon: Icons.apartment,
                        label: 'Établissements',
                        value: (_data?.totalSchools ?? 0).toString(),
                      ),
                      _kpi(
                        icon: Icons.school,
                        label: 'Élèves',
                        value: _fmt.format(_data?.consolidated.totalStudents ?? 0),
                      ),
                      _kpi(
                        icon: Icons.work_outline,
                        label: 'Enseignants',
                        value: _fmt.format(_data?.consolidated.totalTeachers ?? 0),
                      ),
                      _kpi(
                        icon: Icons.payments_outlined,
                        label: 'Recettes encaissées',
                        value: _money(
                            _data?.consolidated.totalRevenue ?? 0,
                            _data?.consolidated.currency ?? 'XOF'),
                      ),
                      _kpi(
                        icon: Icons.warning_amber_rounded,
                        label: 'Impayés',
                        value: _money(
                            _data?.consolidated.unpaidAmount ?? 0,
                            _data?.consolidated.currency ?? 'XOF'),
                        danger: (_data?.consolidated.unpaidAmount ?? 0) > 0,
                      ),
                      _kpi(
                        icon: Icons.speed,
                        label: 'Recouvrement moyen',
                        value:
                            '${(_data?.consolidated.averageRecoveryRate ?? 0).toStringAsFixed(1)} %',
                        accent: HelmPalette.emerald,
                      ),
                    ],
                  ),
                ],

                const SizedBox(height: 22),
                // ── Vos établissements ──
                Row(
                  children: <Widget>[
                    Container(width: 3, height: 16, color: HelmPalette.gold500),
                    const SizedBox(width: 8),
                    const Text(
                      'Vos établissements',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${_data?.bySchool.length ?? 0}',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.45),
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_loading)
                  ...List<Widget>.generate(
                    2,
                    (_) => const Padding(
                      padding: EdgeInsets.only(bottom: 10),
                      child: ShimmerBox(height: 132, radius: 16),
                    ),
                  )
                else if (_data != null && _data!.bySchool.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 18),
                    child: Text(
                      'Aucun établissement rattaché à votre compte promoteur.',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.55),
                        fontSize: 12.5,
                      ),
                    ),
                  )
                else
                  ..._data!.bySchool.map(_schoolCard),
              ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _iconAction(IconData icon, String tooltip, VoidCallback onTap) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            child: Icon(icon, size: 18, color: Colors.white.withValues(alpha: 0.85)),
          ),
        ),
      ),
    );
  }

  Widget _kpi({
    required IconData icon,
    required String label,
    required String value,
    bool danger = false,
    Color? accent,
  }) {
    final Color accentColor = danger
        ? const Color(0xFFF87171)
        : (accent ?? HelmPalette.gold500);
    return FadeSlideIn(
      horizontalOffset: const Offset(0, 8),
      child: Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.055),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    color: accentColor.withValues(alpha: 0.14),
                  ),
                  child: Icon(icon, size: 15, color: accentColor),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.62),
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      height: 1.1,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            Text(
              value,
              style: TextStyle(
                color: danger ? const Color(0xFFFCA5A5) : Colors.white,
                fontSize: 16.5,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.2,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _schoolCard(GroupSchoolKpi school) {
    final bool entering = _entering && _enteringTenantId == school.tenantId;
    return FadeSlideIn(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  SchoolLogoAvatar(logoUrl: school.logoUrl, size: 40, radius: 11),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          school.schoolName,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          <String>[
                            if (school.city != null && school.city!.isNotEmpty)
                              school.city!,
                            if (school.periodLabel.isNotEmpty) school.periodLabel,
                          ].join(' · '),
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.5),
                            fontSize: 10.5,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  _miniKpi(Icons.school, 'Élèves',
                      _fmt.format(school.totalStudents)),
                  const SizedBox(width: 8),
                  _miniKpi(Icons.work_outline, 'Enseignants',
                      _fmt.format(school.totalTeachers)),
                  const SizedBox(width: 8),
                  _miniKpi(Icons.speed, 'Recouvrement',
                      '${school.recoveryRate.toStringAsFixed(0)} %',
                      color: HelmPalette.emerald),
                ],
              ),
              if (school.unpaidAmount > 0) ...<Widget>[
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    const Icon(Icons.warning_amber_rounded,
                        size: 13, color: Color(0xFFF87171)),
                    const SizedBox(width: 5),
                    Text(
                      'Impayés : ${_money(school.unpaidAmount, school.currency)}',
                      style: const TextStyle(
                        color: Color(0xFFFCA5A5),
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: GradientButton(
                  label: 'Entrer dans l\'établissement',
                  icon: Icons.arrow_forward,
                  loading: entering,
                  onPressed: entering ? null : () => _enterSchool(school),
                  gradient: HelmPalette.goldCta,
                  foregroundColor: HelmPalette.navy900,
                  height: 44,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _miniKpi(IconData icon, String label, String value, {Color? color}) {
    final Color c = color ?? Colors.white.withValues(alpha: 0.75);
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.045),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Column(
          children: <Widget>[
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(icon, size: 11, color: c),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    label,
                    style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.5), fontSize: 9.5),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              value,
              style: TextStyle(
                color: color ?? Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
