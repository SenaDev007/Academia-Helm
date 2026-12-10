import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'connect_repository.dart';
import '../../../core/models/models.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Helm Connect — réplique du cœur de `WhatsAppChat.tsx` (web).
//   • Liste des conversations (DIRECT/GROUP) : avatar initiales, aperçu du
//     dernier message, heure, badge de messages non lus
//   • Vue conversation : bulles envoyées/reçues, noms en groupe, envoi texte
//     avec affichage optimiste, polling 5 s (le temps réel WebSocket du web
//     est remplacé par un polling léger)
// Le chat EST le module (« Communiquez. Collaborez. Restez connectés. »).
// ═══════════════════════════════════════════════════════════════════════════

class ConnectModuleScreen extends ConsumerStatefulWidget {
  const ConnectModuleScreen({super.key});

  @override
  ConsumerState<ConnectModuleScreen> createState() => _ConnectModuleScreenState();
}

class _ConnectModuleScreenState extends ConsumerState<ConnectModuleScreen> {
  ConnectRepository? _repo;
  String? _myId;
  List<ConnectConversation> _conversations = const <ConnectConversation>[];
  bool _loading = true;
  String _search = '';
  // Conversation ouverte (null = liste)
  ConnectConversation? _openConv;
  List<ConnectMessage> _messages = const <ConnectMessage>[];
  bool _loadingMsgs = false;
  Timer? _poll;
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    final UserModel? user = ref.read(authControllerProvider).user;
    _myId = user?.id;
    _loadConversations();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadConversations({bool silent = false}) async {
    if (_myId == null || _myId!.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    if (!silent) setState(() => _loading = true);
    _repo ??= ConnectRepository(ref.read(apiClientProvider).dio);
    final List<ConnectConversation> list =
        await _repo!.conversations(_myId!);
    if (!mounted) return;
    setState(() {
      _conversations = list;
      _loading = false;
    });
    // Rafraîchir la conversation ouverte en même temps.
    if (_openConv != null) {
      final ConnectConversation? fresh = list
          .where((ConnectConversation c) => c.id == _openConv!.id)
          .firstOrNull;
      if (fresh != null) _openConv = fresh;
    }
  }

  Future<void> _openConversation(ConnectConversation conv) async {
    _poll?.cancel();
    setState(() {
      _openConv = conv;
      _loadingMsgs = true;
      _messages = const <ConnectMessage>[];
    });
    await _loadMessages();
    // ⭐ FIX 2026-12-11 — remise à zéro des non-lus : même comportement que
    //    le web (POST mark-read à l'ouverture du fil), sinon les badges de
    //    la liste ne se remettent jamais à zéro.
    if (_myId != null) {
      await _repo!.markRead(conv.id, _myId!);
      _loadConversations(silent: true);
    }
    // Polling 5 s — équivalent mobile du polling de secours du web.
    _poll = Timer.periodic(const Duration(seconds: 5),
        (Timer _) => _loadMessages(silent: true));
  }

  Future<void> _loadMessages({bool silent = false}) async {
    final ConnectConversation? conv = _openConv;
    if (conv == null || _myId == null) return;
    if (!silent && mounted) setState(() => _loadingMsgs = true);
    final List<ConnectMessage> list = await _repo!.messages(conv.id, _myId!);
    if (!mounted || _openConv?.id != conv.id) return;
    setState(() {
      _messages = list;
      _loadingMsgs = false;
    });
  }

  Future<void> _send() async {
    final String text = _input.text.trim();
    final ConnectConversation? conv = _openConv;
    if (text.isEmpty || conv == null || _myId == null || _sending) return;
    setState(() {
      _sending = true;
      // Affichage optimiste (comme le web : message local « pending »).
      _messages = <ConnectMessage>[
        ..._messages,
        ConnectMessage(
          id: 'local-${DateTime.now().millisecondsSinceEpoch}',
          senderId: _myId!,
          type: 'TEXT',
          content: text,
          createdAt: DateTime.now().toIso8601String(),
          senderFirstName:
              ref.read(authControllerProvider).user?.firstName,
          senderLastName: ref.read(authControllerProvider).user?.lastName,
        ),
      ];
    });
    _input.clear();
    _scrollToBottom();
    final ConnectMessage? sent =
        await _repo!.sendText(conv.id, _myId!, text);
    if (!mounted) return;
    setState(() => _sending = false);
    await _loadMessages(silent: true);
    _loadConversations(silent: true);
    _scrollToBottom();
    if (sent == null) {
      // Échec réseau : le message optimiste reste affiché jusqu'au prochain
      // refresh (le web garde aussi le pending en file d'attente).
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Envoi en attente — vérifiez la connexion')),
        );
      }
    }
  }

  void _scrollToBottom() {
    if (!_scroll.hasClients) return;
    Future<void>.delayed(const Duration(milliseconds: 120), () {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _backToList() {
    _poll?.cancel();
    setState(() => _openConv = null);
    _loadConversations(silent: true);
  }

  @override
  Widget build(BuildContext context) {
    if (_openConv != null) return _ConversationView(this);
    return _ConversationList(this);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Liste des conversations.
// ─────────────────────────────────────────────────────────────────────────────
class _ConversationList extends StatelessWidget {
  const _ConversationList(this.parent);

  final _ConnectModuleScreenState parent;

  List<ConnectConversation> get _filtered {
    final String q = parent._search.trim().toLowerCase();
    if (q.isEmpty) return parent._conversations;
    return parent._conversations
        .where((ConnectConversation c) =>
            c.titleFor(parent._myId ?? '').toLowerCase().contains(q) ||
            (c.lastMessagePreview ?? '').toLowerCase().contains(q))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final int totalUnread = parent._conversations
        .fold(0, (int n, ConnectConversation c) => n + c.unreadCount);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'Helm Connect',
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                'Communiquez. Collaborez. Restez connectés. — '
                '${parent._conversations.length} conversation(s)'
                '${totalUnread > 0 ? ' · $totalUnread non lu(s)' : ''}',
                style: const TextStyle(
                    fontSize: 11.5, color: HelmPalette.graphite500),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            onChanged: (String v) => parent.setState(() => parent._search = v),
            decoration: InputDecoration(
              hintText: 'Rechercher une conversation…',
              prefixIcon: const Icon(Icons.search, size: 19),
              isDense: true,
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14, vertical: 11),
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
        ),
        const SizedBox(height: 12),
        Expanded(
          child: parent._loading
              ? ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  children: <Widget>[
                    for (int i = 0; i < 7; i++) ...<Widget>[
                      const ShimmerBox(
                          width: double.infinity, height: 64, radius: 12),
                      const SizedBox(height: 8),
                    ],
                  ],
                )
              : RefreshIndicator(
                  onRefresh: () => parent._loadConversations(),
                  child: _filtered.isEmpty
                      ? ListView(
                          padding:
                              const EdgeInsets.fromLTRB(16, 8, 16, 24),
                          children: const <Widget>[
                            ConnectEmptyState(
                              message:
                                  'Aucune conversation. Ouvrez une conversation '
                                  'depuis la version web — elle apparaîtra ici.',
                            ),
                          ],
                        )
                      : ListView.builder(
                          padding:
                              const EdgeInsets.fromLTRB(16, 0, 16, 24),
                          itemCount: _filtered.length,
                          itemBuilder: (BuildContext context, int i) =>
                              _ConversationTile(
                            parent: parent,
                            conv: _filtered[i],
                          ),
                        ),
                ),
        ),
      ],
    );
  }
}

