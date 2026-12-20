import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'connect_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Dialogues & feuilles modales HELM CONNECT — miroir des modales du web
// (`WhatsAppChat.tsx`) : libellés identiques, mêmes actions.
// ═══════════════════════════════════════════════════════════════════════════

void _toast(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
  );
}

// ─── Feuille générique ───────────────────────────────────────────────────────

class ConnectSheet extends StatelessWidget {
  final String title;
  final Widget child;
  final List<Widget>? actions;
  const ConnectSheet({super.key, required this.title, required this.child, this.actions});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 16, right: 16, top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(children: <Widget>[
              Expanded(
                child: Text(title,
                    style: const TextStyle(
                        fontSize: 17, fontWeight: FontWeight.w700,
                        color: HelmPalette.graphite900)),
              ),
            ]),
            const SizedBox(height: 14),
            child,
          ],
        ),
      ),
    );
  }
}

// ─── 1. Nouvelle conversation (recherche « nom, email ou téléphone ») ────────

Future<void> showNewConversationSheet(
    BuildContext context, WidgetRef ref, ConnectRepository repo, String myId,
    {required VoidCallback onCreated}) async {
  final TextEditingController q = TextEditingController();
  List<ConnectUser> results = <ConnectUser>[];
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (BuildContext ctx) => StatefulBuilder(
      builder: (BuildContext bctx, void Function(void Function()) setS) =>
          Padding(
        padding: EdgeInsets.only(
            left: 16, right: 16, top: 16,
            bottom: MediaQuery.of(bctx).viewInsets.bottom + 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const Text('Nouvelle conversation',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite900)),
            const SizedBox(height: 6),
            const Text('Recherche par nom, email ou téléphone',
                style: TextStyle(fontSize: 12.5, color: HelmPalette.graphite500)),
            const SizedBox(height: 12),
            TextField(
              controller: q,
              decoration: const InputDecoration(
                hintText: 'Rechercher…',
                prefixIcon: Icon(Icons.search, size: 20),
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (String v) async {
                if (v.trim().length < 2) {
                  setS(() => results = <ConnectUser>[]);
                  return;
                }
                final List<ConnectUser> r =
                    await repo.searchUsers(myId, v.trim());
                setS(() => results = r);
              },
            ),
            const SizedBox(height: 10),
            ...results.map((ConnectUser u) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: HelmPalette.navy800,
                    child: Text(u.fullName.isNotEmpty
                        ? u.fullName[0].toUpperCase()
                        : '?',
                        style: const TextStyle(color: Colors.white)),
                  ),
                  title: Text(u.fullName.isEmpty ? u.email ?? u.id : u.fullName,
                      style: const TextStyle(fontSize: 14,
                          fontWeight: FontWeight.w600)),
                  subtitle: u.roleLabel != null
                      ? Text(u.roleLabel!, style: const TextStyle(fontSize: 12))
                      : null,
                  trailing: const Icon(Icons.chat_bubble_outline, size: 18,
                      color: HelmPalette.navy700),
                  onTap: () async {
                    final ConnectConversation? conv =
                        await repo.createDirect(myId, u.id);
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (conv != null) {
                      onCreated();
                    } else if (context.mounted) {
                      _toast(context, 'Conversation créée — actualisez la liste');
                      onCreated();
                    }
                  },
                )),
            if (results.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: Text('Saisissez au moins 2 caractères.',
                    style: TextStyle(fontSize: 12.5,
                        color: HelmPalette.graphite500)),
              ),
          ],
        ),
      ),
    ),
  );
}

// ─── 2. Nouveau groupe (Sélection rapide par audience + Recherche manuelle) ──

