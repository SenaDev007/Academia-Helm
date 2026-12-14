import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/notifications/notification_repository.dart';
import '../../core/theme/helm_motion.dart';
import '../../core/theme/helm_palette.dart';
import '../widgets/helm_widgets.dart';

/// Cloche de notifications à badge RÉEL (compteur /notifications/unread-count)
/// — utilisée par le shell école, le portail enseignant et le portail parent.
/// Ouvre le [NotificationCenterSheet] au tap.
class NotificationBell extends ConsumerStatefulWidget {
  const NotificationBell({
    super.key,
    this.iconColor,
    this.iconSize = 21,
    this.badgeOnDark = false,
  });

  final Color? iconColor;
  final double iconSize;

  /// Sur fond sombre (navy) : halo blanc autour du badge rouge.
  final bool badgeOnDark;

  @override
  ConsumerState<NotificationBell> createState() => _NotificationBellState();
}

class _NotificationBellState extends ConsumerState<NotificationBell> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  Future<void> _refresh() async {
    try {
      final int count =
          await ref.read(notificationRepositoryProvider).unreadCount();
      if (!mounted) return;
      ref.read(unreadCountProvider.notifier).state = count;
    } catch (_) {
      // Silencieux : le badge reste à sa dernière valeur connue.
    }
  }

  Future<void> _open() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(HelmRadius.sheet)),
      ),
      builder: (BuildContext ctx) => const NotificationCenterSheet(),
    );
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final int count = ref.watch(unreadCountProvider);
    final bool hasUnread = count > 0;
    return IconButton(
      onPressed: _open,
      tooltip: 'Notifications',
      icon: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topRight,
        children: <Widget>[
          Icon(
            hasUnread ? Icons.notifications : Icons.notifications_outlined,
            size: widget.iconSize,
          ),
          if (hasUnread)
            Positioned(
              top: -3,
              right: -4,
              child: AnimatedSwitcher(
                duration: HelmMotion.fast,
                transitionBuilder: HelmMotion.switcherTransition,
                child: Container(
                  key: ValueKey<int>(count),
                  padding: const EdgeInsets.symmetric(horizontal: 4.5, vertical: 1.5),
                  constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                  decoration: BoxDecoration(
                    color: HelmPalette.crimson500,
                    shape: count > 99 ? BoxShape.rectangle : BoxShape.circle,
                    borderRadius: count > 99
                        ? BorderRadius.circular(HelmRadius.pill)
                        : null,
                    border: widget.badgeOnDark
                        ? Border.all(color: Colors.white, width: 1.2)
                        : null,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    count > 99 ? '99+' : '$count',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      height: 1,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      // ⭐ 2026-12-14 — Icône blanche sur fond sombre (retour direction : la
      //    cloche graphite700 était invisible sur le header navy). Le flag
      //    badgeOnDark pilote désormais aussi la couleur de l'icône.
      color: widget.iconColor ??
          (widget.badgeOnDark ? Colors.white : HelmPalette.graphite700),
    );
  }
}

/// Panneau du centre de notifications — liste des notifications in-app de
/// l'utilisateur (même service que la cloche web) : marquer lu, tout lire,
/// supprimer. Badges de priorité et icônes par type, comme le web.
class NotificationCenterSheet extends ConsumerStatefulWidget {
  const NotificationCenterSheet({super.key});

  @override
  ConsumerState<NotificationCenterSheet> createState() =>
      _NotificationCenterSheetState();
}

class _NotificationCenterSheetState
    extends ConsumerState<NotificationCenterSheet> {
  List<NotificationItem>? _items;
  String? _error;
  bool _onlyUnread = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _busy = true);
    try {
      final List<NotificationItem> rows = await ref
          .read(notificationRepositoryProvider)
          .list(onlyUnread: _onlyUnread);
      if (!mounted) return;
      setState(() {
        _items = rows;
        _error = null;
        _busy = false;
      });
      ref.read(unreadCountProvider.notifier).state =
          rows.where((NotificationItem n) => !n.isRead).length;
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _busy = false;
      });
    }
  }

  Future<void> _markRead(NotificationItem n) async {
    if (n.isRead) return;
    try {
      await ref.read(notificationRepositoryProvider).markRead(n.id);
      if (!mounted) return;
      setState(() {});
      await _load();
    } catch (_) {
      // silencieux
    }
  }

  Future<void> _markAll() async {
    setState(() => _busy = true);
    try {
      await ref.read(notificationRepositoryProvider).markAllRead();
      if (!mounted) return;
      ref.read(unreadCountProvider.notifier).state = 0;
      await _load();
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
    }
  }

  Future<void> _delete(NotificationItem n) async {
    try {
      await ref.read(notificationRepositoryProvider).remove(n.id);
      if (!mounted) return;
      await _load();
    } catch (_) {
      // silencieux
    }
  }

  @override
  Widget build(BuildContext context) {
    final double maxHeight = MediaQuery.of(context).size.height * 0.78;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SizedBox(
        height: maxHeight,
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: HelmPalette.brandGradient,
                    ),
                    child: const Icon(Icons.notifications,
                        size: 17, color: Colors.white),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Notifications',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _busy ? null : _markAll,
                    child: const Text(
                      'Tout marquer lu',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: HelmPalette.navy700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(
                children: <Widget>[
                  _FilterChipPill(
                    label: 'Toutes',
                    active: !_onlyUnread,
                    onTap: () {
                      if (!_onlyUnread) return;
                      setState(() => _onlyUnread = false);
                      _load();
                    },
                  ),
                  const SizedBox(width: 8),
                  _FilterChipPill(
                    label: 'Non lues',
                    active: _onlyUnread,
                    onTap: () {
                      if (_onlyUnread) return;
                      setState(() => _onlyUnread = true);
                      _load();
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            const Divider(height: 1),
            Expanded(
              child: _error != null
                  ? Padding(
                      padding: const EdgeInsets.all(18),
                      child: ErrorPanel(message: _error!, onRetry: _load),
                    )
                  : _busy && _items == null
                      ? ListView.builder(
                          padding: const EdgeInsets.all(16),
                          itemCount: 6,
                          itemBuilder: (_, __) => const Padding(
                            padding: EdgeInsets.only(bottom: 10),
                            child: ShimmerBox(height: 64, radius: 14),
                          ),
                        )
                      : (_items == null || _items!.isEmpty)
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Icon(
                                    _onlyUnread
                                        ? Icons.mark_email_read_outlined
                                        : Icons.notifications_none,
                                    size: 44,
                                    color: HelmPalette.borderInput,
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    _onlyUnread
                                        ? 'Aucune notification non lue'
                                        : 'Aucune notification pour le moment',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: HelmPalette.graphite500,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : RefreshIndicator(
                              color: HelmPalette.navy700,
                              onRefresh: _load,
                              child: ListView.separated(
                                padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
                                itemCount: _items!.length,
                                separatorBuilder: (_, __) =>
                                    const SizedBox(height: 8),
                                itemBuilder: (BuildContext ctx, int i) {
                                  final NotificationItem n = _items![i];
                                  return FadeSlideIn(
                                    delay: Duration(milliseconds: i * 35),
                                    child: _NotificationCard(
                                      item: n,
                                      onOpen: () => _markRead(n),
                                      onDelete: () => _delete(n),
                                    ),
                                  );
                                },
                              ),
                            ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterChipPill extends StatelessWidget {
  const _FilterChipPill({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(HelmRadius.pill),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: active ? HelmPalette.navySite : HelmPalette.mist,
          borderRadius: BorderRadius.circular(HelmRadius.pill),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: active ? Colors.white : HelmPalette.graphite700,
          ),
        ),
      ),
    );
  }
}

class _NotificationCard extends StatelessWidget {
  const _NotificationCard({
    required this.item,
    required this.onOpen,
    required this.onDelete,
  });

  final NotificationItem item;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  IconData get _icon {
    switch (item.type.toUpperCase()) {
      case 'ADMISSION_SUBMITTED':
      case 'ADMISSION':
        return Icons.how_to_reg_outlined;
      case 'CANDIDATURE_SUBMITTED':
      case 'CANDIDATURE':
        return Icons.badge_outlined;
      case 'ABSENCE':
      case 'ATTENDANCE':
        return Icons.event_busy;
      case 'BULLETIN':
      case 'GRADES':
        return Icons.description_outlined;
      case 'PAYMENT':
      case 'FINANCE':
        return Icons.payments_outlined;
      case 'DISCIPLINE':
        return Icons.gavel_outlined;
      case 'EXAM':
        return Icons.history_edu;
      case 'HR':
        return Icons.people_outline;
      default:
        return Icons.info_outline;
    }
  }

  Color get _accent {
    if (item.priority.toUpperCase() == 'HIGH') return HelmPalette.crimson500;
    switch (item.type.toUpperCase()) {
      case 'PAYMENT':
      case 'FINANCE':
        return HelmPalette.emerald;
      case 'ABSENCE':
      case 'DISCIPLINE':
        return HelmPalette.amber;
      default:
        return HelmPalette.navy700;
    }
  }

  String get _timeLabel {
    final DateTime now = DateTime.now();
    final Duration d = now.difference(item.createdAt);
    if (d.inMinutes < 1) return "à l'instant";
    if (d.inMinutes < 60) return 'il y a ${d.inMinutes} min';
    if (d.inHours < 24) return 'il y a ${d.inHours} h';
    if (d.inDays < 7) return 'il y a ${d.inDays} j';
    return '${item.createdAt.day}/${item.createdAt.month}/${item.createdAt.year}';
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: item.isRead ? Colors.white : HelmPalette.navySite.withValues(alpha: 0.045),
      borderRadius: BorderRadius.circular(HelmRadius.card),
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(HelmRadius.card),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(HelmRadius.card),
            border: Border.all(
              color: item.isRead
                  ? HelmPalette.borderLight
                  : _accent.withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _accent.withValues(alpha: 0.12),
                ),
                child: Icon(_icon, size: 17, color: _accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            item.title,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: item.isRead
                                  ? FontWeight.w700
                                  : FontWeight.w800,
                              color: HelmPalette.navy900,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (!item.isRead)
                          Container(
                            width: 8,
                            height: 8,
                            margin: const EdgeInsets.only(left: 6),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: _accent,
                            ),
                          ),
                      ],
                    ),
                    if (item.body.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 3),
                      Text(
                        item.body,
                        style: const TextStyle(
                          fontSize: 12,
                          height: 1.4,
                          color: HelmPalette.graphite700,
                        ),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    const SizedBox(height: 6),
                    Text(
                      _timeLabel,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: HelmPalette.graphite500.withValues(alpha: 0.9),
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: onDelete,
                tooltip: 'Supprimer',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close, size: 15),
                color: HelmPalette.graphite500.withValues(alpha: 0.7),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
