import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme/helm_motion.dart';
import '../../core/theme/helm_palette.dart';
import 'helm_widgets.dart';
import 'offline_banner.dart';
import '../notifications/notification_center.dart';

/// ⭐ 2026-12-13 — Shell desktop « waouh » de la version Windows installable.
///
/// Sidebar marine pleine hauteur (branding Academia Helm) + barre de module :
///  – sélecteur animé (pastille or + barre latérale glissante, courbe
///    HelmMotion) ;
///  – hover souris partout (curseur click, voile blanc), tooltips en mode
///    rail compact ;
///  – sidebar rétractable (chevron ou Ctrl+B), état persisté en
///    shared_preferences, passage automatique en rail sous 920 px ;
///  – même architecture que les shells mobiles : OfflineBanner +
///    AnimatedSwitcher(KeyedSubtree(module)) fourni par l'appelant — les
///    shells réutilisent leurs builders existants sans duplication.
///
/// Mobile (Android / fenêtre étroite) : intouché — les shells continuent
/// d'afficher leur Scaffold à NavigationBar d'origine.

/// Entrée de module agnostique (SchoolModule / TeacherModule / _ParentModule
/// projetés par le shell appelant).
class HelmSidebarItem {
  const HelmSidebarItem({required this.label, required this.icon});

  final String label;
  final IconData icon;
}

class HelmDesktopScaffold extends StatefulWidget {
  const HelmDesktopScaffold({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelect,
    required this.content,
    required this.brandTitle,
    required this.onOpenProfile,
    required this.onLogout,
    this.yearBadge,
    this.roleLabel,
    this.headerBadges = const <Widget>[],
    this.logoUrl,
    this.accent = HelmPalette.navy700,
    this.userInitials = 'AH',
  });

  final List<HelmSidebarItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  /// Contenu du module courant (AnimatedSwitcher(KeyedSubtree(…)) du shell).
  final Widget content;

  final String brandTitle;
  final String? yearBadge;
  final String? roleLabel;
  final List<Widget> headerBadges;
  final String? logoUrl;

  /// Couleur d'accent du portail (or pour l'école, selon rôle).
  final Color accent;
  final String userInitials;
  final VoidCallback onOpenProfile;
  final VoidCallback onLogout;

  @override
  State<HelmDesktopScaffold> createState() => _HelmDesktopScaffoldState();
}

class _HelmDesktopScaffoldState extends State<HelmDesktopScaffold> {
  static const String _prefKey = 'helm.desktop.sidebar.collapsed';

  /// ⭐ 2026-12-13 — Ergonomie clavier desktop : Ctrl+1..9 sélectionne
  ///    directement le n-ième module ; ↑/↓ naviguent dans la sidebar avec
  ///    anneau de focus or, Entrée valide, Début/Fin sautent au bout.
  static const List<LogicalKeyboardKey> _digitKeys = <LogicalKeyboardKey>[
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5,
    LogicalKeyboardKey.digit6,
    LogicalKeyboardKey.digit7,
    LogicalKeyboardKey.digit8,
    LogicalKeyboardKey.digit9,
  ];

  /// Hauteur d'une entrée de module (44 px + marges verticales 2×2 px) —
  /// sert au défilement « suivre le focus » clavier.
  static const double _itemStride = 48.0;

