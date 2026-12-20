import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'shop_repository.dart';
import 'shop_screen.dart';

// ═══════════════════════════════════════════════════════════════════════════
// ONGLETS ACADEMIA SHOP — miroir des sous-modules web avec CRUD complet et
// exports PDF réels (mêmes routes backend Puppeteer que le web).
// ═══════════════════════════════════════════════════════════════════════════

// ═══════════════════════════════════════════════════════════════════════════
// 1. CATALOGUE — catégories (CRUD) + produits (CRUD, Grille/Liste, photo
//    base64 ≤ 2 Mo, Générer PDF) — miroir ShopCatalog.tsx
// ═══════════════════════════════════════════════════════════════════════════

class ShopCatalogTab extends ConsumerStatefulWidget {
  const ShopCatalogTab({super.key, required this.repo, required this.yearId});
  final ShopRepository repo;
  final String yearId;

  @override
  ConsumerState<ShopCatalogTab> createState() => _ShopCatalogTabState();
}

class _ShopCatalogTabState extends ConsumerState<ShopCatalogTab> {
  List<ShopProduct> _products = <ShopProduct>[];
  List<ShopCategory> _categories = <ShopCategory>[];
  bool _loading = true;
  bool _grid = true; // toggle Grille/Liste (fonctionnel web)
  String? _selectedCategory;
  String _search = '';
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final List<dynamic> out = await Future.wait(<Future<dynamic>>[
      widget.repo.products(widget.yearId),
      widget.repo.categories(),
    ]);
    if (!mounted) return;
    setState(() {
      _products = out[0] as List<ShopProduct>;
      _categories = out[1] as List<ShopCategory>;
      _loading = false;
    });
  }

  Future<void> _productForm({ShopProduct? existing}) async {
    await showShopProductSheet(context, widget.repo, widget.yearId,
        categories: _categories, existing: existing,
        onSaved: () => _load(silent: true));
  }

  Future<void> _deleteProduct(ShopProduct p) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('Supprimer l\'article'),
        content: Text(
            'Voulez-vous vraiment supprimer « ${p.name} » ? '
            'Cette action est irréversible.'),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annuler')),
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Supprimer',
                  style: TextStyle(color: HelmPalette.crimson600))),
        ],
      ),
    );
    if (ok == true) {
      await widget.repo.deleteProduct(p.id);
      if (context.mounted) shopToast(context, 'Article supprimé');
      _load(silent: true);
    }
  }

  Future<void> _categoryForm({ShopCategory? existing}) async {
    final TextEditingController name =
        TextEditingController(text: existing?.name ?? '');
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (BuildContext bctx) => Padding(
        padding: EdgeInsets.only(
            left: 16, right: 16, top: 16,
            bottom: MediaQuery.of(bctx).viewInsets.bottom + 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(existing == null ? 'Nouvelle Catégorie' : 'Modifier la Catégorie',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            TextField(
              controller: name,
              decoration: const InputDecoration(
                  labelText: 'Nom de la catégorie',
                  hintText: 'Ex: Uniformes',
                  border: OutlineInputBorder(), isDense: true),
            ),
            const SizedBox(height: 12),
            GradientButton(
              label: existing == null ? 'Créer' : 'Enregistrer',
              onPressed: () async {
                if (name.text.trim().isEmpty) return;
                if (existing == null) {
                  await widget.repo.createCategory(name.text.trim());
                } else {
                  await widget.repo.updateCategory(existing.id, name.text.trim());
                }
                if (bctx.mounted) Navigator.pop(bctx);
                if (context.mounted) {
                  shopToast(context, existing == null
                      ? 'Catégorie créée' : 'Catégorie mise à jour');
                }
                _load(silent: true);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteCategory(ShopCategory c) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext cc) => AlertDialog(
        title: const Text('Supprimer la catégorie'),
        content: Text('Supprimer « ${c.name} » (${c.productCount} produit(s)) ?'),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(cc, false), child: const Text('Annuler')),
          TextButton(
              onPressed: () => Navigator.pop(cc, true),
              child: const Text('Supprimer',
                  style: TextStyle(color: HelmPalette.crimson600))),
        ],
      ),
    );
    if (ok == true) {
      await widget.repo.deleteCategory(c.id);
      if (context.mounted) shopToast(context, 'Catégorie supprimée');
      _load(silent: true);
    }
  }

  Future<void> _exportPdf() async {
    setState(() => _exporting = true);
    final bool ok = await widget.repo.downloadCataloguePdf(widget.yearId,
        'Catalogue_Boutique_${DateTime.now().toIso8601String().substring(0, 10)}.pdf');
    if (!mounted) return;
    setState(() => _exporting = false);
    shopToast(context, ok ? 'Catalogue PDF exporté' : 'Export impossible');
  }

  @override
  Widget build(BuildContext context) {
    final List<ShopProduct> visible = _products
        .where((ShopProduct p) =>
            (_selectedCategory == null || p.categoryId == _selectedCategory) &&
            (_search.isEmpty ||
                p.name.toLowerCase().contains(_search.toLowerCase()) ||
                (p.code ?? '').toLowerCase().contains(_search.toLowerCase())))
        .toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        // Toolbar (miroir web : recherche, Grille/Liste, Ajouter, Générer PDF)
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                onChanged: (String v) => setState(() => _search = v),
                decoration: const InputDecoration(
                  hintText: 'Rechercher un article...',
                  prefixIcon: Icon(Icons.search, size: 18),
                  isDense: true,
                  border: OutlineInputBorder(),
                  contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                ),
              ),
            ),
            _ShopToggle(isLeft: _grid, left: 'Grille', right: 'Liste',
                onChanged: (bool left) => setState(() => _grid = left)),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: GradientButton(
                label: 'Ajouter un Article',
                icon: Icons.add,
                height: 42,
                onPressed: () => _productForm(),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: _exporting ? null : _exportPdf,
              icon: _exporting
                  ? const SizedBox(width: 14, height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.picture_as_pdf_outlined, size: 15,
                      color: HelmPalette.crimson600),
              label: const Text('Générer PDF', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        // ── Catégories (carte gauche web) ──
        Container(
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
                  const Expanded(
                    child: Text('Catégories',
                        style: TextStyle(fontSize: 13,
                            fontWeight: FontWeight.w800)),
                  ),
                  IconButton(
                    tooltip: 'Nouvelle Catégorie',
                    icon: const Icon(Icons.add_circle_outline, size: 18,
                        color: Color(0xFFEA580C)),
                    onPressed: () => _categoryForm(),
                  ),
                ],
              ),
              if (_categories.isEmpty)
                const Text('Aucune catégorie.',
                    style: TextStyle(fontSize: 11.5,
                        color: HelmPalette.graphite500))
              else
                ..._categories.map((ShopCategory c) => Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Row(
                        children: <Widget>[
                          const Text('🏷️', style: TextStyle(fontSize: 13)),
                          const SizedBox(width: 6),
                          Expanded(
                            child: GestureDetector(
                              onTap: () => setState(() =>
                                  _selectedCategory = _selectedCategory == c.id
                                      ? null
                                      : c.id),
                              child: Text(
                                  '${c.name} (${c.productCount})'
                                  '${_selectedCategory == c.id ? ' ✓' : ''}',
                                  style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: _selectedCategory == c.id
                                          ? FontWeight.w800
                                          : FontWeight.w500,
                                      color: _selectedCategory == c.id
                                          ? const Color(0xFFEA580C)
                                          : HelmPalette.graphite900)),
                            ),
                          ),
                          GestureDetector(
                            onTap: () => _categoryForm(existing: c),
                            child: const Icon(Icons.edit_outlined, size: 14,
                                color: HelmPalette.graphite500),
                          ),
                          const SizedBox(width: 8),
                          GestureDetector(
                            onTap: () => _deleteCategory(c),
                            child: const Icon(Icons.delete_outline, size: 14,
                                color: HelmPalette.crimson500),
                          ),
                        ],
                      ),
                    )),
              // Carte promo Kits (miroir web : « Configurer les kits »)
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF0F9FF),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: <Widget>[
                    const Icon(Icons.bookmark, size: 18,
                        color: Color(0xFF0369A1)),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text('Kits Scolaires — packs par niveau',
                          style: TextStyle(fontSize: 11.5,
                              fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text('${visible.length} article(s)',
            style: const TextStyle(fontSize: 11, color: HelmPalette.graphite500)),
        const SizedBox(height: 8),
        if (_loading)
          for (int i = 0; i < 4; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: ShimmerBox(width: double.infinity, height: 64, radius: 12),
            )
        else if (visible.isEmpty)
          const ShopEmptyState(message: 'Aucun article. Créez le premier avec « Ajouter un Article ».')
        else if (_grid)
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2, mainAxisSpacing: 8, crossAxisSpacing: 8,
                childAspectRatio: 0.92),
            itemCount: visible.length,
            itemBuilder: (BuildContext c, int i) => _ProductCard(
              product: visible[i],
              onEdit: () => _productForm(existing: visible[i]),
              onDelete: () => _deleteProduct(visible[i]),
            ),
          )
        else
          ...visible.asMap().entries.map((MapEntry<int, ShopProduct> e) =>
              _ProductRow(index: e.key + 1, product: e.value,
                  onEdit: () => _productForm(existing: e.value),
                  onDelete: () => _deleteProduct(e.value))),
      ],
    );
  }
}

