import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/models/models.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'connect_chat_view.dart';
import 'connect_dialogs.dart';
import 'connect_repository.dart';
import 'connect_sections.dart';
// ⭐ 2026-12-22 (demande promoteur) — icône WhatsApp OFFICIELLE sur le rail
// « Réponses WhatsApp » (parité web WhatsAppIcon, fin de l'icône générique).
import 'whatsapp_brand_icon.dart';
// ⭐ 2026-12-21 — Réponses WhatsApp : vue intégrable de la boîte de réception
//    (demande du promoteur : l'entrée doit être DANS le module Helm Connect,
//    pas seulement dans Paramètres → WhatsApp).
import '../settings/whatsapp_inbox_screen.dart';

// ═══════════════════════════════════════════════════════════════════════════
// MODULE HELM CONNECT — réplique complète du panneau `WhatsAppChat.tsx` (web).
//
// Rail de 14 sections (web : rail vertical desktop / barre horizontale mobile) :
//   Discussions · Réponses WhatsApp · Communautés · Annonces · Canaux ·
//   Fichiers · Vocaux · Appels · Facturation · Notifs · Recherche ·
//   Modération · Analytics · Profil
//
// Liste Discussions : filtres Tout/Privées/Groupes/Scolaires/Enseignants/
//   Parents/Administration, invitations en attente, sélection multiple,
//   « + Nouvelle conversation / Nouveau groupe / Nouveau canal ».
// Bootstrap BFF mobile (GET /mobile-bff/connect/bootstrap) puis polling 5 s.
// ═══════════════════════════════════════════════════════════════════════════

enum _ConnectSection {
  discussions('Discussions', Icons.chat_bubble_outline),
  reponsesWhatsApp('Réponses WhatsApp', Icons.forum_outlined),
  communautes('Communautés', Icons.groups_outlined),
  annonces('Annonces', Icons.campaign_outlined),
  canaux('Canaux', Icons.campaign),
  fichiers('Fichiers', Icons.folder_outlined),
  vocaux('Vocaux', Icons.graphic_eq),
  appels('Appels', Icons.call_outlined),
  facturation('Facturation', Icons.credit_card),
  notifs('Notifs', Icons.notifications_outlined),
  recherche('Recherche', Icons.search),
  moderation('Modération', Icons.shield_outlined),
  analytics('Analytics', Icons.bar_chart_outlined),
  profil('Profil', Icons.person_outline);

  const _ConnectSection(this.label, this.icon);
  final String label;
  final IconData icon;
}

class ConnectModuleScreen extends ConsumerStatefulWidget {
  const ConnectModuleScreen({super.key});

  @override
  ConsumerState<ConnectModuleScreen> createState() => _ConnectModuleScreenState();
}

class _ConnectModuleScreenState extends ConsumerState<ConnectModuleScreen> {
  ConnectRepository? _repo;
  String? _myId;
  _ConnectSection _section = _ConnectSection.discussions;

  // Liste Discussions
  List<ConnectConversation> _conversations = const <ConnectConversation>[];
  List<ConnectInvitation> _invitations = const <ConnectInvitation>[];
  Set<String> _hiddenConvIds = const <String>{};
  bool _loading = true;
  String _search = '';
  String _filter = 'ALL';
  final Set<String> _selected = <String>{};
  Timer? _listPoll;
  Timer? _presenceHeartbeat;

  // Conversation ouverte (null = liste/section)
  ConnectConversation? _openConv;

  static const Map<String, String> _filters = <String, String>{
    'ALL': 'Tout',
    'DIRECT': 'Privées',
    'GROUP': 'Groupes',
    'SCHOOL': 'Scolaires',
    'TEACHERS': 'Enseignants',
    'PARENTS': 'Parents',
    'ADMIN': 'Administration',
  };

