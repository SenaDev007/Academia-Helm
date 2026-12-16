import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/api/api_client.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/models/models.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'connect_chat_view.dart';
import 'connect_dialogs.dart';
import 'connect_repository.dart';
import 'connect_rich_text.dart';

// ═══════════════════════════════════════════════════════════════════════════
// SECTIONS HELM CONNECT — miroir des 12 sections secondaires du web :
//   Communautés · Annonces · Canaux · Fichiers · Vocaux · Appels ·
//   Facturation · Notifs · Recherche · Modération · Analytics · Profil
// Libellés et données IDENTIQUES à WhatsAppChat.tsx (mêmes endpoints NestJS).
// ═══════════════════════════════════════════════════════════════════════════

/// Helper partagé : charge le repository + l'utilisateur courant.
({ConnectRepository repo, String myId, String? tenantId}) connectCtx(WidgetRef ref) {
  final UserModel? user = ref.read(authControllerProvider).user;
  final ConnectRepository repo =
      ConnectRepository(ref.read(apiClientProvider).dio);
  return (
    repo: repo,
    myId: user?.id ?? '',
    tenantId: user?.tenantId,
  );
}

Widget _emptyState(String message, {IconData icon = Icons.inbox_outlined}) {
  return Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(icon, size: 40, color: HelmPalette.graphite500.withValues(alpha: 0.4)),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(message,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: HelmPalette.graphite500)),
        ),
      ],
    ),
  );
}

Widget _loadingList() {
  return ListView(
    padding: const EdgeInsets.all(16),
    children: List<Widget>.generate(
        6, (int i) => const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: ShimmerBox(height: 52),
            )),
  );
}

// ═══════════════════════════════════════════════════════════════════════════
// 1. COMMUNAUTÉS — groupes catégorisés (web : puces Tout/Classes/Parents/
//    Enseignants/Personnel/Administration/Autres + auto-groups sync)
// ═══════════════════════════════════════════════════════════════════════════

class ConnectCommunautesSection extends ConsumerStatefulWidget {
  const ConnectCommunautesSection({super.key, required this.onOpenConversation});
  final ValueChanged<ConnectConversation> onOpenConversation;

  @override
  ConsumerState<ConnectCommunautesSection> createState() =>
      _ConnectCommunautesSectionState();
}