/// Toggle Grille/Liste (miroir du toggle web).
class _ShopToggle extends StatelessWidget {
  final bool isLeft;
  final String left;
  final String right;
  final ValueChanged<bool> onChanged;
  const _ShopToggle({required this.isLeft, required this.left,
      required this.right, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 32,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: HelmPalette.mist,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          GestureDetector(
            onTap: () => onChanged(true),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isLeft ? Colors.white : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(left,
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700,
                      color: isLeft
                          ? HelmPalette.graphite900
                          : HelmPalette.graphite500)),
            ),
          ),
          GestureDetector(
            onTap: () => onChanged(false),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: !isLeft ? Colors.white : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(right,
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700,
                      color: !isLeft
                          ? HelmPalette.graphite900
                          : HelmPalette.graphite500)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Carte produit (vue grille — miroir ProductCard web).
class _ProductCard extends StatelessWidget {
  final ShopProduct product;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  const _ProductCard({required this.product, required this.onEdit, required this.onDelete});

  Color get _stockColor {
    if (product.stockQty <= 0) return HelmPalette.crimson500;
    if (product.stockQty <= product.minStock) return const Color(0xFFD97706);
    return const Color(0xFF059669);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Center(
              child: product.imageUrl != null &&
                      product.imageUrl!.startsWith('http')
                  ? Image.network(product.imageUrl!, fit: BoxFit.contain,
                      errorBuilder: (BuildContext c, Object e, StackTrace? s) =>
                          const Text('📦', style: TextStyle(fontSize: 34)))
                  : Text(
                      product.imageUrl != null ? '' : '📦',
                      style: const TextStyle(fontSize: 34),
                    ),
            ),
          ),
          const SizedBox(height: 6),
          Text(product.name,
              maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5,
                  fontWeight: FontWeight.w700)),
          if (product.categoryName != null)
            Text(product.categoryName!,
                style: const TextStyle(fontSize: 9.5,
                    color: HelmPalette.graphite500)),
          const SizedBox(height: 4),
          Text(shopFcfa(product.unitPrice),
              style: const TextStyle(fontSize: 13,
                  fontWeight: FontWeight.w800, color: Color(0xFFEA580C))),
          Text('SKU ${product.code ?? '—'}',
              style: const TextStyle(fontSize: 9,
                  color: HelmPalette.graphite500, fontFamily: 'monospace')),
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _stockColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(product.stockLabel,
                      style: TextStyle(fontSize: 9,
                          fontWeight: FontWeight.w700, color: _stockColor)),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.edit_outlined, size: 14,
                    color: HelmPalette.navySite),
                onPressed: onEdit,
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline, size: 14,
                    color: HelmPalette.crimson500),
                onPressed: onDelete,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Rangée produit (vue liste — colonnes web : N° | Produit | Code | Catégorie
/// | Prix unitaire | Stock | Actions).
class _ProductRow extends StatelessWidget {
  final int index;
  final ShopProduct product;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  const _ProductRow({required this.index, required this.product,
      required this.onEdit, required this.onDelete});

  Color get _stockColor {
    if (product.stockQty <= 0) return HelmPalette.crimson500;
    if (product.stockQty <= product.minStock) return const Color(0xFFD97706);
    return const Color(0xFF059669);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          Text('$index',
              style: const TextStyle(fontSize: 11,
                  color: HelmPalette.graphite500, height: 1)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(product.name,
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13,
                        fontWeight: FontWeight.w700)),
                Text('${product.code ?? '—'} · ${product.categoryName ?? '—'}',
                    style: const TextStyle(fontSize: 10.5,
                        color: HelmPalette.graphite500)),
              ],
            ),
          ),
          Text(shopFcfa(product.unitPrice),
              style: const TextStyle(fontSize: 12.5,
                  fontWeight: FontWeight.w800)),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: _stockColor.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(product.stockLabel,
                style: TextStyle(fontSize: 10,
                    fontWeight: FontWeight.w700, color: _stockColor)),
          ),
          IconButton(
            icon: const Icon(Icons.edit_outlined, size: 15,
                color: HelmPalette.navySite),
            onPressed: onEdit,
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, size: 15,
                color: HelmPalette.crimson500),
            onPressed: onDelete,
          ),
        ],
      ),
    );
  }
}

/// Modale « Nouvel Article » / « Modifier l'Article » — mêmes champs que le
/// web : Code (auto si vide), Nom, Prix unitaire, Stock initial (désactivé en
/// édition), Catégorie, Photo (base64 ≤ 2 Mo), Description.
Future<void> showShopProductSheet(
    BuildContext context, ShopRepository repo, String yearId,
    {required List<ShopCategory> categories,
    ShopProduct? existing,
    required VoidCallback onSaved}) async {
  final TextEditingController code = TextEditingController(text: existing?.code ?? '');
  final TextEditingController name = TextEditingController(text: existing?.name ?? '');
  final TextEditingController price = TextEditingController(
      text: existing != null && existing.unitPrice > 0
          ? existing.unitPrice.toString()
          : '');
  final TextEditingController stock = TextEditingController();
  final TextEditingController desc = TextEditingController(text: existing?.description ?? '');
  String? categoryId = existing?.categoryId;
  String? imageBase64 = existing?.imageUrl?.startsWith('data:') == true
      ? existing!.imageUrl
      : null;
  bool saving = false;

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (BuildContext bctx) => StatefulBuilder(
      builder: (BuildContext bctx2, void Function(void Function()) setS) =>
          Padding(
        padding: EdgeInsets.only(
            left: 16, right: 16, top: 16,
            bottom: MediaQuery.of(bctx2).viewInsets.bottom + 16),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(existing == null ? 'Nouvel Article' : "Modifier l'Article",
                  style: const TextStyle(fontSize: 16.5,
                      fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              TextField(
                controller: code,
                decoration: const InputDecoration(
                    labelText: 'Code',
                    hintText: 'Ex: UNIF-CP1 (auto si vide)',
                    border: OutlineInputBorder(), isDense: true),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: name,
                decoration: const InputDecoration(
                    labelText: 'Nom',
                    hintText: 'Ex: Uniforme CP1',
                    border: OutlineInputBorder(), isDense: true),
              ),
              const SizedBox(height: 8),
              Row(children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: price,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                        labelText: 'Prix unitaire (FCFA)',
                        border: OutlineInputBorder(), isDense: true),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: stock,
                    enabled: existing == null,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                        labelText: 'Stock initial',
                        border: const OutlineInputBorder(), isDense: true,
                        helperText: existing == null ? null : 'Fixe en édition',
                        helperStyle: const TextStyle(fontSize: 9)),
                  ),
                ),
              ]),
              const SizedBox(height: 8),
              DropdownButtonFormField<String?>(
                initialValue: categoryId,
                decoration: const InputDecoration(
                    labelText: 'Catégorie',
                    border: OutlineInputBorder(), isDense: true),
                items: <DropdownMenuItem<String?>>[
                  const DropdownMenuItem<String?>(
                      value: null, child: Text('Aucune catégorie',
                          style: TextStyle(fontSize: 12.5))),
                  ...categories.map((ShopCategory c) => DropdownMenuItem<String?>(
                      value: c.id,
                      child: Text(c.name, style: const TextStyle(fontSize: 12.5)))),
                ],
                onChanged: (String? v) => setS(() => categoryId = v),
              ),
              const SizedBox(height: 8),
              // Photo du produit (upload base64 ≤ 2 Mo — parité web)
              Row(
                children: <Widget>[
                  Container(
                    width: 56, height: 56,
                    decoration: BoxDecoration(
                      color: HelmPalette.mist,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: imageBase64 != null
                        ? Image.memory(
                            base64Decode(imageBase64!
                                .split(',').last),
                            fit: BoxFit.cover,
                            errorBuilder: (BuildContext c, Object e,
                                    StackTrace? s) =>
                                const Icon(Icons.image_outlined, size: 22,
                                    color: HelmPalette.graphite500))
                        : const Icon(Icons.image_outlined, size: 22,
                            color: HelmPalette.graphite500),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        TextButton.icon(
                          onPressed: () async {
                            final XFile? x = await ImagePicker().pickImage(
                                source: ImageSource.gallery, imageQuality: 70);
                            if (x == null) return;
                            final List<int> bytes = await x.readAsBytes();
                            if (bytes.length > 2 * 1024 * 1024) {
                              if (context.mounted) {
                                shopToast(context,
                                    'Image trop lourde (2 Mo max)');
                              }
                              return;
                            }
                            // ⚠️ XFile.mimeType est nullable — fallback
                            //    image/jpeg (même logique que connect_dialogs).
                            final String? m = x.mimeType;
                            final String mime =
                                (m != null && m.isNotEmpty) ? m : 'image/jpeg';
                            setS(() => imageBase64 =
                                'data:$mime;base64,'
                                '${_b64encode(bytes)}');
                          },
                          icon: const Icon(Icons.upload_outlined, size: 15),
                          label: Text(imageBase64 != null
                              ? 'Changer la photo' : 'Photo du produit',
                              style: const TextStyle(fontSize: 12)),
                        ),
                        Text('JPG, PNG ou GIF · 2 Mo max',
                            style: const TextStyle(fontSize: 9.5,
                                color: HelmPalette.graphite500)),
                        if (imageBase64 != null)
                          TextButton(
                            onPressed: () => setS(() => imageBase64 = null),
                            child: const Text('Retirer la photo',
                                style: TextStyle(fontSize: 11,
                                    color: HelmPalette.crimson500)),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: desc,
                maxLines: 2,
                decoration: const InputDecoration(
                    labelText: 'Description',
                    border: OutlineInputBorder(), isDense: true),
              ),
              const SizedBox(height: 14),
              GradientButton(
                label: existing == null ? 'Créer l\'article' : 'Enregistrer',
                loading: saving,
                onPressed: () async {
                  if (name.text.trim().isEmpty) return;
                  setS(() => saving = true);
                  final Map<String, dynamic> body = <String, dynamic>{
                    if (code.text.trim().isNotEmpty) 'code': code.text.trim(),
                    'name': name.text.trim(),
                    'unitPrice': num.tryParse(price.text.trim()) ?? 0,
                    if (categoryId != null) 'categoryId': categoryId,
                    if (imageBase64 != null) 'imageUrl': imageBase64,
                    if (desc.text.trim().isNotEmpty)
                      'description': desc.text.trim(),
                    if (existing == null)
                      'initialStock': int.tryParse(stock.text.trim()) ?? 0,
                  };
                  if (existing == null) {
                    await repo.createProduct(yearId, body);
                    if (context.mounted) {
                      shopToast(context, 'Article créé');
                    }
                  } else {
                    await repo.updateProduct(existing.id, body);
                    if (context.mounted) {
                      shopToast(context, 'Article mis à jour');
                    }
                  }
                  if (bctx2.mounted) Navigator.pop(bctx2);
                  onSaved();
                },
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Encodage base64 (dart:convert).
String _b64encode(List<int> bytes) => base64Encode(bytes);

// ═══════════════════════════════════════════════════════════════════════════
// 2. COMMANDES — mini-bar stats (4 compteurs), création, changement de
//    statut inline (6 statuts Prisma) — miroir ShopOrders.tsx
// ═══════════════════════════════════════════════════════════════════════════

class ShopOrdersTab extends ConsumerStatefulWidget {
  const ShopOrdersTab({super.key, required this.repo, required this.yearId});
  final ShopRepository repo;
  final String yearId;

  @override
  ConsumerState<ShopOrdersTab> createState() => _ShopOrdersTabState();
}

class _ShopOrdersTabState extends ConsumerState<ShopOrdersTab> {
  List<ShopOrder> _orders = <ShopOrder>[];
  List<ShopProduct> _products = <ShopProduct>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final List<dynamic> out = await Future.wait(<Future<dynamic>>[
      widget.repo.orders(widget.yearId),
      widget.repo.products(widget.yearId),
    ]);
    if (!mounted) return;
    setState(() {
      _orders = out[0] as List<ShopOrder>;
      _products = out[1] as List<ShopProduct>;
      _loading = false;
    });
  }

  int _countByStatus(Set<String> statuses) => _orders
      .where((ShopOrder o) => statuses.contains(o.status))
      .length;

  Future<void> _create() async {
    final Set<String> selected = <String>{};
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (BuildContext bctx) => StatefulBuilder(
        builder: (BuildContext bctx2, void Function(void Function()) setS) {
          final num total = _products
              .where((ShopProduct p) => selected.contains(p.id))
              .fold<num>(0, (num s, ShopProduct p) => s + p.unitPrice);
          return SizedBox(
            height: MediaQuery.of(bctx2).size.height * 0.72,
            child: Column(
              children: <Widget>[
                const Padding(
                  padding: EdgeInsets.all(14),
                  child: Text('Nouvelle Commande',
                      style: TextStyle(fontSize: 16,
                          fontWeight: FontWeight.w800)),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 14),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Articles (quantité 1 par article — parité web)',
                        style: TextStyle(fontSize: 11.5,
                            color: HelmPalette.graphite500)),
                  ),
                ),
                Expanded(
                  child: ListView(
                    children: _products.map((ShopProduct p) => CheckboxListTile(
                          dense: true,
                          value: selected.contains(p.id),
                          title: Text(p.name,
                              style: const TextStyle(fontSize: 13)),
                          subtitle: Text(shopFcfa(p.unitPrice),
                              style: const TextStyle(fontSize: 11.5)),
                          onChanged: (bool? v) => setS(() => v == true
                              ? selected.add(p.id)
                              : selected.remove(p.id)),
                        )).toList(),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    children: <Widget>[
                      Text('${selected.length} article(s) sélectionné(s) · '
                          '${shopFcfa(total)}',
                          style: const TextStyle(fontSize: 12.5,
                              fontWeight: FontWeight.w700)),
                      const SizedBox(height: 10),
                      GradientButton(
                        label: 'Créer la commande',
                        onPressed: selected.isEmpty
                            ? null
                            : () async {
                                await widget.repo.createOrder(
                                    widget.yearId, <String, dynamic>{
                                  'totalAmount': total,
                                  'items': selected.map((String id) {
                                    final ShopProduct p = _products
                                        .firstWhere((ShopProduct x) =>
                                            x.id == id);
                                    return <String, dynamic>{
                                      'productId': p.id,
                                      'quantity': 1,
                                      'unitPrice': p.unitPrice,
                                    };
                                  }).toList(),
                                });
                                if (bctx2.mounted) Navigator.pop(bctx2);
                                if (context.mounted) {
                                  shopToast(context, 'Commande créée');
                                }
                                _load(silent: true);
                              },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _changeStatus(ShopOrder o, String status) async {
    await widget.repo.updateOrderStatus(o.id, status);
    if (mounted) {
      shopToast(context, 'Statut : ${ShopOrder.statusLabels[status] ?? status}');
    }
    _load(silent: true);
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        const ShopSectionHeader(title: 'Gestion des Commandes'),
        const Text('Suivez les pré-commandes parents et le processus de préparation',
            style: TextStyle(fontSize: 11.5, color: HelmPalette.graphite500)),
        const SizedBox(height: 10),
        // Mini-bar stats (4 compteurs — même regroupement texte que le web)
        Row(
          children: <Widget>[
            Expanded(
                child: _CountChip('En attente',
                    _countByStatus(<String>{'PENDING'}), const Color(0xFFD97706))),
            Expanded(
                child: _CountChip('Confirmées',
                    _countByStatus(<String>{'CONFIRMED'}), const Color(0xFF2563EB))),
            Expanded(
                child: _CountChip('À préparer',
                    _countByStatus(<String>{'PREPARING'}), const Color(0xFFEA580C))),
            Expanded(
                child: _CountChip('Prêtes / Livrées',
                    _countByStatus(<String>{'READY', 'DELIVERED'}),
                    const Color(0xFF059669))),
          ],
        ),
        const SizedBox(height: 10),
        GradientButton(
          label: 'Créer une Commande',
          icon: Icons.add,
          onPressed: _create,
        ),
        const SizedBox(height: 12),
        if (_loading)
          for (int i = 0; i < 4; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: ShimmerBox(width: double.infinity, height: 66, radius: 12),
            )
        else if (_orders.isEmpty)
          const ShopEmptyState(message: 'Aucune commande.')
        else
          ..._orders.map((ShopOrder o) => Container(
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
                          child: Text(o.orderNumber,
                              style: const TextStyle(fontSize: 13,
                                  fontWeight: FontWeight.w800)),
                        ),
                        Text(shopFcfa(o.totalAmount),
                            style: const TextStyle(fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFFEA580C))),
                      ],
                    ),
                    Text(o.customerName,
                        style: const TextStyle(fontSize: 11.5,
                            color: HelmPalette.graphite700)),
                    Text('${o.items.length} article(s)',
                        style: const TextStyle(fontSize: 10.5,
                            color: HelmPalette.graphite500)),
                    const SizedBox(height: 8),
                    // Statut — select inline (parité web)
                    SizedBox(
                      height: 34,
                      child: DropdownButtonFormField<String>(
                        initialValue: o.status,
                        decoration: InputDecoration(
                          isDense: true,
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8)),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 6),
                        ),
                        items: ShopOrder.statusLabels.entries
                            .map((MapEntry<String, String> e) =>
                                DropdownMenuItem<String>(
                                    value: e.key,
                                    child: Text(e.value,
                                        style:
                                            const TextStyle(fontSize: 12))))
                            .toList(),
                        onChanged: (String? v) {
                          if (v != null && v != o.status) _changeStatus(o, v);
                        },
                      ),
                    ),
                  ],
                ),
              )),
      ],
    );
  }
}

