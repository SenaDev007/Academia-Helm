import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/auth/academic_year_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'discipline_repository.dart';
import 'discipline_sheets.dart';
import 'discipline_shared.dart';
import 'package:flutter/foundation.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Vie Scolaire — Onglet « Barème des fautes » (RulesTab web).
//   • GET /discipline/conduct/rules?academicYearId=
// Liste des règles : faute, description, heures de retenue, points déduits,
// gravité (Mineure / Modérée / Grave / Critique). CRUD complet mobile :
// « Modifier » ouvre le RuleSheet (PUT rules), « Supprimer » désactive la
// règle (PUT rules isActive:false) après confirmation — mêmes endpoints que
// le web.
// ═══════════════════════════════════════════════════════════════════════════

class DisciplineRulesTab extends ConsumerStatefulWidget {
  const DisciplineRulesTab({super.key, this.reloadSignal});

  /// Signal émis par l'en-tête du module après un succès — déclenche un
  /// rechargement des données de l'onglet (ValueNotifier<int> incrémenté).
  final ValueListenable<int>? reloadSignal;

  @override
  ConsumerState<DisciplineRulesTab> createState() => _DisciplineRulesTabState();
}

class _DisciplineRulesTabState extends ConsumerState<DisciplineRulesTab> {
  DisciplineRepository? _repo;
  bool _loading = true;
  bool _failed = false;
  bool _inFlight = false; // anti double-vol (la charge INITIALE reste permise)
  List<DiscRule> _rules = const <DiscRule>[];

  int get _activeRulesCount =>
      _rules.where((DiscRule r) => r.isActive).length;

  int get _majorRulesCount => _rules
      .where((DiscRule r) =>
          r.severity == 'MAJOR' || r.severity == 'CRITICAL')
      .length;

  @override
  void initState() {
    super.initState();
    widget.reloadSignal?.addListener(_onReloadSignal);
    _load();
  }

  @override
  void dispose() {
    widget.reloadSignal?.removeListener(_onReloadSignal);
    super.dispose();
  }

  void _onReloadSignal() {
    if (mounted && !_loading) _load();
  }

  /// ⭐ FIX « les données disparaissent » — même contrat que l'onglet
  /// Sanctions : année résolue, données collantes, échec non destructeur,
  /// pull-to-refresh réseau forcé.
  Future<void> _load({bool forceNetwork = false}) async {
    if (_inFlight) return;
    _inFlight = true;
    if (mounted) setState(() => _loading = true);
    bool ok = false;
    try {
      final AcademicYearState ys =
          await ref.read(academicYearProvider.notifier).ensureResolved();
      final String? yearId = ys.yearId;
      if (yearId == null || yearId.isEmpty) {
        if (mounted) {
          setState(() {
            _loading = false;
            _failed = _rules.isEmpty;
          });
        }
        return;
      }
      _repo ??= DisciplineRepository(ref.read(apiClientProvider).dio);
      if (forceNetwork) ApiClient.bypassCache = true;
      final List<DiscRule> rules = await _repo!.rules(yearId);
      if (!mounted) return;
      setState(() {
        _rules = rules;
        _loading = false;
        _failed = false;
      });
      ok = true;
    } catch (_) {
      // Les données déjà chargées restent affichées — jamais d'écran vide.
      if (mounted) setState(() => _loading = false);
    } finally {
      _inFlight = false;
      if (forceNetwork) ApiClient.bypassCache = false;
      if (mounted && !ok && !_loading) {
        setState(() => _failed = _rules.isEmpty);
      }
    }
  }

  /// « Modifier » — RuleSheet pré-rempli, PUT rules isActive:true en succès.
  Future<void> _editRule(DiscRule rule) async {
    final DisciplineRepository? repo = _repo;
    final String? yearId = discAcademicYearId(ref);
    if (repo == null || yearId == null || yearId.isEmpty) {
      if (!mounted) return;
      discShowSnack(
        context,
        message:
            "Aucune année académique active — impossible de modifier la règle.",
        ok: false,
      );
      return;
    }
    final bool? saved = await discShowModalSheet<bool>(
      context,
      RuleSheet(repo: repo, yearId: yearId, rule: rule),
    );
    if (saved == true) _load();
  }

