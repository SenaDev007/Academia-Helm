import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/models/models.dart';
import '../../../core/theme/helm_palette.dart';
// ⭐ 2026-12-22 (demande promoteur) — logo WhatsApp OFFICIEL (AppBar) +
// vert de marque de la citation (kWhatsAppGreen), parité web.
import '../connect/whatsapp_brand_icon.dart';
import 'settings_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// BOÎTE DE RÉCEPTION WHATSAPP — réponses des parents (miroir web « Réponses
// WhatsApp » de Helm Connect, 2026-12-21).
//
// Les parents répondent aux messages envoyés par l'école (reçus, bulletins,
// notifications…) ; ces réponses sont ingérées par le webhook Meta dans les
// tables whatsapp_conversations / whatsapp_inbox_messages et consultées ICI :
//
//   • WhatsappInboxView        — vue intégrable SANS Scaffold (liste des
//                                conversations : parent résolu RH, élèves
//                                liés, badge non-lus, aperçu, polling 15 s +
//                                pull-to-refresh) — rendue DANS le rail du
//                                module Helm Connect (connect_screen.dart) ;
//   • WhatsappInboxScreen      — écran plein (Scaffold + AppBar) ouvert
//                                depuis Paramètres → WhatsApp, conservé ;
//   • WhatsappInboxThreadScreen— fil chronologique IN/OUT, bandeau fenêtre de
//                                réponse 24 h (règle Meta), réponse écrite
//                                signée du staff, polling 10 s, marquage lu.
//
// ⭐ 2026-12-22 — ESPACE HARMONISÉ (retour promoteur : « le gros bandeau
//    titre + la zone navy laissaient trop de chrome avant la liste ») :
//    le bandeau navy « Réponses WhatsApp » est SUPPRIMÉ (le titre vit déjà
//    dans le rail du module Connect / dans l'AppBar de l'écran plein) et la
//    recherche + filtres passent au style CONNECT (fond blanc + ChoiceChips,
//    parité avec la section Discussions) — plus d'espace pour la liste.
//
// Règle Meta (CDC §2.3) : la réponse libre n'est possible que pendant 24 h
// après le dernier message du parent — hors fenêtre, consigne explicite de
// renvoyer un modèle approuvé depuis le flux d'envoi normal.
// ═══════════════════════════════════════════════════════════════════════════

/* ─── Helpers de formatage (partagés par les 2 écrans) ─── */

