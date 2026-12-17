import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'connect_crypto.dart';
import 'connect_dialogs.dart';
import 'connect_repository.dart';
import 'connect_rich_text.dart';

// ═══════════════════════════════════════════════════════════════════════════
// VUE CONVERSATION — miroir de la vue chat du web (`WhatsAppChat.tsx`) :
//   • séparateurs de dates, bulles envoyées/reçues, noms en groupe
//   • accusés de réception ✓ (envoyé) / ✓✓ gris (livré) / ✓✓ bleu (lu)
//   • messages épinglés (bandeau), réponse, édition, réactions, sondages
//   • pièces jointes IMAGE/DOCUMENT/GIF/STICKER, messages programmés
//   • indicateur « en train d'écrire », présence, mode lent
//   • appels audio/vidéo (démarrage via /chat/conversations/:id/call)
// Le temps réel WebSocket du web est remplacé par un polling 5 s léger.
// ═══════════════════════════════════════════════════════════════════════════

// ─── Formatage horaires (miroir connectTime du web) ─────────────────────────
// ⚠️ Sans initializeDateFormatting : noms français MANUELS (intl sans locale
//    initialisée lèverait LocaleDataException au runtime).

final DateFormat _hm = DateFormat('HH:mm');

const List<String> _frDays = <String>[
  'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche',
];

const List<String> _frMonths = <String>[
  'janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin',
  'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.',
];

String connectMsgTime(String? iso) {
  if (iso == null || iso.isEmpty) return '';
  try {
    final DateTime d = DateTime.parse(iso).toLocal();
    return _hm.format(d);
  } catch (_) {
    return '';
  }
}

String connectListTime(String? iso) {
  if (iso == null || iso.isEmpty) return '';
  try {
    final DateTime d = DateTime.parse(iso).toLocal();
    final DateTime now = DateTime.now();
    final DateTime today = DateTime(now.year, now.month, now.day);
    final DateTime day = DateTime(d.year, d.month, d.day);
    final int diff = today.difference(day).inDays;
    if (diff == 0) return _hm.format(d);
    if (diff == 1) return 'hier';
    if (diff < 7) return _frDays[d.weekday - 1].substring(0, 3);
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';
  } catch (_) {
    return '';
  }
}

String connectDateSeparator(String? iso) {
  if (iso == null || iso.isEmpty) return '';
  try {
    final DateTime d = DateTime.parse(iso).toLocal();
    final DateTime now = DateTime.now();
    final DateTime today = DateTime(now.year, now.month, now.day);
    final DateTime day = DateTime(d.year, d.month, d.day);
    final int diff = today.difference(day).inDays;
    if (diff == 0) return "Aujourd'hui";
    if (diff == 1) return 'Hier';
    return '${d.day} ${_frMonths[d.month - 1]} ${d.year}';
  } catch (_) {
    return '';
  }
}

// ─── Commandes slash (miroir parseSlashCommand web :681 + HELM_COMMANDS) ─────

enum _SlashSpecial { poll, announce, clear }

class _SlashResult {
  const _SlashResult({this.content, required this.isCommand, this.special});
  final String? content;
  final bool isCommand;
  final _SlashSpecial? special;
}

