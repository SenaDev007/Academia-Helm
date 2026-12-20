import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'canteen_repository.dart';
import 'canteen_screen.dart';

// ═══════════════════════════════════════════════════════════════════════════
// ONGLETS CANTINE — miroir des sous-modules web (ShopCanteenModulePage
// mode='canteen') avec CRUD complet : mêmes libellés, mêmes actions,
// mêmes endpoints NestJS que le proxy BFF web.
// ⚠️ Parité exports : le web n'a AUCUN export réel (boutons décoratifs sans
//    handler) → les boutons mobiles équivalents restent volontairement inertes.
// ═══════════════════════════════════════════════════════════════════════════

/// Date ISO du jour (yyyy-MM-dd) — paramètre REQUIS de GET /canteen/attendance.
String _todayIso() {
  final DateTime now = DateTime.now();
  return '${now.year}-${now.month.toString().padLeft(2, '0')}-'
      '${now.day.toString().padLeft(2, '0')}';
}

/// Libellé FR d'une date ISO (miroir toLocaleDateString('fr-FR') du web).
String _dateFr(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final DateTime? d = DateTime.tryParse(iso);
  if (d == null) return iso;
  const List<String> months = <String>[
    'janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin',
    'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.',
  ];
  return '${d.day} ${months[d.month - 1]} ${d.year}';
}

/// Format FCFA — miroir toLocaleString('fr-FR') + « F » du web.
String _fcfa(num? v) {
  if (v == null) return '— F';
  final String raw = v.round().toString();
  final StringBuffer out = StringBuffer();
  for (int i = 0; i < raw.length; i++) {
    out.write(raw[i]);
    final int remaining = raw.length - i - 1;
    if (remaining > 0 && remaining % 3 == 0) out.write(' ');
  }
  return '${out} F';
}

// ═══════════════════════════════════════════════════════════════════════════
// 1. MENUS — CRUD complet (Planifier / Modifier / Supprimer), vue Liste /
//    Calendrier, BENIN_DISHES — miroir CanteenMenus.tsx
// ═══════════════════════════════════════════════════════════════════════════

class CanteenMenusTab extends ConsumerStatefulWidget {
  const CanteenMenusTab({super.key, required this.repo, required this.yearId});
  final CanteenRepository repo;
  final String yearId;

  @override
  ConsumerState<CanteenMenusTab> createState() => _CanteenMenusTabState();
}

class _CanteenMenusTabState extends ConsumerState<CanteenMenusTab> {
  List<CanteenMenu> _menus = <CanteenMenu>[];
  bool _loading = true;
  bool _calendarView = false; // bascule « Vue Liste » / « Calendrier »
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final List<CanteenMenu> list = await widget.repo.menus(widget.yearId);
    if (!mounted) return;
    setState(() {
      _menus = list;
      _loading = false;
    });
  }

  Future<void> _planMenu({CanteenMenu? existing}) async {
    await showCanteenMenuSheet(context, widget.repo, widget.yearId,
        existing: existing, onSaved: () => _load(silent: true));
  }

  @override
  Widget build(BuildContext context) {
    final List<CanteenMenu> visible = _search.isEmpty
        ? _menus
        : _menus
            .where((CanteenMenu m) =>
                (m.main ?? '').toLowerCase().contains(_search.toLowerCase()) ||
                (m.date ?? '').contains(_search))
            .toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        // ── Barre d'outils (bascule + Planifier + Download décoratif web) ──
        Row(
          children: <Widget>[
            Expanded(
              child: _ViewToggle(
                left: 'Vue Liste',
                right: 'Calendrier',
                isLeft: !_calendarView,
                onChanged: (bool left) => setState(() => _calendarView = !left),
              ),
            ),
            OutlinedButton.icon(
              onPressed: () => _planMenu(),
              icon: const Icon(Icons.add, size: 15),
              label: const Text('Planifier', style: TextStyle(fontSize: 12)),
            ),
            // ⚠️ Parité : l'icône Download web est décorative (sans handler).
            IconButton(
              tooltip: 'Télécharger (décoratif — aucun export web)',
              onPressed: () {},
              icon: const Icon(Icons.download_outlined, size: 20,
                  color: HelmPalette.graphite500),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          onChanged: (String v) => setState(() => _search = v),
          decoration: const InputDecoration(
            hintText: 'Rechercher un plat, une date...',
            prefixIcon: Icon(Icons.search, size: 18),
            isDense: true,
            border: OutlineInputBorder(),
            contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          ),
        ),
        const SizedBox(height: 10),
        Text('Affichage de ${visible.length} menu(s)',
            style: const TextStyle(fontSize: 11,
                color: HelmPalette.graphite500)),
        const SizedBox(height: 8),
        if (_loading)
          for (int i = 0; i < 4; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: ShimmerBox(width: double.infinity, height: 64, radius: 12),
            )
        else if (_calendarView)
          _CalendarPlaceholder(
              menus: visible, onActivate: () => _planMenu())
        else if (visible.isEmpty)
          const CanteenEmptyState(
              message: 'Aucun menu. Planifiez votre premier menu avec « Planifier ».')
        else
          ...visible.map((CanteenMenu m) => _MenuRow(
                menu: m,
                onEdit: () => _planMenu(existing: m),
                onDelete: () async {
                  final bool? ok = await showDialog<bool>(
                    context: context,
                    builder: (BuildContext c) => AlertDialog(
                      title: const Text('Supprimer le menu'),
                      content: const Text(
                          'Voulez-vous vraiment supprimer ce menu ? '
                          'Cette action est irréversible.'),
                      actions: <Widget>[
                        TextButton(
                            onPressed: () => Navigator.pop(c, false),
                            child: const Text('Annuler')),
                        TextButton(
                            onPressed: () => Navigator.pop(c, true),
                            child: const Text('Supprimer',
                                style: TextStyle(color: HelmPalette.crimson600))),
                      ],
                    ),
                  );
                  if (ok == true) {
                    await widget.repo.deleteMenu(m.id);
                    if (context.mounted) {
                      canteenToast(context, 'Menu supprimé');
                    }
                    _load(silent: true);
                  }
                },
              )),
      ],
    );
  }
}