class _ConnectCommunautesSectionState
    extends ConsumerState<ConnectCommunautesSection> {
  List<ConnectConversation> _groups = <ConnectConversation>[];
  bool _loading = true;
  String _filter = 'ALL';
  static const Map<String, String> _filters = <String, String>{
    'ALL': 'Tout',
    'CLASS': 'Classes',
    'PARENTS': 'Parents',
    'TEACHERS': 'Enseignants',
    'STAFF': 'Personnel',
    'ADMIN': 'Administration',
    'OTHER': 'Autres',
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
        connectCtx(ref);
    // Sync auto-groupes (comme le web à l'ouverture de la section).
    await ctx.repo.autoGroupsSync();
    final List<ConnectConversation> all = await ctx.repo.conversations(ctx.myId);
    if (!mounted) return;
    setState(() {
      _groups = all.where((ConnectConversation c) => c.isGroup).toList();
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final List<ConnectConversation> visible = _filter == 'ALL'
        ? _groups
        : _groups
            .where((ConnectConversation c) =>
                (c.category ?? 'OTHER').toUpperCase() == _filter)
            .toList();
    return Column(
      children: <Widget>[
        SizedBox(
          height: 46,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            children: _filters.entries
                .map((MapEntry<String, String> e) => Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(e.value, style: const TextStyle(fontSize: 12)),
                        selected: _filter == e.key,
                        onSelected: (bool v) => setState(() => _filter = e.key),
                      ),
                    ))
                .toList(),
          ),
        ),
        Expanded(
          child: _loading
              ? _loadingList()
              : visible.isEmpty
                  ? _emptyState('Aucune communauté. Créez un groupe ou ouvrez-en une depuis la version web.',
                      icon: Icons.groups_outlined)
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                      itemCount: visible.length,
                      itemBuilder: (BuildContext c, int i) {
                        final ConnectConversation g = visible[i];
                        final String myId = connectCtx(ref).myId;
                        return Card(
                          elevation: 0,
                          margin: const EdgeInsets.only(bottom: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: const BorderSide(color: HelmPalette.borderLight),
                          ),
                          child: ListTile(
                            leading: CircleAvatar(
                              backgroundColor: HelmPalette.navy900,
                              child: Text(g.titleFor(myId).isNotEmpty
                                  ? g.titleFor(myId)[0].toUpperCase() : 'G',
                                  style: const TextStyle(color: Colors.white,
                                      fontWeight: FontWeight.w700)),
                            ),
                            title: Text(g.titleFor(myId),
                                style: const TextStyle(fontSize: 14,
                                    fontWeight: FontWeight.w700)),
                            subtitle: Text(
                              '${g.participants.length} membre(s)'
                              '${g.category != null ? ' · ${g.category}' : ''}',
                              style: const TextStyle(fontSize: 12),
                            ),
                            trailing: g.unreadCount > 0
                                ? Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: HelmPalette.navy700,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Text('${g.unreadCount}',
                                        style: const TextStyle(
                                            fontSize: 11, color: Colors.white)),
                                  )
                                : null,
                            onTap: () => widget.onOpenConversation(g),
                          ),
                        );
                      },
                    ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: GradientButton(
              label: '+ Nouvelle communauté',
              onPressed: () {
                final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
                    connectCtx(ref);
                showNewGroupSheet(context, ref, ctx.repo, ctx.myId,
                    onCreated: () => _load(silent: true));
              },
            ),
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 2. ANNONCES — liste résumée (priorité, auteur, confirmation requise) +
//    « Nouvelle annonce » + confirmation de lecture + stats
// ═══════════════════════════════════════════════════════════════════════════

class ConnectAnnoncesSection extends ConsumerStatefulWidget {
  const ConnectAnnoncesSection({super.key});
  @override
  ConsumerState<ConnectAnnoncesSection> createState() =>
      _ConnectAnnoncesSectionState();
}

class _ConnectAnnoncesSectionState extends ConsumerState<ConnectAnnoncesSection> {
  List<ConnectAnnouncement> _items = <ConnectAnnouncement>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
        connectCtx(ref);
    final List<ConnectAnnouncement> list = await ctx.repo.announcements(ctx.myId);
    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  Color _priorityColor(String p) {
    switch (p) {
      case 'URGENT':
        return HelmPalette.crimson600;
      case 'IMPORTANT':
        return HelmPalette.amber;
      case 'ANNOUNCEMENT':
        return HelmPalette.navy700;
      default:
        return HelmPalette.graphite500;
    }
  }

  String _priorityLabel(String p) {
    switch (p) {
      case 'URGENT':
        return '🔴 Urgent';
      case 'IMPORTANT':
        return '⚠️ Important';
      case 'ANNOUNCEMENT':
        return '📢 Annonce';
      default:
        return 'ℹ️ Info';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
          child: Row(
            children: <Widget>[
              const Expanded(
                child: Text('Annonces officielles',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700,
                        color: HelmPalette.graphite900)),
              ),
              IconButton(
                tooltip: 'Nouvelle annonce',
                icon: const Icon(Icons.add_circle, color: HelmPalette.navy700),
                onPressed: () {
                  final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
                      connectCtx(ref);
                  showAnnouncementComposer(context, ref, ctx.repo, ctx.myId,
                      onCreated: () => _load(silent: true));
                },
              ),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? _loadingList()
              : _items.isEmpty
                  ? _emptyState('Aucune annonce publiée.', icon: Icons.campaign_outlined)
                  : RefreshIndicator(
                      color: HelmPalette.navy700,
                      onRefresh: () => _load(silent: true),
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(12, 2, 12, 16),
                        itemCount: _items.length,
                        itemBuilder: (BuildContext c, int i) {
                          final ConnectAnnouncement a = _items[i];
                          return Card(
                            elevation: 0,
                            margin: const EdgeInsets.only(bottom: 10),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: BorderSide(
                                  color: _priorityColor(a.priority)
                                      .withValues(alpha: 0.35)),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Row(
                                    children: <Widget>[
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: _priorityColor(a.priority)
                                              .withValues(alpha: 0.12),
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Text(_priorityLabel(a.priority),
                                            style: TextStyle(
                                                fontSize: 10.5,
                                                color: _priorityColor(a.priority),
                                                fontWeight: FontWeight.w700)),
                                      ),
                                      const Spacer(),
                                      Text(connectListTime(a.publishedAt),
                                          style: const TextStyle(fontSize: 11,
                                              color: HelmPalette.graphite500)),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text(a.title,
                                      style: const TextStyle(fontSize: 14.5,
                                          fontWeight: FontWeight.w700,
                                          color: HelmPalette.graphite900)),
                                  const SizedBox(height: 4),
                                  Text(a.body,
                                      maxLines: 3, overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 13,
                                          height: 1.45,
                                          color: HelmPalette.graphite700)),
                                  const SizedBox(height: 6),
                                  if (a.authorName?.isNotEmpty == true)
                                    Text('Par ${a.authorName}',
                                        style: const TextStyle(fontSize: 11.5,
                                            color: HelmPalette.graphite500)),
                                  const SizedBox(height: 8),
                                  Row(
                                    children: <Widget>[
                                      if (a.requiresConfirmation)
                                        Icon(a.hasConfirmed
                                                ? Icons.verified
                                                : Icons.pending_actions,
                                            size: 14,
                                            color: a.hasConfirmed
                                                ? HelmPalette.emerald
                                                : HelmPalette.amber),
                                      if (a.requiresConfirmation) const SizedBox(width: 4),
                                      Expanded(
                                        child: Text(
                                          a.requiresConfirmation
                                              ? (a.hasConfirmed
                                                  ? 'Lu et confirmé'
                                                  : 'Confirmation requise')
                                              : 'Nouvelle annonce',
                                          style: TextStyle(fontSize: 11.5,
                                              color: a.hasConfirmed
                                                  ? HelmPalette.emerald
                                                  : HelmPalette.graphite500),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    children: <Widget>[
                                      Expanded(
                                        child: OutlinedButton.icon(
                                          onPressed: () async {
                                            final
                                                ({ConnectRepository repo, String myId, String? tenantId}) ctx =
                                                connectCtx(ref);
                                            await ctx.repo
                                                .markAnnouncementRead(
                                                    a.id, ctx.myId);
                                            if (a.requiresConfirmation) {
                                              await ctx.repo.confirmAnnouncement(
                                                  a.id, ctx.myId);
                                            }
                                            if (context.mounted) {
                                              ScaffoldMessenger.of(context)
                                                  .showSnackBar(const SnackBar(
                                                      content: Text(
                                                          '✓ Marqué comme lu'),
                                                      behavior: SnackBarBehavior
                                                          .floating));
                                              _load(silent: true);
                                            }
                                          },
                                          icon: Icon(
                                              a.hasRead
                                                  ? Icons.check_circle_outline
                                                  : Icons.check,
                                              size: 16),
                                          label: Text(
                                              a.requiresConfirmation
                                                  ? '✓ Confirmer avoir lu'
                                                  : '✓ Marquer comme lu',
                                              style: const TextStyle(
                                                  fontSize: 12)),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 3. CANAUX — broadcast unidirectionnel, badge « Officiel », abonnement
// ═══════════════════════════════════════════════════════════════════════════

class ConnectCanauxSection extends ConsumerStatefulWidget {
  const ConnectCanauxSection({super.key});
  @override
  ConsumerState<ConnectCanauxSection> createState() =>
      _ConnectCanauxSectionState();
}

class _ConnectCanauxSectionState extends ConsumerState<ConnectCanauxSection> {
  List<ConnectChannel> _channels = <ConnectChannel>[];
  bool _loading = true;
  ConnectChannel? _open;
  List<ConnectMessage> _channelMsgs = <ConnectMessage>[];
  final TextEditingController _broadcast = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
        connectCtx(ref);
    final List<ConnectChannel> list = await ctx.repo.channels(ctx.myId);
    if (!mounted) return;
    setState(() {
      _channels = list;
      _loading = false;
      if (_open != null) {
        _open = list
            .where((ConnectChannel c) => c.id == _open!.id)
            .firstOrNull;
      }
    });
    if (_open != null) await _loadChannelMsgs();
  }

  Future<void> _loadChannelMsgs() async {
    final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
        connectCtx(ref);
    final List<ConnectMessage> msgs = await ctx.repo.channelMessages(_open!.id);
    if (!mounted) return;
    setState(() => _channelMsgs = msgs);
  }

  @override
  Widget build(BuildContext context) {
    if (_open != null) {
      return Column(
        children: <Widget>[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(bottom: BorderSide(color: HelmPalette.borderLight)),
            ),
            child: Row(children: <Widget>[
              IconButton(
                icon: const Icon(Icons.arrow_back, size: 20),
                onPressed: () => setState(() => _open = null),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(children: <Widget>[
                      Flexible(
                        child: Text(_open!.name,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14.5,
                                fontWeight: FontWeight.w700)),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: HelmPalette.navy700,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text('Officiel',
                            style: TextStyle(fontSize: 9.5,
                                color: Colors.white)),
                      ),
                    ]),
                    Text('${_open!.subscriberCount} abonné(s)',
                        style: const TextStyle(fontSize: 11.5,
                            color: HelmPalette.graphite500)),
                  ],
                ),
              ),
              if (_open!.isSubscribed)
                TextButton(
                  onPressed: () async {
                    final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
                        connectCtx(ref);
                    await ctx.repo.unsubscribeChannel(_open!.id, ctx.myId);
                    _load(silent: true);
                  },
                  child: const Text('Se désabonner',
                      style: TextStyle(fontSize: 11.5)),
                )
              else
                TextButton(
                  onPressed: () async {
                    final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
                        connectCtx(ref);
                    await ctx.repo.subscribeChannel(_open!.id, ctx.myId,
                        notify: true);
                    _load(silent: true);
                  },
                  child: const Text('S\'abonner',
                      style: TextStyle(fontSize: 11.5)),
                ),
            ]),
          ),
          Expanded(
            child: _channelMsgs.isEmpty
                ? _emptyState('Aucune diffusion pour le moment.',
                    icon: Icons.campaign_outlined)
                : ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: _channelMsgs.length,
                    itemBuilder: (BuildContext c, int i) {
                      final ConnectMessage m = _channelMsgs[i];
                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: HelmPalette.borderLight),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(m.senderName,
                                style: const TextStyle(fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: HelmPalette.navy700)),
                            const SizedBox(height: 3),
                            Text(m.previewText(),
                                style: const TextStyle(fontSize: 13)),
                            const SizedBox(height: 3),
                            Text(connectMsgTime(m.createdAt),
                                style: const TextStyle(fontSize: 10,
                                    color: HelmPalette.graphite500)),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _broadcast,
                      decoration: const InputDecoration(
                        hintText: 'Diffuser un message…',
                        border: OutlineInputBorder(), isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    style: IconButton.styleFrom(
                        backgroundColor: HelmPalette.navy700),
                    icon: const Icon(Icons.send, size: 18),
                    onPressed: () async {
                      final String text = _broadcast.text.trim();
                      if (text.isEmpty) return;
                      final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
                          connectCtx(ref);
                      await ctx.repo.broadcast(_open!.id, ctx.myId, text);
                      _broadcast.clear();
                      await _loadChannelMsgs();
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 6),
          child: Row(
            children: <Widget>[
              const Expanded(
                child: Text('Canaux de diffusion',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700,
                        color: HelmPalette.graphite900)),
              ),
              IconButton(
                tooltip: 'Nouveau canal',
                icon: const Icon(Icons.add_circle, color: HelmPalette.navy700),
                onPressed: () {
                  final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
                      connectCtx(ref);
                  showNewChannelSheet(context, ref, ctx.repo, ctx.myId,
                      onCreated: () => _load(silent: true));
                },
              ),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? _loadingList()
              : _channels.isEmpty
                  ? _emptyState('Aucun canal. Créez-en un pour diffuser vos annonces.',
                      icon: Icons.campaign_outlined)
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 2, 12, 16),
                      itemCount: _channels.length,
                      itemBuilder: (BuildContext c, int i) {
                        final ConnectChannel ch = _channels[i];
                        return Card(
                          elevation: 0,
                          margin: const EdgeInsets.only(bottom: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: const BorderSide(color: HelmPalette.borderLight),
                          ),
                          child: ListTile(
                            leading: const CircleAvatar(
                              backgroundColor: HelmPalette.navy700,
                              child: Icon(Icons.campaign, color: Colors.white,
                                  size: 20),
                            ),
                            title: Text(ch.name,
                                style: const TextStyle(fontSize: 14,
                                    fontWeight: FontWeight.w700)),
                            subtitle: Text(
                                '${ch.subscriberCount} abonné(s) · '
                                '${ch.isSubscribed ? 'abonné' : 'non abonné'}',
                                style: const TextStyle(fontSize: 12)),
                            trailing: Icon(
                                ch.isSubscribed
                                    ? Icons.notifications_active
                                    : Icons.notifications_none,
                                size: 18,
                                color: ch.isSubscribed
                                    ? HelmPalette.navy700
                                    : HelmPalette.graphite500),
                            onTap: () {
                              setState(() => _open = ch);
                              _loadChannelMsgs();
                            },
                          ),
                        );
                      },
                    ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 4. FICHIERS — « Centre documentaire » : sous-onglets Documents / Liens /
//    Épinglés (web : GET /chat/v2/files | /links | /pinned)
// ═══════════════════════════════════════════════════════════════════════════

class ConnectFichiersSection extends ConsumerStatefulWidget {
  const ConnectFichiersSection({super.key});
  @override
  ConsumerState<ConnectFichiersSection> createState() =>
      _ConnectFichiersSectionState();
}

class _ConnectFichiersSectionState extends ConsumerState<ConnectFichiersSection> {
  List<ConnectFileItem> _docs = <ConnectFileItem>[];
  List<ConnectLinkItem> _links = <ConnectLinkItem>[];
  List<ConnectPinnedItem> _pinned = <ConnectPinnedItem>[];
  bool _loading = true;
  int _tab = 0; // 0 Documents · 1 Liens · 2 Épinglés

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
        connectCtx(ref);
    final List<List<dynamic>> out = await Future.wait(<Future<List<dynamic>>>[
      ctx.repo.files(ctx.myId, type: 'document'),
      ctx.repo.links(ctx.myId),
      ctx.repo.pinned(ctx.myId),
    ]);
    if (!mounted) return;
    setState(() {
      _docs = out[0].cast<ConnectFileItem>();
      _links = out[1].cast<ConnectLinkItem>();
      _pinned = out[2].cast<ConnectPinnedItem>();
      _loading = false;
    });
  }

  String _docBadge(ConnectFileItem f) {
    final String n = (f.name ?? '').toLowerCase();
    if (f.mime?.contains('pdf') == true || n.endsWith('.pdf')) return 'PDF';
    if (n.endsWith('.doc') || n.endsWith('.docx')) return 'DOC';
    if (n.endsWith('.xls') || n.endsWith('.xlsx')) return 'XLS';
    if (n.endsWith('.ppt') || n.endsWith('.pptx')) return 'PPT';
    if (n.endsWith('.zip')) return 'ZIP';
    return 'Fichier';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text('Centre documentaire',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite900)),
          ),
        ),
        Row(children: <Widget>[
          const SizedBox(width: 12),
          Expanded(
            child: ChoiceChip(
              label: const Text('Documents'),
              selected: _tab == 0,
              onSelected: (bool v) => setState(() => _tab = 0),
            ),
          ),
          Expanded(
            child: ChoiceChip(
              label: const Text('Liens'),
              selected: _tab == 1,
              onSelected: (bool v) => setState(() => _tab = 1),
            ),
          ),
          Expanded(
            child: ChoiceChip(
              label: const Text('Épinglés'),
              selected: _tab == 2,
              onSelected: (bool v) => setState(() => _tab = 2),
            ),
          ),
          const SizedBox(width: 12),
        ]),
        const Divider(height: 14),
        Expanded(
          child: _loading
              ? _loadingList()
              : _tab == 0
                  ? (_docs.isEmpty
                      ? _emptyState('Aucun document partagé.',
                          icon: Icons.folder_outlined)
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                          itemCount: _docs.length,
                          itemBuilder: (BuildContext c, int i) {
                            final ConnectFileItem f = _docs[i];
                            return ListTile(
                              leading: Container(
                                width: 40, height: 40,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: HelmPalette.crimson500.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(_docBadge(f),
                                    style: const TextStyle(fontSize: 9,
                                        fontWeight: FontWeight.w700,
                                        color: HelmPalette.crimson600)),
                              ),
                              title: Text(f.name ?? 'Document',
                                  maxLines: 1, overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13.5,
                                      fontWeight: FontWeight.w600)),
                              subtitle: Text(
                                  '${f.conversationName ?? 'Conversation'} · '
                                  '${connectListTime(f.createdAt)}',
                                  style: const TextStyle(fontSize: 11.5)),
                              trailing: const Icon(Icons.download, size: 18,
                                  color: HelmPalette.navy700),
                              onTap: () => launchUrl(Uri.parse(f.url),
                                  mode: LaunchMode.externalApplication),
                            );
                          },
                        ))
                  : _tab == 1
                      ? (_links.isEmpty
                          ? _emptyState('Aucun lien partagé.',
                              icon: Icons.link_outlined)
                          : ListView.builder(
                              padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                              itemCount: _links.length,
                              itemBuilder: (BuildContext c, int i) {
                                final ConnectLinkItem l = _links[i];
                                return ListTile(
                                  leading: const CircleAvatar(
                                    backgroundColor: HelmPalette.mist,
                                    child: Icon(Icons.link, size: 18,
                                        color: HelmPalette.navy700),
                                  ),
                                  title: Text(l.title ?? l.url,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 13,
                                          color: HelmPalette.navy700,
                                          decoration: TextDecoration.underline)),
                                  subtitle: Text(l.conversationName ?? '',
                                      style: const TextStyle(fontSize: 11.5)),
                                  onTap: () => launchUrl(Uri.parse(l.url),
                                      mode: LaunchMode.externalApplication),
                                );
                              },
                            ))
                      : (_pinned.isEmpty
                          ? _emptyState('Aucun message épinglé.',
                              icon: Icons.push_pin_outlined)
                          : ListView.builder(
                              padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                              itemCount: _pinned.length,
                              itemBuilder: (BuildContext c, int i) {
                                final ConnectPinnedItem p = _pinned[i];
                                return Container(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(10),
                                    border: const Border(
                                        left: BorderSide(
                                            color: HelmPalette.navy700,
                                            width: 3)),
                                    boxShadow: <BoxShadow>[
                                      BoxShadow(
                                          color: Colors.black
                                              .withValues(alpha: 0.04),
                                          blurRadius: 3),
                                    ],
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Row(children: <Widget>[
                                        const Icon(Icons.push_pin, size: 12,
                                            color: HelmPalette.navy700),
                                        const SizedBox(width: 5),
                                        Text(p.senderName ?? '',
                                            style: const TextStyle(fontSize: 11.5,
                                                fontWeight: FontWeight.w700)),
                                        const Spacer(),
                                        Text(p.conversationName ?? '',
                                            style: const TextStyle(fontSize: 10.5,
                                                color: HelmPalette.graphite500)),
                                      ]),
                                      const SizedBox(height: 4),
                                      Text(connectMaskPreview(p.content),
                                          maxLines: 3,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 12.5)),
                                    ],
                                  ),
                                );
                              },
                            )),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 5. VOCAUX — canaux vocaux Discord-style (Rejoindre/Quitter, badge Scène)
//    + messages vocaux transverses
// ═══════════════════════════════════════════════════════════════════════════

class ConnectVocauxSection extends ConsumerStatefulWidget {
  const ConnectVocauxSection({super.key});
  @override
  ConsumerState<ConnectVocauxSection> createState() => _ConnectVocauxSectionState();
}

class _ConnectVocauxSectionState extends ConsumerState<ConnectVocauxSection> {
  List<ConnectVoiceChannel> _channels = <ConnectVoiceChannel>[];
  List<ConnectFileItem> _voiceMsgs = <ConnectFileItem>[];
  bool _loading = true;
  String? _joinedId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
        connectCtx(ref);
    final List<ConnectVoiceChannel> chs = await ctx.repo.voiceChannels();
    final List<ConnectFileItem> msgs = await ctx.repo.files(ctx.myId, type: 'audio');
    if (!mounted) return;
    setState(() {
      _channels = chs;
      _voiceMsgs = msgs;
      _loading = false;
    });
  }

  Future<void> _toggleJoin(ConnectVoiceChannel ch) async {
    final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
        connectCtx(ref);
    if (_joinedId == ch.id) {
      await ctx.repo.leaveVoiceChannel(ch.id, ctx.myId);
      setState(() => _joinedId = null);
    } else {
      await ctx.repo.joinVoiceChannel(ch.id, ctx.myId);
      setState(() => _joinedId = ch.id);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Canal « ${ch.name} » rejoint — audio via la session web'),
            behavior: SnackBarBehavior.floating));
      }
    }
    await _load(silent: true);
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
      children: <Widget>[
        const Text('Canaux vocaux',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700,
                color: HelmPalette.graphite900)),
        const SizedBox(height: 8),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else if (_channels.isEmpty)
          _emptyState('Aucun canal vocal.',
              icon: Icons.graphic_eq_outlined)
        else
          ..._channels.map((ConnectVoiceChannel ch) => Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: _joinedId == ch.id
                      ? HelmPalette.emerald.withValues(alpha: 0.06)
                      : Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: _joinedId == ch.id
                          ? HelmPalette.emerald
                          : HelmPalette.borderLight),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Icon(ch.type == 'STAGE' ? Icons.mic_external_on : Icons.graphic_eq,
                            size: 20,
                            color: ch.type == 'STAGE'
                                ? HelmPalette.crimson500
                                : HelmPalette.navy700),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(ch.name,
                              style: const TextStyle(fontSize: 14,
                                  fontWeight: FontWeight.w700)),
                        ),
                        if (ch.type == 'STAGE')
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: HelmPalette.crimson500.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text('Scène',
                                style: TextStyle(fontSize: 9.5,
                                    color: HelmPalette.crimson600,
                                    fontWeight: FontWeight.w700)),
                          ),
                        const SizedBox(width: 6),
                        TextButton(
                          onPressed: () => _toggleJoin(ch),
                          child: Text(_joinedId == ch.id ? 'Quitter' : 'Rejoindre',
                              style: const TextStyle(fontSize: 12)),
                        ),
                      ],
                    ),
                    if (ch.users.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 28, top: 4),
                        child: Wrap(
                          spacing: 8, runSpacing: 4,
                          children: ch.users.map((ConnectVoiceUser u) => Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Icon(u.muted ? Icons.mic_off : Icons.mic,
                                      size: 12,
                                      color: u.muted
                                          ? HelmPalette.graphite500
                                          : HelmPalette.emerald),
                                  const SizedBox(width: 3),
                                  Text(u.name ?? u.userId,
                                      style: const TextStyle(fontSize: 11.5)),
                                ],
                              )).toList(),
                        ),
                      ),
                  ],
                ),
              )),
        const SizedBox(height: 14),
        const Text('Messages vocaux',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700,
                color: HelmPalette.graphite900)),
        const SizedBox(height: 8),
        if (_voiceMsgs.isEmpty)
          _emptyState('Aucun message vocal partagé.',
              icon: Icons.play_circle_outline)
        else
          ..._voiceMsgs.map((ConnectFileItem f) => ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const CircleAvatar(
                  backgroundColor: HelmPalette.mist,
                  child: Icon(Icons.play_arrow, size: 20,
                      color: HelmPalette.navy700),
                ),
                title: Text(f.name ?? 'Message vocal',
                    style: const TextStyle(fontSize: 13)),
                subtitle: Text(
                    '${f.conversationName ?? ''} · ${connectListTime(f.createdAt)}',
                    style: const TextStyle(fontSize: 11.5)),
                trailing: const Icon(Icons.download, size: 18,
                    color: HelmPalette.navy700),
                onTap: () => launchUrl(Uri.parse(f.url),
                    mode: LaunchMode.externalApplication),
              )),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 6. APPELS — « Historique d'appels » : statuts, durée, « Rappeler »