  bool _collapsed = false;
  bool _loaded = false;
  int? _hovered;
  int _kbIndex = 0;
  bool _kbMode = false;
  final ScrollController _listCtrl = ScrollController();
  final FocusNode _sideFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _restoreCollapsed();
  }

  @override
  void dispose() {
    _listCtrl.dispose();
    _sideFocus.dispose();
    super.dispose();
  }

  Future<void> _restoreCollapsed() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _collapsed = prefs.getBool(_prefKey) ?? false;
      _loaded = true;
    });
  }

  Future<void> _toggleCollapsed() async {
    final bool next = !_collapsed;
    setState(() => _collapsed = next);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefKey, next);
  }

  void _select(int index) {
    if (index == widget.selectedIndex) return;
    widget.onSelect(index);
    setState(() {
      _hovered = null;
      _kbMode = false;
    });
  }

  /// Navigation clavier dans la liste de modules (↑ ↓ Début Fin Entrée).
  KeyEventResult _onSidebarKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final LogicalKeyboardKey key = event.logicalKey;
    final int last = widget.items.length - 1;
    if (key == LogicalKeyboardKey.arrowDown) {
      setState(() {
        _kbMode = true;
        _kbIndex = (_kbIndex + 1).clamp(0, last);
      });
      _revealKbItem();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      setState(() {
        _kbMode = true;
        _kbIndex = (_kbIndex - 1).clamp(0, last);
      });
      _revealKbItem();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.home) {
      setState(() {
        _kbMode = true;
        _kbIndex = 0;
      });
      _revealKbItem();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.end) {
      setState(() {
        _kbMode = true;
        _kbIndex = last;
      });
      _revealKbItem();
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.select) &&
        _kbMode) {
      _select(_kbIndex);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Défile la liste pour que l'élément sous le focus clavier reste visible.
  void _revealKbItem() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_listCtrl.hasClients) return;
      final double target = 8 + _kbIndex * _itemStride - 44;
      final double pos =
          target.clamp(0.0, _listCtrl.position.maxScrollExtent);
      if ((pos - _listCtrl.offset).abs() > 24) {
        _listCtrl.animateTo(pos,
            duration: HelmMotion.fast, curve: HelmMotion.ease);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final int selected =
        widget.selectedIndex.clamp(0, widget.items.length - 1);

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        // Fenêtre étroite (ou utilisateur) → rail compact icônes + tooltips.
        final bool rail = c.maxWidth < 920 || _collapsed;
        final Map<ShortcutActivator, VoidCallback> bindings =
            <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.keyB, control: true):
              _toggleCollapsed,
        };
        // ⭐ Ctrl+1..9 → saut direct au n-ième module (raccourci type
        //    navigateur / Notion — demande promoteur 2026-12-13).
        for (int i = 0;
            i < _digitKeys.length && i < widget.items.length;
            i++) {
          final int target = i;
          bindings[SingleActivator(_digitKeys[i], control: true)] =
              () => _select(target);
        }
        return CallbackShortcuts(
          bindings: bindings,
          child: Focus(
            autofocus: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _buildSidebar(rail, selected),
                Expanded(child: _buildContent(selected)),
              ],
            ),
          ),
        );
      },
    );
  }

  // ──────────────────────────────────────────────────────────────────
  // SIDEBAR
  // ──────────────────────────────────────────────────────────────────

  Widget _buildSidebar(bool rail, int selected) {
    return AnimatedContainer(
      duration: HelmMotion.normal,
      curve: HelmMotion.ease,
      width: rail ? 78 : 252,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[HelmPalette.navy900, Color(0xFF08244F)],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          _buildSidebarHeader(rail),
          Expanded(child: _buildModuleList(rail, selected)),
          _buildSidebarFooter(rail),
        ],
      ),
    );
  }

  Widget _buildSidebarHeader(bool rail) {
    final String? year = widget.yearBadge;
    return Container(
      height: 72,
      padding: EdgeInsets.only(
        left: rail ? 0 : 12,
        right: rail ? 0 : 14,
        top: 10,
        bottom: 10,
      ),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0x1AFFFFFF))),
      ),
      child: Row(
        children: <Widget>[
          _HoverIconButton(
            rail: rail,
            icon: _collapsed && _loaded ? Icons.chevron_right : Icons.chevron_left,
            onTap: _toggleCollapsed,
          ),
          if (!rail) ...<Widget>[
            SchoolLogoAvatar(logoUrl: widget.logoUrl, size: 34, radius: 10),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Text(
                    widget.brandTitle,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      height: 1.15,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (year != null && year.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 3),
                    Text(
                      year,
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        color: HelmPalette.gold400,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildModuleList(bool rail, int selected) {
    return Focus(
      focusNode: _sideFocus,
      onKeyEvent: _onSidebarKey,
      child: ListView.builder(
        controller: _listCtrl,
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: widget.items.length,
        itemBuilder: (BuildContext context, int index) {
          return _buildSidebarItem(rail, index, index == selected);
        },
      ),
    );
  }

  Widget _buildSidebarItem(bool rail, int index, bool isSelected) {
    final HelmSidebarItem item = widget.items[index];
    final bool hovered = _hovered == index;
    // ⭐ Anneau de focus clavier (or) — apparaît dès la première flèche.
    final bool kbFocused = _kbMode && index == _kbIndex;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = index),
      onExit: (_) => setState(() => _hovered = null),
      child: Tooltip(
        // Rail compact uniquement : libellé en info-bulle.
        message: rail ? item.label : '',
        waitDuration: const Duration(milliseconds: 350),
        child: GestureDetector(
          onTap: () {
            _sideFocus.requestFocus();
            _select(index);
          },
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: HelmMotion.fast,
            curve: HelmMotion.ease,
            height: 44,
            margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: isSelected
                  ? HelmPalette.gold500.withValues(alpha: 0.20)
                  : hovered
                      ? Colors.white.withValues(alpha: 0.08)
                      : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
              border: kbFocused
                  ? Border.all(
                      color: HelmPalette.gold500.withValues(alpha: 0.85),
                      width: 1.6,
                    )
                  : null,
            ),
            child: Row(
              children: <Widget>[
                // Barre de sélection animée à gauche de l'icône.
                AnimatedContainer(
                  duration: HelmMotion.normal,
                  curve: HelmMotion.ease,
                  width: 3.5,
                  height: isSelected ? 22 : 0,
                  decoration: BoxDecoration(
                    color: HelmPalette.gold500,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                SizedBox(width: isSelected ? 9 : 12.5),
                IconTheme.merge(
                  data: IconThemeData(
                    size: 19.5,
                    color: isSelected
                        ? HelmPalette.gold500
                        : Colors.white.withValues(alpha: hovered ? 0.95 : 0.72),
                  ),
                  child: Icon(item.icon),
                ),
                if (!rail) ...<Widget>[
                  const SizedBox(width: 11),
                  Expanded(
                    child: Text(
                      item.label,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                        color: isSelected
                            ? Colors.white
                            : Colors.white.withValues(alpha: 0.82),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSidebarFooter(bool rail) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0x1AFFFFFF))),
      ),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: widget.onOpenProfile,
          behavior: HitTestBehavior.opaque,
          child: rail
              ? Column(
                  children: <Widget>[
                    _profileAvatar(size: 32),
                    const SizedBox(height: 10),
                    _HoverIconButton(rail: true, icon: Icons.logout_outlined, onTap: widget.onLogout),
                  ],
                )
              : Row(
                  children: <Widget>[
                    _profileAvatar(size: 34),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            widget.userInitials,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (widget.roleLabel != null &&
                              widget.roleLabel!.isNotEmpty) ...<Widget>[
                            const SizedBox(height: 2),
                            Text(
                              widget.roleLabel!,
                              style: TextStyle(
                                fontSize: 9.5,
                                color: Colors.white.withValues(alpha: 0.55),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ],
                      ),
                    ),
                    _HoverIconButton(rail: false, icon: Icons.logout_outlined, onTap: widget.onLogout),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _profileAvatar({required double size}) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: <Color>[widget.accent, widget.accent.withValues(alpha: 0.72)],
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.25), width: 1.2),
      ),
      child: Text(
        widget.userInitials,
        style: TextStyle(
          color: Colors.white,
          fontSize: size * 0.34,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  // ──────────────────────────────────────────────────────────────────
  // ZONE DE CONTENU
  // ──────────────────────────────────────────────────────────────────

  Widget _buildContent(int selected) {
    final String moduleTitle =
        widget.items[selected].label;
    return Container(
      color: HelmPalette.cloud,
      child: Column(
        children: <Widget>[
          _buildContentTopBar(moduleTitle),
          const OfflineBanner(),
          Expanded(child: widget.content),
        ],
      ),
    );
  }

  Widget _buildContentTopBar(String moduleTitle) {
    return Container(
      height: 58,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0x140F172A))),
      ),
      child: Row(
        children: <Widget>[
          Text(
            moduleTitle,
            style: const TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
              color: HelmPalette.navy900,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(width: 12),
          if (widget.yearBadge != null && widget.yearBadge!.isNotEmpty) ...<Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: HelmPalette.gold500.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                widget.yearBadge!,
                style: const TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF9A6E00),
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          ...widget.headerBadges,
          const Spacer(),
          const NotificationBell(iconColor: HelmPalette.graphite700),
          const SizedBox(width: 10),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: widget.onOpenProfile,
              child: _profileAvatar(size: 34),
            ),
          ),
        ],
      ),
    );
  }
}

/// Bouton d'icône sidebar avec voile de hover — mobile il n'existe pas
/// (pas de souris) ; ici c'est un marqueur d'ergonomie desktop.
class _HoverIconButton extends StatefulWidget {
  const _HoverIconButton({
    required this.icon,
    required this.onTap,
    required this.rail,
  });

  final IconData icon;
  final VoidCallback onTap;
  final bool rail;

  @override
  State<_HoverIconButton> createState() => _HoverIconButtonState();
}

class _HoverIconButtonState extends State<_HoverIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: HelmMotion.fast,
          width: widget.rail ? 40 : 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _hover ? Colors.white.withValues(alpha: 0.12) : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(
            widget.icon,
            size: 18,
            color: Colors.white.withValues(alpha: _hover ? 0.95 : 0.65),
          ),
        ),
      ),
    );
  }
}