class _CountChip extends StatelessWidget {
  final String label;
  final int count;
  final Color color;
  const _CountChip(this.label, this.count, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(right: 6),
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: <Widget>[
          Text('$count',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800,
                  color: color)),
          Text(label,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 8.5,
                  color: HelmPalette.graphite500),
              maxLines: 2, overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 3. VENTES (POS) — grille produits + panier (−/qty/+) + élève optionnel +
//    Espèces (reliquat) / FedaPay (vente PENDING — widget web non portable) +
//    bandeau succès : reçu PDF + Email + Helm Connect — miroir ShopPOS.tsx
// ═══════════════════════════════════════════════════════════════════════════

class ShopPosTab extends ConsumerStatefulWidget {
  const ShopPosTab({super.key, required this.repo, required this.yearId});
  final ShopRepository repo;
  final String yearId;

  @override
  ConsumerState<ShopPosTab> createState() => _ShopPosTabState();
}

class _ShopPosTabState extends ConsumerState<ShopPosTab> {
  List<ShopProduct> _products = <ShopProduct>[];
  bool _loading = true;
  String _search = '';
  final Map<String, int> _cart = <String, int>{}; // productId → qty
  String paymentMode = 'CASH';
  final TextEditingController tendered = TextEditingController();
  ({String id, String name})? _student;
  bool _creating = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final List<ShopProduct> list = await widget.repo.products(widget.yearId);
    if (!mounted) return;
    setState(() {
      _products = list;
      _loading = false;
    });
  }

  ShopProduct? _product(String id) => _products
      .where((ShopProduct p) => p.id == id)
      .firstOrNull;

  num get _subTotal => _cart.entries.fold<num>(0, (num s, MapEntry<String, int> e) {
        final ShopProduct? p = _product(e.key);
        return s + (p?.unitPrice ?? 0) * e.value;
      });
  int get _cartCount => _cart.values.fold<int>(0, (int s, int q) => s + q);

  void _add(String id) {
    setState(() {
      _cart[id] = (_cart[id] ?? 0) + 1;
    });
  }

  void _dec(String id) {
    setState(() {
      final int q = _cart[id] ?? 0;
      if (q <= 1) {
        _cart.remove(id);
      } else {
        _cart[id] = q - 1;
      }
    });
  }

  num get _change {
    if (paymentMode != 'CASH') return 0;
    final num? given = num.tryParse(tendered.text.trim());
    if (given == null) return 0;
    return (given - _subTotal) > 0 ? given - _subTotal : 0;
  }

  Future<void> _pickStudent() async {
    final List<({String id, String name, String? matricule, String? className})>
        students = await widget.repo.students(widget.yearId);
    if (!mounted || students.isEmpty) {
      if (mounted) {
        shopToast(context, 'Aucun élève disponible');
      }
      return;
    }
    final TextEditingController q = TextEditingController();
    final ({String id, String name, String? matricule, String? className})?
        picked = await showModalBottomSheet<
            ({String id, String name, String? matricule, String? className})>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (BuildContext bctx) => StatefulBuilder(
        builder: (BuildContext bctx2, void Function(void Function()) setS) {
          final List<
                  ({String id, String name, String? matricule, String? className})>
              visible = q.text.isEmpty
              ? students
              : students
                  .where(
                      (({String id, String name, String? matricule, String? className}) s) =>
                          s.name.toLowerCase().contains(q.text.toLowerCase()) ||
                          (s.matricule ?? '').toLowerCase()
                              .contains(q.text.toLowerCase()))
                  .toList();
          return Padding(
            padding:
                EdgeInsets.only(bottom: MediaQuery.of(bctx2).viewInsets.bottom),
            child: SizedBox(
              // ⭐ P2 — hauteur réduite du viewInsets pour éviter l'overflow
              //    quand le clavier virtuel s'ouvre (les champs restent accessibles).
              height: MediaQuery.of(bctx2).size.height * 0.7 -
                  MediaQuery.of(bctx2).viewInsets.bottom,
              child: Column(
                children: <Widget>[
                  const Padding(
                    padding: EdgeInsets.all(14),
                    child: Text('Associer un élève',
                        style: TextStyle(fontSize: 15.5,
                            fontWeight: FontWeight.w800)),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: TextField(
                      controller: q,
                      onChanged: (String v) => setS(() {}),
                      decoration: const InputDecoration(
                          hintText: 'Rechercher par nom, prénom ou matricule...',
                          prefixIcon: Icon(Icons.search, size: 18),
                          border: OutlineInputBorder(), isDense: true),
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      children: visible
                          .take(100)
                          .map((({String id, String name, String? matricule, String? className}) s) =>
                              ListTile(
                                dense: true,
                                title: Text(s.name,
                                    style: const TextStyle(fontSize: 13)),
                                subtitle: Text(
                                    '${s.matricule ?? ''}'
                                    '${s.className != null ? ' · ${s.className}' : ''}',
                                    style: const TextStyle(fontSize: 11)),
                                onTap: () => Navigator.pop(bctx2, s),
                              ))
                          .toList(),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (picked != null) {
      setState(() => _student = (id: picked.id, name: picked.name));
    }
  }

  Future<void> _checkout() async {
    if (_cart.isEmpty || _creating) return;
    if (paymentMode == 'CASH') {
      final num? given = num.tryParse(tendered.text.trim());
      if (given == null || given < _subTotal) return;
    }
    setState(() => _creating = true);
    final ShopSale? sale = await widget.repo.createSale(widget.yearId,
        <String, dynamic>{
          'items': _cart.entries.map((MapEntry<String, int> e) {
            final ShopProduct p = _product(e.key)!;
            return <String, dynamic>{
              'productId': p.id,
              'quantity': e.value,
              'unitPrice': p.unitPrice,
            };
          }).toList(),
          'paymentMode': paymentMode,
          'customerType': _student != null ? 'STUDENT' : 'WALK_IN',
          if (_student != null) 'studentId': _student!.id,
          'taxAmount': 0,
          'totalAmount': _subTotal,
          if (paymentMode == 'CASH') 'tenderedAmount': num.tryParse(tendered.text.trim()),
          if (paymentMode == 'CASH') 'changeGiven': _change,
        });
    if (!mounted) return;
    setState(() => _creating = false);
    if (sale == null) {
      shopToast(context, 'Vente impossible — vérifiez les stocks/connexion');
      return;
    }
    await _showSuccess(sale);
    setState(() {
      _cart.clear();
      _student = null;
      tendered.clear();
    });
  }

  Future<void> _showSuccess(ShopSale sale) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (BuildContext bctx) => Padding(
        padding: EdgeInsets.only(
            left: 16, right: 16, top: 16,
            bottom: MediaQuery.of(bctx).viewInsets.bottom + 16),
        child: SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(bctx).size.height * 0.86,
            ),
            child: SingleChildScrollView(
              child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                  const Icon(Icons.check_circle, size: 42, color: Color(0xFF059669)),
                  const SizedBox(height: 8),
                  const Text('Vente encaissée avec succès',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 10),
                  Text('N° vente : ${sale.saleNumber}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 13.5,
                          fontWeight: FontWeight.w700, fontFamily: 'monospace')),
                  Text('Total : ${shopFcfa(sale.totalAmount)} · '
                      '${sale.paymentLabel}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 12,
                          color: HelmPalette.graphite500)),
                  const SizedBox(height: 14),
                  GradientButton(
                    label: 'Télécharger PDF (reçu)',
                    icon: Icons.picture_as_pdf_outlined,
                    onPressed: () async {
                      final bool ok = await widget.repo.downloadReceiptPdf(
                          sale.id, 'recu-${sale.saleNumber}.pdf');
                      if (context.mounted) {
                        shopToast(context, ok
                            ? 'Reçu PDF téléchargé'
                            : 'Reçu indisponible');
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final bool ok =
                                await widget.repo.resendReceipt(sale.id, 'email');
                            if (bctx.mounted) {
                              // ⚠️ Parité : le backend répond success (statut queued).
                              shopToast(context, ok
                                  ? 'Reçu envoyé par email'
                                  : 'Envoi impossible');
                            }
                          },
                          icon: const Icon(Icons.email_outlined, size: 16),
                          label: const Text('Email', style: TextStyle(fontSize: 12)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final bool ok = await widget.repo
                                .resendReceipt(sale.id, 'helm_connect');
                            if (bctx.mounted) {
                              shopToast(context, ok
                                  ? 'Reçu partagé via Helm Connect'
                                  : 'Envoi impossible');
                            }
                          },
                          icon: const Icon(Icons.chat_bubble_outline, size: 16),
                          label: const Text('Helm Connect',
                              style: TextStyle(fontSize: 12)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () => Navigator.pop(bctx),
                    child: const Text('Fermer'),
                  ),
              ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<ShopProduct> visible = _search.isEmpty
        ? _products
        : _products
            .where((ShopProduct p) =>
                p.name.toLowerCase().contains(_search.toLowerCase()) ||
                (p.code ?? '').toLowerCase().contains(_search.toLowerCase()))
            .toList();
    final num? given = num.tryParse(tendered.text.trim());
    final bool insufficient =
        paymentMode == 'CASH' && (given == null || given < _subTotal);
    return Column(
      children: <Widget>[
        // Recherche + QR (décoratifs — parité web)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  onChanged: (String v) => setState(() => _search = v),
                  decoration: const InputDecoration(
                    hintText: 'Scanner un code-barres ou rechercher un article...',
                    prefixIcon: Icon(Icons.search, size: 18),
                    isDense: true,
                    border: OutlineInputBorder(),
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Scanner QR (décoratif)',
                onPressed: () {},
                icon: const Icon(Icons.qr_code_scanner, size: 20,
                    color: HelmPalette.graphite500),
              ),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? ListView(
                  padding: const EdgeInsets.all(16),
                  children: <Widget>[
                    for (int i = 0; i < 5; i++)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 8),
                        child: ShimmerBox(
                            width: double.infinity, height: 60, radius: 12),
                      ),
                  ],
                )
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3, mainAxisSpacing: 8, crossAxisSpacing: 8,
                      childAspectRatio: 0.78),
                  itemCount: visible.length,
                  itemBuilder: (BuildContext c, int i) {
                    final ShopProduct p = visible[i];
                    return GestureDetector(
                      onTap: p.stockQty > 0 ? () => _add(p.id) : null,
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: p.stockQty > 0 ? Colors.white : HelmPalette.mist,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: HelmPalette.borderLight),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            const Text('📦', style: TextStyle(fontSize: 20)),
                            const SizedBox(height: 4),
                            Text(p.name,
                                maxLines: 2, overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 10.5,
                                    fontWeight: FontWeight.w700)),
                            const SizedBox(height: 2),
                            Text(shopFcfa(p.unitPrice),
                                style: const TextStyle(fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFFEA580C))),
                            Text('Stock: ${p.stockQty}',
                                style: TextStyle(fontSize: 8.5,
                                    color: p.stockQty > 0
                                        ? HelmPalette.graphite500
                                        : HelmPalette.crimson500)),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
        // ── Panier + encaissement ──
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // Client (optionnel)
              if (_student != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: <Widget>[
                      const Icon(Icons.person, size: 14,
                          color: Color(0xFFEA580C)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text('Élève : ${_student!.name}',
                            style: const TextStyle(fontSize: 12,
                                fontWeight: FontWeight.w700)),
                      ),
                      GestureDetector(
                        onTap: () => setState(() => _student = null),
                        child: const Icon(Icons.close, size: 14,
                            color: HelmPalette.crimson500),
                      ),
                    ],
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: OutlinedButton.icon(
                    onPressed: _pickStudent,
                    icon: const Icon(Icons.person_add_alt_1, size: 15),
                    label: const Text('Associer un élève (Optionnel)',
                        style: TextStyle(fontSize: 11.5)),
                  ),
                ),
              // Articles du panier
              if (_cart.isNotEmpty)
                SizedBox(
                  height: _cart.length > 3 ? 118 : _cart.length * 36 + 8,
                  child: ListView(
                    children: _cart.entries.map((MapEntry<String, int> e) {
                      final ShopProduct? p = _product(e.key);
                      return Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(p?.name ?? e.key,
                                maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12)),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.remove_circle_outline,
                                size: 16),
                            onPressed: () => _dec(e.key),
                          ),
                          Text('${e.value}',
                              style: const TextStyle(fontSize: 12.5,
                                  fontWeight: FontWeight.w800)),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.add_circle_outline,
                                size: 16, color: Color(0xFFEA580C)),
                            onPressed: () => _add(e.key),
                          ),
                        ],
                      );
                    }).toList(),
                  ),
                ),
              Row(
                children: <Widget>[
                  Text('Sous-total : ${shopFcfa(_subTotal)}',
                      style: const TextStyle(fontSize: 12.5)),
                  const Spacer(),
                  Text('$_cartCount article(s)',
                      style: const TextStyle(fontSize: 11,
                          color: HelmPalette.graphite500)),
                ],
              ),
              const SizedBox(height: 6),
              // Modes de paiement
              Row(
                children: <Widget>[
                  Expanded(
                    child: ChoiceChip(
                      label: const Text('Espèces',
                          style: TextStyle(fontSize: 11.5)),
                      selected: paymentMode == 'CASH',
                      onSelected: (bool v) => setState(() => paymentMode = 'CASH'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: ChoiceChip(
                      label: const Text('FedaPay',
                          style: TextStyle(fontSize: 11.5)),
                      selected: paymentMode == 'FEDAPAY',
                      onSelected: (bool v) => setState(() => paymentMode = 'FEDAPAY'),
                    ),
                  ),
                ],
              ),
              if (paymentMode == 'CASH') ...<Widget>[
                const SizedBox(height: 6),
                TextField(
                  controller: tendered,
                  keyboardType: TextInputType.number,
                  enabled: _cart.isNotEmpty,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Montant remis par le client (FCFA)',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                if (given != null && !insufficient)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('💰 Reliquat à rendre : ${shopFcfa(_change)}',
                        style: const TextStyle(fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF059669))),
                  ),
                if (insufficient)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('Montant insuffisant pour encaisser cette vente.',
                        style: TextStyle(fontSize: 11,
                            color: HelmPalette.crimson500)),
                  ),
              ],
              if (paymentMode == 'FEDAPAY')
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text('Paiement FedaPay : la vente est enregistrée '
                      'EN ATTENTE — le checkout mobile money se finalise via '
                      'la version web.',
                      style: TextStyle(fontSize: 10.5,
                          color: Color(0xFF0369A1))),
                ),
              const SizedBox(height: 8),
              GradientButton(
                label: paymentMode == 'CASH' ? 'Encaisser' : 'Créer la vente',
                loading: _creating,
                onPressed: (_cart.isEmpty || insufficient) ? null : _checkout,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 4. PAIEMENTS — carte recette totale + historique + recherche fonctionnelle +
//    PDF période + reçu par vente — miroir ShopPayments.tsx
// ═══════════════════════════════════════════════════════════════════════════

class ShopPaymentsTab extends ConsumerStatefulWidget {
  const ShopPaymentsTab({super.key, required this.repo, required this.yearId});
  final ShopRepository repo;
  final String yearId;

  @override
  ConsumerState<ShopPaymentsTab> createState() => _ShopPaymentsTabState();
}

class _ShopPaymentsTabState extends ConsumerState<ShopPaymentsTab> {
  List<ShopSale> _sales = <ShopSale>[];
  bool _loading = true;
  String _search = '';
  DateTime? _start;
  DateTime? _end;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final List<ShopSale> list = await widget.repo.sales(widget.yearId);
    if (!mounted) return;
    setState(() {
      _sales = list;
      _loading = false;
    });
  }

  num get _total => _sales.fold<num>(0, (num s, ShopSale x) => s + x.totalAmount);

  Future<void> _exportPdf() async {
    final bool ok = await widget.repo.downloadPaymentsHistoryPdf(
        widget.yearId,
        'Historique_Paiements_${DateTime.now().toIso8601String().substring(0, 10)}.pdf',
        start: _start,
        end: _end);
    if (mounted) {
      shopToast(context, ok
          ? 'PDF de l\'historique généré'
          : 'Export impossible — vérifiez la connexion');
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<ShopSale> visible = _search.isEmpty
        ? _sales
        : _sales
            .where((ShopSale s) =>
                s.saleNumber.toLowerCase().contains(_search.toLowerCase()) ||
                s.customerName.toLowerCase().contains(_search.toLowerCase()))
            .toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        // Carte recette totale (dégradé indigo web → bloc coloré mobile)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
                colors: <Color>[Color(0xFF4F46E5), Color(0xFF7C3AED)]),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text('Total des ventes encaissées',
                  style: TextStyle(fontSize: 11.5,
                      color: Colors.white70)),
              Text(shopFcfa(_total),
                  style: const TextStyle(fontSize: 22,
                      fontWeight: FontWeight.w800, color: Colors.white)),
              Text('${_sales.length} transaction(s)',
                  style: const TextStyle(fontSize: 11,
                      color: Colors.white70)),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // Historique + recherche FONCTIONNELLE (parité)
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                onChanged: (String v) => setState(() => _search = v),
                decoration: const InputDecoration(
                  hintText: 'N° vente ou client...',
                  prefixIcon: Icon(Icons.search, size: 18),
                  isDense: true,
                  border: OutlineInputBorder(),
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                ),
              ),
            ),
            OutlinedButton.icon(
              onPressed: _exportPdf,
              icon: const Icon(Icons.picture_as_pdf_outlined, size: 15,
                  color: HelmPalette.crimson600),
              label: const Text('Générer PDF', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        // Filtre période (parité web : 2 inputs date + effacer)
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  final DateTime? d = await showDatePicker(
                      context: context,
                      initialDate: _start ?? DateTime.now(),
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100));
                  if (d != null) setState(() => _start = d);
                },
                child: Text(
                    _start == null
                        ? 'Date début'
                        : _start!.toIso8601String().substring(0, 10),
                    style: const TextStyle(fontSize: 11.5)),
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 6),
              child: Text('→'),
            ),
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  final DateTime? d = await showDatePicker(
                      context: context,
                      initialDate: _end ?? DateTime.now(),
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100));
                  if (d != null) setState(() => _end = d);
                },
                child: Text(
                    _end == null
                        ? 'Date fin'
                        : _end!.toIso8601String().substring(0, 10),
                    style: const TextStyle(fontSize: 11.5)),
              ),
            ),
            if (_start != null || _end != null)
              IconButton(
                tooltip: 'Effacer les dates',
                icon: const Icon(Icons.close, size: 16),
                onPressed: () => setState(() {
                  _start = null;
                  _end = null;
                }),
              ),
          ],
        ),
        const Text('(toutes les ventes si pas de dates)',
            style: TextStyle(fontSize: 10, color: HelmPalette.graphite500)),
        const SizedBox(height: 10),
        if (_loading)
          for (int i = 0; i < 4; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: ShimmerBox(width: double.infinity, height: 66, radius: 12),
            )
        else if (visible.isEmpty)
          const ShopEmptyState(message: 'Aucune transaction.')
        else
          ...visible.map((ShopSale s) => Container(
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
                          child: Text(s.saleNumber,
                              style: const TextStyle(fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  fontFamily: 'monospace')),
                        ),
                        Text(shopFcfa(s.totalAmount),
                            style: const TextStyle(fontSize: 13,
                                fontWeight: FontWeight.w800)),
                      ],
                    ),
                    Text(
                        '${s.customerName}${s.isStudent ? ' · Élève' : ''} · '
                        '${s.paymentLabel}',
                        style: const TextStyle(fontSize: 11,
                            color: HelmPalette.graphite500)),
                    if (s.items.isNotEmpty)
                      Text(
                          s.items
                              .map((ShopItem i) =>
                                  '${i.productName.isEmpty ? 'Article' : i.productName} '
                                  '×${i.quantity}')
                              .join(', '),
                          maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 10.5,
                              color: HelmPalette.graphite700)),
                    const SizedBox(height: 6),
                    Row(
                      children: <Widget>[
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: (s.statusLabel == 'Payé'
                                    ? const Color(0xFF059669)
                                    : const Color(0xFFD97706))
                                .withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(s.statusLabel,
                              style: TextStyle(fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: s.statusLabel == 'Payé'
                                      ? const Color(0xFF059669)
                                      : const Color(0xFFD97706))),
                        ),
                        const Spacer(),
                        // Reçu PDF + Email + Helm Connect (parité colonne Reçu)
                        IconButton(
                          tooltip: 'Reçu PDF',
                          icon: const Icon(Icons.download_outlined, size: 16,
                              color: HelmPalette.navySite),
                          onPressed: () async {
                            final bool ok = await widget.repo.downloadReceiptPdf(
                                s.id, 'recu-${s.saleNumber}.pdf');
                            if (context.mounted) {
                              shopToast(context, ok
                                  ? 'Reçu PDF téléchargé'
                                  : 'Reçu indisponible');
                            }
                          },
                        ),
                        IconButton(
                          tooltip: 'Renvoyer par email',
                          icon: const Icon(Icons.email_outlined, size: 16,
                              color: HelmPalette.graphite500),
                          onPressed: () async {
                            final bool ok =
                                await widget.repo.resendReceipt(s.id, 'email');
                            if (context.mounted) {
                              shopToast(context, ok
                                  ? 'Reçu envoyé par email'
                                  : 'Envoi impossible');
                            }
                          },
                        ),
                        IconButton(
                          tooltip: 'Partager via Helm Connect',
                          icon: const Icon(Icons.chat_bubble_outline, size: 16,
                              color: HelmPalette.graphite500),
                          onPressed: () async {
                            final bool ok = await widget.repo
                                .resendReceipt(s.id, 'helm_connect');
                            if (context.mounted) {
                              shopToast(context, ok
                                  ? 'Reçu partagé via Helm Connect'
                                  : 'Envoi impossible');
                            }
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              )),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 5. STOCKS & INVENTAIRES — 4 KPIs + Générer PDF + « Mettre à jour le Stock »
//    (PUT {productId, quantity}) — miroir ShopStocks.tsx
// ═══════════════════════════════════════════════════════════════════════════

class ShopStocksTab extends ConsumerStatefulWidget {
  const ShopStocksTab({super.key, required this.repo, required this.yearId});
  final ShopRepository repo;
  final String yearId;

  @override
  ConsumerState<ShopStocksTab> createState() => _ShopStocksTabState();
}

class _ShopStocksTabState extends ConsumerState<ShopStocksTab> {
  List<ShopStock> _items = <ShopStock>[];
  bool _loading = true;
  int _defaultThreshold = 10;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final List<ShopStock> list = await widget.repo.stocks(widget.yearId);
    final ShopSettings? st = await widget.repo.settings();
    if (!mounted) return;
    setState(() {
      _items = list;
      _defaultThreshold = st?.defaultLowStockThreshold ?? 10;
      _loading = false;
    });
  }

  num get _stockValue => _items.fold<num>(
      0, (num s, ShopStock i) => s + i.quantity * i.unitPrice);
  int get _alerts => _items
      .where((ShopStock i) => i.quantity > 0 && i.quantity <= i.minStock)
      .length;
  int get _ruptures => _items.where((ShopStock i) => i.quantity <= 0).length;

  Future<void> _updateStock() async {
    if (_items.isEmpty) return;
    ShopStock? selected;
    final TextEditingController qty = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (BuildContext bctx) => StatefulBuilder(
        builder: (BuildContext bctx2, void Function(void Function()) setS) =>
            Padding(
          padding: EdgeInsets.only(
              left: 16, right: 16, top: 16,
              bottom: MediaQuery.of(bctx2).viewInsets.bottom + 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const Text('Mettre à jour le Stock',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              // Produit (select natif — parité web)
              DropdownButtonFormField<ShopStock>(
                value: selected,
                isExpanded: true,
                decoration: const InputDecoration(
                    labelText: 'Produit',
                    border: OutlineInputBorder(), isDense: true),
                hint: const Text('— Sélectionner un produit —',
                    style: TextStyle(fontSize: 12.5)),
                items: _items
                    .map((ShopStock s) => DropdownMenuItem<ShopStock>(
                        value: s,
                        child: Text(s.productName,
                            style: const TextStyle(fontSize: 12.5))))
                    .toList(),
                onChanged: (ShopStock? v) => setS(() => selected = v),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: qty,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                    labelText: 'Nouvelle Quantité',
                    border: OutlineInputBorder(), isDense: true),
              ),
              const SizedBox(height: 12),
              GradientButton(
                label: 'Mettre à jour',
                onPressed: selected == null
                    ? null
                    : () async {
                        final int? q = int.tryParse(qty.text.trim());
                        if (q == null) return;
                        await widget.repo.updateStock(selected!.productId, q);
                        if (bctx2.mounted) Navigator.pop(bctx2);
                        if (context.mounted) {
                          shopToast(context, 'Stock mis à jour');
                        }
                        _load(silent: true);
                      },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.55,
          children: <Widget>[
            ShopStatCard(
                title: 'Valeur Stock',
                value: shopFcfa(_stockValue),
                icon: Icons.account_balance_wallet_outlined,
                color: const Color(0xFF059669)),
            ShopStatCard(
                title: 'Articles Totaux',
                value: '${_items.length}',
                icon: Icons.inventory_2_outlined,
                color: HelmPalette.navySite),
            ShopStatCard(
                title: 'Alertes Seuil',
                value: '$_alerts',
                icon: Icons.warning_amber_outlined,
                color: const Color(0xFFD97706)),
            ShopStatCard(
                title: 'Ruptures',
                value: '$_ruptures',
                icon: Icons.error_outline,
                color: HelmPalette.crimson500),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  final bool ok = await widget.repo.downloadStocksPdf(
                      widget.yearId,
                      'Liste_Stock_${DateTime.now().toIso8601String().substring(0, 10)}.pdf');
                  if (context.mounted) {
                    shopToast(context, ok
                        ? 'Liste des stocks PDF exportée'
                        : 'Export impossible');
                  }
                },
                icon: const Icon(Icons.picture_as_pdf_outlined, size: 15,
                    color: HelmPalette.crimson600),
                label: const Text('Générer PDF', style: TextStyle(fontSize: 12)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: GradientButton(
                label: 'Mettre à jour',
                icon: Icons.edit,
                height: 42,
                onPressed: _updateStock,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_loading)
          for (int i = 0; i < 4; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: ShimmerBox(width: double.infinity, height: 58, radius: 12),
            )
        else if (_items.isEmpty)
          const ShopEmptyState(message: 'Aucun stock.')
        else
          ..._items.map((ShopStock s) {
            final Color c = s.statusLabel == 'Rupture'
                ? HelmPalette.crimson500
                : s.statusLabel == 'Alerte'
                    ? const Color(0xFFD97706)
                    : const Color(0xFF059669);
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(s.productName,
                            style: const TextStyle(fontSize: 13,
                                fontWeight: FontWeight.w700)),
                        Text(
                            'Code ${s.productCode ?? '—'} · Seuil ${s.minStock > 0 ? s.minStock : _defaultThreshold}',
                            style: const TextStyle(fontSize: 10.5,
                                color: HelmPalette.graphite500)),
                      ],
                    ),
                  ),
                  Text('${s.quantity}',
                      style: TextStyle(fontSize: 14,
                          fontWeight: FontWeight.w800, color: c)),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: c.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(s.statusLabel,
                        style: TextStyle(fontSize: 10,
                            fontWeight: FontWeight.w700, color: c)),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 6. FOURNISSEURS & ACHATS — cards + Nouveau Fournisseur + Nouveau Bon de
//    Commande + tableau PO — miroir ShopSuppliers.tsx
// ═══════════════════════════════════════════════════════════════════════════

class ShopSuppliersTab extends ConsumerStatefulWidget {
  const ShopSuppliersTab({super.key, required this.repo, required this.yearId});
  final ShopRepository repo;
  final String yearId;

  @override
  ConsumerState<ShopSuppliersTab> createState() => _ShopSuppliersTabState();
}

class _ShopSuppliersTabState extends ConsumerState<ShopSuppliersTab> {
  List<ShopSupplier> _suppliers = <ShopSupplier>[];
  List<ShopPurchaseOrder> _pos = <ShopPurchaseOrder>[];
  List<ShopProduct> _products = <ShopProduct>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final List<dynamic> out = await Future.wait(<Future<dynamic>>[
      widget.repo.suppliers(),
      widget.repo.purchaseOrders(widget.yearId),
      widget.repo.products(widget.yearId),
    ]);
    if (!mounted) return;
    setState(() {
      _suppliers = out[0] as List<ShopSupplier>;
      _pos = out[1] as List<ShopPurchaseOrder>;
      _products = out[2] as List<ShopProduct>;
      _loading = false;
    });
  }

  Future<void> _newSupplier() async {
    final TextEditingController name = TextEditingController();
    final TextEditingController category = TextEditingController();
    final TextEditingController phone = TextEditingController();
    final TextEditingController email = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (BuildContext bctx) => Padding(
        padding: EdgeInsets.only(
            left: 16, right: 16, top: 16,
            bottom: MediaQuery.of(bctx).viewInsets.bottom + 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const Text('Nouveau Fournisseur',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            TextField(
              controller: name,
              decoration: const InputDecoration(
                  labelText: 'Nom', border: OutlineInputBorder(), isDense: true),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: category,
              decoration: const InputDecoration(
                  labelText: 'Type de fournisseur',
                  hintText: 'ex: Textile & Uniforme, Fournitures...',
                  border: OutlineInputBorder(), isDense: true),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                  labelText: 'Téléphone',
                  border: OutlineInputBorder(), isDense: true),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: email,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                  labelText: 'Email', border: OutlineInputBorder(), isDense: true),
            ),
            const SizedBox(height: 12),
            GradientButton(
              label: 'Créer',
              onPressed: () async {
                if (name.text.trim().isEmpty) return;
                await widget.repo.createSupplier(<String, dynamic>{
                  'name': name.text.trim(),
                  if (category.text.trim().isNotEmpty)
                    'category': category.text.trim(),
                  if (phone.text.trim().isNotEmpty) 'phone': phone.text.trim(),
                  if (email.text.trim().isNotEmpty) 'email': email.text.trim(),
                });
                if (bctx.mounted) Navigator.pop(bctx);
                if (context.mounted) shopToast(context, 'Fournisseur créé');
                _load(silent: true);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _newPO() async {
    if (_suppliers.isEmpty) {
      if (mounted) shopToast(context, 'Créez d\'abord un fournisseur');
      return;
    }
    ShopSupplier? supplier;
    final Set<String> selected = <String>{};
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (BuildContext bctx) => StatefulBuilder(
        builder: (BuildContext bctx2, void Function(void Function()) setS) {
          final num total = _products
              .where((ShopProduct p) => selected.contains(p.id))
              .fold<num>(0, (num s, ShopProduct p) => s + p.unitPrice);
          return SizedBox(
            height: MediaQuery.of(bctx2).size.height * 0.72,
            child: Column(
              children: <Widget>[
                const Padding(
                  padding: EdgeInsets.all(14),
                  child: Text('Nouveau Bon de Commande',
                      style: TextStyle(fontSize: 16,
                          fontWeight: FontWeight.w800)),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: DropdownButtonFormField<ShopSupplier>(
                    value: supplier,
                    isExpanded: true,
                    decoration: const InputDecoration(
                        labelText: 'Fournisseur',
                        border: OutlineInputBorder(), isDense: true),
                    items: _suppliers
                        .map((ShopSupplier s) => DropdownMenuItem<ShopSupplier>(
                            value: s,
                            child: Text(s.name,
                                style: const TextStyle(fontSize: 12.5))))
                        .toList(),
                    onChanged: (ShopSupplier? v) => setS(() => supplier = v),
                  ),
                ),
                const SizedBox(height: 8),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 14),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Articles',
                        style: TextStyle(fontSize: 12.5,
                            fontWeight: FontWeight.w700)),
                  ),
                ),
                Expanded(
                  child: ListView(
                    children: _products
                        .map((ShopProduct p) => CheckboxListTile(
                              dense: true,
                              value: selected.contains(p.id),
                              title: Text(p.name,
                                  style: const TextStyle(fontSize: 13)),
                              subtitle: Text(shopFcfa(p.unitPrice),
                                  style: const TextStyle(fontSize: 11.5)),
                              onChanged: (bool? v) => setS(() => v == true
                                  ? selected.add(p.id)
                                  : selected.remove(p.id)),
                            ))
                        .toList(),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: GradientButton(
                    label: supplier == null
                        ? 'Sélectionnez un fournisseur'
                        : 'Créer le bon (${shopFcfa(total)})',
                    onPressed: supplier == null || selected.isEmpty
                        ? null
                        : () async {
                            await widget.repo.createPurchaseOrder(
                                widget.yearId, <String, dynamic>{
                              'supplierId': supplier!.id,
                              'items': selected.map((String id) {
                                final ShopProduct p = _products.firstWhere(
                                    (ShopProduct x) => x.id == id);
                                return <String, dynamic>{
                                  'productId': p.id,
                                  'quantity': 1,
                                  'unitPrice': p.unitPrice,
                                  'totalPrice': p.unitPrice,
                                };
                              }).toList(),
                              'totalAmount': total,
                            });
                            if (bctx2.mounted) Navigator.pop(bctx2);
                            if (context.mounted) {
                              shopToast(context, 'Bon de commande créé');
                            }
                            _load(silent: true);
                          },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _newPO,
                icon: const Icon(Icons.description_outlined, size: 15),
                label: const Text('Nouveau Bon de Commande',
                    style: TextStyle(fontSize: 11.5)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: GradientButton(
                label: 'Nouveau Fournisseur',
                icon: Icons.local_shipping,
                height: 42,
                onPressed: _newSupplier,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        const ShopSectionHeader(title: 'Partenaires & Fournisseurs'),
        if (_loading)
          for (int i = 0; i < 3; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: ShimmerBox(width: double.infinity, height: 70, radius: 12),
            )
        else if (_suppliers.isEmpty)
          const ShopEmptyState(message: 'Aucun fournisseur.')
        else
          ..._suppliers.map((ShopSupplier s) => Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: HelmPalette.borderLight),
                ),
                child: Row(
                  children: <Widget>[
                    const CircleAvatar(
                      radius: 18,
                      backgroundColor: Color(0xFFFFF7ED),
                      child: Icon(Icons.local_shipping_outlined, size: 17,
                          color: Color(0xFFEA580C)),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(s.name,
                              style: const TextStyle(fontSize: 13,
                                  fontWeight: FontWeight.w700)),
                          Text(
                              '${s.category ?? 'Partenaire'}'
                              '${s.phone != null ? ' · ${s.phone}' : ''}',
                              style: const TextStyle(fontSize: 11,
                                  color: HelmPalette.graphite500),
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          Text('${s.orders} commande(s)',
                              style: const TextStyle(fontSize: 10,
                                  color: HelmPalette.graphite500)),
                        ],
                      ),
                    ),
                    // ⚠️ Parité : MoreVertical décoratif côté web.
                    const Icon(Icons.more_vert, size: 16,
                        color: HelmPalette.graphite500),
                  ],
                ),
              )),
        const SizedBox(height: 14),
        const ShopSectionHeader(title: 'Bons de Commande Récents'),
        if (_pos.isEmpty)
          const ShopEmptyState(message: 'Aucun bon de commande.')
        else
          ..._pos.map((ShopPurchaseOrder po) => Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: HelmPalette.borderLight),
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(po.poNumber,
                              style: const TextStyle(fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  fontFamily: 'monospace')),
                          Text(po.supplierName,
                              style: const TextStyle(fontSize: 11,
                                  color: HelmPalette.graphite500)),
                        ],
                      ),
                    ),
                    Text(shopFcfa(po.totalAmount),
                        style: const TextStyle(fontSize: 12.5,
                            fontWeight: FontWeight.w800)),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: (po.statusLabel == 'Reçu'
                                ? const Color(0xFF059669)
                                : po.statusLabel == 'En Transit'
                                    ? const Color(0xFF2563EB)
                                    : const Color(0xFFD97706))
                            .withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(po.statusLabel,
                          style: TextStyle(fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: po.statusLabel == 'Reçu'
                                  ? const Color(0xFF059669)
                                  : po.statusLabel == 'En Transit'
                                      ? const Color(0xFF2563EB)
                                      : const Color(0xFFD97706))),
                    ),
                  ],
                ),
              )),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 7. KITS SCOLAIRES — cards par niveau + « Nouveau Kit » (checkboxes) +
//    composition du 1er kit — miroir ShopKits.tsx
// ═══════════════════════════════════════════════════════════════════════════

class ShopKitsTab extends ConsumerStatefulWidget {
  const ShopKitsTab({super.key, required this.repo, required this.yearId});
  final ShopRepository repo;
  final String yearId;

  @override
  ConsumerState<ShopKitsTab> createState() => _ShopKitsTabState();
}

class _ShopKitsTabState extends ConsumerState<ShopKitsTab> {
  List<ShopKit> _kits = <ShopKit>[];
  List<ShopProduct> _products = <ShopProduct>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final List<dynamic> out = await Future.wait(<Future<dynamic>>[
      widget.repo.kits(widget.yearId),
      widget.repo.products(widget.yearId),
    ]);
    if (!mounted) return;
    setState(() {
      _kits = out[0] as List<ShopKit>;
      _products = out[1] as List<ShopProduct>;
      _loading = false;
    });
  }

  Future<void> _newKit() async {
    final TextEditingController name = TextEditingController();
    final TextEditingController desc = TextEditingController();
    final TextEditingController price = TextEditingController();
    final Set<String> selected = <String>{};
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (BuildContext bctx) => StatefulBuilder(
        builder: (BuildContext bctx2, void Function(void Function()) setS) =>
            Padding(
          padding:
              EdgeInsets.only(bottom: MediaQuery.of(bctx2).viewInsets.bottom),
          child: SizedBox(
          // ⭐ P2 — hauteur réduite du viewInsets pour éviter l'overflow
          //    quand le clavier virtuel s'ouvre (les champs restent accessibles).
          height: MediaQuery.of(bctx2).size.height * 0.78 -
              MediaQuery.of(bctx2).viewInsets.bottom,
            child: Column(
              children: <Widget>[
                const Padding(
                  padding: EdgeInsets.all(14),
                  child: Text('Nouveau Kit',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Column(
                    children: <Widget>[
                      TextField(
                        controller: name,
                        decoration: const InputDecoration(
                            labelText: 'Nom',
                            border: OutlineInputBorder(), isDense: true),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: desc,
                        decoration: const InputDecoration(
                            labelText: 'Description',
                            border: OutlineInputBorder(), isDense: true),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: price,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                            labelText: 'Prix (FCFA)',
                            border: OutlineInputBorder(), isDense: true),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 14),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Produits du kit',
                        style: TextStyle(fontSize: 12.5,
                            fontWeight: FontWeight.w700)),
                  ),
                ),
                Expanded(
                  child: ListView(
                    children: _products
                        .map((ShopProduct p) => CheckboxListTile(
                              dense: true,
                              value: selected.contains(p.id),
                              title: Text(p.name,
                                  style: const TextStyle(fontSize: 13)),
                              onChanged: (bool? v) => setS(() => v == true
                                  ? selected.add(p.id)
                                  : selected.remove(p.id)),
                            ))
                        .toList(),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: GradientButton(
                    label: 'Créer le kit',
                    onPressed: name.text.trim().isEmpty || selected.isEmpty
                        ? null
                        : () async {
                            await widget.repo.createKit(widget.yearId,
                                <String, dynamic>{
                              'name': name.text.trim(),
                              if (desc.text.trim().isNotEmpty)
                                'description': desc.text.trim(),
                              'price': num.tryParse(price.text.trim()) ?? 0,
                              'items': selected.map((String id) =>
                                  <String, dynamic>{
                                    'productId': id,
                                    'quantity': 1,
                                  }).toList(),
                            });
                            if (bctx2.mounted) Navigator.pop(bctx2);
                            if (context.mounted) {
                              shopToast(context, 'Kit créé');
                            }
                            _load(silent: true);
                          },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        Row(
          children: <Widget>[
            const Expanded(
              child: ShopSectionHeader(title: 'Kits Scolaires Par Niveau'),
            ),
            OutlinedButton.icon(
              onPressed: _newKit,
              icon: const Icon(Icons.add, size: 15),
              label: const Text('Nouveau Kit', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        if (_loading)
          for (int i = 0; i < 3; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: ShimmerBox(width: double.infinity, height: 76, radius: 12),
            )
        else if (_kits.isEmpty)
          const ShopEmptyState(message: 'Aucun kit configuré.')
        else
          ..._kits.map((ShopKit k) => Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: k.promoted
                          ? const Color(0xFFD97706)
                          : HelmPalette.borderLight,
                      width: k.promoted ? 1.4 : 1),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(k.name,
                              style: const TextStyle(fontSize: 13.5,
                                  fontWeight: FontWeight.w800)),
                        ),
                        if (k.promoted)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0xFFD97706)
                                  .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Text('Best-Seller',
                                style: TextStyle(fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF92400E))),
                          )
                        else
                          // Parité web : badge popularity défaut « Stable ».
                          const Text('Stable',
                              style: TextStyle(fontSize: 9.5,
                                  color: HelmPalette.graphite500)),
                      ],
                    ),
                    Text(
                        '${k.level ?? 'Tous niveaux'} · ${k.items.length} Articles inclus',
                        style: const TextStyle(fontSize: 11,
                            color: HelmPalette.graphite500)),
                    const SizedBox(height: 6),
                    Text(shopFcfa(k.price),
                        style: const TextStyle(fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFEA580C))),
                    // Barre de progression 75 % (codée en dur côté web — parité).
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: const LinearProgressIndicator(
                        value: 0.75,
                        minHeight: 5,
                        backgroundColor: HelmPalette.mist,
                        valueColor:
                            AlwaysStoppedAnimation<Color>(Color(0xFFEA580C)),
                      ),
                    ),
                  ],
                ),
              )),
        // Détails de composition du 1er kit (parité web : 1er kit uniquement).
        if (_kits.isNotEmpty) ...<Widget>[
          const SizedBox(height: 14),
          const ShopSectionHeader(title: 'Détails de Composition'),
          ..._kits.first.items.map((ShopItem i) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.inventory_2_outlined, size: 16,
                    color: Color(0xFFEA580C)),
                title: Text(i.productName.isEmpty ? 'Article' : i.productName,
                    style: const TextStyle(fontSize: 12.5)),
                trailing: Text('×${i.quantity}',
                    style: const TextStyle(fontSize: 11.5,
                        fontWeight: FontWeight.w700)),
              )),
        ],
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 8. RAPPORTS & STATS — 3 KPIs + 2 placeholders graphiques (parité web) +
//    top produits + « Générer Rapport Complet » → toast « Bientôt disponible »
//    — miroir ShopReports.tsx
// ═══════════════════════════════════════════════════════════════════════════

class ShopAnalysisTab extends ConsumerStatefulWidget {
  const ShopAnalysisTab({super.key, required this.repo, required this.yearId});
  final ShopRepository repo;
  final String yearId;

  @override
  ConsumerState<ShopAnalysisTab> createState() => _ShopAnalysisTabState();
}

class _ShopAnalysisTabState extends ConsumerState<ShopAnalysisTab> {
  ShopStats? _stats;
  List<ShopProduct> _products = <ShopProduct>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final ShopStats? s = await widget.repo.stats(widget.yearId);
    final List<ShopProduct> p = await widget.repo.products(widget.yearId);
    if (!mounted) return;
    setState(() {
      _stats = s;
      _products = p;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 5; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: ShimmerBox(width: double.infinity, height: 64, radius: 12),
            ),
        ],
      );
    }
    final ShopStats? s = _stats;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.55,
          children: <Widget>[
            ShopStatCard(
                title: 'Marge Brute',
                value: shopFcfa(s?.grossMargin ?? 0),
                icon: Icons.trending_up,
                color: const Color(0xFF059669)),
            ShopStatCard(
                title: 'Valeur Stock Immobilisée',
                value: shopFcfa(s?.stockValue ?? 0),
                icon: Icons.inventory_2_outlined,
                color: HelmPalette.navySite),
            ShopStatCard(
                title: 'Panier Moyen',
                value: shopFcfa(s?.averageBasket ?? 0),
                icon: Icons.shopping_cart_outlined,
                color: const Color(0xFFEA580C)),
            ShopStatCard(
                title: 'Ventes (30j)',
                value: '${s?.totalSalesMonth ?? 0}',
                icon: Icons.receipt_long_outlined,
                color: const Color(0xFFD97706)),
          ],
        ),
        const SizedBox(height: 14),
        // Placeholder « Ventes par Catégorie » — PARITÉ du cadre pointillé web.
        _ChartPlaceholder(
          icon: Icons.pie_chart_outline,
          label: 'Ventes par Catégorie',
          hint: 'Graphique Analytique',
        ),
        const SizedBox(height: 10),
        // Placeholder « Évolution Mensuelle » — PARITÉ web.
        _ChartPlaceholder(
          icon: Icons.bar_chart,
          label: 'Évolution Mensuelle',
          hint: 'Graphique de Tendance · Année ${DateTime.now().year}',
        ),
        const SizedBox(height: 14),
        const ShopSectionHeader(title: 'Articles les plus vendus'),
        // Tableau top produits (badge Performance : TOP ≥ 800 — parité web).
        ...((s?.topProducts ?? const <({String name, int sales, num revenue})>[]).take(8)
                .map((({String name, int sales, num revenue}) p) {
              String perf = 'NORMAL';
              Color color = HelmPalette.graphite500;
              if (p.sales >= 800) {
                perf = 'TOP';
                color = const Color(0xFF059669);
              } else {
                final ShopProduct? prod = _products
                    .where((ShopProduct x) => x.name == p.name)
                    .firstOrNull;
                if (prod != null && prod.stockQty <= 0) {
                  perf = 'RUPTURE';
                  color = HelmPalette.crimson500;
                }
              }
              return Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: HelmPalette.borderLight),
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(p.name,
                          style: const TextStyle(fontSize: 12.5,
                              fontWeight: FontWeight.w700)),
                    ),
                    Text('${p.sales} vendus',
                        style: const TextStyle(fontSize: 11,
                            color: HelmPalette.graphite500)),
                    const SizedBox(width: 8),
                    Text(shopFcfa(p.revenue),
                        style: const TextStyle(fontSize: 11.5,
                            fontWeight: FontWeight.w800)),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(perf,
                          style: TextStyle(fontSize: 9,
                              fontWeight: FontWeight.w700, color: color)),
                    ),
                  ],
                ),
              );
            }).toList()),
        // ⚠️ PARITÉ du stub web : toast « Bientôt disponible ».
        const SizedBox(height: 10),
        GradientButton(
          label: 'Générer Rapport Complet',
          onPressed: () {
            shopToast(context, 'Bientôt disponible');
          },
        ),
      ],
    );
  }
}