// ═══════════════════════════════════════════════════════════════════════════

class ConnectAppelsSection extends ConsumerStatefulWidget {
  const ConnectAppelsSection({super.key, required this.onOpenConversation});
  final ValueChanged<ConnectConversation> onOpenConversation;
  @override
  ConsumerState<ConnectAppelsSection> createState() =>
      _ConnectAppelsSectionState();
}

class _ConnectAppelsSectionState extends ConsumerState<ConnectAppelsSection> {
  List<ConnectCall> _calls = <ConnectCall>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
        connectCtx(ref);
    final List<ConnectCall> list = await ctx.repo.callHistory(ctx.myId);
    if (!mounted) return;
    setState(() {
      _calls = list;
      _loading = false;
    });
  }

  Color _statusColor(String status) {
    switch (status) {
      case 'MISSED':
        return HelmPalette.crimson500;
      case 'REJECTED':
        return HelmPalette.amber;
      case 'CANCELLED':
        return HelmPalette.graphite500;
      default:
        return HelmPalette.emerald;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text("Historique d'appels",
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite900)),
          ),
        ),
        Expanded(
          child: _loading
              ? _loadingList()
              : _calls.isEmpty
                  ? _emptyState('Aucun appel dans l\'historique.',
                      icon: Icons.call_outlined)
                  : RefreshIndicator(
                      color: HelmPalette.navy700,
                      onRefresh: () => _load(silent: true),
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                        itemCount: _calls.length,
                        itemBuilder: (BuildContext c, int i) {
                          final ConnectCall call = _calls[i];
                          final String other = call.isOutgoing
                              ? (call.calleeName ?? 'Inconnu')
                              : (call.callerName ?? 'Inconnu');
                          return ListTile(
                            leading: CircleAvatar(
                              backgroundColor: _statusColor(call.status)
                                  .withValues(alpha: 0.12),
                              child: Icon(
                                  call.callType == 'VIDEO'
                                      ? Icons.videocam
                                      : Icons.call,
                                  size: 18,
                                  color: _statusColor(call.status)),
                            ),
                            title: Text(other,
                                style: const TextStyle(fontSize: 14,
                                    fontWeight: FontWeight.w600)),
                            subtitle: Text(
                              '${call.statusLabel} · ${connectListTime(call.startedAt)}'
                              '${call.durationSec != null && call.durationSec! > 0 ? ' · ${call.durationSec! ~/ 60} min' : ''}',
                              style: const TextStyle(fontSize: 12),
                            ),
                            trailing: IconButton(
                              tooltip: 'Rappeler',
                              icon: Icon(
                                  call.callType == 'VIDEO'
                                      ? Icons.videocam_outlined
                                      : Icons.call_outlined,
                                  color: HelmPalette.navy700),
                              onPressed: () => _redial(call, call.callType),
                            ),
                          );
                        },
                      ),
                    ),
        ),
      ],
    );
  }

  Future<void> _redial(ConnectCall call, String callType) async {
    final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
        connectCtx(ref);
    final ConnectCall? newCall =
        await ctx.repo.startCall(call.conversationId, ctx.myId, callType);
    if (!mounted) return;
    if (newCall == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Appel indisponible — vérifiez la connexion'),
          behavior: SnackBarBehavior.floating));
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Appel ${callType == 'VIDEO' ? 'vidéo' : 'audio'} lancé'
            ' — session audio via la version web'),
        behavior: SnackBarBehavior.floating));
    await _load(silent: true);
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 7. FACTURATION — bandeau statut, plan actuel, option bilingue, tarifs
// ═══════════════════════════════════════════════════════════════════════════