  @override
  void initState() {
    super.initState();
    final UserModel? user = ref.read(authControllerProvider).user;
    _myId = user?.id;
    _loadConversations();
    // ⭐ Parité web : la LISTE est aussi rafraîchie en continu (badges non-lus
    //    vivants), pas seulement les messages — polling 15 s + heartbeat
    //    présence 30 s (comme le web).
    _listPoll = Timer.periodic(const Duration(seconds: 15),
        (Timer _) => _loadConversations(silent: true));
    _presenceHeartbeat = Timer.periodic(const Duration(seconds: 30), (Timer _) {
      if (_myId != null && _repo != null) _repo!.updatePresence(_myId!);
    });
  }

  @override
  void dispose() {
    _listPoll?.cancel();
    _presenceHeartbeat?.cancel();
    super.dispose();
  }

  Future<void> _loadConversations({bool silent = false}) async {
    if (_myId == null || _myId!.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    _repo ??= ConnectRepository(ref.read(apiClientProvider).dio);
    if (!silent && mounted) setState(() => _loading = true);
    // Conversations cachées localement (parité web : helm_connect_hidden_conv_).
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    _hiddenConvIds =
        (prefs.getStringList('helm_connect_hidden_conv_$_myId') ?? <String>[])
            .toSet();

    // ⭐ BFF MOBILE : agrégat bootstrap (conversations + non-lus + invitations)
    //    en UN appel — indépendance totale du BFF Vercel du web.
    final Map<String, dynamic>? boot = await _repo!.bootstrap(_myId!);
    if (boot != null) {
      final List<Map<String, dynamic>> convRows = boot['conversations'] is List
          ? (boot['conversations'] as List)
              .whereType<Map<String, dynamic>>()
              .toList()
          : const <Map<String, dynamic>>[];
      final List<Map<String, dynamic>> invRows = boot['pendingInvitations'] is List
          ? (boot['pendingInvitations'] as List)
              .whereType<Map<String, dynamic>>()
              .toList()
          : const <Map<String, dynamic>>[];
      if (!mounted) return;
      setState(() {
        _conversations = convRows.map(ConnectConversation.fromJson).toList();
        _invitations = invRows.map(ConnectInvitation.fromJson).toList();
        _loading = false;
      });
    } else {
      // Repli : endpoints directs (même surface API que le web).
      final List<ConnectConversation> list = await _repo!.conversations(_myId!);
      final List<ConnectInvitation> invs = await _repo!.pendingInvitations(_myId!);
      if (!mounted) return;
      setState(() {
        _conversations = list;
        _invitations = invs;
        _loading = false;
      });
    }
    // Actualiser la conversation ouverte en même temps.
    if (_openConv != null) {
      final ConnectConversation? fresh = _conversations
          .where((ConnectConversation c) => c.id == _openConv!.id)
          .firstOrNull;
      if (fresh != null && mounted) _openConv = fresh;
    }
  }

  void _openConversation(ConnectConversation conv) {
    setState(() {
      _openConv = conv;
      _selected.clear();
    });
    if (_myId != null) {
      _repo!.markRead(conv.id, _myId!).then((_) => _loadConversations(silent: true));
    }
  }

  List<ConnectConversation> get _filtered {
    Iterable<ConnectConversation> out =
        _conversations.where((ConnectConversation c) =>
            !_hiddenConvIds.contains(c.id));
    // Filtres (miroir des puces web) : rôle de l'école quand disponible.
    switch (_filter) {
      case 'DIRECT':
        out = out.where((ConnectConversation c) => !c.isGroup);
        break;
      case 'GROUP':
        out = out.where((ConnectConversation c) => c.isGroup);
        break;
      case 'TEACHERS':
        out = out.where((ConnectConversation c) => c.participants.any(
            (ConnectParticipant p) =>
                p.roleLabel?.toLowerCase().contains('enseign') == true ||
                (c.category ?? '').toUpperCase() == 'TEACHERS'));
        break;
      case 'PARENTS':
        out = out.where((ConnectConversation c) => c.participants.any(
            (ConnectParticipant p) =>
                p.roleLabel?.toLowerCase().contains('parent') == true ||
                (c.category ?? '').toUpperCase() == 'PARENTS'));
        break;
      case 'ADMIN':
        out = out.where((ConnectConversation c) => c.participants.any(
            (ConnectParticipant p) =>
                p.roleLabel?.toLowerCase().contains('admin') == true ||
                p.roleLabel?.toLowerCase().contains('directeur') == true ||
                (c.category ?? '').toUpperCase() == 'ADMIN'));
        break;
      case 'SCHOOL':
        out = out.where((ConnectConversation c) =>
            (c.category ?? '').toUpperCase() == 'CLASS' ||
            (c.category ?? '').toUpperCase() == 'SUBJECT');
        break;
      default:
        break;
    }
    if (_search.isNotEmpty) {
      out = out.where((ConnectConversation c) =>
          c.titleFor(_myId ?? '').toLowerCase().contains(_search.toLowerCase()));
    }
    return out.toList();
  }

  int get _totalUnread =>
      _conversations.fold<int>(0, (int s, ConnectConversation c) => s + c.unreadCount);

  /// « Supprimer pour moi » — parité web : les conversations sont cachées
  /// localement (web : localStorage `helm_connect_hidden_conv_<userId>`,
  /// mobile : SharedPreferences avec la MÊME clé).
  Future<void> _deleteSelected() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String key = 'helm_connect_hidden_conv_$_myId';
    final List<String> hidden =
        prefs.getStringList(key) ?? <String>[];
    hidden.addAll(_selected);
    await prefs.setStringList(key, hidden.toSet().toList());
    if (!mounted) return;
    setState(() => _selected.clear());
    _loadConversations(silent: true);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Supprimé pour moi'),
          behavior: SnackBarBehavior.floating));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: HelmPalette.cloud,
      floatingActionButton: _buildFab(),
      body: SafeArea(
        child: _openConv != null
            ? ConnectChatView(
                repo: _repo!,
                myId: _myId ?? '',
                conversation: _openConv!,
                onBack: () => setState(() {
                  _openConv = null;
                  _loadConversations(silent: true);
                }),
                onConversationsChanged: () => _loadConversations(silent: true),
              )
            : Column(
                children: <Widget>[
                  _buildHeader(),
                  _buildRail(),
                  Expanded(child: _buildBody()),
                ],
              ),
      ),
    );
  }

  // ─── En-tête (titre + compteurs, comme le sous-titre web) ──────────────────

  Widget _buildHeader() {
    final int unread = _totalUnread;
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(children: <Widget>[
                  const Text('Helm Connect',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite900)),
                  if (unread > 0) ...<Widget>[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: HelmPalette.navy700,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text('$unread non lu(s)',
                          style: const TextStyle(fontSize: 10.5,
                              color: Colors.white,
                              fontWeight: FontWeight.w700)),
                    ),
                  ],
                ]),
                Text(
                  'Communiquez. Collaborez. Restez connectés. '
                  '— ${_conversations.length} conversation(s)',
                  style: const TextStyle(fontSize: 11.5,
                      color: HelmPalette.graphite500),
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Actualiser',
            icon: const Icon(Icons.refresh, size: 20, color: HelmPalette.navy700),
            onPressed: () => _loadConversations(),
          ),
        ],
      ),
    );
  }

  // ─── Rail de sections (barre horizontale scrollable — parité mobile web) ───

  Widget _buildRail() {
    return Container(
      color: Colors.white,
      height: 56,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        children: _ConnectSection.values.map((_ConnectSection s) {
          final bool active = _section == s && _openConv == null;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 8),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => setState(() {
                _section = s;
                _openConv = null;
                _selected.clear();
              }),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: active
                      ? HelmPalette.navy700.withValues(alpha: 0.1)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: active ? HelmPalette.navy700 : Colors.transparent),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    // ⭐ 2026-12-22 — section Réponses WhatsApp → logo OFFICIEL
                    // WhatsApp (vert de marque) ; les autres sections gardent
                    // leur icône Material héritant de la couleur du rail.
                    _sectionLeadingIcon(s, active: active),
                    const SizedBox(width: 6),
                    Text(s.label,
                        style: TextStyle(fontSize: 12,
                            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                            color: active
                                ? HelmPalette.navy700
                                : HelmPalette.graphite700)),
                  ],
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  // ─── Corps selon la section ────────────────────────────────────────────────

  /// ⭐ 2026-12-22 — Icône de tête d'une section du rail : le logo WhatsApp
  /// OFFICIEL pour « Réponses WhatsApp » (demande promoteur : reconnaître
  /// WhatsApp d'un coup d'œil), icônes Material pour les autres sections.
  Widget _sectionLeadingIcon(_ConnectSection s, {required bool active}) {
    if (s == _ConnectSection.reponsesWhatsApp) {
      return const WhatsAppBrandIcon(size: 16); // vert officiel #25D366
    }
    return Icon(s.icon, size: 16,
        color: active ? HelmPalette.navy700 : HelmPalette.graphite500);
  }

  Widget _buildBody() {
    switch (_section) {
      case _ConnectSection.discussions:
        return _buildDiscussions();
      case _ConnectSection.reponsesWhatsApp:
        // ⭐ 2026-12-21 — Boîte de réception WhatsApp (réponses des parents)
        //   affichée DANS le module Helm Connect — même intégration que le web
        //   (rail « Réponses WhatsApp » de WhatsAppChat.tsx).
        return const WhatsappInboxView();
      case _ConnectSection.communautes:
        return ConnectCommunautesSection(onOpenConversation: _openConversation);
      case _ConnectSection.annonces:
        return const ConnectAnnoncesSection();
      case _ConnectSection.canaux:
        return const ConnectCanauxSection();
      case _ConnectSection.fichiers:
        return const ConnectFichiersSection();
      case _ConnectSection.vocaux:
        return const ConnectVocauxSection();
      case _ConnectSection.appels:
        return ConnectAppelsSection(onOpenConversation: _openConversation);
      case _ConnectSection.facturation:
        return const ConnectFacturationSection();
      case _ConnectSection.notifs:
        return const ConnectNotifsSection();
      case _ConnectSection.recherche:
        return const ConnectRechercheSection();
      case _ConnectSection.moderation:
        return const ConnectModerationSection();
      case _ConnectSection.analytics:
        return const ConnectAnalyticsSection();
      case _ConnectSection.profil:
        return const ConnectProfilSection();
    }
  }

  // ─── Liste Discussions ─────────────────────────────────────────────────────

  Widget _buildDiscussions() {
    final bool selecting = _selected.isNotEmpty;
    final List<ConnectConversation> visible = _filtered;
    return Column(
      children: <Widget>[
        // ── Bandeau invitations en attente ──
        if (_invitations.isNotEmpty && !selecting)
          Container(
            margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: HelmPalette.gold500.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: HelmPalette.gold600.withValues(alpha: 0.4)),
            ),
            child: Column(
              children: _invitations
                  .map((ConnectInvitation inv) => Row(
                        children: <Widget>[
                          const Icon(Icons.mail_outline, size: 16,
                              color: HelmPalette.goldText),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${inv.senderName ?? 'Un membre'} vous a invité à discuter',
                              style: const TextStyle(fontSize: 12.5),
                              maxLines: 1, overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          TextButton(
                            onPressed: () async {
                              await _repo!.acceptInvitation(inv.id, _myId!);
                              _loadConversations(silent: true);
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                        content: Text('Invitation acceptée'),
                                        behavior: SnackBarBehavior.floating));
                              }
                            },
                            child: const Text('Accepter',
                                style: TextStyle(fontSize: 12,
                                    color: HelmPalette.emeraldDeep)),
                          ),
                          TextButton(
                            onPressed: () async {
                              await _repo!.declineInvitation(inv.id, _myId!);
                              _loadConversations(silent: true);
                            },
                            child: const Text('Refuser',
                                style: TextStyle(fontSize: 12,
                                    color: HelmPalette.crimson500)),
                          ),
                        ],
                      ))
                  .toList(),
            ),
          ),
        // ── Barre sélection multiple ──
        if (selecting)
          Container(
            color: HelmPalette.navy700,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: <Widget>[
                Text('${_selected.length} sélectionnée(s)',
                    style: const TextStyle(color: Colors.white, fontSize: 13)),
                const Spacer(),
                TextButton.icon(
                  onPressed: _deleteSelected,
                  icon: const Icon(Icons.delete_outline, size: 16,
                      color: Colors.white),
                  label: const Text('Supprimer',
                      style: TextStyle(color: Colors.white, fontSize: 12.5)),
                ),
                TextButton(
                  onPressed: () => setState(() => _selected.clear()),
                  child: const Text('Annuler',
                      style: TextStyle(color: Colors.white70, fontSize: 12.5)),
                ),
              ],
            ),
          ),
        // ── Recherche + filtres ──
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
          child: Column(
            children: <Widget>[
              TextField(
                onChanged: (String v) => setState(() => _search = v),
                decoration: const InputDecoration(
                  hintText: 'Rechercher une conversation…',
                  prefixIcon: Icon(Icons.search, size: 19),
                  isDense: true,
                  border: OutlineInputBorder(),
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 32,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: _filters.entries
                      .map((MapEntry<String, String> e) => Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(e.value,
                                  style: const TextStyle(fontSize: 11.5)),
                              selected: _filter == e.key,
                              onSelected: (bool v) =>
                                  setState(() => _filter = e.key),
                            ),
                          ))
                      .toList(),
                ),
              ),
            ],
          ),
        ),
        // ── Liste ──
        Expanded(
          child: _loading
              ? ListView(
                  padding: const EdgeInsets.all(12),
                  children: List<Widget>.generate(
                      7, (int i) => const Padding(
                            padding: EdgeInsets.only(bottom: 8),
                            child: ShimmerBox(height: 62),
                          )),
                )
              : visible.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(Icons.chat_bubble_outline, size: 42,
                              color: HelmPalette.graphite500
                                  .withValues(alpha: 0.4)),
                          const SizedBox(height: 10),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 32),
                            child: Text(
                              'Aucune conversation. Ouvrez une conversation '
                              'depuis la version web — elle apparaîtra ici, '
                              'ou créez-en une avec le bouton +.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 13,
                                  color: HelmPalette.graphite500, height: 1.5),
                            ),
                          ),
                        ],
                      ),
                    )
                  : RefreshIndicator(
                      color: HelmPalette.navy700,
                      onRefresh: () => _loadConversations(silent: true),
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 90),
                        itemCount: visible.length,
                        itemBuilder: (BuildContext c, int i) {
                          final ConnectConversation conv = visible[i];
                          final bool isSelected = _selected.contains(conv.id);
                          return _ConversationTile(
                            conv: conv,
                            myId: _myId ?? '',
                            selected: isSelected,
                            selecting: selecting,
                            onTap: () {
                              if (selecting) {
                                setState(() => isSelected
                                    ? _selected.remove(conv.id)
                                    : _selected.add(conv.id));
                              } else {
                                _openConversation(conv);
                              }
                            },
                            onLongPress: () =>
                                setState(() => _selected.add(conv.id)),
                          );
                        },
                      ),
                    ),
        ),
      ],
    );
  }

  // ─── FAB « + » (Nouvelle conversation / groupe / canal) ────────────────────

  Widget? _buildFab() {
    if (_openConv != null || _section != _ConnectSection.discussions) return null;
    return FloatingActionButton.extended(
      backgroundColor: HelmPalette.navy700,
      foregroundColor: Colors.white,
      heroTag: 'connect-new',
      icon: const Icon(Icons.add, size: 20),
      label: const Text('Nouvelle', style: TextStyle(fontSize: 13)),
      onPressed: () {
        showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
          builder: (BuildContext bctx) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('Nouveau',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                ),
                ListTile(
                  leading: const Icon(Icons.person_add_alt_1, color: HelmPalette.navy700),
                  title: const Text('Nouvelle conversation'),
                  onTap: () {
                    Navigator.pop(bctx);
                    showNewConversationSheet(context, ref, _repo!, _myId ?? '',
                        onCreated: () => _loadConversations(silent: true));
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.group_add, color: HelmPalette.navy700),
                  title: const Text('Nouveau groupe'),
                  onTap: () {
                    Navigator.pop(bctx);
                    showNewGroupSheet(context, ref, _repo!, _myId ?? '',
                        onCreated: () => _loadConversations(silent: true));
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.campaign, color: HelmPalette.navy700),
                  title: const Text('Nouveau canal'),
                  onTap: () {
                    Navigator.pop(bctx);
                    showNewChannelSheet(context, ref, _repo!, _myId ?? '',
                        onCreated: () => _loadConversations(silent: true));
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ─── Tuile de conversation (parité visuelle du web) ─────────────────────────

class _ConversationTile extends StatelessWidget {
  final ConnectConversation conv;
  final String myId;
  final bool selected;
  final bool selecting;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const _ConversationTile({
    required this.conv,
    required this.myId,
    required this.selected,
    required this.selecting,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final bool unread = conv.unreadCount > 0;
    final String title = conv.titleFor(myId);
    // ⭐ Aperçu masqué (miroir web :5784) — chiffré E2E → « 🔒 Message
    //    chiffré », HTML retiré. Plus JAMAIS de « E2E:jA0ECQ… » brut.
    final String masked = conv.maskedPreview;
    final String preview = conv.lastMessageSenderId == myId && conv.isGroup
        ? (masked.isEmpty ? 'Vous' : 'Vous : $masked')
        : masked;
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
            color: selected
                ? HelmPalette.navy700
                : unread
                    ? HelmPalette.navy700.withValues(alpha: 0.35)
                    : HelmPalette.borderLight,
            width: selected || unread ? 1.4 : 1),
      ),
      child: ListTile(
        onTap: onTap,
        onLongPress: onLongPress,
        leading: Stack(
          children: <Widget>[
            ConvAvatar(conv: conv, myId: myId),
            if (selecting)
              Positioned(
                right: 0, bottom: 0,
                child: Container(
                  width: 18, height: 18,
                  decoration: BoxDecoration(
                    color: selected ? HelmPalette.navy700 : Colors.white,
                    shape: BoxShape.circle,
                    border: Border.all(color: HelmPalette.navy700, width: 1.5),
                  ),
                  child: selected
                      ? const Icon(Icons.check, size: 12, color: Colors.white)
                      : null,
                ),
              ),
          ],
        ),
        title: Row(
          children: <Widget>[
            Expanded(
              child: Text(title,
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14,
                      fontWeight: unread ? FontWeight.w800 : FontWeight.w600,
                      color: HelmPalette.graphite900)),
            ),
            Text(connectListTime(conv.lastMessageAt),
                style: TextStyle(fontSize: 10.5,
                    color: unread
                        ? HelmPalette.navy700
                        : HelmPalette.graphite500)),
          ],
        ),
        subtitle: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                preview.isEmpty ? 'Aucun message' : preview,
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12,
                    color: unread
                        ? HelmPalette.graphite900
                        : HelmPalette.graphite500),
              ),
            ),
            if (unread)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: HelmPalette.navy700,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text('${conv.unreadCount}',
                    style: const TextStyle(fontSize: 10.5, color: Colors.white)),
              ),
          ],
        ),
      ),
    );
  }
}

/// Avatar à initiales (miroir ConvAvatar du web : navy pour groupe,
/// bleu pour direct).
class ConvAvatar extends StatelessWidget {
  final ConnectConversation conv;
  final String myId;
  const ConvAvatar({super.key, required this.conv, required this.myId});

  @override
  Widget build(BuildContext context) {
    final String title = conv.titleFor(myId);
    return CircleAvatar(
      radius: 22,
      backgroundColor: conv.isGroup ? HelmPalette.navy900 : HelmPalette.navy700,
      child: Text(title.isNotEmpty ? title[0].toUpperCase() : '?',
          style: const TextStyle(color: Colors.white,
              fontSize: 14, fontWeight: FontWeight.w700)),
    );
  }
}