String _waInitials(String name) {
  final List<String> parts =
      name.trim().split(RegExp(r'\s+')).where((String p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  final StringBuffer out = StringBuffer();
  for (final String p in parts.take(2)) {
    out.write(p[0].toUpperCase());
  }
  return out.toString();
}

String _waDisplayName(Map<String, dynamic> conv) {
  final String guardian = (conv['guardianName'] as String?)?.trim() ?? '';
  if (guardian.isNotEmpty) return guardian;
  final String contact = (conv['contactName'] as String?)?.trim() ?? '';
  if (contact.isNotEmpty) return contact;
  return _waFormatPhone((conv['phone'] as String?) ?? '');
}

String _waFormatPhone(String e164) {
  final RegExpMatch? m =
      RegExp(r'^(\+\d{3})(\d+)$').firstMatch(e164);
  if (m == null) return e164;
  final String rest = m.group(2)!.replaceAllMapped(
      RegExp(r'(\d{2})(?=\d)'), (Match c) => '${c.group(1)} ');
  return '${m.group(1)} $rest'.trim();
}

String _waTime(String iso) {
  try {
    final DateTime d = DateTime.parse(iso).toLocal();
    return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  } catch (_) {
    return '';
  }
}

String _waDayLabel(String iso) {
  try {
    final DateTime d = DateTime.parse(iso).toLocal();
    final DateTime now = DateTime.now();
    final DateTime yesterday = now.subtract(const Duration(days: 1));
    if (d.year == now.year && d.month == now.month && d.day == now.day) {
      return "Aujourd'hui";
    }
    if (d.year == yesterday.year &&
        d.month == yesterday.month &&
        d.day == yesterday.day) {
      return 'Hier';
    }
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  } catch (_) {
    return '';
  }
}

String _waRelative(String iso) {
  try {
    final Duration diff =
        DateTime.now().difference(DateTime.parse(iso).toLocal());
    if (diff.inMinutes < 1) return "à l'instant";
    if (diff.inMinutes < 60) return 'il y a ${diff.inMinutes} min';
    if (diff.inHours < 24) return 'il y a ${diff.inHours} h';
    return _waDayLabel(iso);
  } catch (_) {
    return '';
  }
}

String _waRemaining(int ms) {
  final int totalMin = (ms / 60000).floor();
  final int h = totalMin ~/ 60;
  final int m = totalMin % 60;
  if (h > 0) return '$h h ${m.toString().padLeft(2, '0')} min';
  return '$m min';
}

/// Conversion robuste d'un compteur API (int, double, String) en int.
int _asWaInt(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('$v') ?? 0;
}

/// Statut d'ouverture de la fenêtre de 24 h recalculé localement.
({bool open, int remainingMs}) _waWindow(Map<String, dynamic>? window) {
  if (window == null || window['open'] != true) return (open: false, remainingMs: 0);
  try {
    final int expires =
        DateTime.parse('${window['expiresAt']}').toLocal().millisecondsSinceEpoch;
    final int remaining = expires - DateTime.now().millisecondsSinceEpoch;
    return (open: remaining > 0, remainingMs: remaining > 0 ? remaining : 0);
  } catch (_) {
    return (open: false, remainingMs: 0);
  }
}

/* ═══════════════════════════════════════════════════════════════════════════
   VUE INTÉGRABLE — liste des conversations (sans Scaffold)

   Rendue à DEUX endroits :
     • la section « Réponses WhatsApp » du rail HELM CONNECT
       (connect_screen.dart — demande du promoteur : l'entrée doit être DANS
       le module Helm Connect) ;
     • l'écran plein WhatsappInboxScreen (ouvert depuis Paramètres → WhatsApp,
       son AppBar affiche le titre).

   ⭐ 2026-12-22 — espace harmonisé : plus de bandeau navy (le contexte
      « Réponses WhatsApp » est donné par le rail / l'AppBar) ; recherche +
      filtres au style Connect (fond blanc, ChoiceChips — parité Discussions).
   ═══════════════════════════════════════════════════════════════════════════ */

class WhatsappInboxView extends ConsumerStatefulWidget {
  const WhatsappInboxView({super.key});

  @override
  ConsumerState<WhatsappInboxView> createState() => _WhatsappInboxViewState();
}

class _WhatsappInboxViewState extends ConsumerState<WhatsappInboxView> {
  SettingsRepository? _repo;
  Timer? _poll;
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _conversations = const <Map<String, dynamic>>[];
  int _unreadTotal = 0;
  int _total = 0;
  String _search = '';
  String _statusFilter = '';

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 15), (_) => _load(silent: true));
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    _repo ??= SettingsRepository(ref.read(apiClientProvider).dio);
    // ⭐ 2026-12-23 — tenantId REQUIS par les endpoints @Public /whatsapp/inbox
    //    (le backend lit req.user OU ?tenantId= — les appels mobiles directs
    //    n'ont pas de req.user, d'où le faux « vérifiez la connexion »).
    final String _tenantId =
        ref.read(authControllerProvider).tenant?.id ?? '';
    final Map<String, dynamic>? res = await _repo!.whatsappInboxConversations(
      tenantId: _tenantId,
      search: _search,
      status: _statusFilter,
      pageSize: 40,
    );
    if (!mounted) return;
    setState(() {
      _conversations = ((res?['data'] ?? const <dynamic>[]) as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .toList();
      _unreadTotal = _asWaInt(res?['unreadTotal']);
      _total = _asWaInt(res?['total']);
      _loading = false;
      if (res == null && !silent) {
        _error = 'Impossible de charger les conversations — vérifiez la connexion';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: HelmPalette.cloud,
      child: RefreshIndicator(
        color: HelmPalette.emeraldDeep,
        onRefresh: () => _load(),
        child: Column(
          children: <Widget>[
            // ── Recherche + filtres (style CONNECT : fond blanc + ChoiceChips,
            //    parité avec la section Discussions du module) ──
            Container(
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Column(
                children: <Widget>[
                  TextField(
                    onChanged: (String v) {
                      _search = v.trim();
                      _load(silent: true);
                    },
                    decoration: const InputDecoration(
                      hintText:
                          'Rechercher un parent, un élève, un numéro…',
                      prefixIcon: Icon(Icons.search, size: 19),
                      isDense: true,
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(
                          horizontal: 10, vertical: 8),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 32,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: const Text('Toutes',
                                style: TextStyle(fontSize: 11.5)),
                            selected: _statusFilter == '',
                            onSelected: (bool v) {
                              setState(() => _statusFilter = '');
                              _load(silent: true);
                            },
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: const Text('Ouvertes',
                                style: TextStyle(fontSize: 11.5)),
                            selected: _statusFilter == 'OPEN',
                            onSelected: (bool v) {
                              setState(() => _statusFilter = 'OPEN');
                              _load(silent: true);
                            },
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: const Text('Archivées',
                                style: TextStyle(fontSize: 11.5)),
                            selected: _statusFilter == 'ARCHIVED',
                            onSelected: (bool v) {
                              setState(() => _statusFilter = 'ARCHIVED');
                              _load(silent: true);
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // ── Compteur d'aperçu + badge non-lus ──
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
              child: Row(
                children: <Widget>[
                  Text('$_total conversation${_total > 1 ? 's' : ''}',
                      style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: HelmPalette.graphite500)),
                  if (_unreadTotal > 0) ...<Widget>[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: HelmPalette.emeraldDeep,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '$_unreadTotal non lu${_unreadTotal > 1 ? 's' : ''}',
                        style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: Colors.white),
                      ),
                    ),
                  ],
                  const Spacer(),
                  InkWell(
                    onTap: () => _load(),
                    borderRadius: BorderRadius.circular(8),
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(Icons.refresh,
                          size: 16, color: HelmPalette.graphite500),
                    ),
                  ),
                ],
              ),
            ),
            // ── Liste ──
            Expanded(child: _buildList()),
          ],
        ),
      ),
    );
  }

  Widget _buildList() {
    if (_loading && _conversations.isEmpty) {
      return const Center(
          child: CircularProgressIndicator(color: HelmPalette.emeraldDeep));
    }
    if (_error != null && _conversations.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(Icons.cloud_off, size: 36, color: HelmPalette.graphite500),
              const SizedBox(height: 10),
              Text(_error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 12, color: HelmPalette.graphite500)),
            ],
          ),
        ),
      );
    }
    if (_conversations.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: <Widget>[
          const SizedBox(height: 80),
          const Icon(Icons.forum_outlined, size: 44, color: Color(0xFF10B981)),
          const SizedBox(height: 14),
          const Text('Aucune réponse pour le moment',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite700)),
          const SizedBox(height: 8),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 36),
            child: Text(
              "Quand un parent répond à un message envoyé par l'école "
              '(reçu, bulletin, notification…), sa réponse apparaît ici.',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 11.5, height: 1.5, color: HelmPalette.graphite500),
            ),
          ),
        ],
      );
    }
    return ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
      itemCount: _conversations.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (BuildContext ctx, int i) {
        final Map<String, dynamic> conv = _conversations[i];
        return _ConversationCard(
          conv: conv,
          onTap: () async {
            await Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => WhatsappInboxThreadScreen(conversation: conv),
            ));
            // Rechargement au retour (badge non-lus, aperçu, nouvelles réponses)
            _load(silent: true);
          },
        );
      },
    );
  }
}