String _slashEscapeHtml(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');

const String _kShrug = '¯\\_(ツ)_/¯';
const String _kTableflip = '(╯°□°)╯︵ ┻━┻';
const String _kUnflip = '┬─┬ ノ( ゜-゜ノ)';
const String _kLenny = '( ͡° ͜ʖ ͡°)';

_SlashResult _parseSlashCommand(String input) {
  final String text = input.trim();
  if (!text.startsWith('/')) {
    return const _SlashResult(isCommand: false);
  }
  final int spaceIdx = text.indexOf(' ');
  final String cmd =
      (spaceIdx == -1 ? text : text.substring(0, spaceIdx)).toLowerCase();
  final String arg =
      spaceIdx == -1 ? '' : text.substring(spaceIdx + 1).trim();
  switch (cmd) {
    case '/me':
      return _SlashResult(
          isCommand: true,
          content: arg.isEmpty
              ? '<i>fait quelque chose</i>'
              : '<i>${_slashEscapeHtml(arg)}</i>');
    case '/shrug':
      return _SlashResult(
          isCommand: true,
          content: arg.isEmpty
              ? _kShrug
              : '${_slashEscapeHtml(arg)} $_kShrug');
    case '/tableflip':
      return _SlashResult(
          isCommand: true,
          content: arg.isEmpty
              ? _kTableflip
              : '${_slashEscapeHtml(arg)} $_kTableflip');
    case '/unflip':
      return _SlashResult(
          isCommand: true,
          content: arg.isEmpty
              ? _kUnflip
              : '${_slashEscapeHtml(arg)} $_kUnflip');
    case '/lenny':
      return _SlashResult(
          isCommand: true,
          content: arg.isEmpty
              ? _kLenny
              : '${_slashEscapeHtml(arg)} $_kLenny');
    case '/spoiler':
      return _SlashResult(
          isCommand: true, content: '||${_slashEscapeHtml(arg)}||');
    case '/code':
      return _SlashResult(
          isCommand: true, content: '`${_slashEscapeHtml(arg)}`');
    case '/poll':
      return const _SlashResult(isCommand: true, special: _SlashSpecial.poll);
    case '/announce':
      return const _SlashResult(
          isCommand: true, special: _SlashSpecial.announce);
    case '/clear':
      return const _SlashResult(isCommand: true, special: _SlashSpecial.clear);
    case '/help':
      return const _SlashResult(isCommand: true, content: _kSlashHelp);
    default:
      // Commande inconnue → texte brut (comme Discord et le web).
      return const _SlashResult(isCommand: false);
  }
}

const String _kSlashHelp = '🎬 /me fait un signe — Action à la 3e personne (italique)\n'
    '🤷 /shrug ou /shrug bah — Ajoute ¯\\_(ツ)_/¯\n'
    '💥 /tableflip ou /tableflip non! — Ajoute (╯°□°)╯︵ ┻━┻\n'
    '🧘 /unflip — Ajoute ┬─┬ ノ( ゜-゜ノ)\n'
    '😏 /lenny — Ajoute ( ͡° ͜ʖ ͡°)\n'
    '🎭 /spoiler La fin du film — Wrap le texte en spoiler ||...||\n'
    '💻 /code const x = 42 — Wrap le texte en `code inline`\n'
    '📊 /poll Quelle date vous convient ? — Créer un sondage\n'
    '📢 /announce Message important — Publier une annonce officielle\n'
    '🧹 /clear — Vider l\'écran de chat (local)\n'
    '❓ /help — Affiche l\'aide des commandes';

// ─── Vue conversation ────────────────────────────────────────────────────────

class ConnectChatView extends ConsumerStatefulWidget {
  const ConnectChatView({
    super.key,
    required this.repo,
    required this.myId,
    required this.conversation,
    required this.onBack,
    required this.onConversationsChanged,
  });

  final ConnectRepository repo;
  final String myId;
  final ConnectConversation conversation;
  final VoidCallback onBack;
  final VoidCallback onConversationsChanged;

  @override
  ConsumerState<ConnectChatView> createState() => _ConnectChatViewState();
}

class _ConnectChatViewState extends ConsumerState<ConnectChatView> {
  late ConnectConversation _conv;
  List<ConnectMessage> _messages = const <ConnectMessage>[];
  List<ConnectMessage> _pinned = const <ConnectMessage>[];
  bool _loading = true;
  Timer? _poll;
  Timer? _typingPoll;
  Timer? _presenceTimer;
  List<String> _typingIds = const <String>[];
  Set<String> _onlineIds = const <String>{};

  // ⭐ E2EE (miroir crypto.ts / WhatsAppChat.tsx:2240-2298) — messages
  // « E2E:… » déchiffrés à l'affichage, envoi chiffré en DIRECT.
  final Map<String, String> _decrypted = <String, String>{};
  String? _otherPublicKey;
  bool _e2eAvailable = false;
  bool _keysGenerating = false;

  // Composer
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final FocusNode _focus = FocusNode();
  bool _sending = false;
  bool _showEmoji = false;
  ConnectMessage? _replyTo;
  ConnectMessage? _editing;
  bool _typingNotified = false;
  Timer? _typingReset;

  bool get _isModerator =>
      _conv.roleFor(widget.myId) == 'ADMIN' ||
      _conv.roleFor(widget.myId) == 'MODERATOR';
  bool get _isAdmin => _conv.roleFor(widget.myId) == 'ADMIN';

  @override
  void initState() {
    super.initState();
    _conv = widget.conversation;
    _load();
    _initE2E();
    _poll = Timer.periodic(const Duration(seconds: 5), (Timer _) => _load(silent: true));
    _typingPoll = Timer.periodic(const Duration(seconds: 4), (Timer _) => _pollTyping());
    _presenceTimer = Timer.periodic(const Duration(seconds: 30), (Timer _) {
      widget.repo.updatePresence(widget.myId);
      _pollPresence();
    });
    widget.repo.updatePresence(widget.myId);
    _pollPresence();
    _loadPinned();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _typingPoll?.cancel();
    _presenceTimer?.cancel();
    _typingReset?.cancel();
    widget.repo.setTyping(_conv.id, widget.myId, false);
    _input.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent && mounted) setState(() => _loading = true);
    final List<ConnectMessage> list =
        await widget.repo.messages(_conv.id, widget.myId);
    if (!mounted) return;
    setState(() {
      _messages = list;
      _loading = false;
    });
    _scrollToBottom();
    _decryptPending();
  }

  // ─── E2EE — clés, déchiffrement, envoi chiffré ───────────────────────────

  /// Charge/génère la paire de clés (une seule fois par appareil), publie la
  /// clé publique si nouvelle, puis récupère la clé de l'autre participant
  /// et déchiffre les messages en attente — miroir du montage web.
  Future<void> _initE2E() async {
    if (mounted) setState(() => _keysGenerating = true);
    try {
      final bool generated = await ConnectCrypto.i.ensureKeys();
      if (generated) {
        final String? pub = ConnectCrypto.i.publicKeyBase64;
        if (pub != null && pub.isNotEmpty) {
          await widget.repo.publishPublicKey(widget.myId, pub);
        }
      }
    } catch (_) {
      // Sans clés : les messages chiffrés restent masqués « 🔒 ».
    }
    if (!mounted) return;
    setState(() => _keysGenerating = false);
    await _refreshOtherKey();
    await _decryptPending();
  }

  /// Clé publique de l'autre participant (conversation DIRECTE uniquement,
  /// comme le web : les groupes restent en clair).
  Future<void> _refreshOtherKey() async {
    if (_conv.type != 'DIRECT') {
      _otherPublicKey = null;
      _e2eAvailable = false;
      return;
    }
    final List<String> others = _conv.participants
        .map((ConnectParticipant p) => p.userId)
        .where((String id) => id != widget.myId)
        .toList();
    if (others.isEmpty) return;
    final Map<String, String> keys = await widget.repo.publicKeys(others);
    if (!mounted) return;
    setState(() {
      _otherPublicKey = keys[others.first];
      _e2eAvailable =
          ConnectCrypto.i.hasPrivateKey && _otherPublicKey != null;
    });
  }

  /// Déchiffre les messages « E2E:… » affichés (lot en isolate) : mes
  /// propres messages passent d'abord par la copie en clair locale (miroir
  /// du cache offline web), les autres par la clé privée de l'appareil.
  Future<void> _decryptPending() async {
    final List<ConnectMessage> encrypted = _messages
        .where((ConnectMessage m) =>
            !m.isLocal && ConnectCrypto.i.isEncrypted(m.content))
        .toList();
    if (encrypted.isEmpty) return;

    final Map<String, String> results = <String, String>{};
    final Map<String, String> sentCache = await _loadSentCache();
    final List<ConnectMessage> toDecrypt = <ConnectMessage>[];
    for (final ConnectMessage m in encrypted) {
      final String? plain = sentCache[m.id];
      if (plain != null && plain.isNotEmpty) {
        results[m.id] = plain;
      } else {
        toDecrypt.add(m);
      }
    }
    if (toDecrypt.isNotEmpty) {
      final List<String?> decrypted = await ConnectCrypto.i.decryptMany(
          toDecrypt.map((ConnectMessage m) => m.content!).toList());
      for (int j = 0; j < toDecrypt.length; j++) {
        final ConnectMessage m = toDecrypt[j];
        final String? plain = j < decrypted.length ? decrypted[j] : null;
        if (plain != null && plain.isNotEmpty) {
          results[m.id] = plain;
        } else {
          results[m.id] = ConnectCrypto.i.hasPrivateKey
              ? '🔒 Message chiffré (déchiffrement impossible)'
              : '🔒 Message chiffré (clé privée manquante)';
        }
      }
    }
    // Ne conserver que les entrées toujours visibles.
    _decrypted.removeWhere(
        (String k, String _) => !_messages.any((ConnectMessage m) => m.id == k));
    _decrypted.addAll(results);
    if (mounted && results.isNotEmpty) {
      setState(() {});
    }
  }

  /// Copie en clair locale de MES messages chiffrés (miroir du cache offline
  /// web : la clé est l'id serveur du message envoyé).
  Future<Map<String, String>> _loadSentCache() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? raw =
          prefs.getString('helm_connect_sent_plain_${widget.myId}');
      if (raw == null || raw.isEmpty) return const <String, String>{};
      final dynamic decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final Map<String, String> out = <String, String>{};
        decoded.forEach((String k, dynamic v) {
          if (v is String && v.isNotEmpty) out[k] = v;
        });
        return out;
      }
    } catch (_) {}
    return const <String, String>{};
  }

  Future<void> _rememberSentPlain(String msgId, String plain) async {
    if (msgId.isEmpty || plain.isEmpty) return;
    try {
      final Map<String, String> cache = await _loadSentCache();
      cache[msgId] = plain;
      // Plafond : les 300 derniers (insertion ordonnée → FIFO).
      while (cache.length > 300) {
        cache.remove(cache.keys.first);
      }
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          'helm_connect_sent_plain_${widget.myId}', jsonEncode(cache));
    } catch (_) {}
  }

  Future<void> _loadPinned() async {
    final List<ConnectPinnedItem> pinned =
        await widget.repo.conversationPinned(_conv.id, widget.myId);
    if (!mounted) return;
    setState(() {
      _pinned = pinned
          .map((ConnectPinnedItem p) => ConnectMessage(
                id: p.messageId,
                senderId: '',
                type: 'TEXT',
                content: p.content,
                senderFirstName: p.senderName,
                isPinned: true,
              ))
          .toList();
    });
  }

  Future<void> _pollTyping() async {
    final List<String> ids = await widget.repo.typingUsers(_conv.id);
    final List<String> others = ids.where((String id) => id != widget.myId).toList();
    if (mounted && others.join(',') != _typingIds.join(',')) {
      setState(() => _typingIds = others);
    }
  }

  Future<void> _pollPresence() async {
    final List<String> participantIds =
        _conv.participants.map((ConnectParticipant p) => p.userId).toList();
    final List<String> online = await widget.repo.presence(participantIds);
    if (mounted) setState(() => _onlineIds = online.toSet());
  }

  void _scrollToBottom() {
    if (!_scroll.hasClients) return;
    Future<void>.delayed(const Duration(milliseconds: 120), () {
      if (_scroll.hasClients && mounted) {
        _scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _notifyTyping(String v) {
    if (!_typingNotified && v.trim().isNotEmpty) {
      _typingNotified = true;
      widget.repo.setTyping(_conv.id, widget.myId, true);
    }
    _typingReset?.cancel();
    _typingReset = Timer(const Duration(seconds: 3), () {
      if (_typingNotified) {
        _typingNotified = false;
        widget.repo.setTyping(_conv.id, widget.myId, false);
      }
    });
  }

  Future<void> _send() async {
    final String text = _input.text.trim();
    if (text.isEmpty || _sending) return;

    // ⭐ Commandes slash (miroir parseSlashCommand web :681) — /me, /shrug,
    //    /tableflip, /unflip, /lenny, /spoiler, /code, /poll, /announce,
    //    /clear, /help. Les inconnues partent en texte brut (comme Discord).
    final _SlashResult parsed = _parseSlashCommand(text);
    if (parsed.special == _SlashSpecial.poll) {
      _input.clear();
      setState(() => _replyTo = null);
      if (mounted) {
        await showPollComposer(context, ref, widget.repo, widget.myId,
            _conv.id, onCreated: () => _load(silent: true));
      }
      return;
    }
    if (parsed.special == _SlashSpecial.announce) {
      _input.clear();
      setState(() => _replyTo = null);
      if (mounted) {
        await showAnnouncementComposer(context, ref, widget.repo, widget.myId,
            onCreated: () => _load(silent: true));
      }
      return;
    }
    if (parsed.special == _SlashSpecial.clear) {
      _input.clear();
      setState(() {
        _replyTo = null;
        _messages = const <ConnectMessage>[];
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Messages effacés'),
            behavior: SnackBarBehavior.floating));
      }
      return;
    }
    final String content = parsed.isCommand ? parsed.content! : text;

    if (_editing != null) {
      final ConnectMessage target = _editing!;
      setState(() => _editing = null);
      _input.clear();
      // ⭐ Édition — re-chiffrement destinataire comme le web (l'édition
      //    suit le même chemin E2EE que handleSendText).
      String toSend = content;
      if (_e2eAvailable &&
          _otherPublicKey != null &&
          content.length < 400) {
        toSend = await ConnectCrypto.i.encryptMessage(content, _otherPublicKey);
      }
      await widget.repo.editMessage(target.id, widget.myId, toSend);
      await _load(silent: true);
      return;
    }
    // Capturer la référence AVANT l'effacement optimiste.
    final ConnectMessage? replyTo = _replyTo;
    setState(() => _sending = true);
    // Affichage optimiste (comme le web : message local « pending ») — la
    // copie locale reste EN CLAIR (miroir du cache offline web).
    final String localId = 'local-${DateTime.now().millisecondsSinceEpoch}';
    setState(() {
      _messages = <ConnectMessage>[
        ..._messages,
        ConnectMessage(
          id: localId,
          conversationId: _conv.id,
          senderId: widget.myId,
          type: 'TEXT',
          content: content,
          createdAt: DateTime.now().toIso8601String(),
          replyToId: replyTo?.id,
          replyToContent: replyTo?.content,
          replyToSenderName: replyTo?.senderName,
          senderFirstName:
              ref.read(authControllerProvider).user?.firstName,
          senderLastName:
              ref.read(authControllerProvider).user?.lastName,
        ),
      ];
      _replyTo = null;
    });
    _input.clear();
    _scrollToBottom();

    // ⭐ E2EE — chiffrement DESTINATAIRE en conversation DIRECTE (clés des
    //    deux côtés, < 400 caractères) ; repli clair silencieux comme le web.
    String contentToSend = content;
    if (_e2eAvailable &&
        _otherPublicKey != null &&
        content.length < 400) {
      contentToSend =
          await ConnectCrypto.i.encryptMessage(content, _otherPublicKey);
    }
    final ConnectMessage? sent = await widget.repo.sendText(
        _conv.id, widget.myId, contentToSend,
        replyToId: replyTo?.id);
    if (sent != null && sent.id.isNotEmpty && contentToSend != content) {
      await _rememberSentPlain(sent.id, content);
    }
    setState(() => _sending = false);
    await _load(silent: true);
    widget.onConversationsChanged();
    _scrollToBottom();
  }

  Future<void> _sendAttachment(ConnectAttachChoice choice) async {
    if (choice == ConnectAttachChoice.poll) {
      if (!mounted) return;
      await showPollComposer(context, ref, widget.repo, widget.myId, _conv.id,
          onCreated: () => _load(silent: true));
      return;
    }
    if (choice == ConnectAttachChoice.schedule) {
      if (!mounted) return;
      await showScheduleSheet(context, widget.repo, widget.myId, _conv.id,
          onCreated: () => _load(silent: true));
      return;
    }
    if (choice == ConnectAttachChoice.gif) {
      final String? url = await showGifPicker(context, widget.repo);
      if (url != null) {
        await widget.repo.sendText(_conv.id, widget.myId, url);
        await _load(silent: true);
        widget.onConversationsChanged();
      }
      return;
    }
    if (choice == ConnectAttachChoice.sticker) {
      final String? url = await showStickerPicker(context, widget.repo);
      if (url != null) {
        await widget.repo.sendSticker(_conv.id, widget.myId, url);
        await _load(silent: true);
      }
      return;
    }
    final ({List<int> bytes, String name, String mime})? picked =
        await pickAttachment(image: choice == ConnectAttachChoice.photo);
    if (picked == null) return;
    final String type = choice == ConnectAttachChoice.photo ? 'IMAGE' : 'DOCUMENT';
    final String localId = 'local-${DateTime.now().millisecondsSinceEpoch}';
    setState(() {
      _messages = <ConnectMessage>[
        ..._messages,
        ConnectMessage(
          id: localId,
          conversationId: _conv.id,
          senderId: widget.myId,
          type: type,
          content: _input.text.trim().isEmpty ? null : _input.text.trim(),
          attachmentName: picked.name,
          createdAt: DateTime.now().toIso8601String(),
          senderFirstName: ref.read(authControllerProvider).user?.firstName,
          senderLastName: ref.read(authControllerProvider).user?.lastName,
        ),
      ];
    });
    _input.clear();
    _scrollToBottom();
    await widget.repo.sendAttachment(
      _conv.id,
      widget.myId,
      type,
      bytes: picked.bytes,
      filename: picked.name,
      mimeType: picked.mime,
    );
    await _load(silent: true);
    widget.onConversationsChanged();
    _scrollToBottom();
  }

  Future<void> _toggleReaction(ConnectMessage msg, String emoji) async {
    final ConnectReaction? existing = msg.reactions
        .where((ConnectReaction r) => r.emoji == emoji)
        .firstOrNull;
    if (existing != null && existing.contains(widget.myId)) {
      // Retirer (le backend bascule) — ré-affichage optimiste.
      setState(() {
        _messages = _messages
            .map((ConnectMessage m) => m.id == msg.id
                ? ConnectMessage(
                    id: m.id, conversationId: m.conversationId,
                    senderId: m.senderId, type: m.type,
                    content: m.content,
                    attachmentUrl: m.attachmentUrl,
                    attachmentName: m.attachmentName,
                    attachmentSize: m.attachmentSize,
                    attachmentMime: m.attachmentMime,
                    duration: m.duration,
                    createdAt: m.createdAt, editedAt: m.editedAt,
                    deletedAt: m.deletedAt,
                    deliveredAt: m.deliveredAt, readAt: m.readAt,
                    isImportant: m.isImportant, isPinned: m.isPinned,
                    replyToId: m.replyToId,
                    replyToContent: m.replyToContent,
                    replyToSenderName: m.replyToSenderName,
                    reactions: m.reactions
                        .map((ConnectReaction r) => r.emoji == emoji
                            ? ConnectReaction(
                                emoji: r.emoji,
                                userIds: r.userIds
                                    .where((String u) => u != widget.myId)
                                    .toList())
                            : r)
                        .toList(),
                    poll: m.poll,
                    senderFirstName: m.senderFirstName,
                    senderLastName: m.senderLastName,
                  )
                : m)
            .toList();
      });
    } else {
      setState(() {
        _messages = _messages
            .map((ConnectMessage m) => m.id == msg.id
                ? ConnectMessage(
                    id: m.id, conversationId: m.conversationId,
                    senderId: m.senderId, type: m.type,
                    content: m.content,
                    attachmentUrl: m.attachmentUrl,
                    attachmentName: m.attachmentName,
                    attachmentSize: m.attachmentSize,
                    attachmentMime: m.attachmentMime,
                    duration: m.duration,
                    createdAt: m.createdAt, editedAt: m.editedAt,
                    deletedAt: m.deletedAt,
                    deliveredAt: m.deliveredAt, readAt: m.readAt,
                    isImportant: m.isImportant, isPinned: m.isPinned,
                    replyToId: m.replyToId,
                    replyToContent: m.replyToContent,
                    replyToSenderName: m.replyToSenderName,
                    reactions: _upsertReaction(m.reactions, emoji),
                    poll: m.poll,
                    senderFirstName: m.senderFirstName,
                    senderLastName: m.senderLastName,
                  )
                : m)
            .toList();
      });
    }
    await widget.repo.react(msg.id, widget.myId, emoji);
    await _load(silent: true);
  }

  List<ConnectReaction> _upsertReaction(List<ConnectReaction> reactions, String emoji) {
    final List<ConnectReaction> out = reactions
        .map((ConnectReaction r) => r.emoji == emoji
            ? ConnectReaction(
                emoji: r.emoji,
                userIds: <String>[...r.userIds.where((String u) => u != widget.myId), widget.myId])
            : r)
        .toList();
    if (!out.any((ConnectReaction r) => r.emoji == emoji)) {
      out.add(ConnectReaction(emoji: emoji, userIds: <String>[widget.myId]));
    }
    return out;
  }

  Future<void> _startCall(String callType) async {
    final ConnectCall? call = await widget.repo.startCall(_conv.id, widget.myId, callType);
    if (!mounted) return;
    if (call == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Appel indisponible — vérifiez la connexion'),
          behavior: SnackBarBehavior.floating));
      return;
    }
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dctx) => _CallOverlay(
        conv: _conv,
        callType: callType,
        onHangUp: () async {
          await widget.repo.endCall(call.id, 'CANCELLED');
          if (dctx.mounted) Navigator.pop(dctx);
        },
      ),
    );
  }

  Future<void> _confirmLeave() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('Quitter le groupe'),
        content: const Text(
            'Vous ne recevrez plus les messages de ce groupe. Continuer ?'),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Annuler')),
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Quitter',
                  style: TextStyle(color: HelmPalette.crimson600))),
        ],
      ),
    );
    if (ok == true) {
      await widget.repo.leave(_conv.id, widget.myId);
      widget.onConversationsChanged();
      if (mounted) widget.onBack();
    }
  }

  void _openMenu() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (BuildContext bctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(bctx).viewInsets.bottom),
        child: SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(bctx).size.height * 0.86,
            ),
            child: SingleChildScrollView(
              child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('Options de la conversation',
                        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                  ),
                  if (_conv.isGroup) ...<Widget>[
                    ListTile(
                      leading: const Icon(Icons.groups, color: HelmPalette.navy700),
                      title: const Text('Membres du groupe'),
                      onTap: () async {
                        Navigator.pop(bctx);
                        await showMembersSheet(context, ref, widget.repo, widget.myId,
                            _conv, onRefresh: () {
                          _load(silent: true);
                          widget.onConversationsChanged();
                        });
                      },
                    ),
                    ListTile(
                      leading: const Icon(Icons.link, color: HelmPalette.navy700),
                      title: const Text('Copier le lien d\'invitation'),
                      onTap: () async {
                        Navigator.pop(bctx);
                        final String? link =
                            await widget.repo.inviteLink(_conv.id, widget.myId);
                        if (mounted && link != null) {
                          copyText(context, link);
                        } else if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                              content: Text('Lien indisponible'),
                              behavior: SnackBarBehavior.floating));
                        }
                      },
                    ),
                    if (_isAdmin)
                      ListTile(
                        leading:
                            const Icon(Icons.slow_motion_video, color: HelmPalette.navy700),
                        title: const Text('Mode lent'),
                        onTap: () {
                          Navigator.pop(bctx);
                          _slowModeSheet(bctx);
                        },
                      ),
                    ListTile(
                      leading: const Icon(Icons.logout, color: HelmPalette.crimson500),
                      title: const Text('Quitter le groupe',
                          style: TextStyle(color: HelmPalette.crimson600)),
                      onTap: () {
                        Navigator.pop(bctx);
                        _confirmLeave();
                      },
                    ),
                  ],
                  ListTile(
                    leading: const Icon(Icons.search, color: HelmPalette.navy700),
                    title: const Text('Rechercher dans la conversation'),
                    onTap: () {
                      Navigator.pop(bctx);
                      showConversationSearchSheet(
                          context, widget.repo, widget.myId, _conv.id);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.image, color: HelmPalette.navy700),
                    title: const Text('Médias partagés'),
                    onTap: () {
                      Navigator.pop(bctx);
                      _mediaGallerySheet(bctx);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.folder, color: HelmPalette.navy700),
                    title: const Text('Documents partagés'),
                    onTap: () {
                      Navigator.pop(bctx);
                      _documentsSheet(bctx);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.schedule, color: HelmPalette.navy700),
                    title: const Text('Messages programmés'),
                    onTap: () {
                      Navigator.pop(bctx);
                      showScheduleSheet(context, widget.repo, widget.myId, _conv.id,
                          onCreated: () => _load(silent: true));
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.summarize, color: HelmPalette.navy700),
                    title: const Text('Résumé de la conversation (ORION)'),
                    onTap: () {
                      Navigator.pop(bctx);
                      showSummarySheet(context, widget.repo, _conv.id, widget.myId);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.notifications_off, color: HelmPalette.navy700),
                    title: const Text('Mettre en sourdine'),
                    onTap: () {
                      Navigator.pop(bctx);
                      showMuteConversationSheet(
                          context, widget.repo, widget.myId, _conv.id,
                          onDone: widget.onConversationsChanged);
                    },
                  ),
                ],
            ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _slowModeSheet(BuildContext bctx) async {
    Navigator.pop(bctx);
    const List<int> choices = <int>[0, 5, 10, 15, 30, 60, 300];
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (BuildContext c2) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text('Mode lent',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            ),
            Wrap(
              spacing: 8, runSpacing: 8,
              children: choices
                  .map((int s) => ActionChip(
                        label: Text(s == 0
                            ? 'Désactivé'
                            : s < 60
                                ? '$s s'
                                : '${s ~/ 60} min'),
                        onPressed: () async {
                          Navigator.pop(c2);
                          await widget.repo.setSlowMode(_conv.id, widget.myId, s);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                content: Text(s == 0
                                    ? 'Mode lent désactivé'
                                    : 'Mode lent : 1 message / ${s < 60 ? '$s s' : '${s ~/ 60} min'}'),
                                behavior: SnackBarBehavior.floating));
                          }
                        },
                      ))
                  .toList(),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  Future<void> _mediaGallerySheet(BuildContext bctx) async {
    Navigator.pop(bctx);
    List<ConnectFileItem> media = <ConnectFileItem>[];
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (BuildContext c2) => StatefulBuilder(
        builder: (BuildContext c3, void Function(void Function()) setS) {
          if (media.isEmpty) {
            widget.repo
                .conversationMedia(_conv.id, widget.myId)
                .then((List<ConnectFileItem> l) {
              media = l;
              setS(() {});
            });
          }
          return SizedBox(
            height: MediaQuery.of(c3).size.height * 0.6,
            child: Column(
              children: <Widget>[
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('Médias partagés',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                ),
                Expanded(
                  child: media.isEmpty
                      ? const Center(
                          child: Text('Aucun média partagé.',
                              style: TextStyle(fontSize: 12.5)))
                      : GridView.builder(
                          padding: const EdgeInsets.all(8),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 3,
                                  crossAxisSpacing: 4, mainAxisSpacing: 4),
                          itemCount: media.length,
                          itemBuilder: (BuildContext c, int i) => ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: Image.network(media[i].url, fit: BoxFit.cover,
                                errorBuilder: (BuildContext c, Object e,
                                        StackTrace? s) =>
                                    Container(color: HelmPalette.mist)),
                          ),
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _documentsSheet(BuildContext bctx) async {
    Navigator.pop(bctx);
    List<ConnectFileItem> docs = <ConnectFileItem>[];
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (BuildContext c2) => StatefulBuilder(
        builder: (BuildContext c3, void Function(void Function()) setS) {
          if (docs.isEmpty) {
            widget.repo
                .conversationDocuments(_conv.id, widget.myId)
                .then((List<ConnectFileItem> l) {
              docs = l;
              setS(() {});
            });
          }
          return SizedBox(
            height: MediaQuery.of(c3).size.height * 0.6,
            child: Column(
              children: <Widget>[
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('Documents partagés',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                ),
                Expanded(
                  child: docs.isEmpty
                      ? const Center(
                          child: Text('Aucun document partagé.',
                              style: TextStyle(fontSize: 12.5)))
                      : ListView.builder(
                          itemCount: docs.length,
                          itemBuilder: (BuildContext c, int i) => ListTile(
                            leading: const Icon(Icons.description,
                                color: HelmPalette.crimson500),
                            title: Text(docs[i].name ?? 'Document',
                                style: const TextStyle(fontSize: 13.5)),
                            onTap: () {
                              launchUrl(Uri.parse(docs[i].url),
                                  mode: LaunchMode.externalApplication);
                            },
                          ),
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  // ─── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final bool online = _conv.isGroup
        ? _onlineIds.any(_conv.participants
            .where((ConnectParticipant p) => p.userId != widget.myId)
            .map<String>((ConnectParticipant p) => p.userId)
            .toSet()
            .contains)
        : _onlineIds.contains(_conv.participants
            .where((ConnectParticipant p) => p.userId != widget.myId)
            .map<String>((ConnectParticipant p) => p.userId)
            .firstOrNull);
    final String typingName = _typingNames();
    return Column(
      children: <Widget>[
        // ── Barre supérieure ──
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(bottom: BorderSide(color: HelmPalette.borderLight)),
          ),
          child: Row(children: <Widget>[
            IconButton(
              icon: const Icon(Icons.arrow_back, color: HelmPalette.graphite900),
              onPressed: widget.onBack,
            ),
            CircleAvatar(
              radius: 17,
              backgroundColor: _conv.isGroup ? HelmPalette.navy900 : HelmPalette.navy700,
              child: Text(
                _conv.titleFor(widget.myId).isNotEmpty
                    ? _conv.titleFor(widget.myId)[0].toUpperCase()
                    : '?',
                style: const TextStyle(color: Colors.white, fontSize: 13,
                    fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Flexible(
                        child: Text(_conv.titleFor(widget.myId),
                            maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                color: HelmPalette.graphite900)),
                      ),
                      // ⭐ Cadenas E2EE (miroir de l'indicateur chiffré web)
                      if (_e2eAvailable) ...<Widget>[
                        const SizedBox(width: 4),
                        const Icon(Icons.lock, size: 12,
                            color: Color(0xFF059669)),
                      ],
                    ],
                  ),
                  Text(
                    _keysGenerating
                        ? 'Sécurisation du chiffrement…'
                        : typingName.isNotEmpty
                            ? '$typingName est en train d\'écrire…'
                            : _conv.isGroup
                                ? '${_conv.participants.length} participant(s)'
                                : online
                                    ? 'En ligne'
                                    : 'Conversation directe',
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5,
                        color: _keysGenerating
                            ? const Color(0xFF059669)
                            : typingName.isNotEmpty
                                ? HelmPalette.navy700
                                : HelmPalette.graphite500),
                  ),
                ],
              ),
            ),
            if (_conv.isGroup) ...<Widget>[
              IconButton(
                tooltip: 'Appel audio',
                icon: const Icon(Icons.call, color: HelmPalette.navy700, size: 21),
                onPressed: () => _startCall('AUDIO'),
              ),
              IconButton(
                tooltip: 'Appel vidéo',
                icon: const Icon(Icons.videocam, color: HelmPalette.navy700, size: 21),
                onPressed: () => _startCall('VIDEO'),
              ),
            ],
            IconButton(
              tooltip: 'Rechercher',
              icon: const Icon(Icons.search, color: HelmPalette.navy700, size: 21),
              onPressed: () => showConversationSearchSheet(
                  context, widget.repo, widget.myId, _conv.id),
            ),
            IconButton(
              tooltip: 'Options',
              icon: const Icon(Icons.more_vert, color: HelmPalette.graphite700, size: 21),
              onPressed: _openMenu,
            ),
          ]),
        ),
        // ── Bandeau messages épinglés ──
        if (_pinned.isNotEmpty)
          _PinnedBanner(
            pinned: _pinned,
            canUnpin: _isModerator,
            onJump: () {},
            onUnpin: (ConnectMessage m) async {
              await widget.repo.unpin(_conv.id, m.id, widget.myId);
              await _loadPinned();
              await _load(silent: true);
            },
          ),
        // ── Bandeau mode lent ──
        if (_conv.slowModeSeconds > 0)
          Container(
            width: double.infinity,
            color: HelmPalette.amber.withValues(alpha: 0.12),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Text(
              'Mode lent : 1 message / '
              '${_conv.slowModeSeconds < 60 ? '${_conv.slowModeSeconds} s' : '${_conv.slowModeSeconds ~/ 60} min'}',
              style: const TextStyle(fontSize: 11.5, color: HelmPalette.goldText),
            ),
          ),
        // ── Liste des messages ──
        Expanded(
          child: _loading
              ? ListView(
                  padding: const EdgeInsets.all(16),
                  children: List<Widget>.generate(6, (int i) => const Padding(
                        padding: EdgeInsets.only(bottom: 12),
                        child: ShimmerBox(height: 42),
                      )),
                )
              : _messages.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(Icons.chat_bubble_outline, size: 42,
                              color: HelmPalette.graphite500.withValues(alpha: 0.4)),
                          const SizedBox(height: 10),
                          const Text('Aucun message. Écrivez le premier !',
                              style: TextStyle(fontSize: 13,
                                  color: HelmPalette.graphite500)),
                        ],
                      ),
                    )
                  : Container(
                      color: HelmPalette.cloud,
                      child: ListView.builder(
                        controller: _scroll,
                        reverse: true,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 14),
                        itemCount: _displayCount,
                        itemBuilder: (BuildContext c, int index) {
                          // Liste inversée : index 0 = dernier message.
                          final int i = _messages.length - 1 - index;
                          final ConnectMessage m = _messages[i];
                          final ConnectMessage? prev = i > 0 ? _messages[i - 1] : null;
                          final bool newDay = prev == null ||
                              connectDateSeparator(prev.createdAt) !=
                                  connectDateSeparator(m.createdAt);
                          return Column(
                            children: <Widget>[
                              if (newDay)
                                Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 10),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                          color: HelmPalette.borderLight),
                                    ),
                                    child: Text(
                                        connectDateSeparator(m.createdAt),
                                        style: const TextStyle(fontSize: 11,
                                            color: HelmPalette.graphite500)),
                                  ),
                                ),
                              _MessageBubble(
                                msg: m,
                                myId: widget.myId,
                                isGroup: _conv.isGroup,
                                decrypted: _decrypted,
                                onLongPress: () => showMessageActionsSheet(
                                  context, ref, widget.repo, widget.myId,
                                  _conv, m,
                                  plainContent: _decrypted[m.id],
                                  onRefresh: () => _load(silent: true),
                                  onReply: (ConnectMessage mm) =>
                                      setState(() => _replyTo = mm),
                                  onEdit: (ConnectMessage mm) {
                                    setState(() {
                                      _editing = mm;
                                      _input.text = mm.isE2EE
                                          ? (_decrypted[mm.id] ?? '')
                                          : (mm.content ?? '');
                                    });
                                    _focus.requestFocus();
                                  },
                                ),
                                onDoubleTap: () async {
                                  final String? emoji =
                                      await showReactionPicker(context,
                                          const Offset(0, 0));
                                  if (emoji != null) {
                                    await _toggleReaction(m, emoji);
                                  }
                                },
                                onReactionTap: (String emoji) =>
                                    _toggleReaction(m, emoji),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
        ),
        // ── Réponse / édition en cours ──
        if (_replyTo != null)
          _ReplyBar(
            label: 'Répondre à ${_replyTo!.senderName}',
            preview: _replyTo!.previewText(),
            onClose: () => setState(() => _replyTo = null),
          ),
        if (_editing != null)
          _ReplyBar(
            label: 'Modification du message',
            preview: _editing!.content ?? '',
            onClose: () => setState(() {
              _editing = null;
              _input.clear();
            }),
          ),
        // ── Composer ──
        Container(
          color: Colors.white,
          padding: EdgeInsets.only(
              left: 8, right: 8, top: 6,
              bottom: MediaQuery.of(context).viewInsets.bottom > 0 ? 6 : 10),
          child: Column(
            children: <Widget>[
              if (_showEmoji) _EmojiStrip(onPick: (String e) {
                _input.text += e;
                _input.selection = TextSelection.collapsed(
                    offset: _input.text.length);
              }),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  IconButton(
                    icon: Icon(_showEmoji ? Icons.keyboard : Icons.emoji_emotions_outlined,
                        color: HelmPalette.graphite500),
                    onPressed: () => setState(() => _showEmoji = !_showEmoji),
                  ),
                  IconButton(
                    icon: const Icon(Icons.add_circle_outline,
                        color: HelmPalette.navy700),
                    onPressed: () async {
                      final ConnectAttachChoice? choice =
                          await showAttachmentMenu(context);
                      if (choice != null) await _sendAttachment(choice);
                    },
                  ),
                  Expanded(
                    child: TextField(
                      controller: _input,
                      focusNode: _focus,
                      minLines: 1,
                      maxLines: 4,
                      textInputAction: TextInputAction.newline,
                      onChanged: _notifyTyping,
                      style: const TextStyle(fontSize: 14),
                      decoration: const InputDecoration(
                        hintText: 'Écrire un message…',
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: _sending ? null : _send,
                    icon: _sending
                        ? const SizedBox(
                            width: 18, height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2,
                                color: HelmPalette.navy700))
                        : const CircleAvatar(
                            radius: 18,
                            backgroundColor: HelmPalette.navy700,
                            child: Icon(Icons.send, size: 17,
                                color: Colors.white),
                          ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  int get _displayCount => _messages.length;

  String _typingNames() {
    if (_typingIds.isEmpty) return '';
    final List<String> names = <String>[];
    for (final String id in _typingIds) {
      final ConnectParticipant? p = _conv.participants
          .where((ConnectParticipant p) => p.userId == id)
          .firstOrNull;
      names.add(p?.fullName ?? 'Quelqu\'un');
    }
    return names.join(', ');
  }
}

// ─── Bandeau épinglés ────────────────────────────────────────────────────────

class _PinnedBanner extends StatelessWidget {
  final List<ConnectMessage> pinned;
  final bool canUnpin;
  final VoidCallback onJump;
  final ValueChanged<ConnectMessage> onUnpin;
  const _PinnedBanner({
    required this.pinned,
    required this.canUnpin,
    required this.onJump,
    required this.onUnpin,
  });

  @override
  Widget build(BuildContext context) {
    final ConnectMessage first = pinned.first;
    return Container(
      width: double.infinity,
      color: HelmPalette.navy700.withValues(alpha: 0.06),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: <Widget>[
          const Icon(Icons.push_pin, size: 15, color: HelmPalette.navy700),
          const SizedBox(width: 8),
          Expanded(
            child: GestureDetector(
              onTap: onJump,
              child: Text(
                '${pinned.length > 1 ? '${pinned.length} messages épinglés · ' : ''}'
                '${first.previewText()}',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: HelmPalette.navy800),
              ),
            ),
          ),
          if (canUnpin)
            GestureDetector(
              onTap: () => onUnpin(first),
              child: const Icon(Icons.close, size: 15, color: HelmPalette.graphite500),
            ),
        ],
      ),
    );
  }
}

// ─── Barre réponse/édition ───────────────────────────────────────────────────

class _ReplyBar extends StatelessWidget {
  final String label;
  final String preview;
  final VoidCallback onClose;
  const _ReplyBar({required this.label, required this.preview, required this.onClose});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: HelmPalette.mist,
        borderRadius: BorderRadius.circular(10),
        border: const Border(left: BorderSide(color: HelmPalette.navy700, width: 3)),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(label,
                    style: const TextStyle(fontSize: 11.5,
                        fontWeight: FontWeight.w700, color: HelmPalette.navy700)),
                Text(preview, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12,
                        color: HelmPalette.graphite500)),
              ],
            ),
          ),
          GestureDetector(onTap: onClose, child: const Icon(Icons.close, size: 16)),
        ],
      ),
    );
  }
}

// ─── Bulle de message ────────────────────────────────────────────────────────

class _MessageBubble extends StatelessWidget {
  final ConnectMessage msg;
  final String myId;
  final bool isGroup;

  /// Messages « E2E:… » déchiffrés (id → texte en clair).
  final Map<String, String> decrypted;
  final VoidCallback onLongPress;
  final VoidCallback onDoubleTap;
  final ValueChanged<String> onReactionTap;

  const _MessageBubble({
    required this.msg,
    required this.myId,
    required this.isGroup,
    this.decrypted = const <String, String>{},
    required this.onLongPress,
    required this.onDoubleTap,
    required this.onReactionTap,
  });

  bool get mine => msg.senderId == myId;

  @override
  Widget build(BuildContext context) {
    Widget body;
    switch (msg.type) {
      case 'IMAGE':
      case 'GIF':
        body = ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: msg.attachmentUrl != null
              ? Image.network(msg.attachmentUrl!,
                  width: 220, fit: BoxFit.cover,
                  errorBuilder: (BuildContext c, Object e, StackTrace? s) =>
                      Container(width: 220, height: 120,
                          color: HelmPalette.mist))
              : Container(width: 220, height: 120, color: HelmPalette.mist),
        );
        break;
      case 'STICKER':
        body = msg.attachmentUrl != null
            ? Image.network(msg.attachmentUrl!, width: 140, fit: BoxFit.contain)
            : const SizedBox.shrink();
        break;
      case 'DOCUMENT':
        body = GestureDetector(
          onTap: () {
            if (msg.attachmentUrl != null) {
              launchUrl(Uri.parse(msg.attachmentUrl!),
                  mode: LaunchMode.externalApplication);
            }
          },
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: mine ? Colors.white.withValues(alpha: 0.15) : HelmPalette.mist,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(Icons.description, size: 22, color: HelmPalette.crimson500),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(msg.attachmentName ?? 'Document',
                      style: TextStyle(
                          fontSize: 12.5,
                          color: mine ? Colors.white : HelmPalette.graphite900),
                      overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: 8),
                Icon(Icons.download, size: 16,
                    color: mine ? Colors.white : HelmPalette.navy700),
              ],
            ),
          ),
        );
        break;
      case 'AUDIO':
        body = GestureDetector(
          onTap: () {
            if (msg.attachmentUrl != null) {
              launchUrl(Uri.parse(msg.attachmentUrl!),
                  mode: LaunchMode.externalApplication);
            }
          },
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(Icons.play_circle_filled, size: 26,
                  color: Colors.white),
              const SizedBox(width: 8),
              Text(
                msg.duration != null
                    ? '${msg.duration! ~/ 60}:${(msg.duration! % 60).toString().padLeft(2, '0')}'
                    : 'Message vocal',
                style: const TextStyle(color: Colors.white, fontSize: 12.5),
              ),
            ],
          ),
        );
        break;
      case 'POLL':
        body = _PollBubble(msg: msg, myId: myId, onVote: onVote);
        break;
      default:
        if (msg.isDeleted) {
          body = Text('Message supprimé',
              style: TextStyle(
                  fontSize: 12.5, fontStyle: FontStyle.italic,
                  color: mine ? Colors.white70 : HelmPalette.graphite500));
        } else {
          // ⭐ E2EE — message chiffré : texte déchiffré si disponible, sinon
          //    masqué « 🔒 » (JAMAIS le chiffré brut — fin des écritures
          //    bizarres). Le texte rendu est RICHE (miroir renderRichContent).
          final String raw = msg.content ?? '';
          final bool encrypted = msg.isE2EE;
          final String display = encrypted ? (decrypted[msg.id] ?? '') : raw;
          if (encrypted && display.isEmpty) {
            body = Text('🔒 Message chiffré',
                style: TextStyle(
                    fontSize: 12.5, fontStyle: FontStyle.italic,
                    color: mine ? Colors.white70 : HelmPalette.graphite500));
          } else {
            body = ConnectRichText(
              display,
              style: TextStyle(
                  fontSize: 13.5, height: 1.4,
                  color: mine ? Colors.white : HelmPalette.graphite900),
            );
          }
        }
    }

    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: onLongPress,
        onDoubleTap: onDoubleTap,
        child: Container(
          margin: const EdgeInsets.only(bottom: 6),
          constraints: const BoxConstraints(maxWidth: 300),
          padding: EdgeInsets.symmetric(
              horizontal: 12, vertical: msg.type == 'TEXT' ? 8 : 6),
          decoration: BoxDecoration(
            color: mine ? HelmPalette.navy700 : Colors.white,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(14),
              topRight: const Radius.circular(14),
              bottomLeft: mine
                  ? const Radius.circular(14)
                  : const Radius.circular(3),
              bottomRight: mine
                  ? const Radius.circular(3)
                  : const Radius.circular(14),
            ),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.05),
                blurRadius: 3, offset: const Offset(0, 1),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (!mine && isGroup && !msg.isDeleted)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(msg.senderName,
                      style: const TextStyle(fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: HelmPalette.gold600)),
                ),
              if (msg.replyToContent != null || msg.replyToSenderName != null)
                Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: mine
                        ? Colors.white.withValues(alpha: 0.15)
                        : HelmPalette.mist,
                    borderRadius: BorderRadius.circular(8),
                    border: Border(left: BorderSide(
                        color: mine ? Colors.white : HelmPalette.navy700,
                        width: 2.5)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(msg.replyToSenderName ?? '',
                          style: TextStyle(fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: mine ? Colors.white : HelmPalette.navy700)),
                      Text(connectMaskPreview(msg.replyToContent),
                          maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11,
                              color: mine ? Colors.white70 : HelmPalette.graphite500)),
                    ],
                  ),
                ),
              if (msg.isImportant)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(Icons.star, size: 12,
                            color: mine ? HelmPalette.gold400 : HelmPalette.amber),
                        const SizedBox(width: 4),
                        Text('Important',
                            style: TextStyle(fontSize: 10.5,
                                color: mine ? HelmPalette.gold400 : HelmPalette.amber)),
                      ]),
                ),
              body,
              const SizedBox(height: 3),
              Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  if (msg.isEdited && !msg.isDeleted)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Text('modifié',
                          style: TextStyle(fontSize: 9.5,
                              color: mine ? Colors.white60 : HelmPalette.graphite500)),
                    ),
                  Text(connectMsgTime(msg.createdAt),
                      style: TextStyle(fontSize: 9.5,
                          color: mine ? Colors.white70 : HelmPalette.graphite500)),
                  if (mine) ...<Widget>[
                    const SizedBox(width: 3),
                    msg.isLocal
                        ? Icon(Icons.schedule, size: 12, color: Colors.white70)
                        : Icon(
                            msg.readAt != null || msg.deliveredAt != null
                                ? Icons.done_all
                                : Icons.done,
                            size: 13,
                            color: msg.readAt != null
                                ? HelmPalette.blue400
                                : Colors.white70,
                          ),
                  ],
                ],
              ),
              if (msg.reactions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Wrap(
                    spacing: 4,
                    children: msg.reactions
                        .where((ConnectReaction r) => r.userIds.isNotEmpty)
                        .map((ConnectReaction r) => GestureDetector(
                              onTap: () => onReactionTap(r.emoji),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: mine
                                      ? Colors.white.withValues(alpha: 0.2)
                                      : HelmPalette.mist,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                      color: r.contains(myId)
                                          ? HelmPalette.navy700
                                          : Colors.transparent,
                                      width: 1),
                                ),
                                child: Text('${r.emoji} ${r.userIds.length}',
                                    style: const TextStyle(fontSize: 11)),
                              ),
                            ))
                        .toList(),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> onVote(ConnectPoll poll, List<String> optionIds) async {
    // branché via _PollBubble → repository (voir plus bas)
  }
}