/// Bascule « Vue Liste » / « Calendrier » (miroir du toggle web).
class _ViewToggle extends StatelessWidget {
  final String left;
  final String right;
  final bool isLeft;
  final ValueChanged<bool> onChanged;
  const _ViewToggle({
    required this.left,
    required this.right,
    required this.isLeft,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 34,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: HelmPalette.mist,
        borderRadius: BorderRadius.circular(17),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: GestureDetector(
              onTap: () => onChanged(true),
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: isLeft ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(left,
                    style: TextStyle(fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: isLeft
                            ? HelmPalette.graphite900
                            : HelmPalette.graphite500)),
              ),
            ),
          ),
          Expanded(
            child: GestureDetector(
              onTap: () => onChanged(false),
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: !isLeft ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(right,
                    style: TextStyle(fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: !isLeft
                            ? HelmPalette.graphite900
                            : HelmPalette.graphite500)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Rangée de menu — colonnes web : Date & Période | Menu Principal | Statut.
class _MenuRow extends StatelessWidget {
  final CanteenMenu menu;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  const _MenuRow({required this.menu, required this.onEdit, required this.onDelete});

  Color get _statusColor {
    switch (menu.statusLabel) {
      case 'Publié':
        return const Color(0xFF059669);
      case 'Modifié':
        return const Color(0xFFD97706);
      default:
        return HelmPalette.graphite500;
    }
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
          // Date & Période
          Container(
            width: 52,
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(
              color: HelmPalette.navySite.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              children: <Widget>[
                Text(_dateFr(menu.date).split(' ').first,
                    style: const TextStyle(fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navySite)),
                Text(menu.periodLabel,
                    style: const TextStyle(fontSize: 8.5,
                        color: HelmPalette.graphite500)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          // Menu Principal + Niveau + Coût
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(menu.main ?? menu.side ?? '—',
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: HelmPalette.graphite900)),
                const SizedBox(height: 2),
                Text(
                  '${menu.periodLabel}'
                  '${menu.price != null ? ' · ${_fcfa(menu.price)}' : ''}',
                  style: const TextStyle(fontSize: 11,
                      color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          // Statut
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: _statusColor.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(menu.statusLabel,
                style: TextStyle(fontSize: 10,
                    fontWeight: FontWeight.w700, color: _statusColor)),
          ),
          // Actions (Modifier / Supprimer — parité web)
          IconButton(
            tooltip: 'Modifier le menu',
            icon: const Icon(Icons.edit_outlined, size: 16,
                color: HelmPalette.navySite),
            onPressed: onEdit,
          ),
          IconButton(
            tooltip: 'Supprimer',
            icon: const Icon(Icons.delete_outline, size: 16,
                color: HelmPalette.crimson500),
            onPressed: onDelete,
          ),
        ],
      ),
    );
  }
}

/// Vue Calendrier — miroir du placeholder web (« Vue Calendrier Interactive »
/// + « Activer la vue » qui ouvre la modale de création).
class _CalendarPlaceholder extends StatelessWidget {
  final List<CanteenMenu> menus;
  final VoidCallback onActivate;
  const _CalendarPlaceholder({required this.menus, required this.onActivate});

  @override
  Widget build(BuildContext context) {
    // Le web affiche un placeholder + bouton « Activer la vue ».
    // Parité : placeholder + répartition des menus par jour du mois si présents.
    final DateTime now = DateTime.now();
    final int daysInMonth = DateTime(now.year, now.month + 1, 0).day;
    final Map<int, List<CanteenMenu>> byDay = <int, List<CanteenMenu>>{};
    for (final CanteenMenu m in menus) {
      final DateTime? d = DateTime.tryParse(m.date ?? '');
      if (d != null && d.year == now.year && d.month == now.month) {
        byDay.putIfAbsent(d.day, () => <CanteenMenu>[]).add(m);
      }
    }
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
          const Text('Vue Calendrier Interactive',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('${now.month}/${now.year} — ${menus.length} menu(s) planifié(s)',
              style: const TextStyle(fontSize: 11,
                  color: HelmPalette.graphite500)),
          const SizedBox(height: 10),
          GridView.count(
            crossAxisCount: 7,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            childAspectRatio: 1,
            mainAxisSpacing: 4,
            crossAxisSpacing: 4,
            children: List<Widget>.generate(daysInMonth, (int i) {
              final int day = i + 1;
              final bool hasMenu = byDay.containsKey(day);
              return Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: hasMenu
                      ? HelmPalette.navySite.withValues(alpha: 0.12)
                      : HelmPalette.mist,
                  borderRadius: BorderRadius.circular(6),
                  border: day == now.day
                      ? Border.all(color: HelmPalette.navySite, width: 1.4)
                      : null,
                ),
                child: Text('$day',
                    style: TextStyle(fontSize: 10,
                        fontWeight: hasMenu ? FontWeight.w800 : FontWeight.w500,
                        color: hasMenu
                            ? HelmPalette.navySite
                            : HelmPalette.graphite500)),
              );
            }),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: onActivate,
              icon: const Icon(Icons.add, size: 15),
              label: const Text('Activer la vue', style: TextStyle(fontSize: 12)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Modale « Planifier un menu » / « Modifier le menu » — mêmes champs que le
/// web : Date, Type de repas (Déjeuner/Petit Déjeuner/Goûter — Dîner supprimé),
/// Plat principal (BENIN_DISHES + « Autre (saisir manuellement)… »).
Future<void> showCanteenMenuSheet(
    BuildContext context, CanteenRepository repo, String yearId,
    {CanteenMenu? existing, required VoidCallback onSaved}) async {
  final TextEditingController custom = TextEditingController();
  final TextEditingController dateCtrl = TextEditingController(
      text: existing?.date ?? _todayIso());
  String mealType = existing?.period ?? 'DEJEUNER';
  String dish = existing?.main ?? kBeninDishes['DEJEUNER']!.first;
  String status = existing?.status ?? 'PUBLISHED';
  const Map<String, String> statuses = <String, String>{
    'PUBLISHED': 'Publié',
    'DRAFT': 'Brouillon',
    'MODIFIED': 'Modifié',
  };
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
              Text(existing == null ? 'Planifier un menu' : 'Modifier le menu',
                  style: const TextStyle(fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.graphite900)),
              const SizedBox(height: 12),
              // Date
              TextField(
                controller: dateCtrl,
                readOnly: true,
                decoration: const InputDecoration(
                    labelText: 'Date',
                    border: OutlineInputBorder(), isDense: true,
                    suffixIcon: Icon(Icons.calendar_today, size: 18)),
                onTap: () async {
                  final DateTime? d = await showDatePicker(
                      context: bctx2,
                      initialDate: DateTime.tryParse(dateCtrl.text) ?? DateTime.now(),
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100));
                  if (d != null) {
                    setS(() => dateCtrl.text =
                        '${d.year}-${d.month.toString().padLeft(2, '0')}-'
                        '${d.day.toString().padLeft(2, '0')}');
                  }
                },
              ),
              const SizedBox(height: 10),
              // Type de repas
              const Text('Type de repas',
                  style: TextStyle(fontSize: 12.5,
                      fontWeight: FontWeight.w700)),
              Wrap(spacing: 6, runSpacing: 6, children: <Widget>[
                for (final MapEntry<String, String> t in const <String, String>{
                  'DEJEUNER': 'Déjeuner',
                  'PETIT_DEJEUNER': 'Petit Déjeuner',
                  'GOUTER': 'Goûter',
                }.entries)
                  ChoiceChip(
                    label: Text(t.value, style: const TextStyle(fontSize: 12)),
                    selected: mealType == t.key,
                    onSelected: (bool v) => setS(() {
                      mealType = t.key;
                      dish = kBeninDishes[t.key]!.first;
                    }),
                  ),
              ]),
              const SizedBox(height: 10),
              // Plat principal (BENIN_DISHES + Autre)
              DropdownButtonFormField<String>(
                initialValue: dish,
                decoration: const InputDecoration(
                    labelText: 'Plat principal',
                    border: OutlineInputBorder(), isDense: true),
                items: <DropdownMenuItem<String>>[
                  ...(kBeninDishes[mealType] ?? kBeninDishes['DEJEUNER']!)
                      .map((String d) => DropdownMenuItem<String>(
                          value: d, child: Text(d, style: const TextStyle(fontSize: 12.5)))),
                  const DropdownMenuItem<String>(
                      value: 'custom',
                      child: Text('Autre (saisir manuellement)…',
                          style: TextStyle(fontSize: 12.5))),
                ],
                onChanged: (String? v) {
                  if (v != null) setS(() => dish = v);
                },
              ),
              if (dish == 'custom') ...<Widget>[
                const SizedBox(height: 8),
                TextField(
                  controller: custom,
                  decoration: const InputDecoration(
                      labelText: 'Plat personnalisé',
                      border: OutlineInputBorder(), isDense: true),
                ),
              ],
              const SizedBox(height: 10),
              // Statut
              DropdownButtonFormField<String>(
                initialValue: status,
                decoration: const InputDecoration(
                    labelText: 'Statut',
                    border: OutlineInputBorder(), isDense: true),
                items: statuses.entries
                    .map((MapEntry<String, String> e) => DropdownMenuItem<String>(
                        value: e.key,
                        child: Text(e.value, style: const TextStyle(fontSize: 12.5))))
                    .toList(),
                onChanged: (String? v) {
                  if (v != null) setS(() => status = v);
                },
              ),
              const SizedBox(height: 14),
              GradientButton(
                label: existing == null ? 'Planifier' : 'Mettre à jour',
                onPressed: () async {
                  final String finalDish = dish == 'custom'
                      ? (custom.text.trim().isNotEmpty
                          ? custom.text.trim()
                          : 'Plat personnalisé')
                      : dish;
                  final Map<String, dynamic> body = <String, dynamic>{
                    'menuDate': dateCtrl.text,
                    'date': dateCtrl.text,
                    'period': mealType,
                    'mealType': mealType,
                    'mainPlate': finalDish,
                    'main': finalDish,
                    'status': status,
                  };
                  if (existing == null) {
                    await repo.createMenu(yearId, body);
                    if (bctx2.mounted) Navigator.pop(bctx2);
                    if (context.mounted) canteenToast(context, 'Menu planifié');
                  } else {
                    await repo.updateMenu(existing.id, body);
                    if (bctx2.mounted) Navigator.pop(bctx2);
                    if (context.mounted) canteenToast(context, 'Menu mis à jour');
                  }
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

// ═══════════════════════════════════════════════════════════════════════════
// 2. INSCRIPTIONS — 3 cartes résumé, wizard 3 étapes (Classe → Élève →
//    Régime), Valider / Rejeter — miroir CanteenEnrollments.tsx
// ═══════════════════════════════════════════════════════════════════════════

class CanteenEnrollmentsTab extends ConsumerStatefulWidget {
  const CanteenEnrollmentsTab({super.key, required this.repo, required this.yearId});
  final CanteenRepository repo;
  final String yearId;

  @override
  ConsumerState<CanteenEnrollmentsTab> createState() =>
      _CanteenEnrollmentsTabState();
}

class _CanteenEnrollmentsTabState extends ConsumerState<CanteenEnrollmentsTab> {
  List<CanteenEnrollment> _items = <CanteenEnrollment>[];
  bool _loading = true;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final List<CanteenEnrollment> list =
        await widget.repo.enrollments(widget.yearId, search: _search);
    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  int get _pending => _items
      .where((CanteenEnrollment e) => e.isPending)
      .length;
  double get _acceptRate => _items.isEmpty
      ? 0
      : _items.where((CanteenEnrollment e) => e.status == 'VALIDATED').length /
          _items.length *
          100;

  Future<void> _wizard() async {
    // ① Classe → ② Élève → ③ Régime — mêmes étapes que la modale web.
    final bool enrolled = await showCanteenEnrollWizard(
        context, widget.repo, widget.yearId);
    if (enrolled && mounted) {
      canteenToast(context, 'Inscription enregistrée');
      _load(silent: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        // 3 cartes résumé (web : Demandes en attente / Inscriptions (Total) /
        // Taux d'Acceptation)
        Row(
          children: <Widget>[
            Expanded(
              child: _SummaryCard('Demandes en attente', '$_pending',
                  const Color(0xFFD97706)),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _SummaryCard('Inscriptions (Total)', '${_items.length}',
                  HelmPalette.navySite),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _SummaryCard("Taux d'Acceptation",
                  '${_acceptRate.toStringAsFixed(0)}%',
                  const Color(0xFF059669)),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                onChanged: (String v) {
                  setState(() => _search = v);
                  _load(silent: true);
                },
                decoration: const InputDecoration(
                  hintText: 'Élève, parent, classe...',
                  prefixIcon: Icon(Icons.search, size: 18),
                  isDense: true,
                  border: OutlineInputBorder(),
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                ),
              ),
            ),
            const SizedBox(width: 8),
            // ⚠️ Parité : bouton « Filtres » décoratif côté web.
            IconButton(
              tooltip: 'Filtres (décoratif — aucun filtre web)',
              onPressed: () {},
              icon: const Icon(Icons.filter_list, size: 20,
                  color: HelmPalette.graphite500),
            ),
          ],
        ),
        const SizedBox(height: 10),
        GradientButton(
          label: 'Inscrire un élève',
          icon: Icons.person_add_alt_1,
          onPressed: _wizard,
        ),
        const SizedBox(height: 12),
        if (_loading)
          for (int i = 0; i < 4; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: ShimmerBox(width: double.infinity, height: 64, radius: 12),
            )
        else if (_items.isEmpty)
          const CanteenEmptyState(
              message: 'Aucune inscription. Inscrivez le premier élève.')
        else
          ..._items.map((CanteenEnrollment e) => _EnrollmentRow(
                enrollment: e,
                onValidate: () async {
                  await widget.repo.validateEnrollment(e.id, true);
                  if (context.mounted) canteenToast(context, 'Inscription validée');
                  _load(silent: true);
                },
                onReject: () async {
                  await widget.repo.validateEnrollment(e.id, false);
                  if (context.mounted) canteenToast(context, 'Inscription rejetée');
                  _load(silent: true);
                },
              )),
      ],
    );
  }
}

class _SummaryCard extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  const _SummaryCard(this.label, this.value, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        children: <Widget>[
          Text(value,
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800,
                  color: color)),
          const SizedBox(height: 2),
          Text(label,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 9.5,
                  color: HelmPalette.graphite500),
              maxLines: 2, overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }
}

/// Rangée inscription — colonnes web : Date Demande | Élève & Parent |
/// Abonnement | Régime | Statut | Actions (Valider/Rejeter si En attente).
class _EnrollmentRow extends StatelessWidget {
  final CanteenEnrollment enrollment;
  final VoidCallback onValidate;
  final VoidCallback onReject;
  const _EnrollmentRow({
    required this.enrollment,
    required this.onValidate,
    required this.onReject,
  });

  Color get _statusColor {
    switch (enrollment.statusLabel) {
      case 'Validé':
        return const Color(0xFF059669);
      case 'Rejeté':
        return HelmPalette.crimson500;
      default:
        return const Color(0xFFD97706);
    }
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
          CircleAvatar(
            radius: 18,
            backgroundColor: HelmPalette.navySite,
            child: Text(enrollment.studentName.isNotEmpty
                ? enrollment.studentName[0].toUpperCase() : '·',
                style: const TextStyle(fontSize: 13, color: Colors.white)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(enrollment.studentName,
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13,
                        fontWeight: FontWeight.w700)),
                Text(
                  '${enrollment.className ?? '—'}'
                  '${enrollment.parentName != null ? ' · Parent : ${enrollment.parentName}' : ''}',
                  style: const TextStyle(fontSize: 11,
                      color: HelmPalette.graphite500),
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                ),
                Text(
                  '${enrollment.plan ?? 'Abonnement standard'}'
                  '${enrollment.regime != null ? ' · ${enrollment.regime}' : ''}',
                  style: const TextStyle(fontSize: 10.5,
                      color: HelmPalette.graphite700),
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                ),
                Text(_dateFr(enrollment.requestedAt),
                    style: const TextStyle(fontSize: 10,
                        color: HelmPalette.graphite500)),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: _statusColor.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(enrollment.statusLabel,
                style: TextStyle(fontSize: 10,
                    fontWeight: FontWeight.w700, color: _statusColor)),
          ),
          if (enrollment.isPending) ...<Widget>[
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Valider',
              icon: const Icon(Icons.check_circle, size: 20,
                  color: Color(0xFF059669)),
              onPressed: onValidate,
            ),
            IconButton(
              tooltip: 'Rejeter',
              icon: const Icon(Icons.cancel, size: 20,
                  color: HelmPalette.crimson500),
              onPressed: onReject,
            ),
          ],
        ],
      ),
    );
  }
}

/// Wizard « Inscrire un élève » — 3 étapes identiques au web :
/// ① Classe (GET /classes) → ② Élève (GET /students?classId=) →
/// ③ Régime (Standard/Végétarien/Sans porc/Sans gluten) → « Inscrire ».
Future<bool> showCanteenEnrollWizard(
    BuildContext context, CanteenRepository repo, String yearId) async {
  List<CanteenClassRef> classes = <CanteenClassRef>[];
  List<CanteenStudentRef> students = <CanteenStudentRef>[];
  int step = 0;
  CanteenClassRef? cls;
  CanteenStudentRef? student;
  String regime = 'Standard';
  final TextEditingController q = TextEditingController();
  bool loadedClasses = false;

  final bool? ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (BuildContext bctx) => StatefulBuilder(
      builder: (BuildContext bctx2, void Function(void Function()) setS) {
        if (!loadedClasses) {
          loadedClasses = true;
          repo.classes().then((List<CanteenClassRef> l) {
            classes = l;
            setS(() {});
          });
        }
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(bctx2).viewInsets.bottom),
          child: SizedBox(
            // ⭐ P2 — hauteur réduite du viewInsets pour éviter l'overflow
            //    quand le clavier virtuel s'ouvre (les champs restent accessibles).
            height: MediaQuery.of(bctx2).size.height * 0.78 -
                MediaQuery.of(bctx2).viewInsets.bottom,
            child: Column(
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: <Widget>[
                      const Text("Inscrire un élève",
                          style: TextStyle(fontSize: 16,
                              fontWeight: FontWeight.w800)),
                      const Spacer(),
                      Text('Étape ${step + 1}/3',
                          style: const TextStyle(fontSize: 11.5,
                              color: HelmPalette.graphite500)),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: step == 0
                      ? ListView(
                          children: <Widget>[
                            if (classes.isEmpty)
                              const Padding(
                                padding: EdgeInsets.all(20),
                                child: Center(
                                    child: Text('Chargement des classes…',
                                        style: TextStyle(fontSize: 12.5))),
                              )
                            else
                              ...classes.map((CanteenClassRef c) => ListTile(
                                    dense: true,
                                    leading: const Icon(Icons.class_outlined,
                                        size: 18, color: HelmPalette.navySite),
                                    title: Text(c.name,
                                        style: const TextStyle(fontSize: 13.5)),
                                    onTap: () {
                                      cls = c;
                                      step = 1;
                                      repo.studentsByClass(c.id).then(
                                          (List<CanteenStudentRef> l) {
                                        students = l;
                                        setS(() {});
                                      });
                                      setS(() {});
                                    },
                                  )),
                          ],
                        )
                      : step == 1
                          ? Column(
                              children: <Widget>[
                                Padding(
                                  padding: const EdgeInsets.all(10),
                                  child: TextField(
                                    controller: q,
                                    decoration: InputDecoration(
                                      hintText: 'Rechercher dans ${cls!.name}…',
                                      prefixIcon: const Icon(Icons.search,
                                          size: 18),
                                      isDense: true,
                                      border: const OutlineInputBorder(),
                                    ),
                                    onChanged: (String v) => setS(() {}),
                                  ),
                                ),
                                Expanded(
                                  child: students.isEmpty
                                      ? const Center(
                                          child: Text('Aucun élève dans cette classe.',
                                              style: TextStyle(fontSize: 12.5)))
                                      : ListView(
                                          children: students
                                              .where((CanteenStudentRef s) =>
                                                  q.text.isEmpty ||
                                                  s.name.toLowerCase().contains(
                                                      q.text.toLowerCase()) ||
                                                  (s.matricule ?? '')
                                                      .toLowerCase()
                                                      .contains(
                                                          q.text.toLowerCase()))
                                              .map((CanteenStudentRef s) =>
                                                  ListTile(
                                                    dense: true,
                                                    leading: CircleAvatar(
                                                      radius: 14,
                                                      backgroundColor:
                                                          HelmPalette.navySite,
                                                      child: Text(
                                                          s.name.isNotEmpty
                                                              ? s.name[0]
                                                                  .toUpperCase()
                                                              : '·',
                                                          style: const TextStyle(
                                                              fontSize: 11,
                                                              color:
                                                                  Colors.white)),
                                                    ),
                                                    title: Text(s.name,
                                                        style: const TextStyle(
                                                            fontSize: 13)),
                                                    subtitle: s.matricule != null
                                                        ? Text(s.matricule!,
                                                            style: const TextStyle(
                                                                fontSize: 11))
                                                        : null,
                                                    onTap: () {
                                                      student = s;
                                                      step = 2;
                                                      setS(() {});
                                                    },
                                                  ))
                                              .toList(),
                                        ),
                                ),
                              ],
                            )
                          : Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: <Widget>[
                                  Text('Élève : ${student!.name}',
                                      style: const TextStyle(fontSize: 14,
                                          fontWeight: FontWeight.w700)),
                                  Text('Classe : ${cls!.name}',
                                      style: const TextStyle(fontSize: 12.5,
                                          color: HelmPalette.graphite500)),
                                  const SizedBox(height: 14),
                                  const Text('Régime alimentaire',
                                      style: TextStyle(fontSize: 12.5,
                                          fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 6),
                                  ...<String>[
                                    'Standard', 'Végétarien', 'Sans porc', 'Sans gluten',
                                  ].map((String r) => RadioListTile<String>(
                                        dense: true,
                                        contentPadding: EdgeInsets.zero,
                                        value: r,
                                        groupValue: regime,
                                        title: Text(r,
                                            style: const TextStyle(fontSize: 13.5)),
                                        activeColor: HelmPalette.navySite,
                                        onChanged: (String? v) =>
                                            setS(() => regime = v ?? 'Standard'),
                                      )),
                                  const Spacer(),
                                  GradientButton(
                                    label: 'Inscrire',
                                    onPressed: () =>
                                        Navigator.pop(bctx2, true),
                                  ),
                                ],
                              ),
                            ),
                ),
                SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: <Widget>[
                        if (step > 0)
                          TextButton(
                            onPressed: () => setS(() => step = step - 1),
                            child: const Text('Retour'),
                          ),
                        const Spacer(),
                        TextButton(
                          onPressed: () => Navigator.pop(bctx2, false),
                          child: const Text('Annuler'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
  if (ok == true && student != null) {
    await repo.enrollStudent(yearId, student!.id, regime);
    return true;
  }
  return false;
}

// ═══════════════════════════════════════════════════════════════════════════
// 3. ÉLÈVES INSCRITS — « Effectif Cantine », présence mensuelle avec barre,
//    contact — miroir CanteenStudents.tsx (lecture seule)
// ═══════════════════════════════════════════════════════════════════════════

class CanteenStudentsTab extends ConsumerStatefulWidget {
  const CanteenStudentsTab({super.key, required this.repo, required this.yearId});
  final CanteenRepository repo;
  final String yearId;

  @override
  ConsumerState<CanteenStudentsTab> createState() => _CanteenStudentsTabState();
}

class _CanteenStudentsTabState extends ConsumerState<CanteenStudentsTab> {
  List<CanteenEnrollment> _items = <CanteenEnrollment>[];
  bool _loading = true;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final List<CanteenEnrollment> list = await widget.repo.enrollments(widget.yearId);
    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final List<CanteenEnrollment> visible = _search.isEmpty
        ? _items
        : _items
            .where((CanteenEnrollment e) => e.studentName
                .toLowerCase()
                .contains(_search.toLowerCase()))
            .toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        const CanteenSectionHeader(title: 'Effectif Cantine'),
        Text(
            '${visible.length} élève(s) bénéficiaire(s) du service',
            style: const TextStyle(fontSize: 11.5, color: HelmPalette.graphite500)),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                onChanged: (String v) => setState(() => _search = v),
                decoration: const InputDecoration(
                  hintText: 'Rechercher un élève...',
                  prefixIcon: Icon(Icons.search, size: 18),
                  isDense: true,
                  border: OutlineInputBorder(),
                  contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                ),
              ),
            ),
            // ⚠️ Parité : bouton « Exporter » décoratif côté web (sans handler).
            OutlinedButton.icon(
              onPressed: () {},
              icon: const Icon(Icons.download_outlined, size: 15),
              label: const Text('Exporter', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_loading)
          for (int i = 0; i < 5; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: ShimmerBox(width: double.infinity, height: 60, radius: 12),
            )
        else if (visible.isEmpty)
          const CanteenEmptyState(message: 'Aucun élève inscrit à la cantine.')
        else
          ...visible.map((CanteenEnrollment e) => Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: HelmPalette.borderLight),
                ),
                child: Row(
                  children: <Widget>[
                    CircleAvatar(
                      radius: 18,
                      backgroundColor: HelmPalette.navySite,
                      child: Text(e.studentName.isNotEmpty
                          ? e.studentName[0].toUpperCase() : '·',
                          style: const TextStyle(fontSize: 13, color: Colors.white)),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(e.studentName,
                              style: const TextStyle(fontSize: 13,
                                  fontWeight: FontWeight.w700)),
                          Text(
                              '${e.className ?? '—'}'
                              '${e.matricule != null ? ' · ${e.matricule}' : ''}'
                              '${e.plan != null ? ' · ${e.plan}' : ''}',
                              style: const TextStyle(fontSize: 11,
                                  color: HelmPalette.graphite500),
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                        ],
                      ),
                    ),
                    // Présence (Mois) — mini barre de progression (parité web).
                    SizedBox(
                      width: 52,
                      child: Column(
                        children: <Widget>[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: e.status == 'VALIDATED' ? 0.8 : 0.4,
                              minHeight: 5,
                              backgroundColor: HelmPalette.mist,
                              valueColor: const AlwaysStoppedAnimation<Color>(
                                  Color(0xFF059669)),
                            ),
                          ),
                          const SizedBox(height: 3),
                          const Text('Mois',
                              style: TextStyle(fontSize: 8.5,
                                  color: HelmPalette.graphite500)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: (e.status == 'REJECTED'
                                ? HelmPalette.crimson500
                                : const Color(0xFF059669))
                            .withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                          e.status == 'REJECTED' ? 'Rejeté' : 'Actif',
                          style: TextStyle(fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: e.status == 'REJECTED'
                                  ? HelmPalette.crimson500
                                  : const Color(0xFF059669))),
                    ),
                    // Actions Contact : Mail / Phone — décoratifs côté web.
                    const Icon(Icons.phone_outlined, size: 16,
                        color: HelmPalette.graphite500),
                  ],
                ),
              )),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 4. PRÉSENCES — « Pointage en Direct », toggle Présent/Absent (POST
//    meal-services), Synthèse Direct (Prévus/Servis/En Attente/Taux)
//    — miroir CanteenAttendance.tsx
// ═══════════════════════════════════════════════════════════════════════════

class CanteenAttendanceTab extends ConsumerStatefulWidget {
  const CanteenAttendanceTab({super.key, required this.repo, required this.yearId});
  final CanteenRepository repo;
  final String yearId;

  @override
  ConsumerState<CanteenAttendanceTab> createState() =>
      _CanteenAttendanceTabState();
}

class _CanteenAttendanceTabState extends ConsumerState<CanteenAttendanceTab> {
  List<CanteenAttendance> _items = <CanteenAttendance>[];
  List<CanteenEnrollment> _enrolled = <CanteenEnrollment>[];
  bool _loading = true;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    // ⭐ FIX : GET /canteen/attendance exige `date` (ISO) — l'ancien mobile
    //    l'omettait → `new Date(undefined)` côté API → liste vide.
    final List<CanteenAttendance> list =
        await widget.repo.attendance(widget.yearId, _todayIso());
    final List<CanteenEnrollment> enrolled =
        await widget.repo.enrollments(widget.yearId);
    if (!mounted) return;
    setState(() {
      _items = list;
      _enrolled = enrolled;
      _loading = false;
    });
  }

  Future<void> _toggle(CanteenAttendance a, bool served) async {
    await widget.repo.recordMealService(a.id, served, mealType: 'DEJEUNER');
    if (mounted) {
      canteenToast(context, served ? 'Présence enregistrée' : 'Élève marqué absent');
    }
    _load(silent: true);
  }

  int get _prevus => _enrolled.length;
  int get _servis => _items.where((CanteenAttendance a) => a.status == 'SERVI').length;
  int get _enAttente => (_prevus - _servis).clamp(0, _prevus);
  double get _taux => _prevus == 0 ? 0 : _servis / _prevus * 100;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: const Text('Pointage en Direct',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: HelmPalette.crimson500.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Container(
                    width: 6, height: 6,
                    decoration: const BoxDecoration(
                        color: HelmPalette.crimson500, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 5),
                  const Text('Service en cours',
                      style: TextStyle(fontSize: 10,
                          color: HelmPalette.crimson500,
                          fontWeight: FontWeight.w700)),
                ],
              ),
            ),
            // ⚠️ Parité : bouton « Mode Tablette » décoratif côté web.
            IconButton(
              tooltip: 'Mode Tablette (décoratif)',
              onPressed: () {},
              icon: const Icon(Icons.tablet_outlined, size: 20,
                  color: HelmPalette.graphite500),
            ),
          ],
        ),
        const SizedBox(height: 8),
        // Recherche badge/QR/nom — le web ne la branche pas ; mobile : filtre
        // local sur le nom (même donnée).
        TextField(
          onChanged: (String v) => setState(() => _search = v),
          decoration: const InputDecoration(
            hintText: 'Numéro de badge, QR, Nom...',
            prefixIcon: Icon(Icons.search, size: 18),
            isDense: true,
            border: OutlineInputBorder(),
            contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          ),
        ),
        const SizedBox(height: 10),
        // ── Synthèse Direct (Prévus / Servis / En Attente + Taux) ──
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
              const Text('Synthèse Direct',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              _SynthBar('Prévus', _prevus, HelmPalette.navySite, _prevus),
              _SynthBar('Servis', _servis, const Color(0xFF059669), _prevus),
              _SynthBar('En Attente', _enAttente, const Color(0xFFD97706), _prevus),
              const SizedBox(height: 6),
              Text('Taux de Service : ${_taux.toStringAsFixed(0)}%',
                  style: const TextStyle(fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.graphite900)),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (_loading)
          for (int i = 0; i < 5; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: ShimmerBox(width: double.infinity, height: 56, radius: 12),
            )
        else if (_enrolled.isEmpty)
          const CanteenEmptyState(
              message: 'Aucun élève inscrit — le pointage nécessite des '
                  'inscriptions validées.')
        else
          ..._enrolled.map((CanteenEnrollment e) {
            final CanteenAttendance? a = _items
                .where((CanteenAttendance x) =>
                    x.studentName.toLowerCase() ==
                    e.studentName.toLowerCase())
                .firstOrNull;
            final bool served = a?.status == 'SERVI';
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Row(
                children: <Widget>[
                  CircleAvatar(
                    radius: 15,
                    backgroundColor: HelmPalette.navySite,
                    child: Text(e.studentName.isNotEmpty
                        ? e.studentName[0].toUpperCase() : '·',
                        style: const TextStyle(fontSize: 11, color: Colors.white)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(e.studentName,
                            style: const TextStyle(fontSize: 12.5,
                                fontWeight: FontWeight.w700)),
                        Text(a?.time != null ? a!.time! : '—',
                            style: const TextStyle(fontSize: 10,
                                color: HelmPalette.graphite500)),
                        if (a?.note != null)
                          Text(a!.note!,
                              style: const TextStyle(fontSize: 10,
                                  color: HelmPalette.crimson500)),
                      ],
                    ),
                  ),
                  Text(a?.statusLabel ?? 'Non Servi',
                      style: TextStyle(fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: served
                              ? const Color(0xFF059669)
                              : HelmPalette.graphite500)),
                  Switch(
                    value: served,
                    activeColor: const Color(0xFF059669),
                    onChanged: (bool v) => _toggle(
                        a ??
                            CanteenAttendance(
                                // POST meal-services attend studentId — pas
                                // l'id d'inscription.
                                id: e.studentId ?? e.id,
                                studentName: e.studentName,
                                status: 'NON_SERVI'),
                        v),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }
}

class _SynthBar extends StatelessWidget {
  final String label;
  final int value;
  final Color color;
  final int max;
  const _SynthBar(this.label, this.value, this.color, this.max);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 72,
            child: Text(label,
                style: const TextStyle(fontSize: 11,
                    color: HelmPalette.graphite500)),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: max == 0 ? 0 : (value / max).clamp(0.0, 1.0),
                minHeight: 6,
                backgroundColor: HelmPalette.mist,
                valueColor: AlwaysStoppedAnimation<Color>(color),
              ),
            ),
          ),
          SizedBox(
            width: 30,
            child: Text('$value',
                textAlign: TextAlign.right,
                style: TextStyle(fontSize: 11,
                    fontWeight: FontWeight.w700, color: color)),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 5. RÉGIMES & ALLERGIES — 4 cartes risque + Profils Alimentaires (badges
//    sévérité, Aliments Interdits) — miroir CanteenDiets.tsx (lecture seule)
// ═══════════════════════════════════════════════════════════════════════════

class CanteenDietsTab extends ConsumerStatefulWidget {
  const CanteenDietsTab({super.key, required this.repo});
  final CanteenRepository repo;

  @override
  ConsumerState<CanteenDietsTab> createState() => _CanteenDietsTabState();
}

class _CanteenDietsTabState extends ConsumerState<CanteenDietsTab> {
  List<CanteenDiet> _items = <CanteenDiet>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final List<CanteenDiet> list = await widget.repo.diets();
    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  Color _severityColor(String? s) {
    switch ((s ?? '').toUpperCase()) {
      case 'CRITICAL':
      case 'CRITIQUE':
        return HelmPalette.crimson500;
      case 'HIGH':
        return const Color(0xFFD97706);
      case 'MEDIUM':
        return const Color(0xFF059669);
      default:
        return HelmPalette.graphite500;
    }
  }

  @override
  Widget build(BuildContext context) {
    final int critical = _items
        .where((CanteenDiet d) =>
            (d.severity ?? '').toUpperCase() == 'CRITICAL' ||
            (d.severity ?? '').toUpperCase() == 'CRITIQUE')
        .length;
    final int special = _items
        .where((CanteenDiet d) =>
            d.regime.toLowerCase() != 'standard')
        .length;
    final int pai = _items.where((CanteenDiet d) => d.medical).length;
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
            CanteenStatCard(
                title: 'Allergies Critiques',
                value: '$critical',
                icon: Icons.warning_amber_outlined,
                color: HelmPalette.crimson500),
            CanteenStatCard(
                title: 'Régimes Spéciaux',
                value: '$special',
                icon: Icons.restaurant_menu_outlined,
                color: HelmPalette.navySite),
            CanteenStatCard(
                title: 'Médicalisés (PAI)',
                value: '$pai',
                icon: Icons.medical_services_outlined,
                color: const Color(0xFF7C3AED)),
            CanteenStatCard(
                title: 'Profils suivis',
                value: '${_items.length}',
                icon: Icons.people_outline,
                color: const Color(0xFF059669)),
          ],
        ),
        const SizedBox(height: 14),
        const CanteenSectionHeader(title: 'Profils Alimentaires'),
        if (_loading)
          for (int i = 0; i < 3; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: ShimmerBox(width: double.infinity, height: 72, radius: 12),
            )
        else if (_items.isEmpty)
          const CanteenEmptyState(message: 'Aucun profil alimentaire enregistré.')
        else
          ..._items.map((CanteenDiet d) => Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: _severityColor(d.severity).withValues(alpha: 0.35)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(d.studentName,
                              style: const TextStyle(fontSize: 13,
                                  fontWeight: FontWeight.w700)),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: _severityColor(d.severity)
                                .withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                              '${d.regime}${d.severity != null ? ' — ${d.severity}' : ''}',
                              style: TextStyle(fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                  color: _severityColor(d.severity))),
                        ),
                        if (d.medical) ...<Widget>[
                          const SizedBox(width: 5),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0xFF7C3AED)
                                  .withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Text('PAI',
                                style: TextStyle(fontSize: 9,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF7C3AED))),
                          ),
                        ],
                      ],
                    ),
                    if (d.className != null)
                      Text(d.className!,
                          style: const TextStyle(fontSize: 11,
                              color: HelmPalette.graphite500)),
                    if (d.forbiddenFoods.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 5, runSpacing: 5,
                        children: d.forbiddenFoods
                            .map((String f) => Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: HelmPalette.crimson500
                                        .withValues(alpha: 0.08),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(f,
                                      style: const TextStyle(fontSize: 10,
                                          color: HelmPalette.crimson600)),
                                ))
                            .toList(),
                      ),
                    ],
                    // ⚠️ Parité : liens « Fiche Médicale » / « Contacter Parent »
                    // décoratifs côté web — reproduits inertes.
                    const SizedBox(height: 6),
                    Row(
                      children: <Widget>[
                        const Text('Fiche Médicale · Contacter Parent',
                            style: TextStyle(fontSize: 10,
                                color: HelmPalette.graphite500,
                                decoration: TextDecoration.underline)),
                      ],
                    ),
                  ],
                ),
              )),
        // Alerte Menu + Consignes (statiques — parité web).
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFD97706).withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text('Consignes d\'Urgence',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800,
                      color: Color(0xFF92400E))),
              const SizedBox(height: 4),
              Text(
                  'Protocole allergie : identifier l\'élève, retirer l\'aliment, '
                  'contacter l\'infirmerie et informer le parent immédiatement.',
                  style: const TextStyle(fontSize: 11, height: 1.5,
                      color: Color(0xFF92400E))),
            ],
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 6. PAIEMENTS — 4 KPIs (Recettes, En attente, Taux recouvrement, Total) +
//    « Nouveau Paiement » — miroir CanteenPayments.tsx
// ═══════════════════════════════════════════════════════════════════════════

