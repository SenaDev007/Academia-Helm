import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/auth/academic_year_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'discipline_repository.dart';
import 'discipline_shared.dart';
import 'package:flutter/foundation.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Vie Scolaire — Onglet « Compteur de conduite » (ConductTab web).
//   • GET /discipline/conduct/sanctions (actives uniquement)
//   • GET /discipline/conduct/settings (référence + seuil critique)
// Calcul client identique au web : conduite finale = max(0, référence −
// somme des points déduits des sanctions ACTIVES), triée du pire au meilleur.
// Statuts : Critique ≤ seuil, Attention ≤ référence/2, sinon OK.
// ═══════════════════════════════════════════════════════════════════════════

class DisciplineConductTab extends ConsumerStatefulWidget {
  const DisciplineConductTab({super.key, this.reloadSignal});

  /// Signal émis par l'en-tête du module après un succès (ex: nouvelle
  /// sanction, paramètres sauvegardés) — déclenche un rechargement des
  /// données de l'onglet (ValueNotifier<int> incrémenté).
  final ValueListenable<int>? reloadSignal;

  @override
  ConsumerState<DisciplineConductTab> createState() =>
      _DisciplineConductTabState();
}

class _DisciplineConductTabState extends ConsumerState<DisciplineConductTab> {
  DisciplineRepository? _repo;
  bool _loading = true;
  bool _failed = false;
  bool _inFlight = false; // anti double-vol (la charge INITIALE reste permise)
  List<DiscConductRow> _rows = const <DiscConductRow>[];
  DiscConductSettings _settings = const DiscConductSettings.defaults();
  String _search = '';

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