class ConnectFacturationSection extends ConsumerStatefulWidget {
  const ConnectFacturationSection({super.key});
  @override
  ConsumerState<ConnectFacturationSection> createState() =>
      _ConnectFacturationSectionState();
}

class _ConnectFacturationSectionState
    extends ConsumerState<ConnectFacturationSection> {
  ConnectBillingStatus? _status;
  List<ConnectPlan> _plans = <ConnectPlan>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
        connectCtx(ref);
    final ConnectBillingStatus? status =
        ctx.tenantId != null ? await ctx.repo.billingStatus(ctx.tenantId!) : null;
    final List<ConnectPlan> plans =
        await ctx.repo.pricing(currentPlan: status?.plan);
    if (!mounted) return;
    setState(() {
      _status = status;
      _plans = plans;
      _loading = false;
    });
  }

  Color _statusColor(String s) {
    switch (s) {
      case 'ACTIVE':
        return HelmPalette.emerald;
      case 'TRIAL':
        return HelmPalette.navy700;
      case 'GRACE':
        return HelmPalette.amber;
      case 'SUSPENDED':
      case 'BLOCKED':
        return HelmPalette.crimson600;
      default:
        return HelmPalette.graphite500;
    }
  }

  /// Format FCFA manuel (intl sans locale 'fr' initialisée → pas de
  /// NumberFormat locale-dépendant).
  String _fcfa(num? v) {
    if (v == null) return '—';
    final String raw = v.round().toString();
    final StringBuffer out = StringBuffer();
    for (int i = 0; i < raw.length; i++) {
      out.write(raw[i]);
      final int remaining = raw.length - i - 1;
      if (remaining > 0 && remaining % 3 == 0) out.write(' ');
    }
    return '${out} FCFA';
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return _loadingList();
    final ConnectBillingStatus? st = _status;
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
      children: <Widget>[
        // ── Bandeau statut ──
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _statusColor(st?.status ?? 'NONE').withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: _statusColor(st?.status ?? 'NONE').withValues(alpha: 0.3)),
          ),
          child: Row(
            children: <Widget>[
              Icon(Icons.subscriptions, size: 18,
                  color: _statusColor(st?.status ?? 'NONE')),
              const SizedBox(width: 8),
              Expanded(
                child: Text(st?.statusLabel ?? 'Aucun abonnement',
                    style: TextStyle(fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: _statusColor(st?.status ?? 'NONE'))),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // ── Plan actuel ──
        Text('Votre plan actuel',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        _BillingRow('Plan', st?.plan ?? '—'),
        _BillingRow('Échéance / renouvellement',
            st?.currentPeriodEnd?.substring(0, 10) ?? '—'),
        if (st?.monthlyAmount != null) _BillingRow('Mensuel', _fcfa(st!.monthlyAmount)),
        if (st?.annualAmount != null) _BillingRow('Annuel', _fcfa(st!.annualAmount)),
        if (st?.setupFee != null) _BillingRow("Frais d'activation", _fcfa(st!.setupFee)),
        // ── Option bilingue ──
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: HelmPalette.mist,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: <Widget>[
              const Icon(Icons.translate, size: 18, color: HelmPalette.navy700),
              const SizedBox(width: 8),
              Expanded(
                child: Text("Option bilingue FR/EN",
                    style: const TextStyle(fontSize: 13)),
              ),
              Text(st?.bilingualEnabled == true
                      ? 'Activée'
                      : 'Non activée',
                  style: TextStyle(fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: st?.bilingualEnabled == true
                          ? HelmPalette.emerald
                          : HelmPalette.graphite500)),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // ── Communications ──
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: HelmPalette.emerald.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Row(
            children: <Widget>[
              Icon(Icons.chat, size: 18, color: HelmPalette.emerald),
              SizedBox(width: 8),
              Expanded(
                child: Text('Communications : WhatsApp gratuit illimité · '
                    'SMS / Email / Voice au prix coûtant',
                    style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // ── Tarification officielle ──
        Text('Tarification officielle Academia Helm',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        if (_plans.isEmpty)
          const Text('Grille tarifaire indisponible.',
              style: TextStyle(fontSize: 12.5, color: HelmPalette.graphite500))
        else
          ..._plans.map((ConnectPlan p) => Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: p.current
                      ? HelmPalette.navy700.withValues(alpha: 0.06)
                      : Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: p.current
                          ? HelmPalette.navy700
                          : p.popular
                              ? HelmPalette.gold600
                              : HelmPalette.borderLight,
                      width: p.current || p.popular ? 1.5 : 1),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(p.name,
                              style: const TextStyle(fontSize: 14,
                                  fontWeight: FontWeight.w700)),
                        ),
                        if (p.current)
                          const Text('Votre plan',
                              style: TextStyle(fontSize: 10.5,
                                  color: HelmPalette.navy700,
                                  fontWeight: FontWeight.w700))
                        else if (p.popular)
                          const Text('Populaire',
                              style: TextStyle(fontSize: 10.5,
                                  color: HelmPalette.goldText,
                                  fontWeight: FontWeight.w700)),
                      ],
                    ),
                    if (p.description != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(p.description!,
                            style: const TextStyle(fontSize: 11.5,
                                color: HelmPalette.graphite500)),
                      ),
                    const SizedBox(height: 6),
                    Text(
                        'Mensuel : ${_fcfa(p.monthlyPrice)} · Annuel : ${_fcfa(p.annualPrice)}',
                        style: const TextStyle(fontSize: 12.5,
                            fontWeight: FontWeight.w600)),
                  ],
                ),
              )),
        const SizedBox(height: 10),
        Text('Gestion complète : Réactiver / Changer de plan / Historique de '
            'facturation — Portail École › Paramètres › Facturation (web).',
            style: const TextStyle(fontSize: 11.5,
                color: HelmPalette.graphite500, height: 1.5)),
      ],
    );
  }
}