/* ═══════════════════════════════════════════════════════════════════════════
   ÉCRAN PLEIN — liste des conversations (ouvert depuis Paramètres → WhatsApp,
   conservé ; l'entrée principale vit désormais dans le module HELM CONNECT).
   ═══════════════════════════════════════════════════════════════════════════ */

class WhatsappInboxScreen extends ConsumerStatefulWidget {
  const WhatsappInboxScreen({super.key});

  @override
  ConsumerState<WhatsappInboxScreen> createState() => _WhatsappInboxScreenState();
}

class _WhatsappInboxScreenState extends ConsumerState<WhatsappInboxScreen> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: HelmPalette.cloud,
      appBar: AppBar(
        backgroundColor: HelmPalette.navy900,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Row(
          children: <Widget>[
            // ⭐ 2026-12-22 (demande promoteur) — logo WhatsApp OFFICIEL
            // (fin de l'icône de téléphone/bulle générique, parité web).
            const WhatsAppBrandIcon(size: 18),
            const SizedBox(width: 8),
            const Expanded(
              child: Text('Réponses WhatsApp',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            ),
          ],
        ),
      ),
      body: const WhatsappInboxView(),
    );
  }
}

class _ConversationCard extends StatelessWidget {
  const _ConversationCard({required this.conv, required this.onTap});