Future<void> showNewGroupSheet(
    BuildContext context, WidgetRef ref, ConnectRepository repo, String myId,
    {required VoidCallback onCreated}) async {
  final TextEditingController name = TextEditingController();
  final TextEditingController desc = TextEditingController();
  final TextEditingController q = TextEditingController();
  final Set<String> selected = <String>{};
  final List<ConnectUser> manual = <ConnectUser>[];
  bool quick = true;
  Map<String, dynamic>? audiences;

  Future<void> loadAudiences(void Function(void Function()) setS) async {
    final dynamic raw = await repo.audiences();
    if (raw is Map<String, dynamic>) setS(() => audiences = raw);
  }

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (BuildContext ctx) => StatefulBuilder(
      builder: (BuildContext bctx, void Function(void Function()) setS) {
        loadAudiences(setS);
        final List<Widget> audienceChips = <Widget>[];
        if (audiences != null) {
          final List<dynamic> classes =
              audiences!['classes'] is List ? audiences!['classes'] as List : <dynamic>[];
          final List<dynamic> levels =
              audiences!['levels'] is List ? audiences!['levels'] as List : <dynamic>[];
          audienceChips.add(const Text('Audiences rapides',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)));
          const Map<String, String> quickTypes = <String, String>{
            'ALL_PARENTS': 'Tous les parents',
            'ALL_TEACHERS': 'Tous les enseignants',
            'ALL_STAFF': 'Personnel administratif',
            'ALL_ADMIN': 'Administration',
          };
          audienceChips.add(Wrap(
            spacing: 6, runSpacing: 6,
            children: quickTypes.entries
                .map((MapEntry<String, String> e) => ActionChip(
                      label: Text(e.value, style: const TextStyle(fontSize: 12)),
                      onPressed: () async {
                        final List<String> ids =
                            await repo.resolveAudience(e.key);
                        setS(() => selected.addAll(ids));
                        _toast(bctx, '${ids.length} membres sélectionnés');
                      },
                    ))
                .toList(),
          ));
          if (levels.isNotEmpty) {
            audienceChips.add(Wrap(
              spacing: 6, runSpacing: 6,
              children: levels
                  .map((dynamic l) => ActionChip(
                        label: Text('${_audLabel(l)}',
                            style: const TextStyle(fontSize: 12)),
                        onPressed: () async {
                          final Map<String, dynamic> lm =
                              l is Map<String, dynamic> ? l : <String, dynamic>{};
                          final List<String> ids = await repo.resolveAudience(
                              'LEVEL',
                              levelId: _s2(lm['id']),
                              levelCategory: _s2(lm['category']));
                          setS(() => selected.addAll(ids));
                        },
                      ))
                  .toList(),
            ));
          }
          if (classes.isNotEmpty) {
            audienceChips.add(Wrap(
              spacing: 6, runSpacing: 6,
              children: classes
                  .map((dynamic c) => ActionChip(
                        label: Text('${_audLabel(c)}',
                            style: const TextStyle(fontSize: 12)),
                        onPressed: () async {
                          final Map<String, dynamic> cm =
                              c is Map<String, dynamic> ? c : <String, dynamic>{};
                          final List<String> ids = await repo.resolveAudience(
                              'CLASS',
                              classId: _s2(cm['id']));
                          setS(() => selected.addAll(ids));
                        },
                      ))
                  .toList(),
            ));
          }
        }

        return Padding(
          padding: EdgeInsets.only(
              left: 16, right: 16, top: 16,
              bottom: MediaQuery.of(bctx).viewInsets.bottom + 16),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const Text('Nouveau groupe',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700,
                        color: HelmPalette.graphite900)),
                const SizedBox(height: 12),
                Row(children: <Widget>[
                  Expanded(
                    child: ChoiceChip(
                      label: const Text('Sélection rapide'),
                      selected: quick,
                      onSelected: (bool v) => setS(() => quick = true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ChoiceChip(
                      label: const Text('Recherche manuelle'),
                      selected: !quick,
                      onSelected: (bool v) => setS(() => quick = false),
                    ),
                  ),
                ]),
                const SizedBox(height: 10),
                TextField(
                  controller: name,
                  decoration: const InputDecoration(
                      labelText: 'Nom du groupe',
                      border: OutlineInputBorder(), isDense: true),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: desc,
                  decoration: const InputDecoration(
                      labelText: 'Description (optionnelle)',
                      border: OutlineInputBorder(), isDense: true),
                ),
                const SizedBox(height: 10),
                if (quick) ...audienceChips,
                if (!quick) ...<Widget>[
                  TextField(
                    controller: q,
                    decoration: const InputDecoration(
                        hintText: 'Rechercher des membres…',
                        prefixIcon: Icon(Icons.search, size: 20),
                        border: OutlineInputBorder(), isDense: true),
                    onChanged: (String v) async {
                      if (v.trim().length < 2) return;
                      final List<ConnectUser> r =
                          await repo.searchUsers(myId, v.trim());
                      setS(() => manual
                        ..clear()
                        ..addAll(r));
                    },
                  ),
                  ...manual.map((ConnectUser u) => CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: selected.contains(u.id),
                        title: Text(u.fullName.isEmpty
                            ? u.email ?? u.id
                            : u.fullName,
                            style: const TextStyle(fontSize: 13.5)),
                        onChanged: (bool? v) => setS(() => v == true
                            ? selected.add(u.id)
                            : selected.remove(u.id)),
                      )),
                ],
                const SizedBox(height: 6),
                Text('${selected.length} membre(s) sélectionné(s)',
                    style: const TextStyle(fontSize: 12.5,
                        color: HelmPalette.graphite500)),
                const SizedBox(height: 12),
                GradientButton(
                  label: 'Créer le groupe',
                  onPressed: () async {
                    if (name.text.trim().isEmpty) return;
                    final bool ok = await _busy<bool>(bctx, () async {
                      final ConnectConversation? conv = await repo.createGroup(
                          myId, name.text.trim(),
                          description: desc.text.trim(),
                          participantIds: selected.toList(),
                          category: 'OTHER');
                      return conv != null;
                    }) ?? false;
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (ok) {
                      onCreated();
                      if (context.mounted) _toast(context, 'Groupe créé');
                    } else if (context.mounted) {
                      _toast(context, 'Création impossible — vérifiez la connexion');
                    }
                  },
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

String _audLabel(dynamic a) {
  if (a is Map<String, dynamic>) {
    return (a['name'] ?? a['label'] ?? a['title'] ?? '').toString();
  }
  return a.toString();
}

String? _s2(dynamic v) =>
    v == null ? null : (v is String ? v : v.toString());

Future<T?> _busy<T>(BuildContext ctx, Future<T> Function() job) async {
  showDialog<void>(
    context: ctx,
    barrierDismissible: false,
    builder: (BuildContext c) => const Center(
        child: CircularProgressIndicator(color: HelmPalette.navy700)),
  );
  try {
    return await job();
  } finally {
    if (ctx.mounted) Navigator.of(ctx, rootNavigator: true).pop();
  }
}

// ─── 3. Nouveau canal broadcast ──────────────────────────────────────────────

Future<void> showNewChannelSheet(
    BuildContext context, WidgetRef ref, ConnectRepository repo, String myId,
    {required VoidCallback onCreated}) async {
  final TextEditingController name = TextEditingController();
  final TextEditingController desc = TextEditingController();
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
          const Text('Nouveau canal',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700,
                  color: HelmPalette.graphite900)),
          const SizedBox(height: 4),
          const Text('Diffusion unidirectionnelle — badge « Officiel »',
              style: TextStyle(fontSize: 12, color: HelmPalette.graphite500)),
          const SizedBox(height: 12),
          TextField(
            controller: name,
            decoration: const InputDecoration(
                labelText: 'Nom du canal',
                border: OutlineInputBorder(), isDense: true),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: desc,
            decoration: const InputDecoration(
                labelText: 'Description (optionnelle)',
                border: OutlineInputBorder(), isDense: true),
          ),
          const SizedBox(height: 12),
          GradientButton(
            label: 'Créer le canal',
            onPressed: () async {
              if (name.text.trim().isEmpty) return;
              await _busy(bctx, () =>
                  repo.createChannel(myId, name.text.trim(),
                      description: desc.text.trim()));
              if (bctx.mounted) Navigator.pop(bctx);
              onCreated();
              if (context.mounted) _toast(context, 'Canal créé');
            },
          ),
        ],
      ),
    ),
  );
}

// ─── 4. Actions message (Répondre, Copier, Épingler, Transférer…) ────────────