class _BillingRow extends StatelessWidget {
  final String label;
  final String value;
  const _BillingRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(label,
                style: const TextStyle(fontSize: 12.5,
                    color: HelmPalette.graphite500)),
          ),
          Text(value,
              style: const TextStyle(fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: HelmPalette.graphite900)),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 8. NOTIFS — Mode silencieux, heures tranquilles, 6 toggles (miroir web)
// ═══════════════════════════════════════════════════════════════════════════

class ConnectNotifsSection extends ConsumerStatefulWidget {
  const ConnectNotifsSection({super.key});
  @override
  ConsumerState<ConnectNotifsSection> createState() => _ConnectNotifsSectionState();
}

class _ConnectNotifsSectionState extends ConsumerState<ConnectNotifsSection> {
  ConnectPreferences? _prefs;
  List<ConnectConversation> _muted = <ConnectConversation>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
        connectCtx(ref);
    final ConnectPreferences? prefs = await ctx.repo.preferences(ctx.myId);
    final List<ConnectConversation> convs = await ctx.repo.conversations(ctx.myId);
    if (!mounted) return;
    setState(() {
      _prefs = prefs;
      _muted = convs
          .where((ConnectConversation c) =>
              prefs?.mutedConversationIds.contains(c.id) == true)
          .toList();
      _loading = false;
    });
  }

  Future<void> _toggle(String key, bool value) async {
    final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
        connectCtx(ref);
    await ctx.repo.updatePreferences(ctx.myId, <String, dynamic>{key: value});
    await _load(silent: true);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return _loadingList();
    final ConnectPreferences p = _prefs ??
        const ConnectPreferences(
            dndEnabled: false,
            enableMessages: true,
            enableGroupMessages: true,
            enableAnnouncements: true,
            enableMentions: true,
            enableFiles: true,
            enableInvitations: true);
    // Libellé DND calculé hors interpolation imbriquée — apostrophe typographique.
    // ⭐ Même rendu que la version web (date formatée AAAA-MM-JJ HH:MM).
    final String? dndRaw = p.dndUntil?.substring(0, 16);
    final String dndDate = dndRaw == null ? '' : dndRaw.replaceFirst('T', ' ');
    final String dndLabel = dndRaw == null
        ? 'Mode silencieux activé'
        : 'Mode silencieux activé jusqu\u2019à $dndDate';
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
      children: <Widget>[
        // ── Mode silencieux (DND) ──
        Text('Mode silencieux',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        if (!p.dndEnabled)
          Wrap(
            spacing: 6, runSpacing: 6,
            children: <String>['1H', '8H', '24H', 'FOREVER']
                .map((String d) => ActionChip(
                      label: Text(
                          d == '1H' ? '1 heure'
                              : d == '8H' ? '8 heures'
                                  : d == '24H' ? '24 heures' : 'Indéfiniment',
                          style: const TextStyle(fontSize: 12)),
                      onPressed: () async {
                        final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
                            connectCtx(ref);
                        await ctx.repo.dndEnable(ctx.myId, d);
                        _load(silent: true);
                      },
                    ))
                .toList(),
          )
        else
          Row(
            children: <Widget>[
              const Icon(Icons.do_not_disturb_on, size: 18, color: HelmPalette.crimson500),
              const SizedBox(width: 8),
              Expanded(
                child: Text(dndLabel,
                    style: const TextStyle(fontSize: 12.5)),
              ),
              TextButton(
                onPressed: () async {
                  final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
                      connectCtx(ref);
                  await ctx.repo.dndDisable(ctx.myId);
                  _load(silent: true);
                },
                child: const Text('Désactiver'),
              ),
            ],
          ),
        const Divider(height: 22),
        // ── Conversations en muet ──
        Text('Conversations en muet',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        if (_muted.isEmpty)
          const Text('Aucune conversation en sourdine.',
              style: TextStyle(fontSize: 12.5, color: HelmPalette.graphite500))
        else
          ..._muted.map((ConnectConversation c) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.notifications_off, size: 18,
                    color: HelmPalette.graphite500),
                title: Text(c.titleFor(connectCtx(ref).myId),
                    style: const TextStyle(fontSize: 13)),
                trailing: TextButton(
                  onPressed: () async {
                    final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
                        connectCtx(ref);
                    await ctx.repo.unmuteConversation(ctx.myId, c.id);
                    _load(silent: true);
                  },
                  child: const Text('Réactiver', style: TextStyle(fontSize: 12)),
                ),
              )),
        const Divider(height: 22),
        // ── Heures tranquilles ──
        Text('Heures tranquilles',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(
            'De ${p.quietHoursStart ?? '22:00'} à ${p.quietHoursEnd ?? '07:00'} '
            '(modifiable sur la version web)',
            style: const TextStyle(fontSize: 12.5,
                color: HelmPalette.graphite500)),
        const Divider(height: 22),
        // ── 6 toggles ──
        _NotifToggle('Messages privés', p.enableMessages,
            (bool v) => _toggle('enableMessages', v)),
        _NotifToggle('Messages de groupe', p.enableGroupMessages,
            (bool v) => _toggle('enableGroupMessages', v)),
        _NotifToggle('Annonces officielles', p.enableAnnouncements,
            (bool v) => _toggle('enableAnnouncements', v)),
        _NotifToggle('Mentions', p.enableMentions,
            (bool v) => _toggle('enableMentions', v)),
        _NotifToggle('Fichiers', p.enableFiles,
            (bool v) => _toggle('enableFiles', v)),
        _NotifToggle('Invitations', p.enableInvitations,
            (bool v) => _toggle('enableInvitations', v)),
      ],
    );
  }
}

