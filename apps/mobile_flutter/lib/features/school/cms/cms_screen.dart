import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'cms_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module « Site Institutionnel » — consultation du contenu publié sur le
// site public (réplique des données de CmsWorkspace / tenant-website.service).
//   4 onglets : Actualités · Événements · Galerie & Témoignages · Messages
//   Les messages de contact peuvent être marqués (lu/traité) depuis le mobile.
// L'édition riche (contenu hiérarchisé, couleurs, thèmes, composants) reste
// sur la version web — référence unique.
// ═══════════════════════════════════════════════════════════════════════════

const List<({String id, String label})> kCmsTabs = <({String id, String label})>[
  (id: 'news', label: 'Actualités'),
  (id: 'events', label: 'Événements'),
  (id: 'gallery', label: 'Galerie & Témoignages'),
  (id: 'contact', label: 'Messages'),
];

class CmsModuleScreen extends ConsumerStatefulWidget {
  const CmsModuleScreen({super.key});

  @override
  ConsumerState<CmsModuleScreen> createState() => _CmsModuleScreenState();
}

class _CmsModuleScreenState extends ConsumerState<CmsModuleScreen> {
  CmsRepository? _repo;
  String _tab = 'news';
  bool _loading = true;

  List<CmsNews> _news = const <CmsNews>[];
  List<CmsEvent> _events = const <CmsEvent>[];
  List<CmsGalleryItem> _gallery = const <CmsGalleryItem>[];
  List<CmsTestimonial> _testimonials = const <CmsTestimonial>[];
  List<CmsContactMessage> _contacts = const <CmsContactMessage>[];
  CmsConfig? _config;
  String? _busyContactId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    _repo ??= CmsRepository(ref.read(apiClientProvider).dio);
    final CmsRepository repo = _repo!;
    final List<dynamic> results = await Future.wait(<Future<dynamic>>[
      repo.config(),
      repo.news(),
      repo.events(),
      repo.gallery(),
      repo.testimonials(),
      repo.contactMessages(),
    ]);
    if (!mounted) return;
    setState(() {
      _config = results[0] is CmsConfig ? results[0] as CmsConfig : null;
      _news = results[1] as List<CmsNews>;
      _events = results[2] as List<CmsEvent>;
      _gallery = results[3] as List<CmsGalleryItem>;
      _testimonials = results[4] as List<CmsTestimonial>;
      _contacts = results[5] as List<CmsContactMessage>;
      _loading = false;
    });
  }

  Future<void> _markContact(CmsContactMessage message, String status) async {
    setState(() => _busyContactId = message.id);
    final bool ok = await _repo!.updateContactStatus(message.id, status);
    if (!mounted) return;
    setState(() => _busyContactId = null);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Message marqué « ${status == 'READ' ? 'lu' : 'traité'} »'
          : 'Marquage impossible.'),
    ));
    if (ok) _load();
  }

  @override
  Widget build(BuildContext context) {
    final int newContacts =
        _contacts.where((CmsContactMessage c) => c.isNew).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // ── En-tête (textes du web) ──
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'Site Institutionnel',
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                _config?.schoolName != null
                    ? '${_config!.schoolName} — ${_config!.publicUrl ?? 'site public'}'
                    : 'Gérez le contenu du site web public de votre établissement.',
                style: const TextStyle(
                    fontSize: 11.5, color: HelmPalette.graphite500),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Onglets ──
        SizedBox(
          height: 38,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: kCmsTabs.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (BuildContext context, int i) {
              final ({String id, String label}) t = kCmsTabs[i];
              final bool active = t.id == _tab;
              return Material(
                color: active ? HelmPalette.navySite : Colors.white,
                borderRadius: BorderRadius.circular(19),
                child: InkWell(
                  onTap: () => setState(() => _tab = t.id),
                  borderRadius: BorderRadius.circular(19),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(19),
                      border: Border.all(
                        color: active
                            ? HelmPalette.navySite
                            : HelmPalette.navySite.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          t.label,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight:
                                active ? FontWeight.w800 : FontWeight.w600,
                            color: active
                                ? Colors.white
                                : HelmPalette.graphite700,
                          ),
                        ),
                        if (t.id == 'contact' && newContacts > 0) ...<Widget>[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: const Color(0xFFDC2626),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '$newContacts',
                              style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w900,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),

        Expanded(
          child: _loading
              ? ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  children: <Widget>[
                    for (int i = 0; i < 5; i++) ...<Widget>[
                      const ShimmerBox(
                          width: double.infinity, height: 68, radius: 12),
                      const SizedBox(height: 8),
                    ],
                  ],
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: _TabBody(state: this),
                ),
        ),
      ],
    );
  }
}