Future<void> showMessageActionsSheet(
  BuildContext context,
  WidgetRef ref,
  ConnectRepository repo,
  String myId,
  ConnectConversation conv,
  ConnectMessage msg, {
  required VoidCallback onRefresh,
  required ValueChanged<ConnectMessage> onReply,
  required ValueChanged<ConnectMessage> onEdit,
  String? plainContent,
}) async {
  final bool mine = msg.senderId == myId;
  final bool canPin = conv.roleFor(myId) == 'ADMIN' || conv.roleFor(myId) == 'MODERATOR';
  // ⭐ E2EE : texte en clair quand il est déchiffré — jamais le chiffré brut.
  final String copyTarget = msg.isE2EE
      ? (plainContent ?? '')
      : (msg.content ?? '');
  final bool editable =
      mine && msg.type == 'TEXT' && (!msg.isE2EE || copyTarget.isNotEmpty);
  await showModalBottomSheet<void>(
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
              children: <ListTile>[
                ListTile(
                  leading: const Icon(Icons.reply),
                  title: const Text('Répondre'),
                  onTap: () { Navigator.pop(bctx); onReply(msg); },
                ),
                ListTile(
                  leading: const Icon(Icons.copy),
                  title: const Text('Copier le texte'),
                  onTap: () {
                    Navigator.pop(bctx);
                    if (copyTarget.isEmpty) {
                      _toast(bctx, 'Message chiffré — copie impossible');
                    } else {
                      copyText(context, copyTarget);
                    }
                  },
                ),
                if (canPin || mine)
                  ListTile(
                    leading: Icon(msg.isPinned ? Icons.push_pin_outlined : Icons.push_pin),
                    title: Text(msg.isPinned ? 'Désépingler' : 'Épingler'),
                    onTap: () async {
                      Navigator.pop(bctx);
                      if (msg.isPinned) {
                        await repo.unpin(conv.id, msg.id, myId);
                      } else {
                        await repo.pin(conv.id, msg.id, myId);
                      }
                      onRefresh();
                    },
                  ),
                ListTile(
                  leading: const Icon(Icons.forward),
                  title: const Text('Transférer'),
                  onTap: () async {
                    Navigator.pop(bctx);
                    await showForwardSheet(context, ref, repo, myId, msg);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.star_border),
                  title: Text(msg.isImportant
                      ? 'Retirer le marquage important'
                      : 'Marquer important'),
                  onTap: () async {
                    Navigator.pop(bctx);
                    await repo.toggleImportant(msg.id, myId, !msg.isImportant);
                    onRefresh();
                  },
                ),
                if (editable)
                  ListTile(
                    leading: const Icon(Icons.edit),
                    title: const Text('Modifier'),
                    onTap: () { Navigator.pop(bctx); onEdit(msg); },
                  ),
                ListTile(
                  leading: const Icon(Icons.delete_outline),
                  title: const Text('Supprimer pour moi'),
                  onTap: () async {
                    Navigator.pop(bctx);
                    await repo.deleteForMe(conv.id, msg.id, myId);
                    onRefresh();
                  },
                ),
                if (mine)
                  ListTile(
                    leading: const Icon(Icons.delete_forever),
                    title: const Text('Supprimer pour tous'),
                    onTap: () async {
                      Navigator.pop(bctx);
                      await repo.deleteForEveryone(conv.id, msg.id, myId);
                      onRefresh();
                    },
                  ),
                ListTile(
                  leading: const Icon(Icons.flag_outlined),
                  title: const Text('Signaler'),
                  onTap: () async {
                    Navigator.pop(bctx);
                    await showReportSheet(context, repo, msg);
                  },
                ),
                if (msg.type == 'AUDIO')
                  ListTile(
                    leading: const Icon(Icons.graphic_eq),
                    title: const Text('Transcrire (Whisper)'),
                    onTap: () async {
                      Navigator.pop(bctx);
                      final String? t = await repo.transcribe(msg.id);
                      if (context.mounted) {
                        _toast(context, t ?? 'Transcription indisponible');
                      }
                    },
                  ),
              ].map((ListTile t) => t).toList(),
            ),
          ),
        ),
      ),
    ),
  );
}

// ─── 5. Transférer vers… ─────────────────────────────────────────────────────