class CanteenPaymentsTab extends ConsumerStatefulWidget {
  const CanteenPaymentsTab({super.key, required this.repo, required this.yearId});
  final CanteenRepository repo;
  final String yearId;

  @override
  ConsumerState<CanteenPaymentsTab> createState() => _CanteenPaymentsTabState();
}

class _CanteenPaymentsTabState extends ConsumerState<CanteenPaymentsTab> {
  List<CanteenPayment> _items = <CanteenPayment>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final List<CanteenPayment> list = await widget.repo.payments(widget.yearId);
    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  num get _recettes => _items
      .where((CanteenPayment p) =>
          p.status == 'PAYE' || p.status == 'PAID')
      .fold<num>(0, (num s, CanteenPayment p) => s + (p.paidAmount ?? p.amount));
  int get _attenteCount => _items
      .where((CanteenPayment p) =>
          p.status == 'EN_ATTENTE' || p.status == 'PENDING')
      .length;
  num get _attenteAmount => _items
      .where((CanteenPayment p) =>
          p.status == 'EN_ATTENTE' || p.status == 'PENDING')
      .fold<num>(0, (num s, CanteenPayment p) => s + p.amount);
  double get _taux => _items.isEmpty
      ? 0
      : (_recettes /
              _items.fold<num>(0, (num s, CanteenPayment p) => s + p.amount) *
              100);