  /// ⭐ FIX « compteur de conduite vide » — même contrat que l'onglet
  /// Sanctions : année ATTENDUE (ensureResolved) avant de lire l'id, GET
  /// STRICTS (`*Strict`) en parallèle — un échec réseau renvoie null via
  /// [_guard] au lieu d'une liste vide qui écrasait les compteurs affichés
  /// (avant : sanctions [] → tab « Aucune donnée » sans aucune erreur) ;
  /// données collantes, échec non destructeur, bandeau Réessayer, réseau
  /// forcé au pull-to-refresh.
  Future<void> _load({bool forceNetwork = false}) async {
    if (_inFlight) return;
    _inFlight = true;
    if (mounted) setState(() => _loading = true);
    try {
      final AcademicYearState ys =
          await ref.read(academicYearProvider.notifier).ensureResolved();
      final String? yearId = ys.yearId;
      if (yearId == null || yearId.isEmpty) {
        if (mounted) {
          setState(() {
            _loading = false;
            _failed = _rows.isEmpty;
          });
        }
        return;
      }
      _repo ??= DisciplineRepository(ref.read(apiClientProvider).dio);
      final DisciplineRepository repo = _repo!;
      if (forceNetwork) ApiClient.bypassCache = true;
      final List<dynamic> results = await Future.wait(<Future<dynamic>>[
        _guard<List<DiscSanction>>(repo.sanctionsStrict(yearId)),
        _guard<DiscConductSettings>(repo.conductSettingsStrict(yearId)),
      ]);
      if (!mounted) return;
      final List<DiscSanction>? sanctions = results[0] as List<DiscSanction>?;
      final DiscConductSettings? settings =
          results[1] as DiscConductSettings?;
      setState(() {
        // Données COLLANTES : on ne remplace QUE ce qui a (re)chargé avec
        // succès — les paramètres avant l'agrégation (référence à jour).
        if (settings != null) _settings = settings;
        if (sanctions != null) {
          _rows = _aggregate(sanctions, _settings.conductReference);
        }
        _loading = false;
        _failed = sanctions == null || settings == null;
      });
    } catch (_) {
      // Résolution d'année / préparation en échec — données conservées.
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = _rows.isEmpty;
        });
      }
    } finally {
      _inFlight = false;
      if (forceNetwork) ApiClient.bypassCache = false;
    }
  }

  /// Exécute un fetch strict en neutralisant l'exception — null = échec
  /// (l'appelant ne remplace ses données que si le résultat est non null).
  Future<T?> _guard<T>(Future<T> future) async {
    try {
      return await future;
    } catch (_) {
      return null;
    }
  }

  /// Agrégation par élève — même algorithme que le web (ConductTab,
  /// DisciplineWorkspace.tsx : sanctions ACTIVES uniquement,
  /// conductFinal = max(0, référence − points déduits)). Le filtre
  /// [DiscSanction.isActive] est insensible à la casse (normalisation
  /// 'ACTIVE'/'active' à la désérialisation).
  List<DiscConductRow> _aggregate(List<DiscSanction> sanctions, int reference) {
    final Map<String, DiscConductRow> map = <String, DiscConductRow>{};
    for (final DiscSanction s in sanctions) {
      if (!s.isActive) continue;
      final String key = s.studentId;
      final DiscConductRow? existing = map[key];
      if (existing == null) {
        map[key] = DiscConductRow(
          studentId: key,
          studentName: s.studentName,
          className: s.className,
          totalDeducted: s.pointsDeducted.toInt(),
          reference: reference,
        );
      } else {
        map[key] = DiscConductRow(
          studentId: key,
          studentName: existing.studentName,
          className: existing.className,
          totalDeducted: existing.totalDeducted + s.pointsDeducted.toInt(),
          reference: reference,
        );
      }
    }
    final List<DiscConductRow> rows = map.values.toList();
    rows.sort((DiscConductRow a, DiscConductRow b) =>
        a.conductFinal.compareTo(b.conductFinal));
    return rows;
  }

  List<DiscConductRow> get _filtered {
    if (_search.trim().isEmpty) return _rows;
    final String q = _search.trim().toLowerCase();
    return _rows
        .where((DiscConductRow r) =>
            (r.studentName ?? '').toLowerCase().contains(q) ||
            (r.className ?? '').toLowerCase().contains(q))
        .toList();
  }

  int get _criticalCount => _rows
      .where((DiscConductRow r) => r.conductFinal <= _settings.criticalThreshold)
      .length;

  @override
  Widget build(BuildContext context) {
    // ⭐ Données COLLANTES — squelette uniquement à la toute première charge.
    if (_loading && _rows.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 5; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 52, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    final List<DiscConductRow> list = _filtered;
    final int warningThreshold = (_settings.conductReference / 2).floor();
    return RefreshIndicator(
      onRefresh: () => _load(forceNetwork: true),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Bandeau de réessai (échec réseau silencieux) ──
          if (_failed && !_loading)
            DiscRetryBanner(onRetry: () => _load(forceNetwork: true)),
          // ── KPIs + paramètres affichés (réglage via le bouton
          //    « Paramètres conduite » de l'en-tête du module) ──
          Row(
            children: <Widget>[
              Expanded(
                child: DiscStatCard(
                  label: 'Élèves suivis',
                  value: '${_rows.length}',
                  icon: Icons.people_outline,
                  bg: const Color(0xFFEFF6FF),
                  fg: HelmPalette.navy700,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DiscStatCard(
                  label: 'Critique',
                  value: '$_criticalCount',
                  sub: 'Conduite ≤ ${_settings.criticalThreshold}',
                  icon: Icons.warning_amber_outlined,
                  bg: _criticalCount > 0
                      ? const Color(0xFFFFE4E6)
                      : const Color(0xFFECFDF5),
                  fg: _criticalCount > 0
                      ? const Color(0xFF9F1239)
                      : const Color(0xFF047857),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DiscStatCard(
                  label: 'Référence',
                  value: '${_settings.conductReference}',
                  sub: 'Seuil ${_settings.criticalThreshold}',
                  icon: Icons.tune_outlined,
                  bg: const Color(0xFFF5F3FF),
                  fg: const Color(0xFF6D28D9),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // ── Recherche (comme le web) ──
          TextField(
            onChanged: (String v) => setState(() => _search = v),
            decoration: InputDecoration(
              hintText: 'Rechercher un élève…',
              prefixIcon: const Icon(Icons.search, size: 19),
              isDense: true,
              filled: true,
              fillColor: Colors.white,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: HelmPalette.borderLight),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: HelmPalette.borderLight),
              ),
            ),
          ),
          const SizedBox(height: 14),

          // ── Compteurs par élève ──
          DiscSectionHeader(title: 'Compteurs (du plus critique au meilleur)'),
          if (list.isEmpty)
            const DiscEmptyState(
              message:
                  'Aucune donnée. Les compteurs apparaîtront après la première '
                  'sanction enregistrée.',
              icon: Icons.people_outline,
            )
          else
            ...list.map(
              (DiscConductRow r) => _ConductTile(
                row: r,
                criticalThreshold: _settings.criticalThreshold,
                warningThreshold: warningThreshold,
              ),
            ),
        ],
      ),
    );
  }
}

/// Tuile compteur — élève, classe, référence, déduits, conduite finale, statut.
class _ConductTile extends StatelessWidget {
  const _ConductTile({
    required this.row,
    required this.criticalThreshold,
    required this.warningThreshold,
  });

  final DiscConductRow row;
  final int criticalThreshold;
  final int warningThreshold;

  @override
  Widget build(BuildContext context) {
    final bool isCritical = row.conductFinal <= criticalThreshold;
    final bool isWarning =
        row.conductFinal <= warningThreshold && !isCritical;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isCritical
              ? const Color(0xFF9F1239).withValues(alpha: 0.35)
              : isWarning
                  ? const Color(0xFFEA580C).withValues(alpha: 0.35)
                  : HelmPalette.borderLight,
        ),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  row.studentName ?? 'Élève',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${row.className ?? '—'} · Réf. ${row.reference} · -${row.totalDeducted} pts',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 10, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: isCritical
                  ? const Color(0xFFFFE4E6)
                  : isWarning
                      ? const Color(0xFFFFEDD5)
                      : const Color(0xFFDCFCE7),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '${row.conductFinal}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w900,
                color: isCritical
                    ? const Color(0xFF9F1239)
                    : isWarning
                        ? const Color(0xFF9A3412)
                        : const Color(0xFF166534),
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (isCritical)
            const Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(Icons.warning_amber_outlined, size: 13, color: Color(0xFFDC2626)),
                SizedBox(width: 3),
                Text(
                  'Critique',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFFDC2626),
                  ),
                ),
              ],
            )
          else if (isWarning)
            const Text(
              'Attention',
              style: TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w900,
                color: Color(0xFFEA580C),
              ),
            )
          else
            const Icon(Icons.check_circle_outline,
                size: 15, color: Color(0xFF22C55E)),
        ],
      ),
    );
  }
}