class _TabBody extends StatelessWidget {
  const _TabBody({required this.state});

  final _CmsModuleScreenState state;

  @override
  Widget build(BuildContext context) {
    switch (state._tab) {
      case 'events':
        return _EventsList(state._events);
      case 'gallery':
        return _GalleryList(state._gallery, state._testimonials);
      case 'contact':
        return _ContactList(state);
      default:
        return _NewsList(state._news);
    }
  }
}

// ─── Actualités ──────────────────────────────────────────────────────────────

class _NewsList extends StatelessWidget {
  const _NewsList(this.news);

  final List<CmsNews> news;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        const CmsSectionHeader(title: 'Actualités publiées sur le site'),
        if (news.isEmpty)
          const CmsEmptyState(
            message:
                'Aucune actualité. Créez-en depuis la version web (onglet '
                '« Contenu du site »).',
          )
        else
          ...news.map(_NewsTile.new),
      ],
    );
  }
}

class _NewsTile extends StatelessWidget {
  const _NewsTile(this.item);

  final CmsNews item;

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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  item.title,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              CmsStatusBadge(
                label: item.published ? 'Publiée' : 'Brouillon',
                bg: item.published
                    ? const Color(0xFFDCFCE7)
                    : const Color(0xFFF1F5F9),
                fg: item.published
                    ? const Color(0xFF166534)
                    : const Color(0xFF475569),
              ),
            ],
          ),
          if (item.excerpt != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              item.excerpt!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10.5,
                height: 1.35,
                color: HelmPalette.graphite500,
              ),
            ),
          ],
          if (item.publishedAt != null) ...<Widget>[
            const SizedBox(height: 5),
            Text(
              cmsDate(item.publishedAt),
              style: const TextStyle(
                  fontSize: 9.5, color: HelmPalette.graphite500),
            ),
          ],
        ],
      ),
    );
  }
}

// ─── Événements ──────────────────────────────────────────────────────────────

class _EventsList extends StatelessWidget {
  const _EventsList(this.events);

  final List<CmsEvent> events;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        const CmsSectionHeader(title: 'Événements du site'),
        if (events.isEmpty)
          const CmsEmptyState(
            message: 'Aucun événement publié pour le moment.',
          )
        else
          ...events.map(_EventTile.new),
      ],
    );
  }
}

class _EventTile extends StatelessWidget {
  const _EventTile(this.item);