Future<void> showForwardSheet(BuildContext context, WidgetRef ref,
    ConnectRepository repo, String myId, ConnectMessage msg) async {
  List<ConnectConversation> convs = <ConnectConversation>[];
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (BuildContext bctx) => StatefulBuilder(
      builder: (BuildContext bctx2, void Function(void Function()) setS) {
        if (convs.isEmpty) {
          repo.conversations(myId).then((List<ConnectConversation> l) {
            convs = l;
            setS(() {});
          });
        }
        return SizedBox(
          height: MediaQuery.of(bctx2).size.height * 0.6,
          child: Column(
            children: <Widget>[
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('Transférer vers…',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700,
                        color: HelmPalette.graphite900)),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: convs.length,
                  itemBuilder: (BuildContext c, int i) {
                    final ConnectConversation cv = convs[i];
                    return ListTile(
                      leading: CircleAvatar(
                        backgroundColor: cv.isGroup
                            ? HelmPalette.navy900
                            : HelmPalette.navy700,
                        child: Text(cv.titleFor(myId).isNotEmpty
                            ? cv.titleFor(myId)[0].toUpperCase()
                            : '?',
                            style: const TextStyle(color: Colors.white)),
                      ),
                      title: Text(cv.titleFor(myId),
                          style: const TextStyle(fontSize: 14)),
                      onTap: () async {
                        Navigator.pop(bctx2);
                        await repo.forward(msg.id, myId, cv.id);
                        if (context.mounted) {
                          _toast(context, 'Message transféré vers ${cv.titleFor(myId)}');
                        }
                      },
                    );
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

// ─── 6. Signaler un message ──────────────────────────────────────────────────

Future<void> showReportSheet(
    BuildContext context, ConnectRepository repo, ConnectMessage msg) async {
  final TextEditingController reason = TextEditingController();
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
          const Text('Signaler ce message',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700,
                  color: HelmPalette.crimson600)),
          const SizedBox(height: 12),
          TextField(
            controller: reason,
            maxLines: 3,
            decoration: const InputDecoration(
                hintText: 'Motif du signalement…',
                border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          GradientButton(
            label: 'Envoyer le signalement',
            onPressed: () async {
              await repo.reportMessage(msg.id, msg.senderId, reason.text.trim());
              if (bctx.mounted) Navigator.pop(bctx);
              if (context.mounted) _toast(context, 'Signalement envoyé');
            },
          ),
        ],
      ),
    ),
  );
}

// ─── 7. Membres + Gestion + Inviter ─────────────────────────────────────────

Future<void> showMembersSheet(
  BuildContext context,
  WidgetRef ref,
  ConnectRepository repo,
  String myId,
  ConnectConversation conv, {
  required VoidCallback onRefresh,
}) async {
  List<ConnectMember> members = <ConnectMember>[];
  List<ConnectAuditLog> logs = <ConnectAuditLog>[];
  int tab = 0; // 0 Membres · 1 Gestion · 2 Inviter
  final bool canManage = conv.roleFor(myId) == 'ADMIN';
  final TextEditingController invQ = TextEditingController();
  List<ConnectUser> invitables = <ConnectUser>[];

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (BuildContext bctx) => StatefulBuilder(
      builder: (BuildContext bctx2, void Function(void Function()) setS) {
        if (members.isEmpty) {
          repo.members(conv.id, myId).then((List<ConnectMember> l) {
            members = l;
            setS(() {});
          });
        }
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(bctx2).viewInsets.bottom),
          child: SizedBox(
            // ⭐ P2 — hauteur réduite du viewInsets pour éviter l'overflow
            //    quand le clavier virtuel s'ouvre (les champs restent accessibles).
            height: MediaQuery.of(bctx2).size.height * 0.72 -
                MediaQuery.of(bctx2).viewInsets.bottom,
            child: Column(
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Text('Membres · ${conv.titleFor(myId)}',
                      style: const TextStyle(fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: HelmPalette.graphite900)),
                ),
                Row(children: <Widget>[
                  const SizedBox(width: 12),
                  Expanded(
                    child: ChoiceChip(
                      label: const Text('Membres'),
                      selected: tab == 0,
                      onSelected: (bool v) => setS(() => tab = 0),
                    ),
                  ),
                  if (canManage)
                    Expanded(
                      child: ChoiceChip(
                        label: const Text('Gestion'),
                        selected: tab == 1,
                        onSelected: (bool v) async {
                          setS(() => tab = 1);
                          logs = await repo.auditLogs(conv.id, myId);
                          setS(() {});
                        },
                      ),
                    ),
                  Expanded(
                    child: ChoiceChip(
                      label: const Text('Inviter'),
                      selected: tab == 2,
                      onSelected: (bool v) => setS(() => tab = 2),
                    ),
                  ),
                  const SizedBox(width: 12),
                ]),
                const Divider(height: 16),
                Expanded(
                  child: tab == 0
                      ? ListView.builder(
                          itemCount: members.length,
                          itemBuilder: (BuildContext c, int i) {
                            final ConnectMember m = members[i];
                            return ListTile(
                              dense: true,
                              leading: Stack(children: <Widget>[
                                CircleAvatar(
                                  backgroundColor: HelmPalette.navy800,
                                  child: Text(m.fullName.isNotEmpty
                                      ? m.fullName[0].toUpperCase() : '?',
                                      style: const TextStyle(color: Colors.white)),
                                ),
                                if (m.isOnline)
                                  Positioned(
                                    right: 0, bottom: 0,
                                    child: Container(width: 10, height: 10,
                                        decoration: BoxDecoration(
                                            color: HelmPalette.emerald,
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                                color: Colors.white, width: 1.5))),
                                  ),
                              ]),
                              title: Text(m.fullName,
                                  style: const TextStyle(fontSize: 14,
                                      fontWeight: FontWeight.w600)),
                              subtitle: Text(m.roleLabel,
                                  style: const TextStyle(fontSize: 12,
                                      color: HelmPalette.graphite500)),
                              trailing: m.pendingApproval && canManage
                                  ? Row(mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        IconButton(
                                          icon: const Icon(Icons.check, size: 20,
                                              color: HelmPalette.emerald),
                                          tooltip: 'Approuver l\'entrée',
                                          onPressed: () async {
                                            await repo.approveMember(
                                                conv.id, m.userId, myId);
                                            setS(() => members.remove(m));
                                          },
                                        ),
                                        IconButton(
                                          icon: const Icon(Icons.close, size: 20,
                                              color: HelmPalette.crimson500),
                                          tooltip: 'Refuser',
                                          onPressed: () async {
                                            await repo.rejectMember(
                                                conv.id, m.userId, myId);
                                            setS(() => members.remove(m));
                                          },
                                        ),
                                      ])
                                  : (m.role == 'ADMIN'
                                      ? const Icon(Icons.verified_user,
                                          size: 16, color: HelmPalette.navy700)
                                      : null),
                              onLongPress: canManage && !m.pendingApproval
                                  ? () => _memberActions(context, repo, myId, conv, m, setS,
                                      () async {
                                      members = await repo.members(conv.id, myId);
                                    })
                                  : null,
                            );
                          },
                        )
                      : tab == 1
                          ? ListView(
                              children: <Widget>[
                                const Padding(
                                  padding: EdgeInsets.all(12),
                                  child: Text('Mode lent',
                                      style: TextStyle(fontWeight: FontWeight.w700)),
                                ),
                                Wrap(spacing: 6, runSpacing: 6, children: <int>[
                                  0, 5, 10, 15, 30, 60, 300,
                                ].map((int s) => ActionChip(
                                      label: Text(s == 0 ? 'Désactivé'
                                          : s < 60 ? '$s s' : '${s ~/ 60} min',
                                          style: const TextStyle(fontSize: 12)),
                                      onPressed: () async {
                                        await repo.setSlowMode(
                                            conv.id, myId, s);
                                        if (bctx2.mounted) {
                                          _toast(bctx2, 'Mode lent : $s');
                                        }
                                      },
                                    )).toList()),
                                const Padding(
                                  padding: EdgeInsets.fromLTRB(12, 16, 12, 4),
                                  child: Text('Journal d\'audit',
                                      style: TextStyle(fontWeight: FontWeight.w700)),
                                ),
                                if (logs.isEmpty)
                                  const Padding(
                                    padding: EdgeInsets.all(12),
                                    child: Text('Aucune action enregistrée.',
                                        style: TextStyle(fontSize: 12.5,
                                            color: HelmPalette.graphite500)),
                                  )
                                else
                                  ...logs.map((ConnectAuditLog l) => ListTile(
                                        dense: true,
                                        leading: const Icon(Icons.history,
                                            size: 18),
                                        title: Text(l.action,
                                            style: const TextStyle(fontSize: 13)),
                                        subtitle: Text(
                                            '${l.actorName ?? ''} → ${l.targetName ?? ''}',
                                            style: const TextStyle(fontSize: 11.5)),
                                      )),
                              ],
                            )
                          : ListView(
                              children: <Widget>[
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: TextField(
                                    controller: invQ,
                                    decoration: const InputDecoration(
                                        hintText: 'Rechercher des membres invitable…',
                                        prefixIcon: Icon(Icons.search, size: 20),
                                        border: OutlineInputBorder(),
                                        isDense: true),
                                    onChanged: (String v) async {
                                      final List<ConnectUser> r =
                                          await repo.invitable(conv.id, myId,
                                              q: v.trim());
                                      setS(() => invitables
                                        ..clear()
                                        ..addAll(r));
                                    },
                                  ),
                                ),
                                ...invitables.map((ConnectUser u) => ListTile(
                                      dense: true,
                                      title: Text(u.fullName,
                                          style: const TextStyle(fontSize: 13.5)),
                                      subtitle: u.roleLabel != null
                                          ? Text(u.roleLabel!,
                                              style: const TextStyle(fontSize: 11.5))
                                          : null,
                                      trailing: const Icon(Icons.person_add_alt_1,
                                          size: 18, color: HelmPalette.navy700),
                                      onTap: () async {
                                        await repo.addMembers(
                                            conv.id, myId, <String>[u.id]);
                                        if (bctx2.mounted) {
                                          _toast(bctx2, '${u.fullName} ajouté au groupe');
                                        }
                                      },
                                    )),
                              ],
                            ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
  onRefresh();
}

void _memberActions(BuildContext context, ConnectRepository repo, String myId,
    ConnectConversation conv, ConnectMember m, void Function(void Function()) setS,
    Future<void> Function() reload) {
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
                if (m.role != 'ADMIN')
                  ListTile(
                    leading: const Icon(Icons.verified_user),
                    title: const Text('Promouvoir administrateur'),
                    onTap: () async {
                      Navigator.pop(bctx);
                      await repo.setMemberRole(conv.id, m.userId, myId, 'ADMIN');
                      await reload();
                    },
                  ),
                if (m.role != 'MODERATOR' && m.role != 'ADMIN')
                  ListTile(
                    leading: const Icon(Icons.shield_outlined),
                    title: const Text('Promouvoir modérateur'),
                    onTap: () async {
                      Navigator.pop(bctx);
                      await repo.setMemberRole(conv.id, m.userId, myId, 'MODERATOR');
                      await reload();
                    },
                  ),
                if (m.role != null && m.role != 'MEMBER')
                  ListTile(
                    leading: const Icon(Icons.person_outline),
                    title: const Text('Rétrograder en membre'),
                    onTap: () async {
                      Navigator.pop(bctx);
                      await repo.setMemberRole(conv.id, m.userId, myId, 'MEMBER');
                      await reload();
                    },
                  ),
                ListTile(
                  leading: const Icon(Icons.mic_off),
                  title: Text(m.muted ? 'Autoriser à parler' : 'Mettre en sourdine'),
                  onTap: () async {
                    Navigator.pop(bctx);
                    if (m.muted) {
                      await repo.unmuteMember(conv.id, m.userId, myId);
                    } else {
                      await repo.muteMember(conv.id, m.userId, myId);
                    }
                    await reload();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.block),
                  title: Text(m.banned ? 'Débannir du groupe' : 'Bannir du groupe'),
                  onTap: () async {
                    Navigator.pop(bctx);
                    if (m.banned) {
                      await repo.unbanMember(conv.id, m.userId, myId);
                    } else {
                      await repo.banMember(conv.id, m.userId, myId);
                    }
                    await reload();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.exit_to_app),
                  title: const Text('Exclure du groupe'),
                  onTap: () async {
                    Navigator.pop(bctx);
                    await repo.kickMember(conv.id, m.userId, myId);
                    await reload();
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

// ─── 8. Sondage (composer) ───────────────────────────────────────────────────

Future<void> showPollComposer(BuildContext context, WidgetRef ref,
    ConnectRepository repo, String myId, String convId,
    {required VoidCallback onCreated}) async {
  final TextEditingController question = TextEditingController();
  final List<TextEditingController> opts = <TextEditingController>[
    TextEditingController(), TextEditingController(),
  ];
  bool multiple = false;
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
              const Text('Créer un sondage',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700,
                      color: HelmPalette.graphite900)),
              const SizedBox(height: 12),
              TextField(
                controller: question,
                decoration: const InputDecoration(
                    labelText: 'Question',
                    border: OutlineInputBorder(), isDense: true),
              ),
              const SizedBox(height: 10),
              ...List<Widget>.generate(opts.length, (int i) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(children: <Widget>[
                      Expanded(
                        child: TextField(
                          controller: opts[i],
                          decoration: InputDecoration(
                              labelText: 'Option ${i + 1}',
                              border: const OutlineInputBorder(),
                              isDense: true),
                        ),
                      ),
                      if (opts.length > 2)
                        IconButton(
                          icon: const Icon(Icons.remove_circle_outline, size: 20),
                          onPressed: () => setS(() => opts.removeAt(i)),
                        ),
                    ]),
                  )),
              TextButton.icon(
                onPressed: () =>
                    setS(() => opts.add(TextEditingController())),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Ajouter une option'),
              ),
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: multiple,
                title: const Text('Choix multiples'),
                onChanged: (bool? v) => setS(() => multiple = v == true),
              ),
              const SizedBox(height: 8),
              GradientButton(
                label: 'Publier le sondage',
                onPressed: () async {
                  final List<String> valid = opts
                      .map((TextEditingController c) => c.text.trim())
                      .where((String s) => s.isNotEmpty)
                      .toList();
                  if (question.text.trim().isEmpty || valid.length < 2) return;
                  await repo.createPoll(myId, convId, question.text.trim(), valid,
                      multipleChoice: multiple);
                  if (bctx2.mounted) Navigator.pop(bctx2);
                  onCreated();
                },
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

// ─── 9. Programmer un message ────────────────────────────────────────────────

Future<void> showScheduleSheet(BuildContext context, ConnectRepository repo,
    String myId, String convId, {required VoidCallback onCreated}) async {
  final TextEditingController content = TextEditingController();
  DateTime when = DateTime.now().add(const Duration(hours: 1));
  List<ConnectScheduledMessage> scheduled = <ConnectScheduledMessage>[];
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (BuildContext bctx) => StatefulBuilder(
      builder: (BuildContext bctx2, void Function(void Function()) setS) {
        if (scheduled.isEmpty) {
          repo.scheduledMessages(convId, myId).then((List<ConnectScheduledMessage> l) {
            scheduled = l;
            setS(() {});
          });
        }
        return Padding(
          padding: EdgeInsets.only(
              left: 16, right: 16, top: 16,
              bottom: MediaQuery.of(bctx2).viewInsets.bottom + 16),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const Text("Programmer l'envoi",
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700,
                        color: HelmPalette.graphite900)),
                const SizedBox(height: 12),
                TextField(
                  controller: content,
                  maxLines: 2,
                  decoration: const InputDecoration(
                      hintText: 'Message à programmer…',
                      border: OutlineInputBorder()),
                ),
                const SizedBox(height: 10),
                Row(children: <Widget>[
                  Expanded(
                    child: Text('Envoi : ${when.day.toString().padLeft(2, '0')}/'
                        '${when.month.toString().padLeft(2, '0')} à '
                        '${when.hour.toString().padLeft(2, '0')}:'
                        '${when.minute.toString().padLeft(2, '0')}',
                        style: const TextStyle(fontSize: 13.5)),
                  ),
                  TextButton(
                    onPressed: () async {
                      final DateTime? d = await showDatePicker(
                          context: bctx2,
                          initialDate: when,
                          firstDate: DateTime.now(),
                          lastDate: DateTime.now().add(const Duration(days: 365)));
                      if (d == null) return;
                      final TimeOfDay? t = await showTimePicker(
                          context: bctx2, initialTime: TimeOfDay.fromDateTime(when));
                      if (t == null) return;
                      setS(() => when = DateTime(d.year, d.month, d.day, t.hour, t.minute));
                    },
                    child: const Text('Choisir'),
                  ),
                ]),
                const SizedBox(height: 8),
                GradientButton(
                  label: "Programmer l'envoi",
                  onPressed: () async {
                    if (content.text.trim().isEmpty) return;
                    await repo.scheduleMessage(convId, myId,
                        content.text.trim(), when.toIso8601String());
                    if (bctx2.mounted) Navigator.pop(bctx2);
                    onCreated();
                    if (context.mounted) _toast(context, 'Message programmé');
                  },
                ),
                if (scheduled.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 12),
                  const Text('Messages programmés',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                  ...scheduled.map((ConnectScheduledMessage s) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.schedule, size: 18),
                        title: Text(s.content ?? '',
                            maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13)),
                        subtitle: Text(s.scheduledFor ?? '',
                            style: const TextStyle(fontSize: 11.5)),
                        trailing: const Icon(Icons.delete_outline, size: 18,
                            color: HelmPalette.crimson500),
                        onTap: () async {
                          await repo.cancelScheduled(s.id, myId);
                          setS(() => scheduled.remove(s));
                        },
                      )),
                ],
              ],
            ),
          ),
        );
      },
    ),
  );
}