class _NotifToggle extends StatelessWidget {
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;
  const _NotifToggle(this.label, this.value, this.onChanged);

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      activeColor: HelmPalette.navy700,
      title: Text(label, style: const TextStyle(fontSize: 13.5)),
      value: value,
      onChanged: onChanged,
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 9. RECHERCHE — recherche globale transversale (5 types avec compteurs)
// ═══════════════════════════════════════════════════════════════════════════

class ConnectRechercheSection extends ConsumerStatefulWidget {
  const ConnectRechercheSection({super.key});
  @override
  ConsumerState<ConnectRechercheSection> createState() =>
      _ConnectRechercheSectionState();
}

class _ConnectRechercheSectionState
    extends ConsumerState<ConnectRechercheSection> {
  final TextEditingController _q = TextEditingController();
  Map<String, dynamic>? _results;
  bool _searching = false;

  Future<void> _run() async {
    final String query = _q.text.trim();
    if (query.length < 2) return;
    setState(() => _searching = true);
    final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
        connectCtx(ref);
    final Map<String, dynamic>? r =
        await ctx.repo.globalSearch(ctx.myId, query);
    if (!mounted) return;
    setState(() {
      _results = r;
      _searching = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> messages =
        _results?['messages'] is List
            ? (_results!['messages'] as List)
                .whereType<Map<String, dynamic>>()
                .toList()
            : <Map<String, dynamic>>[];
    final List<Map<String, dynamic>> people = _results?['people'] is List
        ? (_results!['people'] as List).whereType<Map<String, dynamic>>().toList()
        : <Map<String, dynamic>>[];
    final List<Map<String, dynamic>> groups = _results?['groups'] is List
        ? (_results!['groups'] as List).whereType<Map<String, dynamic>>().toList()
        : <Map<String, dynamic>>[];
    final List<Map<String, dynamic>> files = _results?['files'] is List
        ? (_results!['files'] as List).whereType<Map<String, dynamic>>().toList()
        : <Map<String, dynamic>>[];
    final List<Map<String, dynamic>> announcements =
        _results?['announcements'] is List
            ? (_results!['announcements'] as List)
                .whereType<Map<String, dynamic>>()
                .toList()
            : <Map<String, dynamic>>[];
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: _q,
            onSubmitted: (String v) => _run(),
            decoration: InputDecoration(
              hintText: 'Rechercher messages, personnes, groupes, fichiers…',
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: _searching
                  ? const Padding(
                      padding: EdgeInsets.all(10),
                      child: SizedBox(width: 18, height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  : null,
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ),
        Expanded(
          child: _results == null
              ? _emptyState(
                  'Recherchez dans tout Helm Connect : messages, personnes, '
                  'groupes, fichiers et annonces (min. 2 caractères).',
                  icon: Icons.search)
              : ListView(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                  children: <Widget>[
                    _SearchGroup('Messages', messages.length,
                        icon: Icons.chat_bubble_outline),
                    ...messages.map((Map<String, dynamic> m) => ListTile(
                          dense: true,
                          title: Text('${m['senderLastName'] ?? ''} '
                              '${m['senderFirstName'] ?? ''}'.trim(),
                              style: const TextStyle(fontSize: 13,
                                  fontWeight: FontWeight.w600)),
                          subtitle: Text('${m['content'] ?? ''}',
                              maxLines: 2, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5)),
                        )),
                    _SearchGroup('Personnes', people.length,
                        icon: Icons.person_outline),
                    ...people.map((Map<String, dynamic> p) => ListTile(
                          dense: true,
                          leading: const CircleAvatar(
                            radius: 14,
                            backgroundColor: HelmPalette.navy800,
                            child: Icon(Icons.person, size: 14,
                                color: Colors.white),
                          ),
                          title: Text('${p['lastName'] ?? ''} '
                              '${p['firstName'] ?? ''}'.trim(),
                              style: const TextStyle(fontSize: 13)),
                          subtitle: p['roleLabel'] != null
                              ? Text('${p['roleLabel']}',
                                  style: const TextStyle(fontSize: 11.5))
                              : null,
                        )),
                    _SearchGroup('Groupes', groups.length,
                        icon: Icons.groups_outlined),
                    ...groups.map((Map<String, dynamic> g) => ListTile(
                          dense: true,
                          leading: const CircleAvatar(
                            radius: 14,
                            backgroundColor: HelmPalette.navy900,
                            child: Icon(Icons.group, size: 14, color: Colors.white),
                          ),
                          title: Text('${g['name'] ?? ''}',
                              style: const TextStyle(fontSize: 13)),
                        )),
                    _SearchGroup('Fichiers', files.length,
                        icon: Icons.folder_outlined),
                    ...files.map((Map<String, dynamic> f) => ListTile(
                          dense: true,
                          leading: const Icon(Icons.insert_drive_file,
                              size: 18, color: HelmPalette.crimson500),
                          title: Text('${f['attachmentName'] ?? f['name'] ?? ''}',
                              style: const TextStyle(fontSize: 13)),
                        )),
                    _SearchGroup('Annonces', announcements.length,
                        icon: Icons.campaign_outlined),
                    ...announcements.map((Map<String, dynamic> a) => ListTile(
                          dense: true,
                          leading: const Icon(Icons.campaign, size: 18,
                              color: HelmPalette.navy700),
                          title: Text('${a['title'] ?? ''}',
                              style: const TextStyle(fontSize: 13)),
                          subtitle: Text('${a['body'] ?? ''}',
                              maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12)),
                        )),
                  ],
                ),
        ),
      ],
    );
  }
}

class _SearchGroup extends StatelessWidget {
  final String label;
  final int count;
  final IconData icon;
  const _SearchGroup(this.label, this.count, {required this.icon});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 2),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 15, color: HelmPalette.navy700),
          const SizedBox(width: 6),
          Text('$label ($count)',
              style: const TextStyle(fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: HelmPalette.graphite900)),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 10. MODÉRATION — Signalements : signalé par, motif, aperçu, « Résoudre »