  final CmsEvent item;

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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: const Color(0xFFF5F3FF),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.event_outlined,
                    size: 17, color: Color(0xFF6D28D9)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  item.title,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              CmsStatusBadge(
                label: item.published ? 'Publié' : 'Brouillon',
                bg: item.published
                    ? const Color(0xFFDCFCE7)
                    : const Color(0xFFF1F5F9),
                fg: item.published
                    ? const Color(0xFF166534)
                    : const Color(0xFF475569),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${cmsDate(item.startDate)}'
            '${item.endDate != null ? ' → ${cmsDate(item.endDate)}' : ''}'
            '${item.location != null ? ' • ${item.location}' : ''}',
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: HelmPalette.graphite700,
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Galerie & témoignages ───────────────────────────────────────────────────

class _GalleryList extends StatelessWidget {
  const _GalleryList(this.gallery, this.testimonials);

  final List<CmsGalleryItem> gallery;
  final List<CmsTestimonial> testimonials;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        CmsSectionHeader(title: 'Galerie (${gallery.length} photo(s))'),
        if (gallery.isEmpty)
          const CmsEmptyState(message: 'Aucune photo dans la galerie.')
        else
          SizedBox(
            height: 96,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: gallery.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (BuildContext context, int i) {
                final CmsGalleryItem g = gallery[i];
                return Container(
                  width: 120,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: HelmPalette.borderLight),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: <Widget>[
                      Expanded(
                        child: g.imageUrl != null
                            ? Image.network(
                                g.imageUrl!,
                                width: double.infinity,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => const Icon(
                                    Icons.image_outlined,
                                    size: 22,
                                    color: HelmPalette.borderInput),
                              )
                            : const Icon(Icons.image_outlined,
                                size: 22, color: HelmPalette.borderInput),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(6),
                        child: Text(
                          g.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: HelmPalette.graphite700,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),

        const SizedBox(height: 16),
        CmsSectionHeader(
            title: 'Témoignages (${testimonials.length})'),
        if (testimonials.isEmpty)
          const CmsEmptyState(message: 'Aucun témoignage publié.')
        else
          ...testimonials.map(_TestimonialTile.new),
      ],
    );
  }
}

class _TestimonialTile extends StatelessWidget {
  const _TestimonialTile(this.item);

  final CmsTestimonial item;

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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(Icons.format_quote,
                  size: 16, color: Color(0xFF1D4ED8)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  item.author,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
            ],
          ),
          if (item.quote != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              item.quote!,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10.5,
                height: 1.4,
                fontStyle: FontStyle.italic,
                color: HelmPalette.graphite700,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ─── Messages de contact ─────────────────────────────────────────────────────

class _ContactList extends StatelessWidget {
  const _ContactList(this.state);

  final _CmsModuleScreenState state;

  @override
  Widget build(BuildContext context) {
    final List<CmsContactMessage> contacts = state._contacts;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        const CmsSectionHeader(
            title: 'Messages reçus du formulaire de contact'),
        if (contacts.isEmpty)
          const CmsEmptyState(
            message:
                'Aucun message de contact. Les messages envoyés depuis le site '
                'public apparaîtront ici.',
          )
        else
          ...contacts.map(
            (CmsContactMessage m) => _ContactTile(
              message: m,
              busy: state._busyContactId == m.id,
              onMarkRead: () => state._markContact(m, 'READ'),
              onMarkHandled: () => state._markContact(m, 'HANDLED'),
            ),
          ),
      ],
    );
  }
}

class _ContactTile extends StatelessWidget {
  const _ContactTile({
    required this.message,
    required this.busy,
    required this.onMarkRead,
    required this.onMarkHandled,
  });

  final CmsContactMessage message;
  final bool busy;
  final VoidCallback onMarkRead;
  final VoidCallback onMarkHandled;

  @override
  Widget build(BuildContext context) {
    final String statusLabel = switch (message.status.toUpperCase()) {
      'NEW' => 'Nouveau',
      'READ' => 'Lu',
      'HANDLED' => 'Traité',
      'ARCHIVED' => 'Archivé',
      _ => message.status,
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: message.isNew
              ? const Color(0xFFDC2626).withValues(alpha: 0.4)
              : HelmPalette.borderLight,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  message.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              CmsStatusBadge(
                label: statusLabel,
                bg: message.isNew
                    ? const Color(0xFFFFE4E6)
                    : const Color(0xFFF1F5F9),
                fg: message.isNew
                    ? const Color(0xFF9F1239)
                    : const Color(0xFF475569),
              ),
            ],
          ),
          Text(
            [message.email, message.phone].whereType<String>().join(' • '),
            style: const TextStyle(
                fontSize: 10, color: HelmPalette.graphite500),
          ),
          if (message.subject != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              message.subject!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: HelmPalette.graphite700,
              ),
            ),
          ],
          if (message.message != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              message.message!,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10.5,
                height: 1.4,
                color: HelmPalette.graphite700,
              ),
            ),
          ],
          Row(
            children: <Widget>[
              Text(
                cmsDate(message.createdAt),
                style: const TextStyle(
                    fontSize: 9.5, color: HelmPalette.graphite500),
              ),
              const Spacer(),
              if (message.isNew && !busy) ...<Widget>[
                _MarkButton(label: 'Marquer lu', onTap: onMarkRead),
                const SizedBox(width: 6),
              ],
              if (!busy) _MarkButton(label: 'Traité', onTap: onMarkHandled),
              if (busy)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MarkButton extends StatelessWidget {
  const _MarkButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFEFF6FF),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              color: Color(0xFF1D4ED8),
            ),
          ),
        ),
      ),
    );
  }
}

// ─── Widgets partagés du module ──────────────────────────────────────────────

class CmsSectionHeader extends StatelessWidget {
  const CmsSectionHeader({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        title.toUpperCase(),
        style: const TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w900,
          color: HelmPalette.graphite500,
          letterSpacing: 1.4,
        ),
      ),
    );
  }
}

class CmsStatusBadge extends StatelessWidget {
  const CmsStatusBadge({
    super.key,
    required this.label,
    required this.bg,
    required this.fg,
  });

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w900,
          color: fg,
        ),
      ),
    );
  }
}

class CmsEmptyState extends StatelessWidget {
  const CmsEmptyState({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontSize: 11.5,
          color: HelmPalette.graphite500,
          height: 1.45,
        ),
      ),
    );
  }
}

/// Date FR courte.
String cmsDate(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final RegExpMatch? m =
      RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(iso);
  if (m == null) return iso.length > 10 ? iso.substring(0, 10) : iso;
  return '${m.group(3)}/${m.group(2)}/${m.group(1)}';
}
