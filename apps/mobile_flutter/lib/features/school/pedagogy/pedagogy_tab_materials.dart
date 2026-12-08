import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'pedagogy_repository.dart';
import 'pedagogy_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Pédagogie — Onglet « Matériel Pédagogique »
// (PedagogicalMaterialsDashboard.tsx web).
//   • GET /pedagogy/pedagogical-materials?academicYearId=
//   Inventaire : catégories, quantités, alertes stock bas.
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyMaterialsTab extends ConsumerStatefulWidget {
  const PedagogyMaterialsTab({super.key});

  @override
  ConsumerState<PedagogyMaterialsTab> createState() =>
      _PedagogyMaterialsTabState();
}

class _PedagogyMaterialsTabState extends ConsumerState<PedagogyMaterialsTab> {
  PedagogyRepository? _repo;
  bool _loading = true;
  List<PedaMaterial> _materials = const <PedaMaterial>[];
  String _categoryFilter = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? yearId = pedaAcademicYearId(ref);
      if (yearId == null || yearId.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _repo ??= PedagogyRepository(ref.read(apiClientProvider).dio);
      final List<PedaMaterial> materials =
          await _repo!.pedagogicalMaterials(yearId);
      if (!mounted) return;
      setState(() {
        _materials = materials;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<String> get _categories {
    final Set<String> cats = <String>{};
    for (final PedaMaterial m in _materials) {
      if (m.category != null && m.category!.isNotEmpty) cats.add(m.category!);
    }
    return cats.toList()..sort();
  }

  List<PedaMaterial> get _filtered {
    if (_categoryFilter.isEmpty) return _materials;
    return _materials
        .where((PedaMaterial m) => m.category == _categoryFilter)
        .toList();
  }

  int get _lowStockCount =>
      _materials.where((PedaMaterial m) => m.isLowStock).length;

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 5; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 56, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    final List<PedaMaterial> list = _filtered;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── KPIs ──
          Row(
            children: <Widget>[
              Expanded(
                child: PedaStatCard(
                  label: 'Articles',
                  value: '${_materials.length}',
                  icon: Icons.inventory_2_outlined,
                  bg: const Color(0xFFEFF6FF),
                  fg: const Color(0xFF1D4ED8),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PedaStatCard(
                  label: 'Stock bas',
                  value: '$_lowStockCount',
                  sub: _lowStockCount > 0 ? 'Réapprovisionner' : 'Tout va bien',
                  icon: Icons.warning_amber_outlined,
                  bg: _lowStockCount > 0
                      ? const Color(0xFFFEF3C7)
                      : const Color(0xFFECFDF5),
                  fg: _lowStockCount > 0
                      ? const Color(0xFFB45309)
                      : const Color(0xFF047857),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PedaStatCard(
                  label: 'Catégories',
                  value: '${_categories.length}',
                  icon: Icons.category_outlined,
                  bg: const Color(0xFFF5F3FF),
                  fg: const Color(0xFF6D28D9),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // ── Filtre catégorie (comme le web) ──
          if (_categories.isNotEmpty)
            PedaFilterRow(
              label: 'CATÉGORIE',
              options: <(String, String)>[
                const ('', 'Toutes'),
                ..._categories.map((String c) => (c, c) as (String, String)),
              ],
              selectedId: _categoryFilter,
              onSelect: (String id) => setState(() => _categoryFilter = id),
            ),
          const SizedBox(height: 14),

          // ── Inventaire ──
          PedaSectionHeader(
              title: 'Inventaire du matériel',
              trailing: PedaStatusBadge(
                label: '${list.length} article(s)',
                bg: const Color(0xFFEFF6FF),
                fg: const Color(0xFF1D4ED8),
              )),
          if (list.isEmpty)
            const PedaEmptyState(
              message:
                  'Aucun matériel pédagogique enregistré pour l\u2019année — '
                  'créez l\u2019inventaire depuis la version web (Matériel '
                  'Pédagogique).',
              icon: Icons.inventory_2_outlined,
            )
          else
            ...list.map(_MaterialTile.new),
        ],
      ),
    );
  }
}

/// Tuile matériel — nom, catégorie, quantité, alerte stock bas.
class _MaterialTile extends StatelessWidget {
  const _MaterialTile(this.material);

  final PedaMaterial material;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: material.isLowStock
              ? const Color(0xFFF59E0B).withValues(alpha: 0.45)
              : HelmPalette.borderLight,
        ),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: material.isLowStock
                  ? const Color(0xFFFEF3C7)
                  : const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              material.isLowStock
                  ? Icons.warning_amber_outlined
                  : Icons.inventory_2_outlined,
              size: 17,
              color: material.isLowStock
                  ? const Color(0xFFB45309)
                  : const Color(0xFF1D4ED8),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  material.name ?? 'Matériel',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                const SizedBox(height: 2),
                if (material.category != null)
                  Text(
                    material.category!,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 10, color: HelmPalette.graphite500),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Text(
                '${material.quantity.toStringAsFixed(material.quantity == material.quantity.roundToDouble() ? 0 : 1)}'
                '${material.unit != null ? ' ${material.unit}' : ''}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  color: material.isLowStock
                      ? const Color(0xFFB45309)
                      : const Color(0xFF047857),
                ),
              ),
              if (material.isLowStock)
                const Text(
                  'Stock bas',
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFFB45309),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