class _ConversationTile extends StatelessWidget {
  const _ConversationTile({required this.parent, required this.conv});

  final _ConnectModuleScreenState parent;
  final ConnectConversation conv;

  @override
  Widget build(BuildContext context) {
    final String title = conv.titleFor(parent._myId ?? '');
    final bool mine =
        conv.lastMessageSenderId == parent._myId;
    final String preview = conv.lastMessagePreview ?? '—';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: conv.unreadCount > 0
              ? HelmPalette.navy700.withValues(alpha: 0.45)
              : HelmPalette.borderLight,
        ),
      ),
      child: ListTile(
        onTap: () => parent._openConversation(conv),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        leading: ConvAvatar(title: title, isGroup: conv.isGroup),
        title: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                title,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite900,
                ),
              ),
            ),
            Text(
              connectTime(conv.lastMessageAt),
              style: const TextStyle(
                  fontSize: 9.5, color: HelmPalette.graphite500),
            ),
          ],
        ),
        subtitle: Row(
          children: <Widget>[
            if (conv.isGroup && mine) ...<Widget>[
              const Text(
                'Vous : ',
                style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite700),
              ),
            ],
            Expanded(
              child: Text(
                preview,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 11, color: HelmPalette.graphite500),
              ),
            ),
            if (conv.unreadCount > 0) ...<Widget>[
              const SizedBox(width: 6),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: HelmPalette.navy700,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${conv.unreadCount}',
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Vue conversation ouverte.
// ─────────────────────────────────────────────────────────────────────────────
class _ConversationView extends StatelessWidget {
  const _ConversationView(this.parent);

  final _ConnectModuleScreenState parent;

  @override
  Widget build(BuildContext context) {
    final ConnectConversation conv = parent._openConv!;
    final String title = conv.titleFor(parent._myId ?? '');
    final int onlineCount = conv.participants.length;
    return Column(
      children: <Widget>[
        // ── Barre supérieure de conversation ──
        Container(
          padding:
              const EdgeInsets.fromLTRB(8, 10, 12, 10),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(
              bottom: BorderSide(color: HelmPalette.borderLight),
            ),
          ),
          child: Row(
            children: <Widget>[
              IconButton(
                icon: const Icon(Icons.arrow_back,
                    size: 20, color: HelmPalette.graphite700),
                onPressed: parent._backToList,
              ),
              ConvAvatar(title: title, isGroup: conv.isGroup, size: 34),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite900,
                      ),
                    ),
                    Text(
                      conv.isGroup
                          ? '$onlineCount participant(s)'
                          : 'Conversation directe',
                      style: const TextStyle(
                          fontSize: 9.5, color: HelmPalette.graphite500),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.refresh, size: 18),
                onPressed: () => parent._loadMessages(),
              ),
            ],
          ),
        ),

        // ── Messages ──
        Expanded(
          child: parent._loadingMsgs && parent._messages.isEmpty
              ? ListView(
                  padding: const EdgeInsets.all(16),
                  children: <Widget>[
                    for (int i = 0; i < 6; i++) ...<Widget>[
                      const ShimmerBox(width: 220, height: 42, radius: 14),
                      const SizedBox(height: 10),
                    ],
                  ],
                )
              : parent._messages.isEmpty
                  ? const Center(
                      child: ConnectEmptyState(
                        message: 'Aucun message. Écrivez le premier !',
                        icon: Icons.chat_bubble_outline,
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: () => parent._loadMessages(),
                      child: ListView.builder(
                        controller: parent._scroll,
                        reverse: true,
                        padding: const EdgeInsets.all(14),
                        // reverse: la liste est affichée du bas (plus récent)
                        // vers le haut — on itère donc du dernier au premier.
                        itemCount: parent._messages.length,
                        itemBuilder: (BuildContext context, int i) {
                          final ConnectMessage m =
                              parent._messages[parent._messages.length - 1 - i];
                          return _MessageBubble(
                            message: m,
                            mine: m.senderId == parent._myId,
                            showSender: conv.isGroup,
                          );
                        },
                      ),
                    ),
        ),

        // ── Champ de saisie ──
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: HelmPalette.borderLight)),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: parent._input,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => parent._send(),
                  decoration: InputDecoration(
                    hintText: 'Écrire un message…',
                    isDense: true,
                    filled: true,
                    fillColor: const Color(0xFFF8FAFC),
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(22),
                      borderSide: BorderSide(color: HelmPalette.borderLight),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(22),
                      borderSide: BorderSide(color: HelmPalette.borderLight),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // ⭐ FIX 2026-12-11 — bouton d'envoi CLIQUABLE : avant, un
              //    CircleAvatar sans zone tactile — l'envoi ne passait que
              //    par la touche « envoyer » du clavier (onSubmitted), le
              //    bouton à l'écran était mort.
              GestureDetector(
                onTap: parent._sending ? null : parent._send,
                child: CircleAvatar(
                  radius: 21,
                  backgroundColor: HelmPalette.navySite,
                  child: parent._sending
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.send,
                          size: 17, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Bulle de message — alignée à droite pour mes messages (fond navy), à
/// gauche pour les autres (fond gris clair), comme le web.
class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.mine,
    required this.showSender,
  });

  final ConnectMessage message;
  final bool mine;
  final bool showSender;

  @override
  Widget build(BuildContext context) {
    final bool isLocal = message.id.startsWith('local-');
    if (message.isDeleted) {
      return Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 3),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(14),
          ),
          child: const Text(
            'Message supprimé',
            style: TextStyle(
                fontSize: 11,
                fontStyle: FontStyle.italic,
                color: HelmPalette.graphite500),
          ),
        ),
      );
    }
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.fromLTRB(11, 7, 11, 6),
        constraints: const BoxConstraints(maxWidth: 300),
        decoration: BoxDecoration(
          color: mine ? HelmPalette.navySite : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(14),
            topRight: const Radius.circular(14),
            bottomLeft: Radius.circular(mine ? 14 : 4),
            bottomRight: Radius.circular(mine ? 4 : 14),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (!mine && showSender && message.senderName.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(
                  message.senderName,
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w900,
                    color: HelmPalette.navy700,
                  ),
                ),
              ),
            Text(
              message.content ??
                  (message.attachmentName ?? message.type.toLowerCase()),
              style: TextStyle(
                fontSize: 12,
                height: 1.35,
                color: mine ? Colors.white : HelmPalette.graphite900,
              ),
            ),
            const SizedBox(height: 2),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  connectTime(message.createdAt),
                  style: TextStyle(
                    fontSize: 8.5,
                    color: mine
                        ? Colors.white.withValues(alpha: 0.7)
                        : HelmPalette.graphite500,
                  ),
                ),
                if (mine) ...<Widget>[
                  const SizedBox(width: 4),
                  Icon(
                    isLocal ? Icons.schedule : Icons.done_all,
                    size: 11,
                    color: Colors.white.withValues(alpha: 0.8),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Widgets partagés du module.
// ─────────────────────────────────────────────────────────────────────────────

/// Initiales d'un titre (1-2 lettres, comme UserModel.initials du projet).
String _initialsOf(String title) {
  final String clean = title.trim();
  if (clean.isEmpty) return 'HC';
  final List<String> parts = clean.split(RegExp(r'\s+'));
  if (parts.length >= 2) {
    return (parts[0][0] + parts[1][0]).toUpperCase();
  }
  return clean.length >= 2
      ? clean.substring(0, 2).toUpperCase()
      : clean.toUpperCase();
}

/// Avatar à initiales — rond bleu nuit (groupes) ou bleu (direct).
class ConvAvatar extends StatelessWidget {
  const ConvAvatar({super.key, required this.title, required this.isGroup, this.size = 44});

  final String title;
  final bool isGroup;
  final double size;

  @override
  Widget build(BuildContext context) {
    final String initials = _initialsOf(title);
    return CircleAvatar(
      radius: size / 2,
      backgroundColor:
          isGroup ? HelmPalette.navySite : HelmPalette.navy700,
      child: Text(
        initials,
        style: TextStyle(
          fontSize: size * 0.34,
          fontWeight: FontWeight.w900,
          color: Colors.white,
        ),
      ),
    );
  }
}

/// Heure FR courte (HH:mm) depuis un ISO — « aujourd'hui » en clair.
String connectTime(String? iso) {
  if (iso == null || iso.isEmpty) return '';
  final DateTime? d = DateTime.tryParse(iso);
  if (d == null) return '';
  final DateTime now = DateTime.now();
  final bool today =
      d.year == now.year && d.month == now.month && d.day == now.day;
  final String hhmm =
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  if (today) return hhmm;
  final bool yesterday = now.difference(d).inDays == 1;
  if (yesterday) return 'hier';
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';
}

/// État vide Helm Connect.
class ConnectEmptyState extends StatelessWidget {
  const ConnectEmptyState({super.key, required this.message, this.icon = Icons.chat_bubble_outline});

  final String message;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.10)),
      ),
      child: Column(
        children: <Widget>[
          Icon(icon, size: 30, color: HelmPalette.borderInput),
          const SizedBox(height: 10),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12.5,
              color: HelmPalette.graphite500,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}