  /// « Supprimer » — confirmation puis PUT rules {id, isActive:false}
  /// (la règle est désactivée, comme le web).
  Future<void> _deleteRule(DiscRule rule) async {
    final DisciplineRepository? repo = _repo;
    if (repo == null) return;
    final DiscConfirmResult? result =
        await discShowModalSheet<DiscConfirmResult>(
      context,
      DiscConfirmSheet(
        title: 'Supprimer la règle',
        message:
            'Voulez-vous vraiment supprimer cette règle ? La règle sera désactivée et n\'apparaîtra plus dans le barème.',
        dangerLabel: 'Supprimer',
        onConfirm: (String reason) async {
          final bool ok = await repo.updateRule(id: rule.id, isActive: false);
          if (!mounted) return ok;
          if (ok) {
            discShowSnack(
              context,
              message:
                  'Règle supprimée — elle n\'apparaîtra plus dans le barème',
              ok: true,
            );
          } else {
            discShowSnack(
              context,
              message:
                  'Impossible de supprimer la règle — vérifiez la connexion puis réessayez.',
              ok: false,
            );
          }
          return ok;
        },
      ),
    );
    if (result?.confirmed == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    // ⭐ Données COLLANTES — squelette uniquement à la toute première charge.
    if (_loading && _rules.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 5; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 64, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    return RefreshIndicator(
      onRefresh: () => _load(forceNetwork: true),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Bandeau de réessai (échec réseau silencieux) ──
          if (_failed && !_loading)
            DiscRetryBanner(onRetry: () => _load(forceNetwork: true)),
          // ── KPIs ──
          Row(
            children: <Widget>[
              Expanded(
                child: DiscStatCard(
                  label: 'Règles',
                  value: '${_rules.length}',
                  sub: 'fautes référencées',
                  icon: Icons.rule_outlined,
                  bg: const Color(0xFFEFF6FF),
                  fg: HelmPalette.navy700,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DiscStatCard(
                  label: 'Actives',
                  value: '$_activeRulesCount',
                  icon: Icons.check_circle_outline,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DiscStatCard(
                  label: 'Graves+',
                  value: '$_majorRulesCount',
                  sub: 'MAJOR / CRITICAL',
                  icon: Icons.error_outline,
                  bg: const Color(0xFFFFE4E6),
                  fg: const Color(0xFF9F1239),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // ── Liste des règles ──
          DiscSectionHeader(
              title: 'Barème des fautes',
              trailing: DiscStatusBadge(
                label: '${_rules.length} règle(s)',
                bg: const Color(0xFFEFF6FF),
                fg: HelmPalette.navy700,
              )),
          if (_rules.isEmpty)
            const DiscEmptyState(
              message:
                  'Aucune règle configurée. Utilisez le bouton « Nouvelle règle » '
                  'de l\'en-tête pour créer le barème des fautes.',
              icon: Icons.rule_outlined,
            )
          else
            ..._rules.map(
              (DiscRule r) => _RuleTile(
                r,
                onEdit: () => _editRule(r),
                onDelete: () => _deleteRule(r),
              ),
            ),
        ],
      ),
    );
  }
}

/// Tuile règle — faute, description, heures, points, gravité + actions
/// Modifier (RuleSheet) / Supprimer (désactivation).
class _RuleTile extends StatelessWidget {
  const _RuleTile(
    this.rule, {
    required this.onEdit,
    required this.onDelete,
  });

  final DiscRule rule;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final ({String label, Color bg, Color fg, Color border}) severity =
        kDiscSeverityBadges[rule.severity] ??
            (
              label: rule.severity,
              bg: const Color(0xFFF1F5F9),
              fg: const Color(0xFF475569),
              border: const Color(0xFFE2E8F0),
            );
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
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
                  rule.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              DiscStatusBadge(
                label: severity.label,
                bg: severity.bg,
                fg: severity.fg,
                border: severity.border,
              ),
            ],
          ),
          if (rule.description != null && rule.description!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 3),
            Text(
              rule.description!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10.5,
                color: HelmPalette.graphite500,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${rule.hoursPenalty.toStringAsFixed(
                      rule.hoursPenalty == rule.hoursPenalty.roundToDouble() ? 0 : 1)}h de retenue',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF475569),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFE4E6),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '-${rule.pointsDeducted.toStringAsFixed(
                      rule.pointsDeducted == rule.pointsDeducted.roundToDouble() ? 0 : 1)} pts',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF9F1239),
                  ),
                ),
              ),
              const Spacer(),
              if (!rule.isActive)
                const DiscStatusBadge(
                  label: 'Inactive',
                  bg: Color(0xFFF1F5F9),
                  fg: Color(0xFF64748B),
                ),
              const SizedBox(width: 10),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  InkWell(
                    onTap: onEdit,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.edit_outlined,
                          size: 15, color: HelmPalette.navy700),
                    ),
                  ),
                  const SizedBox(width: 6),
                  InkWell(
                    onTap: onDelete,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFE4E6),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.delete_outline,
                          size: 15, color: HelmPalette.crimson600),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