// ═══════════════════════════════════════════════════════════════════════════

class ConnectModerationSection extends ConsumerStatefulWidget {
  const ConnectModerationSection({super.key});
  @override
  ConsumerState<ConnectModerationSection> createState() =>
      _ConnectModerationSectionState();
}

class _ConnectModerationSectionState
    extends ConsumerState<ConnectModerationSection> {
  List<ConnectReport> _reports = <ConnectReport>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
        connectCtx(ref);
    final List<ConnectReport> list = await ctx.repo.reports();
    if (!mounted) return;
    setState(() {
      _reports = list;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text('Signalements',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite900)),
          ),
        ),
        Expanded(
          child: _loading
              ? _loadingList()
              : _reports.isEmpty
                  ? _emptyState('Aucun signalement. La communauté est sereine.',
                      icon: Icons.shield_outlined)
                  : RefreshIndicator(
                      color: HelmPalette.navy700,
                      onRefresh: () => _load(silent: true),
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                        itemCount: _reports.length,
                        itemBuilder: (BuildContext c, int i) {
                          final ConnectReport r = _reports[i];
                          return Card(
                            elevation: 0,
                            margin: const EdgeInsets.only(bottom: 8),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: const BorderSide(color: HelmPalette.borderLight),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Row(
                                    children: <Widget>[
                                      const Icon(Icons.flag, size: 15,
                                          color: HelmPalette.crimson500),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                            'Signalé par ${r.reporterName ?? '—'}',
                                            style: const TextStyle(fontSize: 12.5,
                                                fontWeight: FontWeight.w700)),
                                      ),
                                      if (r.resolved)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 8, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: HelmPalette.emerald
                                                .withValues(alpha: 0.1),
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                          child: const Text('Résolu',
                                              style: TextStyle(fontSize: 10,
                                                  color: HelmPalette.emeraldDeep,
                                                  fontWeight: FontWeight.w700)),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text('Motif : ${r.reason ?? '—'}',
                                      style: const TextStyle(fontSize: 12.5)),
                                  if (r.preview?.isNotEmpty == true)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Container(
                                        padding: const EdgeInsets.all(8),
                                        decoration: BoxDecoration(
                                          color: HelmPalette.mist,
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Text(r.preview!,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(fontSize: 12,
                                                fontStyle: FontStyle.italic)),
                                      ),
                                    ),
                                  if (!r.resolved) ...<Widget>[
                                    const SizedBox(height: 8),
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: TextButton.icon(
                                        onPressed: () async {
                                          final
                                              ({ConnectRepository repo, String myId, String? tenantId}) ctx =
                                              connectCtx(ref);
                                          await ctx.repo.resolveReport(
                                              r.id, ctx.myId);
                                          _load(silent: true);
                                        },
                                        icon: const Icon(Icons.check, size: 16),
                                        label: const Text('Résoudre',
                                            style: TextStyle(fontSize: 12.5)),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 11. ANALYTICS — « Tableau de bord de la communication » : 8 KPIs
// ═══════════════════════════════════════════════════════════════════════════

class ConnectAnalyticsSection extends ConsumerStatefulWidget {
  const ConnectAnalyticsSection({super.key});
  @override
  ConsumerState<ConnectAnalyticsSection> createState() =>
      _ConnectAnalyticsSectionState();
}

class _ConnectAnalyticsSectionState
    extends ConsumerState<ConnectAnalyticsSection> {
  ConnectAnalytics? _kpi;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
        connectCtx(ref);
    final ConnectAnalytics? k = await ctx.repo.analytics();
    if (!mounted) return;
    setState(() {
      _kpi = k;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return _loadingList();
    final ConnectAnalytics? k = _kpi;
    return RefreshIndicator(
      color: HelmPalette.navy700,
      onRefresh: () => _load(silent: true),
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: <Widget>[
          const Text('Tableau de bord de la communication',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700,
                  color: HelmPalette.graphite900)),
          const SizedBox(height: 10),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            childAspectRatio: 1.6,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            children: <Widget>[
              _KpiCard('Conversations', k?.conversations ?? 0, Icons.chat_bubble_outline),
              _KpiCard('Messages échangés', k?.messages ?? 0, Icons.swap_horiz),
              _KpiCard('Groupes actifs', k?.groups ?? 0, Icons.groups_outlined),
              _KpiCard('Messages non lus', k?.unread ?? 0, Icons.mark_email_unread_outlined),
              _KpiCard('Annonces publiées', k?.announcements ?? 0, Icons.campaign_outlined),
              _KpiCard('Fichiers partagés', k?.files ?? 0, Icons.folder_outlined),
              _KpiCard('Utilisateurs actifs', k?.activeUsers ?? 0, Icons.people_outline),
              _KpiCard('Appels', k?.calls ?? 0, Icons.call_outlined),
            ],
          ),
          const SizedBox(height: 14),
          const Text('Administration e-mail',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          const Text('Tableau de bord · Historique · Envois programmés · '
              'Modèles — disponibles dans le portail École (web), section '
              'Communication.',
              style: TextStyle(fontSize: 12.5, color: HelmPalette.graphite500,
                  height: 1.5)),
        ],
      ),
    );
  }
}

class _KpiCard extends StatelessWidget {
  final String label;
  final int value;
  final IconData icon;
  const _KpiCard(this.label, this.value, this.icon);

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
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Icon(icon, size: 18, color: HelmPalette.navy700),
          const SizedBox(height: 4),
          Text('$value',
              style: const TextStyle(fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite900)),
          Text(label,
              style: const TextStyle(fontSize: 10.5,
                  color: HelmPalette.graphite500),
              maxLines: 2, overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 12. PROFIL — avatar, statut, créneaux de disponibilité, 2FA
// ═══════════════════════════════════════════════════════════════════════════

class ConnectProfilSection extends ConsumerStatefulWidget {
  const ConnectProfilSection({super.key});
  @override
  ConsumerState<ConnectProfilSection> createState() => _ConnectProfilSectionState();
}

class _ConnectProfilSectionState extends ConsumerState<ConnectProfilSection> {
  Map<String, dynamic>? _profile;
  List<ConnectAvailabilitySlot> _slots = <ConnectAvailabilitySlot>[];
  Map<String, dynamic>? _twoFa;
  bool _loading = true;
  bool _expandedSlots = false;
  bool _expanded2fa = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
        connectCtx(ref);
    final Map<String, dynamic>? profile = await ctx.repo.profile(ctx.myId);
    final List<ConnectAvailabilitySlot> slots = await ctx.repo.availability(ctx.myId);
    final Map<String, dynamic>? twoFa = await ctx.repo.twoFactorStatus();
    if (!mounted) return;
    setState(() {
      _profile = profile;
      _slots = slots;
      _twoFa = twoFa;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return _loadingList();
    final UserModel? user = ref.watch(authControllerProvider).user;
    final String name = _profile?['lastName'] != null
        ? '${_profile!['lastName']} ${_profile?['firstName'] ?? ''}'.trim()
        : '${user?.lastName ?? ''} ${user?.firstName ?? ''}'.trim();
    final String? avatarUrl =
        resolveMediaUrl(_profile?['avatarUrl'] ?? _profile?['avatar_url']);
    final bool twoFaEnabled =
        _twoFa?['enabled'] == true || _twoFa?['isEnabled'] == true;
    return ListView(
      padding: const EdgeInsets.all(14),
      children: <Widget>[
        // ── Avatar + identité ──
        Center(
          child: Column(
            children: <Widget>[
              Stack(
                children: <Widget>[
                  CircleAvatar(
                    radius: 38,
                    backgroundColor: HelmPalette.navy800,
                    backgroundImage:
                        avatarUrl != null ? NetworkImage(avatarUrl) : null,
                    child: avatarUrl == null
                        ? Text(name.isNotEmpty ? name[0].toUpperCase() : '?',
                            style: const TextStyle(fontSize: 26,
                                color: Colors.white,
                                fontWeight: FontWeight.w700))
                        : null,
                  ),
                  Positioned(
                    right: 0, bottom: 0,
                    child: GestureDetector(
                      onTap: () async {
                        final ({List<int> bytes, String name, String mime})? p =
                            await pickAttachment(image: true);
                        if (p == null) return;
                        final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
                            connectCtx(ref);
                        await ctx.repo.uploadAvatar(
                            ctx.myId, p.bytes, p.name, p.mime);
                        await _load(silent: true);
                      },
                      child: const CircleAvatar(
                        radius: 12,
                        backgroundColor: HelmPalette.navy700,
                        child: Icon(Icons.edit, size: 12, color: Colors.white),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(name.isEmpty ? 'Mon profil' : name,
                  style: const TextStyle(fontSize: 16,
                      fontWeight: FontWeight.w700)),
              Text(user?.role ?? '',
                  style: const TextStyle(fontSize: 12,
                      color: HelmPalette.graphite500)),
              const Text('Modifier ma photo — icône crayon',
                  style: TextStyle(fontSize: 10.5,
                      color: Colors.transparent)),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // ── Statut personnalisé ──
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.badge_outlined, color: HelmPalette.navy700),
          title: Text('Statut : ${_profile?['customStatus'] ?? 'Aucun'}',
              style: const TextStyle(fontSize: 13.5)),
          trailing: const Icon(Icons.edit, size: 16),
          onTap: () async {
            final TextEditingController c = TextEditingController(
                text: '${_profile?['customStatus'] ?? ''}');
            final String? result = await showDialog<String>(
              context: context,
              builder: (BuildContext dctx) => AlertDialog(
                title: const Text('Statut personnalisé'),
                content: TextField(controller: c,
                    decoration: const InputDecoration(
                        hintText: 'Ex. : Disponible pour les parents…')),
                actions: <Widget>[
                  TextButton(
                      onPressed: () => Navigator.pop(dctx),
                      child: const Text('Annuler')),
                  TextButton(
                      onPressed: () => Navigator.pop(dctx, c.text.trim()),
                      child: const Text('Enregistrer')),
                ],
              ),
            );
            if (result != null) {
              final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
                  connectCtx(ref);
              await ctx.repo.updateCustomStatus(
                  ctx.myId, result.isEmpty ? null : result);
              _load(silent: true);
            }
          },
        ),
        const Divider(height: 22),
        // ── Créneaux de disponibilité ──
        InkWell(
          onTap: () => setState(() => _expandedSlots = !_expandedSlots),
          child: Row(
            children: <Widget>[
              const Icon(Icons.schedule, size: 18, color: HelmPalette.navy700),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Créneaux de disponibilité (${_slots.length})',
                    style: const TextStyle(fontSize: 13.5,
                        fontWeight: FontWeight.w700)),
              ),
              Icon(_expandedSlots ? Icons.expand_less : Icons.expand_more, size: 20),
            ],
          ),
        ),
        if (_expandedSlots) ...<Widget>[
          ..._slots.map((ConnectAvailabilitySlot s) => ListTile(
                dense: true,
                contentPadding: const EdgeInsets.only(left: 26),
                title: Text('${s.dayName} · ${s.startTime.substring(0, 5)} – '
                    '${s.endTime.substring(0, 5)}',
                    style: const TextStyle(fontSize: 12.5)),
                subtitle: s.label != null
                    ? Text(s.label!, style: const TextStyle(fontSize: 11))
                    : null,
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline, size: 18,
                      color: HelmPalette.crimson500),
                  onPressed: () async {
                    final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
                        connectCtx(ref);
                    await ctx.repo.deleteAvailability(s.id, ctx.myId);
                    _load(silent: true);
                  },
                ),
              )),
          Padding(
            padding: const EdgeInsets.only(left: 26, top: 4),
            child: OutlinedButton.icon(
              onPressed: () {
                final ({ConnectRepository repo, String myId, String? tenantId}) ctx =
                    connectCtx(ref);
                showAvailabilitySlotSheet(context, ctx.repo, ctx.myId,
                    onSaved: () => _load(silent: true));
              },
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Ajouter un créneau', style: TextStyle(fontSize: 12.5)),
            ),
          ),
        ],
        const Divider(height: 22),
        // ── Sécurité — double authentification ──
        InkWell(
          onTap: () => setState(() => _expanded2fa = !_expanded2fa),
          child: Row(
            children: <Widget>[
              Icon(Icons.shield_outlined, size: 18,
                  color: twoFaEnabled ? HelmPalette.emerald : HelmPalette.graphite500),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Sécurité — double authentification',
                    style: const TextStyle(fontSize: 13.5,
                        fontWeight: FontWeight.w700)),
              ),
              Icon(_expanded2fa ? Icons.expand_less : Icons.expand_more, size: 20),
            ],
          ),
        ),
        if (_expanded2fa)
          Padding(
            padding: const EdgeInsets.only(left: 26, top: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(twoFaEnabled
                        ? '2FA activée (TOTP) — codes de secours gérés sur le web'
                        : '2FA non activée — activez-la depuis votre profil web '
                            '(setup QR + code à 6 chiffres)',
                    style: const TextStyle(fontSize: 12.5,
                        color: HelmPalette.graphite500, height: 1.5)),
              ],
            ),
          ),
      ],
    );
  }
}