/// Cadre pointillé + icône (miroir des placeholders Recharts web).
class _ChartPlaceholder extends StatelessWidget {
  final IconData icon;
  final String label;
  final String hint;
  const _ChartPlaceholder({
    required this.icon,
    required this.label,
    required this.hint,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 110,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: HelmPalette.graphite500.withValues(alpha: 0.3),
            style: BorderStyle.solid),
      ),
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(icon, size: 26, color: HelmPalette.graphite500),
            const SizedBox(height: 6),
            Text(label,
                style: const TextStyle(fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite700)),
            Text(hint,
                style: const TextStyle(fontSize: 10,
                    color: HelmPalette.graphite500)),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 9. CONFIGURATION — 4 sections (Général / Point de Vente / Reçus /
//    Alertes & Stocks) + ORION Predictive + Enregistrer (PUT)
//    — miroir ShopSettings.tsx
// ═══════════════════════════════════════════════════════════════════════════

class ShopSettingsTab extends ConsumerStatefulWidget {
  const ShopSettingsTab({super.key, required this.repo});
  final ShopRepository repo;

  @override
  ConsumerState<ShopSettingsTab> createState() => _ShopSettingsTabState();
}

class _ShopSettingsTabState extends ConsumerState<ShopSettingsTab> {
  ShopSettings? _settings;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final ShopSettings? s = await widget.repo.settings();
    if (!mounted) return;
    setState(() {
      _settings = s;
      _loading = false;
    });
  }

  void _update(ShopSettings s) {
    setState(() => _settings = s);
  }

  Future<void> _save() async {
    if (_settings == null) return;
    setState(() => _saving = true);
    await widget.repo.updateSettings(_settings!);
    if (!mounted) return;
    setState(() => _saving = false);
    shopToast(context, 'Paramètres enregistrés');
    _load(silent: true);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 4; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: ShimmerBox(width: double.infinity, height: 56, radius: 12),
            ),
        ],
      );
    }
    final ShopSettings? s = _settings;
    if (s == null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: const <Widget>[
          ShopEmptyState(message: 'Configuration indisponible.'),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        const ShopSectionHeader(title: 'Configuration Academia Shop'),
        // ── Général ──
        _ShopSettingsGroup(title: 'Général', icon: Icons.settings_outlined,
            children: <Widget>[
          SwitchListTile(
            dense: true, contentPadding: EdgeInsets.zero,
            activeColor: const Color(0xFFEA580C),
            title: const Text('Autoriser les pré-commandes',
                style: TextStyle(fontSize: 13)),
            value: s.allowPreOrders,
            onChanged: (bool v) => _update(_copy(s, allowPreOrders: v)),
          ),
          SwitchListTile(
            dense: true, contentPadding: EdgeInsets.zero,
            activeColor: const Color(0xFFEA580C),
            title: const Text('Programme de fidélité',
                style: TextStyle(fontSize: 13)),
            value: s.loyaltyProgram,
            onChanged: (bool v) => _update(_copy(s, loyaltyProgram: v)),
          ),
          if (s.loyaltyProgram)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('Points par tranche de 1000 FCFA : '
                  '${s.loyaltyPointsPer1000}',
                  style: const TextStyle(fontSize: 12.5)),
              trailing: SizedBox(
                width: 60,
                child: TextField(
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      isDense: true, border: OutlineInputBorder()),
                  onSubmitted: (String v) => _update(_copy(
                      s,
                      loyaltyPointsPer1000: int.tryParse(v) ?? s.loyaltyPointsPer1000)),
                ),
              ),
            ),
        ]),
        const SizedBox(height: 12),
        // ── Point de Vente ──
        _ShopSettingsGroup(title: 'Point de Vente', icon: Icons.credit_card,
            children: <Widget>[
          SwitchListTile(
            dense: true, contentPadding: EdgeInsets.zero,
            activeColor: const Color(0xFFEA580C),
            title: const Text('Autoriser le crédit client',
                style: TextStyle(fontSize: 13)),
            value: s.allowClientCredit,
            onChanged: (bool v) => _update(_copy(s, allowClientCredit: v)),
          ),
          SwitchListTile(
            dense: true, contentPadding: EdgeInsets.zero,
            activeColor: const Color(0xFFEA580C),
            title: const Text('Impression automatique du reçu',
                style: TextStyle(fontSize: 13)),
            value: s.autoPrintReceipt,
            onChanged: (bool v) => _update(_copy(s, autoPrintReceipt: v)),
          ),
          SwitchListTile(
            dense: true, contentPadding: EdgeInsets.zero,
            activeColor: const Color(0xFFEA580C),
            title: const Text('Scanner code-barres activé',
                style: TextStyle(fontSize: 13)),
            value: s.barcodeScannerEnabled,
            onChanged: (bool v) => _update(_copy(s, barcodeScannerEnabled: v)),
          ),
        ]),
        const SizedBox(height: 12),
        // ── Reçus ──
        _ShopSettingsGroup(title: 'Reçus', icon: Icons.receipt_outlined,
            children: <Widget>[
          TextField(
            controller: TextEditingController(text: s.receiptHeader ?? ''),
            maxLines: 2,
            decoration: const InputDecoration(
                labelText: "Message d'accueil (entête du reçu)",
                border: OutlineInputBorder(), isDense: true),
            onSubmitted: (String v) => _update(_copy(s, receiptHeader: v)),
            onChanged: (String v) => _update(_copy(s, receiptHeader: v)),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: TextEditingController(text: s.receiptFooter ?? ''),
            maxLines: 2,
            decoration: const InputDecoration(
                labelText: 'Message de pied (pied du reçu)',
                border: OutlineInputBorder(), isDense: true),
            onChanged: (String v) => _update(_copy(s, receiptFooter: v)),
          ),
        ]),
        const SizedBox(height: 12),
        // ── Alertes & Stocks ──
        _ShopSettingsGroup(title: 'Alertes & Stocks', icon: Icons.notifications_outlined,
            children: <Widget>[
          SwitchListTile(
            dense: true, contentPadding: EdgeInsets.zero,
            activeColor: const Color(0xFFEA580C),
            title: const Text('Notifications de stock bas',
                style: TextStyle(fontSize: 13)),
            value: s.lowStockNotifications,
            onChanged: (bool v) => _update(_copy(s, lowStockNotifications: v)),
          ),
          SwitchListTile(
            dense: true, contentPadding: EdgeInsets.zero,
            activeColor: const Color(0xFFEA580C),
            title: const Text("Rapport hebdomadaire d'inventaire",
                style: TextStyle(fontSize: 13)),
            value: s.weeklyInventoryReport,
            onChanged: (bool v) => _update(_copy(s, weeklyInventoryReport: v)),
          ),
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('Seuil d\'alerte par défaut : '
                '${s.defaultLowStockThreshold} unités',
                style: const TextStyle(fontSize: 12.5)),
            trailing: SizedBox(
              width: 60,
              child: TextField(
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                    isDense: true, border: OutlineInputBorder()),
                onSubmitted: (String v) => _update(_copy(s,
                    defaultLowStockThreshold: int.tryParse(v) ??
                        s.defaultLowStockThreshold)),
              ),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        // ORION Predictive Inventory
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFEEF2FF),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: <Widget>[
              const Icon(Icons.auto_awesome, size: 18, color: Color(0xFF4F46E5)),
              const SizedBox(width: 8),
              const Expanded(
                child: Text('ORION Predictive Inventory',
                    style: TextStyle(fontSize: 12.5,
                        fontWeight: FontWeight.w700)),
              ),
              Switch(
                value: false,
                activeColor: const Color(0xFF4F46E5),
                onChanged: (bool v) {
                  // ⚠️ Parité : le champ est sauvegardé mais possiblement
                  // ignoré par le schéma DB (commentaire web).
                  _update(_copy(s, barcodeScannerEnabled: s.barcodeScannerEnabled));
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        GradientButton(
          label: 'Enregistrer les modifications',
          loading: _saving,
          onPressed: _save,
        ),
      ],
    );
  }

  ShopSettings _copy(
    ShopSettings s, {
    bool? allowPreOrders,
    bool? loyaltyProgram,
    int? loyaltyPointsPer1000,
    bool? allowClientCredit,
    bool? autoPrintReceipt,
    bool? barcodeScannerEnabled,
    String? receiptHeader,
    String? receiptFooter,
    bool? lowStockNotifications,
    bool? weeklyInventoryReport,
    int? defaultLowStockThreshold,
  }) {
    return ShopSettings(
      allowPreOrders: allowPreOrders ?? s.allowPreOrders,
      loyaltyProgram: loyaltyProgram ?? s.loyaltyProgram,
      loyaltyPointsPer1000: loyaltyPointsPer1000 ?? s.loyaltyPointsPer1000,
      allowClientCredit: allowClientCredit ?? s.allowClientCredit,
      autoPrintReceipt: autoPrintReceipt ?? s.autoPrintReceipt,
      barcodeScannerEnabled: barcodeScannerEnabled ?? s.barcodeScannerEnabled,
      receiptHeader: receiptHeader ?? s.receiptHeader,
      receiptFooter: receiptFooter ?? s.receiptFooter,
      lowStockNotifications: lowStockNotifications ?? s.lowStockNotifications,
      weeklyInventoryReport: weeklyInventoryReport ?? s.weeklyInventoryReport,
      defaultLowStockThreshold:
          defaultLowStockThreshold ?? s.defaultLowStockThreshold,
    );
  }
}

class _ShopSettingsGroup extends StatelessWidget {
  final String title;
  final IconData icon;
  final List<Widget> children;
  const _ShopSettingsGroup({
    required this.title,
    required this.icon,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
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
              Icon(icon, size: 15, color: const Color(0xFFEA580C)),
              const SizedBox(width: 6),
              Text(title,
                  style: const TextStyle(fontSize: 12.5,
                      fontWeight: FontWeight.w800)),
            ],
          ),
          const SizedBox(height: 4),
          ...children,
        ],
      ),
    );
  }
}