// ─── Sondage (rendu Telegram : barres de %) ─────────────────────────────────

class _PollBubble extends ConsumerStatefulWidget {
  final ConnectMessage msg;
  final String myId;
  final Future<void> Function(ConnectPoll, List<String>) onVote;
  const _PollBubble({required this.msg, required this.myId, required this.onVote});

  @override
  ConsumerState<_PollBubble> createState() => _PollBubbleState();
}

class _PollBubbleState extends ConsumerState<_PollBubble> {
  ConnectPoll? _poll;

  @override
  void initState() {
    super.initState();
    _poll = widget.msg.poll;
  }

  @override
  Widget build(BuildContext context) {
    final ConnectPoll? poll = _poll;
    if (poll == null) {
      return Text(widget.msg.content ?? 'Sondage',
          style: const TextStyle(color: Colors.white, fontSize: 13));
    }
    return Container(
      constraints: const BoxConstraints(maxWidth: 260),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(poll.question,
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700,
                  color: widget.msg.senderId == widget.myId
                      ? Colors.white
                      : HelmPalette.graphite900)),
          const SizedBox(height: 6),
          ...poll.options.map((ConnectPollOption o) {
            final double pct = poll.totalVotes == 0
                ? 0
                : o.votes / poll.totalVotes;
            final bool voted = o.voterIds.contains(widget.myId);
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: GestureDetector(
                onTap: () async {
                  await _vote(poll, o.id);
                },
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Icon(voted ? Icons.check_circle : Icons.radio_button_unchecked,
                            size: 14,
                            color: widget.msg.senderId == widget.myId
                                ? Colors.white
                                : HelmPalette.navy700),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(o.label,
                              style: TextStyle(fontSize: 12.5,
                                  color: widget.msg.senderId == widget.myId
                                      ? Colors.white
                                      : HelmPalette.graphite900)),
                        ),
                        Text('${(pct * 100).round()}%',
                            style: TextStyle(fontSize: 11,
                                color: widget.msg.senderId == widget.myId
                                    ? Colors.white70
                                    : HelmPalette.graphite500)),
                      ],
                    ),
                    const SizedBox(height: 3),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: pct,
                        minHeight: 5,
                        backgroundColor: widget.msg.senderId == widget.myId
                            ? Colors.white24
                            : HelmPalette.mist,
                        valueColor: AlwaysStoppedAnimation<Color>(
                            widget.msg.senderId == widget.myId
                                ? HelmPalette.gold400
                                : HelmPalette.navy700),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
          Text('${poll.totalVotes} vote(s)${poll.closed ? ' · Sondage clos' : ''}',
              style: TextStyle(fontSize: 10.5,
                  color: widget.msg.senderId == widget.myId
                      ? Colors.white60
                      : HelmPalette.graphite500)),
        ],
      ),
    );
  }

  Future<void> _vote(ConnectPoll poll, String optionId) async {
    if (poll.closed) return;
    final ConnectRepository repo =
        ConnectRepository(ref.read(apiClientProvider).dio);
    await repo.votePoll(poll.id, widget.myId, <String>[optionId]);
    if (!mounted) return;
    setState(() {
      _poll = ConnectPoll(
        id: poll.id,
        question: poll.question,
        multipleChoice: poll.multipleChoice,
        anonymous: poll.anonymous,
        closed: poll.closed,
        options: poll.options
            .map((ConnectPollOption o) => o.id == optionId
                ? ConnectPollOption(
                    id: o.id, label: o.label,
                    voterIds: o.voterIds.contains(widget.myId)
                        ? o.voterIds
                        : <String>[...o.voterIds, widget.myId])
                : o)
            .toList(),
      );
    });
  }
}