  Future<void> _newPayment() async {
    final CanteenEnrollment? student = await _pickStudent();
    if (student == null || !mounted) return;
    final TextEditingController amount = TextEditingController();
    String method = 'Espèces';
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
              const Text('Enregistrer un Paiement',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text('Élève : ${student.studentName}',
                  style: const TextStyle(fontSize: 12.5,
                      color: HelmPalette.graphite500)),
              const SizedBox(height: 10),
              TextField(
                controller: amount,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                    labelText: 'Montant (F CFA)',
                    border: OutlineInputBorder(), isDense: true),
              ),
              const SizedBox(height: 10),
              const Text('Mode de paiement',
                  style: TextStyle(fontSize: 12.5,
                      fontWeight: FontWeight.w700)),
              Wrap(spacing: 6, runSpacing: 6, children: <String>[
                'Espèces', 'Mobile Money', 'Carte bancaire', 'Virement',
              ].map((String m) => ChoiceChip(
                    label: Text(m, style: const TextStyle(fontSize: 12)),
                    selected: method == m,
                    onSelected: (bool v) => setS(() => method = m),
                  )).toList()),
              const SizedBox(height: 14),
              GradientButton(
                label: 'Enregistrer',
                onPressed: () async {
                  final num? amt = num.tryParse(amount.text.trim());
                  if (amt == null || amt <= 0) return;
                  await widget.repo.recordPayment(widget.yearId, student.id,
                      amt, method);
                  if (bctx2.mounted) Navigator.pop(bctx2);
                  if (context.mounted) {
                    canteenToast(context, 'Paiement enregistré');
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

  Future<CanteenEnrollment?> _pickStudent() async {
    final List<CanteenEnrollment> list =
        await widget.repo.enrollments(widget.yearId);
    if (!mounted || list.isEmpty) return null;
    return showModalBottomSheet<CanteenEnrollment>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (BuildContext bctx) => SizedBox(
        height: MediaQuery.of(bctx).size.height * 0.6,
        child: Column(
          children: <Widget>[
            const Padding(
              padding: EdgeInsets.all(14),
              child: Text('Choisir un élève',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
            ),
            Expanded(
              child: ListView(
                children: list
                    .map((CanteenEnrollment e) => ListTile(
                          dense: true,
                          title: Text(e.studentName,
                              style: const TextStyle(fontSize: 13.5)),
                          subtitle: e.className != null
                              ? Text(e.className!,
                                  style: const TextStyle(fontSize: 11.5))
                              : null,
                          onTap: () => Navigator.pop(bctx, e),
                        ))
                    .toList(),
              ),
            ),
          ],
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
            CanteenStatCard(
                title: 'Recettes (Payées)',
                value: _fcfa(_recettes),
                icon: Icons.payments_outlined,
                color: const Color(0xFF059669)),
            CanteenStatCard(
                title: 'Paiements en attente',
                value: '$_attenteCount',
                icon: Icons.hourglass_empty_outlined,
                color: const Color(0xFFD97706)),
            CanteenStatCard(
                title: 'Taux de recouvrement',
                value: '${_taux.toStringAsFixed(0)}%',
                icon: Icons.percent_outlined,
                color: HelmPalette.navySite),
            CanteenStatCard(
                title: 'Total Paiements',
                value: '${_items.length}',
                icon: Icons.receipt_long_outlined,
                color: const Color(0xFF7C3AED)),
          ],
        ),
        const SizedBox(height: 12),
        GradientButton(
          label: 'Nouveau Paiement',
          icon: Icons.add_card,
          onPressed: _newPayment,
        ),
        const SizedBox(height: 12),
        if (_loading)
          for (int i = 0; i < 4; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: ShimmerBox(width: double.infinity, height: 60, radius: 12),
            )
        else if (_items.isEmpty)
          const CanteenEmptyState(message: 'Aucun paiement enregistré.')
        else
          ..._items.map((CanteenPayment p) => Container(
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
                          Text(p.studentName,
                              style: const TextStyle(fontSize: 13,
                                  fontWeight: FontWeight.w700)),
                          Text(
                              '${p.period ?? 'Abonnement'} · ${_dateFr(p.date)}',
                              style: const TextStyle(fontSize: 11,
                                  color: HelmPalette.graphite500)),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        Text(_fcfa(p.amount),
                            style: const TextStyle(fontSize: 13,
                                fontWeight: FontWeight.w800)),
                        Text(p.methodLabel,
                            style: const TextStyle(fontSize: 10,
                                color: HelmPalette.graphite500)),
                      ],
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: (p.statusLabel == 'Payé'
                                ? const Color(0xFF059669)
                                : p.statusLabel == 'En attente'
                                    ? const Color(0xFFD97706)
                                    : HelmPalette.crimson500)
                            .withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(p.statusLabel,
                          style: TextStyle(fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: p.statusLabel == 'Payé'
                                  ? const Color(0xFF059669)
                                  : p.statusLabel == 'En attente'
                                      ? const Color(0xFFD97706)
                                      : HelmPalette.crimson500)),
                    ),
                    // ⚠️ Parité : icône Download par ligne — décorative web.
                    const Icon(Icons.download_outlined, size: 15,
                        color: HelmPalette.graphite500),
                  ],
                ),
              )),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 7. STOCKS — 4 KPIs + mouvements Entrée/Sortie — miroir CanteenStocks.tsx
// ═══════════════════════════════════════════════════════════════════════════

class CanteenStocksTab extends ConsumerStatefulWidget {
  const CanteenStocksTab({super.key, required this.repo});
  final CanteenRepository repo;

  @override
  ConsumerState<CanteenStocksTab> createState() => _CanteenStocksTabState();
}

class _CanteenStocksTabState extends ConsumerState<CanteenStocksTab> {
  List<CanteenStock> _items = <CanteenStock>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final List<CanteenStock> list = await widget.repo.stocks();
    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  Future<void> _movement(bool isEntry) async {
    // Sélection de l'article dans la liste (le web utilise un ID libre).
    final CanteenStock? stock = await showModalBottomSheet<CanteenStock>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (BuildContext bctx) => SizedBox(
        height: MediaQuery.of(bctx).size.height * 0.6,
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text(isEntry ? 'Entrée de stock' : 'Sortie de stock',
                  style: const TextStyle(fontSize: 15,
                      fontWeight: FontWeight.w800)),
            ),
            Expanded(
              child: ListView(
                children: _items
                    .map((CanteenStock s) => ListTile(
                          dense: true,
                          title: Text(s.name,
                              style: const TextStyle(fontSize: 13.5)),
                          subtitle: Text(
                              '${s.quantity} ${s.unit ?? ''} · seuil ${s.alertThreshold}',
                              style: const TextStyle(fontSize: 11)),
                          onTap: () => Navigator.pop(bctx, s),
                        ))
                    .toList(),
              ),
            ),
          ],
        ),
      ),
    );
    if (stock == null || !mounted) return;
    final TextEditingController qty = TextEditingController();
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
            Text('${isEntry ? 'Entrée' : 'Sortie'} de stock — ${stock.name}',
                style: const TextStyle(fontSize: 15,
                    fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            TextField(
              controller: qty,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                  labelText: 'Quantité (${stock.unit ?? 'unités'})',
                  border: const OutlineInputBorder(), isDense: true),
            ),
            const SizedBox(height: 12),
            GradientButton(
              label: 'Valider le mouvement',
              onPressed: () async {
                final int? q = int.tryParse(qty.text.trim());
                if (q == null || q <= 0) return;
                await widget.repo.stockMovement(stock.id, q, isEntry);
                if (bctx.mounted) Navigator.pop(bctx);
                if (context.mounted) {
                  canteenToast(context,
                      'Mouvement enregistré (${isEntry ? 'Entrée (+)' : 'Sortie (−)'})');
                }
                _load(silent: true);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final int critical = _items.where((CanteenStock s) => s.statusLabel == 'Critique').length;
    final int low = _items.where((CanteenStock s) => s.statusLabel == 'Faible').length;
    final int totalQty = _items.fold<int>(0, (int s, CanteenStock i) => s + i.quantity);
    final int fresh = _items.where((CanteenStock s) => s.fresh).length;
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
            CanteenStatCard(
                title: 'Articles en Stock',
                value: '${_items.length}',
                icon: Icons.inventory_2_outlined,
                color: HelmPalette.navySite),
            CanteenStatCard(
                title: 'Articles Critiques',
                value: '$critical',
                icon: Icons.error_outline,
                color: HelmPalette.crimson500),
            CanteenStatCard(
                title: 'Quantité Totale',
                value: '$totalQty',
                icon: Icons.numbers_outlined,
                color: const Color(0xFF059669)),
            CanteenStatCard(
                title: 'Produits Frais',
                value: '$fresh',
                icon: Icons.eco_outlined,
                color: const Color(0xFFD97706)),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: GradientButton(
                label: 'Entrée',
                icon: Icons.add_box,
                onPressed: () => _movement(true),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: GradientButton(
                label: 'Sortie',
                icon: Icons.indeterminate_check_box,
                onPressed: () => _movement(false),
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
          const CanteenEmptyState(message: 'Aucun article en stock.')
        else
          ..._items.map((CanteenStock s) {
            final Color c = s.statusLabel == 'Critique'
                ? HelmPalette.crimson500
                : s.statusLabel == 'Faible'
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
                        Text(s.name,
                            style: const TextStyle(fontSize: 13,
                                fontWeight: FontWeight.w700)),
                        Text(
                            '${s.category ?? '—'} · Dernière entrée : ${_dateFr(s.lastEntry)}',
                            style: const TextStyle(fontSize: 10.5,
                                color: HelmPalette.graphite500)),
                      ],
                    ),
                  ),
                  Text('${s.quantity} ${s.unit ?? ''}',
                      style: TextStyle(fontSize: 13,
                          fontWeight: FontWeight.w800, color: c)),
                  const SizedBox(width: 8),
                  Text('Seuil : ${s.alertThreshold}',
                      style: const TextStyle(fontSize: 10,
                          color: HelmPalette.graphite500)),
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
// 8. FOURNISSEURS — cards « Partenaires & Fournisseurs » + Nouveau +
//    Dernières Commandes (vide, parité web) — miroir CanteenSuppliers.tsx
// ═══════════════════════════════════════════════════════════════════════════

class CanteenSuppliersTab extends ConsumerStatefulWidget {
  const CanteenSuppliersTab({super.key, required this.repo});
  final CanteenRepository repo;

  @override
  ConsumerState<CanteenSuppliersTab> createState() => _CanteenSuppliersTabState();
}

class _CanteenSuppliersTabState extends ConsumerState<CanteenSuppliersTab> {
  List<CanteenSupplier> _items = <CanteenSupplier>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final List<CanteenSupplier> list = await widget.repo.suppliers();
    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  Future<void> _newSupplier() async {
    final TextEditingController name = TextEditingController();
    final TextEditingController contact = TextEditingController();
    final TextEditingController phone = TextEditingController();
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
            const Text('Nouveau fournisseur',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            TextField(
              controller: name,
              decoration: const InputDecoration(
                  labelText: 'Nom / Raison sociale',
                  border: OutlineInputBorder(), isDense: true),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: contact,
              decoration: const InputDecoration(
                  labelText: 'Contact',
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
            const SizedBox(height: 12),
            GradientButton(
              label: 'Créer',
              onPressed: () async {
                if (name.text.trim().isEmpty) return;
                await widget.repo.createSupplier(name.text.trim(),
                    contact: contact.text.trim(), phone: phone.text.trim());
                if (bctx.mounted) Navigator.pop(bctx);
                if (context.mounted) canteenToast(context, 'Fournisseur créé');
                _load(silent: true);
              },
            ),
          ],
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
              child: CanteenSectionHeader(title: 'Partenaires & Fournisseurs'),
            ),
            OutlinedButton.icon(
              onPressed: _newSupplier,
              icon: const Icon(Icons.add, size: 15),
              label: const Text('Nouveau', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        if (_loading)
          for (int i = 0; i < 3; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: ShimmerBox(width: double.infinity, height: 72, radius: 12),
            )
        else if (_items.isEmpty)
          const CanteenEmptyState(message: 'Aucun fournisseur enregistré.')
        else
          ..._items.map((CanteenSupplier s) => Container(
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
                      backgroundColor: HelmPalette.mist,
                      child: Icon(Icons.local_shipping_outlined, size: 18,
                          color: HelmPalette.navySite),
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
                              '${s.category ?? 'Partenaire'} · '
                              '${s.contact ?? ''}${s.phone != null ? ' · ${s.phone}' : ''}',
                              style: const TextStyle(fontSize: 11,
                                  color: HelmPalette.graphite500),
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          Row(
                            children: <Widget>[
                              ...List<Widget>.generate(5, (int i) => Icon(
                                    i < ((s.rating ?? 0).round())
                                        ? Icons.star
                                        : Icons.star_border,
                                    size: 11,
                                    color: const Color(0xFFF2C94C),
                                  )),
                              const SizedBox(width: 6),
                              Text('${s.orders} commande(s)',
                                  style: const TextStyle(fontSize: 10,
                                      color: HelmPalette.graphite500)),
                            ],
                          ),
                        ],
                      ),
                    ),
                    // ⚠️ Parité : MoreHorizontal décoratif côté web.
                    const Icon(Icons.more_horiz, size: 16,
                        color: HelmPalette.graphite500),
                  ],
                ),
              )),
        const SizedBox(height: 14),
        // Dernières Commandes — vide côté web (aucun endpoint) — parité.
        const CanteenSectionHeader(title: 'Dernières Commandes'),
        const CanteenEmptyState(message: 'Aucune commande.'),
        Row(
          children: <Widget>[
            Expanded(
              // ⚠️ Parité : bouton « Nouveau Bon de Commande » décoratif web.
              child: OutlinedButton.icon(
                onPressed: () {},
                icon: const Icon(Icons.description_outlined, size: 15),
                label: const Text('Nouveau Bon de Commande',
                    style: TextStyle(fontSize: 12)),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 9. INCIDENTS & HYGIÈNE — 4 KPIs + Journal d'Hygiène & Sécurité +
//    « Signaler un Incident » — miroir CanteenIncidents.tsx
// ═══════════════════════════════════════════════════════════════════════════

class CanteenIncidentsTab extends ConsumerStatefulWidget {
  const CanteenIncidentsTab({super.key, required this.repo, required this.yearId});
  final CanteenRepository repo;
  final String yearId;

  @override
  ConsumerState<CanteenIncidentsTab> createState() => _CanteenIncidentsTabState();
}

class _CanteenIncidentsTabState extends ConsumerState<CanteenIncidentsTab> {
  List<CanteenIncident> _items = <CanteenIncident>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final List<CanteenIncident> list = await widget.repo.incidents(widget.yearId);
    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  Future<void> _report() async {
    final TextEditingController desc = TextEditingController();
    String type = 'Hygiène';
    String severity = 'Faible';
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
              const Text('Signaler un Incident',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800,
                      color: HelmPalette.crimson600)),
              const SizedBox(height: 10),
              const Text('Type',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
              Wrap(spacing: 6, runSpacing: 6, children: <String>[
                'Hygiène', 'Sécurité', 'Qualité', 'Allergie', 'Autre',
              ].map((String t) => ChoiceChip(
                    label: Text(t, style: const TextStyle(fontSize: 12)),
                    selected: type == t,
                    onSelected: (bool v) => setS(() => type = t),
                  )).toList()),
              const SizedBox(height: 10),
              const Text('Sévérité',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
              Wrap(spacing: 6, runSpacing: 6, children: <String>[
                'Faible', 'Moyenne', 'Élevée', 'Critique',
              ].map((String s) => ChoiceChip(
                    label: Text(s, style: const TextStyle(fontSize: 12)),
                    selected: severity == s,
                    onSelected: (bool v) => setS(() => severity = s),
                  )).toList()),
              const SizedBox(height: 10),
              TextField(
                controller: desc,
                maxLines: 3,
                decoration: const InputDecoration(
                    labelText: 'Description',
                    border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              GradientButton(
                label: 'Signaler',
                onPressed: () async {
                  if (desc.text.trim().isEmpty) return;
                  await widget.repo.reportIncident(
                      widget.yearId, type, severity, desc.text.trim());
                  if (bctx2.mounted) Navigator.pop(bctx2);
                  if (context.mounted) canteenToast(context, 'Incident signalé');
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
    final int open = _items.where((CanteenIncident i) => i.isOpen).length;
    final int resolved = _items.where((CanteenIncident i) => !i.isOpen).length;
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
            CanteenStatCard(
                title: 'Incidents Ouverts',
                value: '$open',
                icon: Icons.report_problem_outlined,
                color: HelmPalette.crimson500),
            // Parité web : « Hygiène & Salubrité » statique (100 %, « Dernière
            // inspection : Hier »).
            CanteenStatCard(
                title: 'Hygiène & Salubrité',
                value: '100%',
                icon: Icons.health_and_safety_outlined,
                color: const Color(0xFF059669)),
            CanteenStatCard(
                title: 'Incidents (Mois)',
                value: '${_items.length}',
                icon: Icons.calendar_month_outlined,
                color: const Color(0xFFD97706)),
            CanteenStatCard(
                title: 'Résolus (Total)',
                value: '$resolved',
                icon: Icons.check_circle_outline,
                color: HelmPalette.navySite),
          ],
        ),
        const SizedBox(height: 12),
        GradientButton(
          label: 'Signaler un Incident',
          onPressed: _report,
        ),
        const SizedBox(height: 14),
        const CanteenSectionHeader(title: "Journal d'Hygiène & Sécurité"),
        if (_loading)
          for (int i = 0; i < 4; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: ShimmerBox(width: double.infinity, height: 70, radius: 12),
            )
        else if (_items.isEmpty)
          const CanteenEmptyState(message: 'Aucun incident enregistré.')
        else
          ..._items.map((CanteenIncident i) => Container(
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
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: HelmPalette.navySite.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(i.type,
                              style: const TextStyle(fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: HelmPalette.navySite)),
                        ),
                        const Spacer(),
                        Text(_dateFr(i.date),
                            style: const TextStyle(fontSize: 10.5,
                                color: HelmPalette.graphite500)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(i.description,
                        maxLines: 3, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, height: 1.45)),
                    if (i.studentName != null) ...<Widget>[
                      const SizedBox(height: 4),
                      Text('Élève : ${i.studentName}',
                          style: const TextStyle(fontSize: 10.5,
                              color: HelmPalette.graphite700)),
                    ],
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: (i.isOpen
                                ? const Color(0xFFD97706)
                                : const Color(0xFF059669))
                            .withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(i.statusLabel,
                          style: TextStyle(fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: i.isOpen
                                  ? const Color(0xFFD97706)
                                  : const Color(0xFF059669))),
                    ),
                  ],
                ),
              )),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 10. RAPPORTS — 3 templates « Générer » (stub parité : toast web « sera
//     généré prochainement ») + Analyse de Performance — CanteenReports.tsx
// ═══════════════════════════════════════════════════════════════════════════

class CanteenReportsTab extends ConsumerStatefulWidget {
  const CanteenReportsTab({super.key, required this.repo, required this.yearId});
  final CanteenRepository repo;
  final String yearId;

  @override
  ConsumerState<CanteenReportsTab> createState() => _CanteenReportsTabState();
}

class _CanteenReportsTabState extends ConsumerState<CanteenReportsTab> {
  CanteenStats? _stats;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final CanteenStats? s = await widget.repo.stats(widget.yearId);
    if (!mounted) return;
    setState(() {
      _stats = s;
      _loading = false;
    });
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
              child: ShimmerBox(width: double.infinity, height: 66, radius: 12),
            ),
        ],
      );
    }
    const List<({String title, String desc, IconData icon})> templates =
        <({String title, String desc, IconData icon})>[
      (
        title: 'Rapport de Fréquentation',
        desc: 'Présences repas par élève, classe et période',
        icon: Icons.groups_outlined,
      ),
      (
        title: 'Bilan Financier Cantine',
        desc: 'Recettes, paiements et taux de recouvrement',
        icon: Icons.payments_outlined,
      ),
      (
        title: 'État des Stocks & Achats',
        desc: 'Inventaire, seuils d\'alerte et mouvements',
        icon: Icons.inventory_2_outlined,
      ),
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        const CanteenSectionHeader(title: 'Modèles de Rapports'),
        ...templates.map((({String title, String desc, IconData icon}) t) =>
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Row(
                children: <Widget>[
                  Icon(t.icon, size: 22, color: HelmPalette.navySite),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(t.title,
                            style: const TextStyle(fontSize: 13,
                                fontWeight: FontWeight.w700)),
                        Text(t.desc,
                            style: const TextStyle(fontSize: 11,
                                color: HelmPalette.graphite500)),
                      ],
                    ),
                  ),
                  OutlinedButton(
                    onPressed: () {
                      // ⚠️ PARITÉ EXACTE du stub web : toast « sera généré
                      //    prochainement » — aucune génération de fichier.
                      canteenToast(context,
                          'Le rapport « ${t.title} » sera généré prochainement.');
                    },
                    child: const Text('Générer', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            )),
        const SizedBox(height: 14),
        const CanteenSectionHeader(title: 'Analyse de Performance'),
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
                    child: Text('Indicateurs du service',
                        style: TextStyle(fontSize: 12.5,
                            fontWeight: FontWeight.w800)),
                  ),
                  // ⚠️ Parité : icône Download décorative web + sélecteur de
                  // mois décoratif.
                  const Icon(Icons.download_outlined, size: 16,
                      color: HelmPalette.graphite500),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _PerfKpi('Total Repas',
                        '${_stats?.mealsToday ?? 0}'),
                  ),
                  Expanded(
                    child: _PerfKpi('Satisfaction',
                        '${_stats?.hygieneScore ?? '—'}'),
                  ),
                  Expanded(
                    child: _PerfKpi('Élèves',
                        '${_stats?.enrolledStudents ?? 0}'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        const CanteenSectionHeader(title: 'Rapports Générés Récemment'),
        const CanteenEmptyState(message: 'Aucun rapport généré.'),
        const SizedBox(height: 8),
        // Sidebar « Sarah AI Report Builder » — décoratif web (input inert).
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: HelmPalette.mist,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Row(
                children: <Widget>[
                  Icon(Icons.auto_awesome, size: 15, color: Color(0xFF7C3AED)),
                  SizedBox(width: 6),
                  Text('Sarah AI Report Builder',
                      style: TextStyle(fontSize: 12.5,
                          fontWeight: FontWeight.w800)),
                ],
              ),
              const SizedBox(height: 6),
              Text('Ex : « Fréquentation du mois par classe » · '
                  '« Bilan financier trimestriel »',
                  style: const TextStyle(fontSize: 10.5,
                      color: HelmPalette.graphite500)),
            ],
          ),
        ),
      ],
    );
  }
}

class _PerfKpi extends StatelessWidget {
  final String label;
  final String value;
  const _PerfKpi(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        Text(value,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800,
                color: HelmPalette.navySite)),
        const SizedBox(height: 2),
        Text(label,
            style: const TextStyle(fontSize: 10,
                color: HelmPalette.graphite500)),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 11. PARAMÈTRES — « Configuration Cantine » : Horaires de Service (4),
//     Abonnements & Tarifs (2 switches), Notifications & Alertes (3)
//     + « Enregistrer » (PUT) — miroir CanteenSettings.tsx
// ═══════════════════════════════════════════════════════════════════════════

class CanteenSettingsTab extends ConsumerStatefulWidget {
  const CanteenSettingsTab({super.key, required this.repo});
  final CanteenRepository repo;

  @override
  ConsumerState<CanteenSettingsTab> createState() => _CanteenSettingsTabState();
}

class _CanteenSettingsTabState extends ConsumerState<CanteenSettingsTab> {
  CanteenSettings? _settings;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final CanteenSettings? s = await widget.repo.settings();
    if (!mounted) return;
    setState(() {
      _settings = s;
      _loading = false;
    });
  }

  Future<void> _pickTime(String label, void Function(String) set) async {
    final CanteenSettings s = _settings!;
    // ⚠️ `parts` est l'heure "HH:mm" (String) — le split est fait ensuite dans p.
    final String parts =
        (label == 'Petit Déjeuner'
                ? s.breakfastTime
                : label == 'Déjeuner'
                    ? s.lunchTime
                    : label == 'Goûter'
                        ? s.snackTime
                        : s.dinnerTime) ??
            '12:00';
    final List<String> p = parts.split(':');
    final TimeOfDay? t = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(
            hour: int.tryParse(p[0]) ?? 12, minute: int.tryParse(p[1]) ?? 0));
    if (t != null) {
      set('${t.hour.toString().padLeft(2, '0')}:'
          '${t.minute.toString().padLeft(2, '0')}');
    }
  }

  Future<void> _save() async {
    if (_settings == null) return;
    setState(() => _saving = true);
    await widget.repo.updateSettings(_settings!);
    if (!mounted) return;
    setState(() => _saving = false);
    canteenToast(context, 'Paramètres enregistrés');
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
    final CanteenSettings? s = _settings;
    if (s == null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: const <Widget>[
          CanteenEmptyState(message: 'Paramètres indisponibles.'),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        const CanteenSectionHeader(title: 'Configuration Cantine'),
        // Horaires de Service
        _SettingsGroup(
          title: 'Horaires de Service',
          children: <Widget>[
            _TimeRow('Petit Déjeuner', s.breakfastTime ?? '07:30',
                () => _pickTime('Petit Déjeuner', (String v) => setState(() {
                      _settings = CanteenSettings(
                        breakfastTime: v,
                        lunchTime: s.lunchTime,
                        snackTime: s.snackTime,
                        dinnerTime: s.dinnerTime,
                        advancePaymentRequired: s.advancePaymentRequired,
                        allowOccasionalMeals: s.allowOccasionalMeals,
                        notifyMenuPublished: s.notifyMenuPublished,
                        notifyAllergyAlert: s.notifyAllergyAlert,
                        notifyLowStock: s.notifyLowStock,
                      );
                    }))),
            _TimeRow('Déjeuner', s.lunchTime ?? '12:00',
                () => _pickTime('Déjeuner', (String v) => setState(() {
                      _settings = CanteenSettings(
                        breakfastTime: s.breakfastTime,
                        lunchTime: v,
                        snackTime: s.snackTime,
                        dinnerTime: s.dinnerTime,
                        advancePaymentRequired: s.advancePaymentRequired,
                        allowOccasionalMeals: s.allowOccasionalMeals,
                        notifyMenuPublished: s.notifyMenuPublished,
                        notifyAllergyAlert: s.notifyAllergyAlert,
                        notifyLowStock: s.notifyLowStock,
                      );
                    }))),
            _TimeRow('Goûter', s.snackTime ?? '15:30',
                () => _pickTime('Goûter', (String v) => setState(() {
                      _settings = CanteenSettings(
                        breakfastTime: s.breakfastTime,
                        lunchTime: s.lunchTime,
                        snackTime: v,
                        dinnerTime: s.dinnerTime,
                        advancePaymentRequired: s.advancePaymentRequired,
                        allowOccasionalMeals: s.allowOccasionalMeals,
                        notifyMenuPublished: s.notifyMenuPublished,
                        notifyAllergyAlert: s.notifyAllergyAlert,
                        notifyLowStock: s.notifyLowStock,
                      );
                    }))),
            _TimeRow('Dîner (Internat)', s.dinnerTime ?? '19:00',
                () => _pickTime('Dîner', (String v) => setState(() {
                      _settings = CanteenSettings(
                        breakfastTime: s.breakfastTime,
                        lunchTime: s.lunchTime,
                        snackTime: s.snackTime,
                        dinnerTime: v,
                        advancePaymentRequired: s.advancePaymentRequired,
                        allowOccasionalMeals: s.allowOccasionalMeals,
                        notifyMenuPublished: s.notifyMenuPublished,
                        notifyAllergyAlert: s.notifyAllergyAlert,
                        notifyLowStock: s.notifyLowStock,
                      );
                    }))),
          ],
        ),
        const SizedBox(height: 12),
        // Abonnements & Tarifs
        _SettingsGroup(
          title: 'Abonnements & Tarifs',
          children: <Widget>[
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              activeColor: HelmPalette.navySite,
              title: const Text('Paiement à l\'avance obligatoire',
                  style: TextStyle(fontSize: 13)),
              value: s.advancePaymentRequired,
              onChanged: (bool v) => setState(() {
                _settings = CanteenSettings(
                  breakfastTime: s.breakfastTime,
                  lunchTime: s.lunchTime,
                  snackTime: s.snackTime,
                  dinnerTime: s.dinnerTime,
                  advancePaymentRequired: v,
                  allowOccasionalMeals: s.allowOccasionalMeals,
                  notifyMenuPublished: s.notifyMenuPublished,
                  notifyAllergyAlert: s.notifyAllergyAlert,
                  notifyLowStock: s.notifyLowStock,
                );
              }),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              activeColor: HelmPalette.navySite,
              title: const Text('Autoriser les repas occasionnels',
                  style: TextStyle(fontSize: 13)),
              value: s.allowOccasionalMeals,
              onChanged: (bool v) => setState(() {
                _settings = CanteenSettings(
                  breakfastTime: s.breakfastTime,
                  lunchTime: s.lunchTime,
                  snackTime: s.snackTime,
                  dinnerTime: s.dinnerTime,
                  advancePaymentRequired: s.advancePaymentRequired,
                  allowOccasionalMeals: v,
                  notifyMenuPublished: s.notifyMenuPublished,
                  notifyAllergyAlert: s.notifyAllergyAlert,
                  notifyLowStock: s.notifyLowStock,
                );
              }),
            ),
          ],
        ),
        const SizedBox(height: 12),
        // Notifications & Alertes
        _SettingsGroup(
          title: 'Notifications & Alertes',
          children: <Widget>[
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              activeColor: HelmPalette.navySite,
              title: const Text('Menu publié (App + Email)',
                  style: TextStyle(fontSize: 13)),
              value: s.notifyMenuPublished,
              onChanged: (bool v) => setState(() {
                _settings = CanteenSettings(
                  breakfastTime: s.breakfastTime,
                  lunchTime: s.lunchTime,
                  snackTime: s.snackTime,
                  dinnerTime: s.dinnerTime,
                  advancePaymentRequired: s.advancePaymentRequired,
                  allowOccasionalMeals: s.allowOccasionalMeals,
                  notifyMenuPublished: v,
                  notifyAllergyAlert: s.notifyAllergyAlert,
                  notifyLowStock: s.notifyLowStock,
                );
              }),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              activeColor: HelmPalette.crimson500,
              title: const Text('Alerte Allergie (App + SMS) ⚠',
                  style: TextStyle(fontSize: 13)),
              value: s.notifyAllergyAlert,
              onChanged: (bool v) => setState(() {
                _settings = CanteenSettings(
                  breakfastTime: s.breakfastTime,
                  lunchTime: s.lunchTime,
                  snackTime: s.snackTime,
                  dinnerTime: s.dinnerTime,
                  advancePaymentRequired: s.advancePaymentRequired,
                  allowOccasionalMeals: s.allowOccasionalMeals,
                  notifyMenuPublished: s.notifyMenuPublished,
                  notifyAllergyAlert: v,
                  notifyLowStock: s.notifyLowStock,
                );
              }),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              activeColor: HelmPalette.navySite,
              title: const Text('Stock faible (App)',
                  style: TextStyle(fontSize: 13)),
              value: s.notifyLowStock,
              onChanged: (bool v) => setState(() {
                _settings = CanteenSettings(
                  breakfastTime: s.breakfastTime,
                  lunchTime: s.lunchTime,
                  snackTime: s.snackTime,
                  dinnerTime: s.dinnerTime,
                  advancePaymentRequired: s.advancePaymentRequired,
                  allowOccasionalMeals: s.allowOccasionalMeals,
                  notifyMenuPublished: s.notifyMenuPublished,
                  notifyAllergyAlert: s.notifyAllergyAlert,
                  notifyLowStock: v,
                );
              }),
            ),
          ],
        ),
        const SizedBox(height: 14),
        GradientButton(
          label: _saving ? 'Enregistrement…' : 'Enregistrer',
          loading: _saving,
          onPressed: _save,
        ),
        const SizedBox(height: 12),
        // ⚠️ Parité : « Gérer l'archivage » décoratif côté web.
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () {},
                icon: const Icon(Icons.archive_outlined, size: 15),
                label: const Text("Gérer l'archivage",
                    style: TextStyle(fontSize: 12)),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SettingsGroup extends StatelessWidget {
  final String title;
  final List<Widget> children;
  const _SettingsGroup({required this.title, required this.children});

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
          Text(title,
              style: const TextStyle(fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite900)),
          const SizedBox(height: 6),
          ...children,
        ],
      ),
    );
  }
}

class _TimeRow extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback onTap;
  const _TimeRow(this.label, this.value, this.onTap);

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.schedule, size: 16, color: HelmPalette.navySite),
      title: Text(label, style: const TextStyle(fontSize: 12.5)),
      trailing: OutlinedButton(
        onPressed: onTap,
        child: Text(value, style: const TextStyle(fontSize: 12.5)),
      ),
    );
  }
}