  final Map<String, dynamic> conv;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bool isIn = '${conv['lastMessageDirection'] ?? 'IN'}' == 'IN';
    final int unread = (conv['unreadCount'] ?? 0) is int
        ? conv['unreadCount'] as int
        : int.tryParse('${conv['unreadCount'] ?? 0}') ?? 0;
    final String preview =
        '${isIn ? '' : 'Vous : '}${conv['lastMessagePreview'] ?? '—'}';
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: isIn ? HelmPalette.emeraldDeep : const Color(0xFFCBD5E1),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Text(
                  _waInitials(_waDisplayName(conv)),
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: Colors.white),
                ),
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
                            _waDisplayName(conv),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: unread > 0
                                  ? FontWeight.w900
                                  : FontWeight.w700,
                              color: HelmPalette.graphite900,
                            ),
                          ),
                        ),
                        Text(_waRelative('${conv['lastMessageAt'] ?? ''}'),
                            style: const TextStyle(
                                fontSize: 9.5,
                                color: HelmPalette.graphite500)),
                      ],
                    ),
                    if ('${conv['studentsLabel'] ?? ''}'.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Text('${conv['studentsLabel']}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 9.5, color: HelmPalette.graphite500)),
                      ),
                    const SizedBox(height: 3),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            preview,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: unread > 0
                                  ? HelmPalette.graphite700
                                  : HelmPalette.graphite500,
                              fontWeight: unread > 0
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                        if (unread > 0)
                          Container(
                            constraints: const BoxConstraints(minWidth: 20),
                            height: 20,
                            padding:
                                const EdgeInsets.symmetric(horizontal: 6),
                            decoration: BoxDecoration(
                              color: HelmPalette.emeraldDeep,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            alignment: Alignment.center,
                            child: Text('$unread',
                                style: const TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white)),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/* ═══════════════════════════════════════════════════════════════════════════
   ÉCRAN 2 — FIL DE DISCUSSION + RÉPONSE
   ═══════════════════════════════════════════════════════════════════════════ */

class WhatsappInboxThreadScreen extends ConsumerStatefulWidget {
  const WhatsappInboxThreadScreen({super.key, required this.conversation});

  final Map<String, dynamic> conversation;

  @override
  ConsumerState<WhatsappInboxThreadScreen> createState() =>
      _WhatsappInboxThreadScreenState();
}

class _WhatsappInboxThreadScreenState
    extends ConsumerState<WhatsappInboxThreadScreen> {
  SettingsRepository? _repo;
  Timer? _poll;
  final ScrollController _scroll = ScrollController();
  final TextEditingController _replyCtrl = TextEditingController();
  final FocusNode _replyFocus = FocusNode();

  bool _loading = true;
  bool _sending = false;
  String? _error;
  String? _replyError;
  Map<String, dynamic> _conv = <String, dynamic>{};
  List<Map<String, dynamic>> _messages = const <Map<String, dynamic>>[];
  Map<String, dynamic>? _window;
  int _lastCount = 0;

  String? get _conversationId => '${widget.conversation['id'] ?? ''}'.isEmpty
      ? null
      : '${widget.conversation['id']}';

  @override
  void initState() {
    super.initState();
    _conv = widget.conversation;
    _load(markRead: true);
    _poll = Timer.periodic(const Duration(seconds: 10), (_) => _load(silent: true));
  }

  @override
  void dispose() {
    _poll?.cancel();
    _scroll.dispose();
    _replyCtrl.dispose();
    _replyFocus.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false, bool markRead = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    _repo ??= SettingsRepository(ref.read(apiClientProvider).dio);
    final String _tenantId =
        ref.read(authControllerProvider).tenant?.id ?? '';
    if (markRead && _conversationId != null) {
      await _repo!.whatsappInboxMarkRead(_conversationId!, tenantId: _tenantId);
    }
    final Map<String, dynamic>? res = await _repo!.whatsappInboxMessages(
        _conversationId ?? '',
        tenantId: _tenantId,
        pageSize: 200);
    if (!mounted) return;
    if (res == null) {
      if (!silent) {
        setState(() {
          _loading = false;
          _error = 'Impossible de charger le fil — vérifiez la connexion';
        });
      }
      return;
    }
    setState(() {
      _conv = (res['conversation'] as Map<String, dynamic>?) ?? _conv;
      _messages = ((res['data'] ?? const <dynamic>[]) as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .toList();
      _window = res['window'] as Map<String, dynamic>?;
      _loading = false;
      _error = null;
    });
    // Auto-scroll vers le bas quand de nouveaux messages arrivent
    if (_messages.length != _lastCount) {
      _lastCount = _messages.length;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(
            _scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 350),
            curve: Curves.easeOut,
          );
        }
      });
    }
  }

  Future<void> _send() async {
    final String text = _replyCtrl.text.trim();
    if (text.isEmpty || _sending) return;
    final ({bool open, int remainingMs}) win = _waWindow(_window);
    if (!win.open) {
      setState(() {
        _replyError =
            'Fenêtre de 24 h expirée — renvoyez un modèle approuvé depuis le '
            'flux d\u2019envoi normal.';
      });
      return;
    }
    setState(() {
      _sending = true;
      _replyError = null;
    });
    final UserModel? user = ref.read(authControllerProvider).user;
    final String senderName =
        '${user?.firstName ?? ''} ${user?.lastName ?? ''}'.trim();
    final Map<String, String> res =
        await _repo!.whatsappInboxReply(
            _conversationId ?? '', text, senderName,
            tenantId: ref.read(authControllerProvider).tenant?.id ?? '');
    if (!mounted) return;
    setState(() => _sending = false);
    if (res['ok'] == 'true') {
      _replyCtrl.clear();
      _replyFocus.unfocus();
      await _load(silent: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Réponse envoyée au parent'),
        backgroundColor: HelmPalette.emeraldDeep,
      ));
    } else {
      setState(() => _replyError = res['message']);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ({bool open, int remainingMs}) win = _waWindow(_window);
    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      appBar: AppBar(
        backgroundColor: HelmPalette.navy900,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Row(
          children: <Widget>[
            Container(
              width: 34,
              height: 34,
              decoration: const BoxDecoration(
                color: HelmPalette.emeraldDeep,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Text(_waInitials(_waDisplayName(_conv)),
                  style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Colors.white)),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(_waDisplayName(_conv),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13.5, fontWeight: FontWeight.w800)),
                  Text(
                    _waFormatPhone('${_conv['phone'] ?? ''}'),
                    style: const TextStyle(
                        fontSize: 10, color: Colors.white70),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      body: Column(
        children: <Widget>[
          // ── Élèves liés (identification du parent) ──
          if ('${_conv['studentsLabel'] ?? ''}'.isNotEmpty)
            Container(
              width: double.infinity,
              color: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.school_outlined,
                      size: 13, color: HelmPalette.graphite500),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${_conv['studentsLabel']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 10.5, color: HelmPalette.graphite700),
                    ),
                  ),
                ],
              ),
            ),
          // ── Bandeau fenêtre 24 h (règle Meta) ──
          Container(
            width: double.infinity,
            color: win.open ? const Color(0xFFECFDF5) : const Color(0xFFFFFBEB),
            padding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: <Widget>[
                Icon(
                  win.open ? Icons.check_circle_outline : Icons.warning_amber_outlined,
                  size: 14,
                  color: win.open ? const Color(0xFF047857) : const Color(0xFFB45309),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    win.open
                        ? 'Réponse libre possible encore ${_waRemaining(win.remainingMs)} '
                            '(fenêtre de 24 h après le dernier message du parent)'
                        : 'Fenêtre de 24 h expirée — pour recontacter ce parent, '
                            'renvoyez un modèle WhatsApp approuvé.',
                    style: TextStyle(
                      fontSize: 10,
                      height: 1.35,
                      color: win.open
                          ? const Color(0xFF047857)
                          : const Color(0xFFB45309),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          // ── Messages ──
          Expanded(child: _buildMessages()),
          // ── Zone de réponse ──
          _buildReplyBar(win.open),
        ],
      ),
    );
  }

  Widget _buildMessages() {
    if (_loading && _messages.isEmpty) {
      return const Center(
          child: CircularProgressIndicator(color: HelmPalette.emeraldDeep));
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(_error!,
                style: const TextStyle(
                    fontSize: 11.5, color: HelmPalette.graphite500)),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => _load(),
              child: const Text('Réessayer'),
            ),
          ],
        ),
      );
    }
    if (_messages.isEmpty) {
      return const Center(
          child: Text('Aucun message dans ce fil.',
              style: TextStyle(fontSize: 11.5, color: HelmPalette.graphite500)));
    }
    final List<Widget> out = <Widget>[];
    String lastDay = '';
    for (final Map<String, dynamic> m in _messages) {
      final String day = _waDayLabel('${m['createdAt'] ?? ''}');
      if (day != lastDay) {
        lastDay = day;
        out.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Center(
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Text(day,
                  style: const TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.graphite500)),
            ),
          ),
        ));
      }
      out.add(_MessageBubble(msg: m));
    }
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      children: out,
    );
  }

  Widget _buildReplyBar(bool windowOpen) {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (_replyError != null)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 7),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFECACA)),
                ),
                child: Text(
                  _replyError!,
                  style: const TextStyle(
                      fontSize: 10.5, height: 1.35, color: HelmPalette.crimson600),
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _replyCtrl,
                    focusNode: _replyFocus,
                    enabled: windowOpen,
                    maxLines: 3,
                    minLines: 1,
                    maxLength: 4000,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(),
                    style:
                        const TextStyle(fontSize: 12.5, color: HelmPalette.graphite900),
                    decoration: InputDecoration(
                      isDense: true,
                      counterText: '',
                      hintText: windowOpen
                          ? 'Votre réponse au parent…'
                          : 'Fenêtre de 24 h expirée — renvoyez un modèle approuvé.',
                      hintStyle: const TextStyle(
                          fontSize: 11, color: HelmPalette.graphite500),
                      filled: true,
                      fillColor: windowOpen
                          ? HelmPalette.cloud
                          : const Color(0xFFF1F5F9),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: HelmPalette.borderLight),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide:
                            const BorderSide(color: HelmPalette.emeraldDeep, width: 1.4),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Material(
                  color: windowOpen
                      ? HelmPalette.emeraldDeep
                      : const Color(0xFFE2E8F0),
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: windowOpen ? _send : null,
                    child: const SizedBox(
                      width: 44,
                      height: 44,
                      child: Icon(Icons.send_rounded,
                          size: 19,
                          color: Colors.white),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.msg});

  final Map<String, dynamic> msg;

  @override
  Widget build(BuildContext context) {
    final bool isOut = '${msg['direction'] ?? 'IN'}' == 'OUT';
    final String body = '${msg['body'] ?? ''}';
    final bool isMetaMedia = body.startsWith('[média') ||
        body.startsWith('[position') ||
        body.startsWith('[contact') ||
        body.startsWith('[réaction') ||
        body.startsWith('[message ') ||
        body.startsWith('[template]');
    final String type = '${msg['type'] ?? 'text'}';
    final bool isAutoReply = msg['isAutoReply'] == true;
    final String? sentByName = '${msg['sentByName'] ?? ''}'.isNotEmpty
        ? '${msg['sentByName']}'
        : null;
    // ⭐ 2026-12-22 — CITATION (demande promoteur) : quand le parent répond à
    //    un message envoyé par l'API (bulletin, reçu…), le message sortant
    //    CITÉ résolu par le backend est affiché EN HAUT de sa bulle, comme
    //    dans WhatsApp natif — le staff voit immédiatement de quoi il parle.
    final String quotedBody = '${msg['quotedBody'] ?? ''}';
    final bool hasQuote = quotedBody.isNotEmpty;
    final String? quotedTime = hasQuote &&
            '${msg['quotedSentAt'] ?? ''}'.isNotEmpty
        ? _waTime('${msg['quotedSentAt']}')
        : null;

    return Align(
      alignment: isOut ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.fromLTRB(11, 8, 11, 6),
        constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.82),
        decoration: BoxDecoration(
          color: isOut ? HelmPalette.emeraldDeep : Colors.white,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(isOut ? 16 : 3),
            bottomRight: Radius.circular(isOut ? 3 : 16),
          ),
          border: isOut
              ? null
              : Border.all(color: HelmPalette.borderLight),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            // ⭐ 2026-12-22 — Bulle citée : le message de l'école auquel le
            //    parent a répondu (résolu côté API — corps du template rendu).
            if (hasQuote)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 6),
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: isOut
                      ? Colors.white.withValues(alpha: 0.14)
                      : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(8),
                  border: Border(
                    left: BorderSide(
                      width: 3,
                      color: isOut
                          ? const Color(0xFFA7F3D0)
                          : kWhatsAppGreen,
                    ),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      "L'école${quotedTime != null ? ' · $quotedTime' : ''}",
                      style: TextStyle(
                        fontSize: 8.5,
                        fontWeight: FontWeight.w800,
                        color: isOut
                            ? const Color(0xFFD1FAE5)
                            : const Color(0xFF047857),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      quotedBody,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        height: 1.35,
                        color: isOut
                            ? const Color(0xFFECFDF5)
                            : HelmPalette.graphite700,
                      ),
                    ),
                  ],
                ),
              ),
            if (!isOut && type == 'button')
              Container(
                margin: const EdgeInsets.only(bottom: 5),
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFECFDF5),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFFA7F3D0)),
                ),
                child: const Text('Réponse au bouton',
                    style: TextStyle(
                        fontSize: 8.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF047857))),
              ),
            if (!isOut && type == 'interactive')
              Container(
                margin: const EdgeInsets.only(bottom: 5),
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFF0F9FF),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFFBAE6FD)),
                ),
                child: const Text('Réponse interactive',
                    style: TextStyle(
                        fontSize: 8.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0369A1))),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                body,
                style: TextStyle(
                  fontSize: isMetaMedia ? 10.5 : 12,
                  height: 1.4,
                  fontStyle: isMetaMedia ? FontStyle.italic : FontStyle.normal,
                  color: isOut ? Colors.white : HelmPalette.graphite900,
                ),
              ),
            ),
            const SizedBox(height: 3),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (isOut && isAutoReply)
                  const Padding(
                    padding: EdgeInsets.only(right: 4),
                    child: Text('auto',
                        style: TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white70)),
                  ),
                if (isOut && sentByName != null && !isAutoReply)
                  Flexible(
                    child: Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Text(sentByName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 8.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white70)),
                    ),
                  ),
                Text(_waTime('${msg['createdAt'] ?? ''}'),
                    style: TextStyle(
                        fontSize: 8.5,
                        color: isOut ? Colors.white70 : HelmPalette.graphite500)),
                if (isOut && '${msg['status'] ?? ''}' == 'FAILED')
                  const Padding(
                    padding: EdgeInsets.only(left: 3),
                    child: Icon(Icons.error_outline,
                        size: 11, color: Color(0xFFFCA5A5)),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