// ─── Bande emoji du composer ─────────────────────────────────────────────────

class _EmojiStrip extends StatelessWidget {
  final ValueChanged<String> onPick;
  const _EmojiStrip({required this.onPick});

  static const List<String> _emojis = <String>[
    '👍','❤️','😂','😮','😢','🙏','🔥','👏','🎉','🤔','😭','😍',
    '😅','💯','✅','❌','⚠️','📢','📋','🎓','💰','🚀','😊','🥳',
    '👋','🤝','📌','📎','📊','🧑‍🏫','📚','🏫','🕐','📅','💡','⚡',
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 84,
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: HelmPalette.borderLight)),
      ),
      child: GridView.builder(
        padding: const EdgeInsets.all(6),
        scrollDirection: Axis.horizontal,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2, crossAxisSpacing: 2, mainAxisSpacing: 2),
        itemCount: _emojis.length,
        itemBuilder: (BuildContext c, int i) => GestureDetector(
          onTap: () => onPick(_emojis[i]),
          child: Center(
              child: Text(_emojis[i], style: const TextStyle(fontSize: 22))),
        ),
      ),
    );
  }
}

// ─── Overlay d'appel (miroir CallSessionOverlay web) ────────────────────────

class _CallOverlay extends StatefulWidget {
  final ConnectConversation conv;
  final String callType;
  final Future<void> Function() onHangUp;
  const _CallOverlay({required this.conv, required this.callType, required this.onHangUp});