// ─── 10. Rendre muette la conversation ──────────────────────────────────────

Future<void> showMuteConversationSheet(BuildContext context,
    ConnectRepository repo, String myId, String convId,
    {required VoidCallback onDone}) async {
  const Map<String, String> choices = <String, String>{
    '1H': 'Pendant 1 heure',
    '8H': 'Pendant 8 heures',
    '24H': 'Pendant 24 heures',
    'FOREVER': "Jusqu'à réactivation",
  };
  await showModalBottomSheet<void>(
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
                  padding: EdgeInsets.all(14),
                  child: Text('Mettre en sourdine',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                ),
                ...choices.entries.map((MapEntry<String, String> e) => ListTile(
                      title: Text(e.value, style: const TextStyle(fontSize: 14)),
                      onTap: () async {
                        Navigator.pop(bctx);
                        await repo.muteConversation(myId, convId, e.key);
                        onDone();
                        if (context.mounted) {
                          _toast(context, 'Notifications en sourdine (${e.value})');
                        }
                      },
                    )),
                ListTile(
                  leading: const Icon(Icons.notifications_active),
                  title: const Text('Réactiver les notifications'),
                  onTap: () async {
                    Navigator.pop(bctx);
                    await repo.unmuteConversation(myId, convId);
                    onDone();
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

// ─── 11. Recherche dans la conversation ─────────────────────────────────────

Future<void> showConversationSearchSheet(BuildContext context,
    ConnectRepository repo, String myId, String convId) async {
  final TextEditingController q = TextEditingController();
  List<ConnectMessage> results = <ConnectMessage>[];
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
        height: MediaQuery.of(bctx2).size.height * 0.6 -
            MediaQuery.of(bctx2).viewInsets.bottom,
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                controller: q,
                autofocus: true,
                decoration: const InputDecoration(
                    hintText: 'Rechercher dans la conversation…',
                    prefixIcon: Icon(Icons.search, size: 20),
                    border: OutlineInputBorder(), isDense: true),
                onChanged: (String v) async {
                  if (v.trim().length < 2) {
                    setS(() => results = <ConnectMessage>[]);
                    return;
                  }
                  final List<ConnectMessage> r =
                      await repo.searchInConversation(convId, myId, v.trim());
                  setS(() => results = r);
                },
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: results.length,
                itemBuilder: (BuildContext c, int i) => ListTile(
                  dense: true,
                  title: Text(results[i].senderName,
                      style: const TextStyle(fontSize: 13,
                          fontWeight: FontWeight.w600)),
                  subtitle: Text(results[i].content ?? '',
                      maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5)),
                ),
              ),
            ),
          ],
        ),
        ),
      ),
    ),
  );
}