  @override
  State<_CallOverlay> createState() => _CallOverlayState();
}

class _CallOverlayState extends State<_CallOverlay> {
  int _seconds = 0;
  Timer? _timer;
  bool _micOn = true;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (Timer t) {
      if (mounted) setState(() => _seconds++);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String get _duration =>
      '${_seconds ~/ 60}:${(_seconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    return Dialog.fullscreen(
      backgroundColor: HelmPalette.navyDeep,
      child: SafeArea(
        child: Column(
          children: <Widget>[
            const SizedBox(height: 40),
            CircleAvatar(
              radius: 48,
              backgroundColor: Colors.white24,
              child: Text(
                widget.conv.titleFor('').isNotEmpty
                    ? widget.conv.titleFor('')[0].toUpperCase()
                    : '?',
                style: const TextStyle(fontSize: 34, color: Colors.white,
                    fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 16),
            Text(widget.conv.titleFor(''),
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700,
                    color: Colors.white)),
            const SizedBox(height: 6),
            Text(
              'Appel ${widget.callType == 'VIDEO' ? 'vidéo' : 'audio'} en cours · $_duration',
              style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.7)),
            ),
            const SizedBox(height: 6),
            Text('Réseau : Mesh WebRTC (secours)',
                style: TextStyle(fontSize: 11,
                    color: Colors.white.withValues(alpha: 0.4))),
            const Spacer(),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                _CallControl(
                  icon: _micOn ? Icons.mic : Icons.mic_off,
                  label: _micOn ? 'Micro' : 'Muet',
                  onTap: () => setState(() => _micOn = !_micOn),
                ),
                const SizedBox(width: 18),
                _CallControl(
                  icon: Icons.call_end,
                  label: 'Terminer',
                  background: HelmPalette.crimson500,
                  onTap: () async {
                    _timer?.cancel();
                    Navigator.pop(context);
                    await widget.onHangUp();
                  },
                ),
              ],
            ),
            const SizedBox(height: 40),
          ],
        ),
      ),
    );
  }
}

class _CallControl extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? background;
  final VoidCallback onTap;
  const _CallControl({required this.icon, required this.label, this.background, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        GestureDetector(
          onTap: onTap,
          child: CircleAvatar(
            radius: 26,
            backgroundColor: background ?? Colors.white24,
            child: Icon(icon, color: Colors.white, size: 24),
          ),
        ),
        const SizedBox(height: 6),
        Text(label,
            style: TextStyle(fontSize: 11,
                color: Colors.white.withValues(alpha: 0.8))),
      ],
    );
  }
}