// ─── 12. Résumé ORION de la conversation ────────────────────────────────────

Future<void> showSummarySheet(BuildContext context, ConnectRepository repo,
    String convId, String myId) async {
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext c) => const Center(
        child: CircularProgressIndicator(color: HelmPalette.navy700)),
  );
  final String? summary = await repo.summarize(convId, myId);
  if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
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
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text('Résumé de la conversation (ORION)',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
                const SizedBox(height: 10),
                Text(summary ?? 'Résumé indisponible pour le moment.',
                    style: const TextStyle(fontSize: 13.5, height: 1.5)),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

// ─── 13. Pièces jointes du composer (catégories web) ────────────────────────

enum ConnectAttachChoice { photo, document, poll, schedule, gif, sticker }

Future<ConnectAttachChoice?> showAttachmentMenu(BuildContext context) async {
  return showModalBottomSheet<ConnectAttachChoice>(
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
                  child: Text('Joindre',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                ),
                ListTile(
                  leading: const Icon(Icons.photo, color: HelmPalette.navy700),
                  title: const Text('Photos'),
                  onTap: () => Navigator.pop(bctx, ConnectAttachChoice.photo),
                ),
                ListTile(
                  leading: const Icon(Icons.folder, color: HelmPalette.navy700),
                  title: const Text('Documents'),
                  onTap: () => Navigator.pop(bctx, ConnectAttachChoice.document),
                ),
                ListTile(
                  leading: const Icon(Icons.poll, color: HelmPalette.navy700),
                  title: const Text('Sondage'),
                  onTap: () => Navigator.pop(bctx, ConnectAttachChoice.poll),
                ),
                ListTile(
                  leading: const Icon(Icons.schedule, color: HelmPalette.navy700),
                  title: const Text("Programmer l'envoi"),
                  onTap: () => Navigator.pop(bctx, ConnectAttachChoice.schedule),
                ),
                ListTile(
                  leading: const Icon(Icons.gif_box, color: HelmPalette.navy700),
                  title: const Text('GIF'),
                  onTap: () => Navigator.pop(bctx, ConnectAttachChoice.gif),
                ),
                ListTile(
                  leading: const Icon(Icons.emoji_emotions, color: HelmPalette.navy700),
                  title: const Text('Stickers'),
                  onTap: () => Navigator.pop(bctx, ConnectAttachChoice.sticker),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// Sélecteur de fichier (image ou document) — renvoie octets + métadonnées.
Future<({List<int> bytes, String name, String mime})?> pickAttachment(
    {required bool image}) async {
  if (image) {
    final XFile? x = await ImagePicker().pickImage(
        source: ImageSource.gallery, imageQuality: 80, maxWidth: 1600);
    if (x == null) return null;
    final List<int> bytes = await x.readAsBytes();
    final String? m = x.mimeType;
    return (
      bytes: bytes,
      name: x.name,
      mime: (m != null && m.isNotEmpty) ? m : 'image/jpeg',
    );
  }
  // ⭐ file_picker 13 — API statique, retour non-nullable List<PlatformFile>
  //    (annulation = liste vide) ; octets via readAsBytes() (le getter
  //    .bytes n'existe plus).
  final List<PlatformFile> r =
      await FilePicker.pickFiles(type: FileType.any);
  if (r.isEmpty) return null;
  final PlatformFile f = r.first;
  final List<int> fBytes = await f.readAsBytes();
  if (fBytes.isEmpty) return null;
  return (
    bytes: fBytes,
    name: f.name,
    mime: f.name.toLowerCase().endsWith('.pdf')
        ? 'application/pdf'
        : f.name.toLowerCase().endsWith('.png')
            ? 'image/png'
            : 'application/octet-stream',
  );
}

// ─── 14. Réactions rapides + emoji picker ───────────────────────────────────

const List<String> kQuickReactions = <String>['👍', '❤️', '😂', '😮', '😢', '🙏'];

Future<String?> showReactionPicker(BuildContext context, Offset anchor) async {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (BuildContext bctx) => Padding(
      padding: const EdgeInsets.all(14),
      child: Wrap(
        spacing: 10, runSpacing: 10,
        children: <String>[
          ...kQuickReactions,
          '🔥', '👏', '🎉', '🤔', '😭', '😍', '😅', '💯',
          '✅', '❌', '⚠️', '📢', '📋', '🎓', '💰', '🚀',
        ].map((String e) => GestureDetector(
              onTap: () => Navigator.pop(bctx, e),
              child: Text(e, style: const TextStyle(fontSize: 28)),
            )).toList(),
      ),
    ),
  );
}

// ─── 15. Sélecteur GIF (Tenor) ──────────────────────────────────────────────

Future<String?> showGifPicker(
    BuildContext context, ConnectRepository repo) async {
  final TextEditingController q = TextEditingController(text: 'école');
  List<String> gifs = <String>[];
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (BuildContext bctx) => StatefulBuilder(
      builder: (BuildContext bctx2, void Function(void Function()) setS) {
        if (gifs.isEmpty) {
          repo.searchGifs('school').then((List<String> l) {
            gifs = l;
            setS(() {});
          });
        }
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(bctx2).viewInsets.bottom),
          child: SizedBox(
            // ⭐ P2 — hauteur réduite du viewInsets pour éviter l'overflow
            //    quand le clavier virtuel s'ouvre (les champs restent accessibles).
            height: MediaQuery.of(bctx2).size.height * 0.6 -
                MediaQuery.of(bctx2).viewInsets.bottom,
            child: Column(
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: TextField(
                    controller: q,
                    decoration: const InputDecoration(
                        hintText: 'Recherche GIF (Tenor)',
                        prefixIcon: Icon(Icons.search, size: 20),
                        border: OutlineInputBorder(), isDense: true),
                    onSubmitted: (String v) async {
                      final List<String> r = await repo.searchGifs(v.trim());
                      setS(() => gifs
                        ..clear()
                        ..addAll(r));
                    },
                  ),
                ),
                Expanded(
                  child: gifs.isEmpty
                      ? const Center(
                          child: Text('Aucun GIF disponible.',
                              style: TextStyle(fontSize: 12.5)))
                      : GridView.builder(
                          padding: const EdgeInsets.all(8),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 3,
                                  crossAxisSpacing: 6, mainAxisSpacing: 6),
                          itemCount: gifs.length,
                          itemBuilder: (BuildContext c, int i) => GestureDetector(
                            onTap: () => Navigator.pop(bctx2, gifs[i]),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Image.network(gifs[i], fit: BoxFit.cover,
                                  errorBuilder:
                                      (BuildContext c, Object e, StackTrace? s) =>
                                          Container(color: HelmPalette.mist)),
                            ),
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
  return null;
}

// ─── 16. Sélecteur de stickers ──────────────────────────────────────────────

Future<String?> showStickerPicker(
    BuildContext context, ConnectRepository repo) async {
  List<dynamic> packs = <dynamic>[];
  List<dynamic> stickers = <dynamic>[];
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (BuildContext bctx) => StatefulBuilder(
      builder: (BuildContext bctx2, void Function(void Function()) setS) {
        if (packs.isEmpty) {
          repo.stickerPacks().then((List<dynamic> l) async {
            packs = l;
            if (packs.isNotEmpty) {
              final dynamic first = packs.first;
              if (first is Map && _s2(first['id']) != null) {
                stickers = await repo.stickersOfPack(_s2(first['id'])!);
              }
            }
            setS(() {});
          });
        }
        return SizedBox(
          height: MediaQuery.of(bctx2).size.height * 0.55,
          child: Column(
            children: <Widget>[
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text('Stickers',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              ),
              if (packs.isEmpty)
                const Expanded(
                  child: Center(
                      child: Text('Aucun pack de stickers disponible.',
                          style: TextStyle(fontSize: 12.5))),
                )
              else ...<Widget>[
                SizedBox(
                  height: 44,
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    itemCount: packs.length,
                    itemBuilder: (BuildContext c, int i) => Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: ActionChip(
                        label: Text(_audLabel(packs[i]),
                            style: const TextStyle(fontSize: 12)),
                        onPressed: () async {
                          final dynamic p = packs[i];
                          if (p is Map && _s2(p['id']) != null) {
                            final List<dynamic> st =
                                await repo.stickersOfPack(_s2(p['id'])!);
                            setS(() => stickers
                              ..clear()
                              ..addAll(st));
                          }
                        },
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: GridView.builder(
                    padding: const EdgeInsets.all(8),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 4,
                            crossAxisSpacing: 6, mainAxisSpacing: 6),
                    itemCount: stickers.length,
                    itemBuilder: (BuildContext c, int i) {
                      final dynamic st = stickers[i];
                      final String? url = st is Map
                          ? resolveMediaUrl(st['url'] ?? st['imageUrl'])
                          : null;
                      return GestureDetector(
                        onTap: url != null
                            ? () => Navigator.pop(bctx2, url)
                            : null,
                        child: url != null
                            ? Image.network(url, fit: BoxFit.contain,
                                errorBuilder: (BuildContext c, Object e,
                                        StackTrace? s) =>
                                    Container(color: HelmPalette.mist))
                            : Container(color: HelmPalette.mist),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        );
      },
    ),
  );
  return null;
}

// ─── 17. Composer d'annonce officielle (avec priorités et cibles web) ───────

Future<void> showAnnouncementComposer(BuildContext context, WidgetRef ref,
    ConnectRepository repo, String myId,
    {required VoidCallback onCreated}) async {
  final TextEditingController title = TextEditingController();
  final TextEditingController body = TextEditingController();
  String priority = 'INFO';
  String target = 'ALL';
  bool confirm = false;
  DateTime? expires;
  const Map<String, String> priorities = <String, String>{
    'INFO': 'ℹ️ Info',
    'ANNOUNCEMENT': '📢 Annonce',
    'IMPORTANT': '⚠️ Important',
    'URGENT': '🔴 Urgent',
  };
  const Map<String, String> targets = <String, String>{
    'ALL': "Toute l'école",
    'TEACHERS': 'Enseignants',
    'PARENTS': 'Parents',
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
              const Text('Nouvelle annonce',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700,
                      color: HelmPalette.graphite900)),
              const SizedBox(height: 12),
              TextField(
                controller: title,
                decoration: const InputDecoration(
                    labelText: 'Titre',
                    border: OutlineInputBorder(), isDense: true),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: body,
                maxLines: 4,
                decoration: const InputDecoration(
                    labelText: 'Contenu',
                    border: OutlineInputBorder()),
              ),
              const SizedBox(height: 10),
              Wrap(spacing: 6, runSpacing: 6,
                  children: priorities.entries
                      .map((MapEntry<String, String> e) => ChoiceChip(
                            label: Text(e.value,
                                style: const TextStyle(fontSize: 12)),
                            selected: priority == e.key,
                            onSelected: (bool v) =>
                                setS(() => priority = e.key),
                          ))
                      .toList()),
              const SizedBox(height: 8),
              Wrap(spacing: 6, runSpacing: 6,
                  children: targets.entries
                      .map((MapEntry<String, String> e) => ChoiceChip(
                            label: Text(e.value,
                                style: const TextStyle(fontSize: 12)),
                            selected: target == e.key,
                            onSelected: (bool v) =>
                                setS(() => target = e.key),
                          ))
                      .toList()),
              CheckboxListTile(
                dense: true, contentPadding: EdgeInsets.zero,
                value: confirm,
                title: const Text('Accusé de lecture obligatoire'),
                onChanged: (bool? v) => setS(() => confirm = v == true),
              ),
              Row(children: <Widget>[
                Expanded(
                  child: Text(
                      expires == null
                          ? 'Validité : illimitée'
                          : 'Fin de validité : ${expires!.day.toString().padLeft(2, '0')}/'
                              '${expires!.month.toString().padLeft(2, '0')}/'
                              '${expires!.year}',
                      style: const TextStyle(fontSize: 12.5)),
                ),
                TextButton(
                  onPressed: () async {
                    final DateTime? d = await showDatePicker(
                        context: bctx2,
                        initialDate: expires ??
                            DateTime.now().add(const Duration(days: 7)),
                        firstDate: DateTime.now(),
                        lastDate: DateTime.now().add(const Duration(days: 730)));
                    if (d != null) setS(() => expires = d);
                  },
                  child: const Text('Choisir'),
                ),
              ]),
              const SizedBox(height: 8),
              GradientButton(
                label: 'Publier l\'annonce',
                onPressed: () async {
                  if (title.text.trim().isEmpty || body.text.trim().isEmpty) {
                    return;
                  }
                  await _busy(bctx2, () => repo.createAnnouncement(
                        authorId: myId,
                        title: title.text.trim(),
                        body: body.text.trim(),
                        priority: priority,
                        targetType: target,
                        requiresConfirmation: confirm,
                        publishNow: true,
                        expiresAt: expires?.toIso8601String(),
                      ));
                  if (bctx2.mounted) Navigator.pop(bctx2);
                  onCreated();
                  if (context.mounted) _toast(context, 'Annonce publiée');
                },
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

// ─── 18. Créneau de disponibilité (Profil) ──────────────────────────────────

Future<void> showAvailabilitySlotSheet(BuildContext context,
    ConnectRepository repo, String myId, {required VoidCallback onSaved}) async {
  int day = 1;
  TimeOfDay start = const TimeOfDay(hour: 8, minute: 0);
  TimeOfDay end = const TimeOfDay(hour: 17, minute: 0);
  final TextEditingController label = TextEditingController();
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
            const Text('Ajouter un créneau',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Wrap(spacing: 6, runSpacing: 6,
                children: List<Widget>.generate(7, (int i) => ChoiceChip(
                      label: Text(ConnectAvailabilitySlot.dayNames[i],
                          style: const TextStyle(fontSize: 12)),
                      selected: day == i + 1,
                      onSelected: (bool v) => setS(() => day = i + 1),
                    ))),
            const SizedBox(height: 10),
            Row(children: <Widget>[
              Expanded(
                child: OutlinedButton(
                  onPressed: () async {
                    final TimeOfDay? t = await showTimePicker(
                        context: bctx2, initialTime: start);
                    if (t != null) setS(() => start = t);
                  },
                  child: Text('Début ${start.format(bctx2)}'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: () async {
                    final TimeOfDay? t = await showTimePicker(
                        context: bctx2, initialTime: end);
                    if (t != null) setS(() => end = t);
                  },
                  child: Text('Fin ${end.format(bctx2)}'),
                ),
              ),
            ]),
            const SizedBox(height: 8),
            TextField(
              controller: label,
              decoration: const InputDecoration(
                  labelText: 'Libellé (optionnel)',
                  border: OutlineInputBorder(), isDense: true),
            ),
            const SizedBox(height: 12),
            GradientButton(
              label: 'Ajouter',
              onPressed: () async {
                String fmt(TimeOfDay t) =>
                    '${t.hour.toString().padLeft(2, '0')}:'
                    '${t.minute.toString().padLeft(2, '0')}:00';
                await repo.createAvailability(myId, day, fmt(start), fmt(end),
                    label: label.text.trim());
                if (bctx2.mounted) Navigator.pop(bctx2);
                onSaved();
              },
            ),
          ],
        ),
      ),
    ),
  );
}

// ─── Clipboard helper (Copier le texte) ─────────────────────────────────────

/// « Copier le texte » — parité avec navigator.clipboard.writeText du web.
void copyText(BuildContext context, String text) {
  if (text.isEmpty) return;
  Clipboard.setData(ClipboardData(text: text));
  _toast(context, 'Texte copié');
}
