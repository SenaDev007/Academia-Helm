import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'cms_repository.dart';
import 'cms_themes_catalog.dart';
import 'cms_tabs_style.dart';

// ═══════════════════════════════════════════════════════════════════════════
// MODULE « SITE INSTITNEL » — réplique de `CmsWorkspace.tsx` (web, refonte
// Webflow) : 4 onglets EXACTS du web :
//   • CONTENU DU SITE — sections hiérarchisées du haut vers le bas de la page
//     publique, regroupées par pôles (En-tête & identité, Page d'accueil,
//     Vie académique, Vie de l'école, Bas de page & référencement,
//     Suivi & administration) + éditeurs de collections (actualités,
//     agenda, galerie, témoignages, FAQ) + messages de contact.
//   • COULEURS — palette personnalisée (2 à 4 couleurs).
//   • THÈMES — 40 designs professionnels (catalogue miroir du web).
//   • COMPOSANTS — navbar, bannière, pied de page (aperçu + édition des
//     blocs structurants).
// Sauvegarde : PUT /tenant-website (merge, comme le web) — PUT /tenant-theme.
// ═══════════════════════════════════════════════════════════════════════════

const List<({String id, String label, String hint})> kCmsTopTabs =
    <({String id, String label, String hint})>[
  (
    id: 'content',
    label: 'Contenu du site',
    hint: 'Toutes les sections, hiérarchisées du haut vers le bas de la page publique',
  ),
  (
    id: 'colors',
    label: 'Couleurs',
    hint: 'Palette personnalisée de l\u2019école',
  ),
  (
    id: 'themes',
    label: 'Thèmes',
    hint: '40 designs professionnels',
  ),
  (
    id: 'components',
    label: 'Composants',
    hint: 'Navbar, bannière, pied de page…',
  ),
];

class CmsModuleScreen extends ConsumerStatefulWidget {
  const CmsModuleScreen({super.key});

  @override
  ConsumerState<CmsModuleScreen> createState() => _CmsModuleScreenState();
}

class _CmsModuleScreenState extends ConsumerState<CmsModuleScreen> {
  String _topTab = 'content';

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Site Institutionnel',
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              SizedBox(height: 3),
              Text(
                'Gérez le contenu du site web public de votre établissement.',
                style: TextStyle(fontSize: 11.5, color: HelmPalette.graphite500),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _TopTabBar(
          active: _topTab,
          onSelect: (String id) => setState(() => _topTab = id),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: switch (_topTab) {
            'colors' => const CmsColorsTab(),
            'themes' => const CmsThemesTab(),
            'components' => const CmsComponentsTab(),
            _ => const CmsContentTab(),
          },
        ),
      ],
    );
  }
}

class _TopTabBar extends StatelessWidget {
  const _TopTabBar({required this.active, required this.onSelect});

  final String active;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: kCmsTopTabs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (BuildContext context, int i) {
          final ({String id, String label, String hint}) tab = kCmsTopTabs[i];
          final bool isActive = tab.id == active;
          return Material(
            color: isActive ? HelmPalette.navySite : Colors.white,
            borderRadius: BorderRadius.circular(20),
            child: InkWell(
              onTap: () => onSelect(tab.id),
              borderRadius: BorderRadius.circular(20),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isActive
                        ? HelmPalette.navySite
                        : HelmPalette.navySite.withValues(alpha: 0.25),
                  ),
                ),
                child: Center(
                  child: Text(
                    tab.label,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight:
                          isActive ? FontWeight.w800 : FontWeight.w600,
                      color:
                          isActive ? Colors.white : HelmPalette.graphite700,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ONGLET CONTENU — sections hiérarchisées + éditeurs.
// ═══════════════════════════════════════════════════════════════════════════

class _Pole {
  final String label;
  final List<String> sections;
  const _Pole(this.label, this.sections);
}

const List<_Pole> _kPoles = <_Pole>[
  _Pole('En-tête & identité', <String>['general', 'navigation', 'hours', 'social']),
  _Pole('Page d\u2019accueil', <String>['hero', 'figures', 'promoter', 'director', 'presentation']),
  _Pole('Vie académique', <String>['programs', 'faculty', 'admissions', 'schoolLife']),
  _Pole('Vie de l\u2019école', <String>['news', 'agenda', 'gallery', 'testimonials', 'faq', 'partners']),
  _Pole('Bas de page & référencement', <String>['footer', 'seo']),
  _Pole('Suivi & administration', <String>['contact', 'settings']),
];

class _SectionSpec {
  final String id;
  final String label;
  final String description;
  /// Champs scalaires (text / multiline / bool).
  final List<({String key, String label, String type, String? hint})> fields;
  /// Collections d'objets ({key, label, subfields...}).
  final String? collectionKey;
  final List<({String key, String label, bool multiline})>? collectionFields;
  /// Liste de chaînes simples (documents d'admission).
  final String? stringListKey;
  final String? stringListHint;

  const _SectionSpec({
    required this.id,
    required this.label,
    required this.description,
    this.fields = const <({String key, String label, String type, String? hint})>[],
    this.collectionKey,
    this.collectionFields,
    this.stringListKey,
    this.stringListHint,
  });
}

const List<_SectionSpec> _kSections = <_SectionSpec>[
  _SectionSpec(
    id: 'general',
    label: 'Identité & coordonnées',
    description: 'Contacts, adresse, localisation — affichés dans tout le site',
    fields: <({String key, String label, String type, String? hint})>[
      (key: 'contactEmail', label: 'E-mail de contact', type: 'text', hint: 'contact@ecole.com'),
      (key: 'contactPhone', label: 'Téléphone de contact', type: 'text', hint: '01 XX XX XX XX'),
      (key: 'contactAddress', label: 'Adresse', type: 'multiline', hint: 'Adresse complète de l\u2019école'),
      (key: 'contactMapUrl', label: 'Lien Google Maps', type: 'text', hint: 'https://maps.google.com/…'),
    ],
  ),
  _SectionSpec(
    id: 'navigation',
    label: 'Menu de navigation',
    description: 'Liens de la barre de navigation publique',
    collectionKey: 'navLinks',
    collectionFields: <({String key, String label, bool multiline})>[
      (key: 'label', label: 'Libellé (ex : Accueil)', multiline: false),
      (key: 'href', label: 'Lien (ex : /#admissions)', multiline: false),
    ],
  ),
  _SectionSpec(
    id: 'hours',
    label: 'Horaires d\u2019ouverture',
    description: 'Horaires semaine & samedi affichés aux familles',
    fields: <({String key, String label, String type, String? hint})>[
      (key: 'schoolHoursWeekdays', label: 'Horaires semaine', type: 'text', hint: 'Lun – Ven : 7h30 – 17h'),
      (key: 'schoolHoursSaturday', label: 'Horaires samedi', type: 'text', hint: 'Sam : 8h – 12h'),
      (key: 'schoolHoursIsActive', label: 'Section active', type: 'bool', hint: null),
    ],
  ),
  _SectionSpec(
    id: 'social',
    label: 'Réseaux sociaux',
    description: 'Facebook, WhatsApp, LinkedIn, X…',
    fields: <({String key, String label, String type, String? hint})>[
      (key: 'socialLinks.facebook', label: 'Facebook', type: 'text', hint: 'https://facebook.com/…'),
      (key: 'socialLinks.whatsapp', label: 'WhatsApp', type: 'text', hint: 'https://wa.me/…'),
      (key: 'socialLinks.linkedin', label: 'LinkedIn', type: 'text', hint: 'https://linkedin.com/…'),
      (key: 'socialLinks.x', label: 'X (Twitter)', type: 'text', hint: 'https://x.com/…'),
    ],
  ),
  _SectionSpec(
    id: 'hero',
    label: 'Bannière d\u2019accueil',
    description: 'Premier écran : titre, sous-titre, image, bouton d\u2019action',
    fields: <({String key, String label, String type, String? hint})>[
      (key: 'heroTitle', label: 'Titre', type: 'text', hint: 'Ex : Complexe Scolaire Les Palmiers'),
      (key: 'heroSubtitle', label: 'Sous-titre', type: 'multiline', hint: 'Message d\u2019accueil'),
      (key: 'heroImageUrl', label: 'Image (URL)', type: 'text', hint: 'https://…'),
      (key: 'heroCtaText', label: 'Bouton d\u2019action', type: 'text', hint: 'Pré-inscription'),
      (key: 'heroCtaUrl', label: 'Lien du bouton', type: 'text', hint: '/public/pre-enrollment'),
      (key: 'heroIsActive', label: 'Bannière active', type: 'bool', hint: null),
    ],
  ),
  _SectionSpec(
    id: 'figures',
    label: 'Chiffres clés',
    description: 'Élèves, enseignants, années d\u2019expérience…',
    collectionKey: 'keyFigures',
    collectionFields: <({String key, String label, bool multiline})>[
      (key: 'value', label: 'Valeur (ex : 450)', multiline: false),
      (key: 'label', label: 'Libellé (ex : élèves)', multiline: false),
    ],
  ),
  _SectionSpec(
    id: 'promoter',
    label: 'Mot du Promoteur',
    description: 'Message, photo et identité du promoteur',
    fields: <({String key, String label, String type, String? hint})>[
      (key: 'promoterWord', label: 'Message du promoteur', type: 'multiline', hint: 'Chers parents…'),
      (key: 'promoterName', label: 'Nom du promoteur', type: 'text', hint: 'Ex : M. Koffi Adjovi'),
      (key: 'promoterPhotoUrl', label: 'Photo (URL)', type: 'text', hint: 'https://…'),
      (key: 'promoterIsActive', label: 'Section active', type: 'bool', hint: null),
    ],
  ),
  _SectionSpec(
    id: 'director',
    label: 'Mot du Directeur',
    description: 'Message, photo et identité du directeur',
    fields: <({String key, String label, String type, String? hint})>[
      (key: 'directorTitle', label: 'Titre du dirigeant', type: 'text', hint: 'Ex : Directeur, Proviseur'),
      (key: 'directorWord', label: 'Message du directeur', type: 'multiline', hint: 'Chers parents…'),
      (key: 'directorName', label: 'Nom du directeur', type: 'text', hint: 'Ex : Mme Awa Sow'),
      (key: 'directorPhotoUrl', label: 'Photo (URL)', type: 'text', hint: 'https://…'),
      (key: 'directorIsActive', label: 'Section active', type: 'bool', hint: null),
    ],
  ),
  _SectionSpec(
    id: 'presentation',
    label: 'Présentation de l\u2019école',
    description: 'Texte de présentation, image et points forts',
    fields: <({String key, String label, String type, String? hint})>[
      (key: 'presentationTitle', label: 'Titre', type: 'text', hint: 'Ex : Une école d\u2019excellence'),
      (key: 'presentationContent', label: 'Texte de présentation', type: 'multiline', hint: 'Présentation générale…'),
      (key: 'presentationImageUrl', label: 'Image (URL)', type: 'text', hint: 'https://…'),
      (key: 'presentationIsActive', label: 'Section active', type: 'bool', hint: null),
    ],
  ),
  _SectionSpec(
    id: 'programs',
    label: 'Programmes pédagogiques',
    description: 'Cycles et formations proposés par l\u2019école',
    fields: <({String key, String label, String type, String? hint})>[
      (key: 'programsTitle', label: 'Titre de la section', type: 'text', hint: 'Nos programmes'),
      (key: 'programsSubtitle', label: 'Sous-titre', type: 'multiline', hint: 'De la maternelle au secondaire…'),
      (key: 'programsIsActive', label: 'Section active', type: 'bool', hint: null),
    ],
    collectionKey: 'programs',
    collectionFields: <({String key, String label, bool multiline})>[
      (key: 'title', label: 'Titre (ex : Maternelle)', multiline: false),
      (key: 'levels', label: 'Niveaux (ex : CP au CM2)', multiline: false),
      (key: 'description', label: 'Description', multiline: true),
    ],
  ),
  _SectionSpec(
    id: 'faculty',
    label: 'Corps enseignant',
    description: 'Équipe pédagogique et ratio élèves/enseignant',
    fields: <({String key, String label, String type, String? hint})>[
      (key: 'facultyTitle', label: 'Titre de la section', type: 'text', hint: 'Corps enseignant'),
      (key: 'facultySubtitle', label: 'Sous-titre', type: 'multiline', hint: 'Une équipe pédagogique engagée…'),
      (key: 'facultyRatio', label: 'Ratio encadrant/élève', type: 'text', hint: '1 encadrant pour 15 élèves'),
      (key: 'facultyIsActive', label: 'Section active', type: 'bool', hint: null),
    ],
    collectionKey: 'faculty',
    collectionFields: <({String key, String label, bool multiline})>[
      (key: 'name', label: 'Nom complet', multiline: false),
      (key: 'role', label: 'Rôle (ex : Directeur pédagogique)', multiline: false),
      (key: 'subject', label: 'Matière', multiline: false),
      (key: 'photoUrl', label: 'Photo (URL)', multiline: false),
    ],
  ),
  _SectionSpec(
    id: 'admissions',
    label: 'Admissions',
    description: 'Étapes d\u2019inscription et pièces à fournir',
    fields: <({String key, String label, String type, String? hint})>[
      (key: 'admissionTitle', label: 'Titre', type: 'text', hint: 'Admissions'),
      (key: 'admissionSubtitle', label: 'Sous-titre', type: 'multiline', hint: 'Un parcours clair en 4 étapes…'),
      (key: 'admissionsContent', label: 'Contenu', type: 'multiline', hint: 'Le processus d\u2019admission…'),
      (key: 'admissionsIsActive', label: 'Section active', type: 'bool', hint: null),
    ],
    collectionKey: 'admissionSteps',
    collectionFields: <({String key, String label, bool multiline})>[
      (key: 'num', label: 'Numéro', multiline: false),
      (key: 'title', label: 'Titre (ex : Candidature)', multiline: false),
      (key: 'description', label: 'Description', multiline: true),
    ],
    stringListKey: 'admissionDocuments',
    stringListHint: 'Pièce à fournir (ex : Extrait de naissance)',
  ),
  _SectionSpec(
    id: 'schoolLife',
    label: 'Vie scolaire',
    description: 'Activités, environnement et vie quotidienne',
    fields: <({String key, String label, String type, String? hint})>[
      (key: 'differentiatorsTitle', label: 'Titre de la section', type: 'text', hint: 'Nos points forts'),
      (key: 'differentiatorsIsActive', label: 'Section active', type: 'bool', hint: null),
    ],
    collectionKey: 'differentiators',
    collectionFields: <({String key, String label, bool multiline})>[
      (key: 'title', label: 'Titre (ex : Bilinguisme)', multiline: false),
      (key: 'description', label: 'Description', multiline: true),
    ],
  ),
  _SectionSpec(
    id: 'partners',
    label: 'Partenaires',
    description: 'Logos des partenaires de l\u2019école',
    collectionKey: 'partnerLogos',
    collectionFields: <({String key, String label, bool multiline})>[
      (key: 'name', label: 'Nom complet (ex : Ministère de l\u2019Éducation)', multiline: false),
      (key: 'abbr', label: 'Abréviation (ex : MEN)', multiline: false),
      (key: 'logoUrl', label: 'Logo (URL)', multiline: false),
    ],
  ),
  _SectionSpec(
    id: 'footer',
    label: 'Bas de page',
    description: 'Texte « à propos » et copyright du pied de page',
    fields: <({String key, String label, String type, String? hint})>[
      (key: 'footerAboutText', label: 'Texte « à propos »', type: 'multiline', hint: 'À propos de l\u2019école…'),
      (key: 'footerCopyrightText', label: 'Copyright', type: 'text', hint: '© 2026 École — Tous droits réservés'),
      (key: 'footerIsActive', label: 'Section active', type: 'bool', hint: null),
    ],
  ),
  _SectionSpec(
    id: 'seo',
    label: 'Visibilité Google',
    description: 'Titre, description et image de partage (SEO)',
    fields: <({String key, String label, String type, String? hint})>[
      (key: 'seoMetaTitle', label: 'Titre SEO', type: 'text', hint: 'Ex : Les Palmiers — École bilingue'),
      (key: 'seoMetaDescription', label: 'Description SEO', type: 'multiline', hint: 'Description affichée dans Google…'),
      (key: 'seoOgImageUrl', label: 'Image de partage (URL)', type: 'text', hint: 'https://…'),
    ],
  ),
];

class CmsContentTab extends ConsumerStatefulWidget {
  const CmsContentTab({super.key});

  @override
  ConsumerState<CmsContentTab> createState() => _CmsContentTabState();
}

class _CmsContentTabState extends ConsumerState<CmsContentTab> {
  CmsRepository? _repo;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  Map<String, dynamic> _config = <String, dynamic>{};
  String _activeSection = 'general';

  // Collections API (Vie de l'école).
  List<Map<String, dynamic>> _news = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _events = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _gallery = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _testimonials = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _faq = <Map<String, dynamic>>[];
  List<CmsContactMessage> _contacts = <CmsContactMessage>[];
  Map<String, dynamic>? _themeSettings;

  // Contrôleurs de la section courante.
  final Map<String, TextEditingController> _ctrls = <String, TextEditingController>{};
  final Map<String, bool> _bools = <String, bool>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _disposeCtrls();
    super.dispose();
  }

  void _disposeCtrls() {
    for (final TextEditingController c in _ctrls.values) {
      c.dispose();
    }
    _ctrls.clear();
    _bools.clear();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    _repo ??= CmsRepository(ref.read(apiClientProvider).dio);
    try {
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo!.configRaw(),
        _repo!.news(),
        _repo!.events(),
        _repo!.gallery(),
        _repo!.testimonials(),
        _repo!.faq(),
        _repo!.contactMessages(),
        _repo!.themeSettings(),
      ]);
      if (!mounted) return;
      setState(() {
        _config = res[0] is Map<String, dynamic>
            ? Map<String, dynamic>.from(res[0] as Map<String, dynamic>)
            : <String, dynamic>{};
        _news = res[1] as List<Map<String, dynamic>>;
        _events = res[2] as List<Map<String, dynamic>>;
        _gallery = res[3] as List<Map<String, dynamic>>;
        _testimonials = res[4] as List<Map<String, dynamic>>;
        _faq = res[5] as List<Map<String, dynamic>>;
        _contacts = (res[6] as List<CmsContactMessage>);
        _themeSettings = res[7] as Map<String, dynamic>?;
        _loading = false;
      });
      _syncSectionCtrls();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur de chargement : $e';
        });
      }
    }
  }

  /// Lit une clé potentiellement imbriquée (« socialLinks.facebook »).
  dynamic _readKey(String key) {
    if (key.contains('.')) {
      final List<String> parts = key.split('.');
      dynamic cur = _config;
      for (final String p in parts) {
        if (cur is Map<String, dynamic> && cur[p] != null) {
          cur = cur[p];
        } else {
          return '';
        }
      }
      return cur ?? '';
    }
    return _config[key] ?? '';
  }

  /// Écrit une clé potentiellement imbriquée dans un payload de merge.
  void _writeKey(Map<String, dynamic> target, String key, dynamic value) {
    if (key.contains('.')) {
      final List<String> parts = key.split('.');
      final String root = parts.first;
      final Map<String, dynamic> sub = Map<String, dynamic>.from(
          target[root] is Map<String, dynamic>
              ? target[root] as Map<String, dynamic>
              : (_config[root] is Map<String, dynamic>
                  ? _config[root] as Map<String, dynamic>
                  : <String, dynamic>{}));
      sub[parts[1]] = value;
      target[root] = sub;
      return;
    }
    target[key] = value;
  }

  void _syncSectionCtrls() {
    _disposeCtrls();
    final _SectionSpec spec =
        _kSections.firstWhere((s) => s.id == _activeSection);
    for (final field in spec.fields) {
      final dynamic v = _readKey(field.key);
      _ctrls[field.key] = TextEditingController(text: '$v');
      if (field.type == 'bool') {
        _bools[field.key] = v == true || '${v}' == 'true';
      }
    }
  }

  void _selectSection(String id) {
    setState(() {
      _activeSection = id;
    });
    _syncSectionCtrls();
  }

  Future<void> _saveSection() async {
    final _SectionSpec spec =
        _kSections.firstWhere((s) => s.id == _activeSection);
    final Map<String, dynamic> payload = <String, dynamic>{};
    for (final field in spec.fields) {
      final TextEditingController c = _ctrls[field.key]!;
      if (field.type == 'bool') {
        _writeKey(payload, field.key, _bools[field.key] ?? false);
      } else {
        _writeKey(payload, field.key, c.text.trim());
      }
    }
    setState(() => _saving = true);
    final Map<String, dynamic>? updated = await _repo!.saveConfig(payload);
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(updated != null
          ? 'Modifications enregistrées'
          : 'Erreur lors de l\u2019enregistrement'),
      backgroundColor:
          updated != null ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    if (updated != null) {
      setState(() {
        _config = Map<String, dynamic>.from(updated);
      });
      _syncSectionCtrls();
    }
  }

  // ── Collections d'objets (navLinks, keyFigures, programs…) ──

  List<Map<String, dynamic>> _readCollection(String key) {
    final dynamic v = _readKey(key);
    if (v is List) {
      return v.whereType<Map<String, dynamic>>().map(Map<String, dynamic>.from).toList();
    }
    return <Map<String, dynamic>>[];
  }

  Future<void> _saveCollection(String key, List<Map<String, dynamic>> items) async {
    setState(() => _saving = true);
    final Map<String, dynamic>? updated =
        await _repo!.saveConfig(<String, dynamic>{key: items});
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(updated != null
          ? 'Collection enregistrée'
          : 'Erreur lors de l\u2019enregistrement'),
      backgroundColor:
          updated != null ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    if (updated != null) {
      setState(() {
        _config = Map<String, dynamic>.from(updated);
      });
      _syncSectionCtrls();
    }
  }

  Future<void> _saveStringList(String key, List<String> items) async {
    setState(() => _saving = true);
    final Map<String, dynamic>? updated =
        await _repo!.saveConfig(<String, dynamic>{key: items});
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(updated != null
          ? 'Liste enregistrée'
          : 'Erreur lors de l\u2019enregistrement'),
      backgroundColor:
          updated != null ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    if (updated != null) {
      setState(() {
        _config = Map<String, dynamic>.from(updated);
      });
      _syncSectionCtrls();
    }
  }

  // ── UI ──

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          const ShimmerBox(width: double.infinity, height: 60, radius: 14),
          const SizedBox(height: 12),
          const ShimmerBox(width: double.infinity, height: 260, radius: 16),
        ],
      );
    }
    return _CmsScaffold(
      onRefresh: _load,
      children: <Widget>[
        // ── Sélecteur de pôles ──
        for (final _Pole pole in _kPoles) ...<Widget>[
          Padding(
            padding: const EdgeInsets.only(bottom: 6, top: 2),
            child: Text(
              pole.label.toUpperCase(),
              style: const TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w900,
                color: HelmPalette.graphite500,
                letterSpacing: 1.4,
              ),
            ),
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final String sid in pole.sections)
                _SectionChip(
                  label: _labelOf(sid),
                  active: sid == _activeSection,
                  onTap: () => _selectSection(sid),
                ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        const SizedBox(height: 6),
        _buildSectionEditor(),
        const SizedBox(height: 20),
      ],
    );
  }

  String _labelOf(String id) {
    switch (id) {
      case 'news':
        return 'Actualités';
      case 'agenda':
        return 'Agenda & événements';
      case 'gallery':
        return 'Galerie photos';
      case 'testimonials':
        return 'Témoignages';
      case 'faq':
        return 'Foire aux questions';
      case 'contact':
        return 'Messages reçus';
      case 'settings':
        return 'Paramètres & visibilité';
      default:
        return _kSections
                .where((s) => s.id == id)
                .map((s) => s.label)
                .firstOrNull ??
            id;
    }
  }

  Widget _buildSectionEditor() {
    switch (_activeSection) {
      case 'news':
        return _newsEditor();
      case 'agenda':
        return _eventsEditor();
      case 'gallery':
        return _galleryEditor();
      case 'testimonials':
        return _testimonialsEditor();
      case 'faq':
        return _faqEditor();
      case 'contact':
        return _contactEditor();
      case 'settings':
        return _siteSettingsEditor();
      default:
        return _configSectionEditor();
    }
  }

  // ── Éditeur de section de config (champs scalaires + collections) ──
  Widget _configSectionEditor() {
    final _SectionSpec spec =
        _kSections.firstWhere((s) => s.id == _activeSection);
    final List<Map<String, dynamic>> collectionItems = spec.collectionKey != null
        ? _readCollection(spec.collectionKey!)
        : <Map<String, dynamic>>[];
    final List<String> stringItems = spec.stringListKey != null
        ? (_readKey(spec.stringListKey!) is List
            ? (spec.stringListKey != null
                ? (_readKey(spec.stringListKey!) as List)
                    .map((dynamic e) => '$e')
                    .toList()
                : <String>[])
            : <String>[])
        : <String>[];

    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SectionHeader(
              title: spec.label, trailing: const Icon(Icons.edit_outlined, size: 13, color: HelmPalette.graphite500)),
          Text(
            spec.description,
            style: const TextStyle(
                fontSize: 10.5, color: HelmPalette.graphite500, height: 1.4),
          ),
          const SizedBox(height: 10),
          ...spec.fields.map(_buildField),
          if (spec.collectionKey != null) ...<Widget>[
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                const Expanded(
                  child: Text(
                    'Éléments',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.graphite900,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: () {
                    final List<Map<String, dynamic>> items =
                        List<Map<String, dynamic>>.from(collectionItems);
                    items.add(<String, dynamic>{
                      for (final f in spec.collectionFields!)
                        f.key: f.multiline ? '' : '',
                    });
                    _saveCollection(spec.collectionKey!, items);
                  },
                  icon: const Icon(Icons.add, size: 15),
                  label: const Text('Ajouter',
                      style: TextStyle(
                          fontSize: 11.5, fontWeight: FontWeight.w700)),
                ),
              ],
            ),
            if (collectionItems.isEmpty)
              const EmptyState(message: 'Aucun élément pour l\u2019instant.')
            else
              ...collectionItems.asMap().entries.map(
                    (MapEntry<int, Map<String, dynamic>> e) => _CollectionItemEditor(
                      index: e.key,
                      item: e.value,
                      fields: spec.collectionFields!,
                      onChanged: (Map<String, dynamic> updated) {
                        final List<Map<String, dynamic>> items =
                            List<Map<String, dynamic>>.from(collectionItems);
                        items[e.key] = updated;
                        _saveCollection(spec.collectionKey!, items);
                      },
                      onDelete: () {
                        final List<Map<String, dynamic>> items =
                            List<Map<String, dynamic>>.from(collectionItems);
                        items.removeAt(e.key);
                        _saveCollection(spec.collectionKey!, items);
                      },
                    ),
                  ),
          ],
          if (spec.stringListKey != null) ...<Widget>[
            const SizedBox(height: 6),
            _StringListEditor(
              hint: spec.stringListHint ?? 'Élément',
              items: stringItems,
              onSave: (List<String> items) =>
                  _saveStringList(spec.stringListKey!, items),
            ),
          ],
          if (spec.fields.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                  backgroundColor: HelmPalette.navySite),
              onPressed: _saving ? null : _saveSection,
              icon: _saving
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.save_outlined, size: 16),
              label: const Text('Enregistrer la section',
                  style:
                      TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildField(({String key, String label, String type, String? hint}) field) {
    if (field.type == 'bool') {
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                field.label,
                style: const TextStyle(
                    fontSize: 12, color: HelmPalette.graphite700),
              ),
            ),
            Switch(
              value: _bools[field.key] ?? false,
              activeColor: HelmPalette.navySite,
              onChanged: (bool v) =>
                  setState(() => _bools[field.key] = v),
            ),
          ],
        ),
      );
    }
    final bool multiline = field.type == 'multiline';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            field.label,
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: HelmPalette.graphite700,
            ),
          ),
          const SizedBox(height: 4),
          TextFormField(
            controller: _ctrls[field.key],
            maxLines: multiline ? 3 : 1,
            style: const TextStyle(fontSize: 12.5),
            decoration: InputDecoration(hintText: field.hint),
          ),
        ],
      ),
    );
  }

  // ── Actualités (CRUD API) ──
  Widget _newsEditor() {
    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Expanded(child: SectionHeader(title: 'Actualités')),
              TextButton.icon(
                onPressed: () => _showNewsForm(null),
                icon: const Icon(Icons.add, size: 15),
                label: const Text('Ajouter',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const Text(
            'Articles publiés sur le site public.',
            style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 8),
          if (_news.isEmpty)
            const EmptyState(message: 'Aucune actualité publiée.', icon: Icons.article_outlined)
          else
            ..._news.map((Map<String, dynamic> n) => _ApiItemTile(
                  title: '${n['title'] ?? n['name'] ?? 'Actualité'}',
                  subtitle:
                      '${n['excerpt'] ?? n['summary'] ?? ''}',
                  trailing: (n['published'] != false)
                      ? const StatusBadge(
                          label: 'Publiée',
                          bg: Color(0xFFDCFCE7),
                          fg: Color(0xFF166534))
                      : const StatusBadge(
                          label: 'Brouillon',
                          bg: Color(0xFFF1F5F9),
                          fg: Color(0xFF475569)),
                  onEdit: () => _showNewsForm(n),
                  onDelete: () async {
                    final bool ok = await _repo!.deleteNews('${n['id'] ?? ''}');
                    _toast(ok ? 'Actualité supprimée' : 'Erreur de suppression', ok);
                    await _load();
                  },
                )),
        ],
      ),
    );
  }

  Future<void> _showNewsForm(Map<String, dynamic>? existing) async {
    final Map<String, dynamic>? result = await showModalForm(
      navigatorContext: context,
      title: existing == null ? 'Nouvelle actualité' : 'Modifier l\u2019actualité',
      fields: const <ModalField>[
        ModalField(key: 'title', label: 'Titre *', hint: 'Ex : Rentrée 2026'),
        ModalField(key: 'excerpt', label: 'Résumé', hint: 'Court résumé affiché sur le site', multiline: true),
        ModalField(key: 'content', label: 'Contenu', hint: 'Article complet', multiline: true),
      ],
      initial: existing,
    );
    if (result == null) return;
    final bool ok = existing == null
        ? await _repo!.createNews(result)
        : await _repo!.updateNews('${existing['id'] ?? ''}', result);
    _toast(ok ? 'Actualité enregistrée' : 'Erreur d\u2019enregistrement', ok);
    await _load();
  }

  // ── Événements (CRUD API) ──
  Widget _eventsEditor() {
    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Expanded(child: SectionHeader(title: 'Agenda & événements')),
              TextButton.icon(
                onPressed: () => _showEventForm(null),
                icon: const Icon(Icons.add, size: 15),
                label: const Text('Ajouter',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const Text(
            'Calendrier des événements à venir.',
            style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 8),
          if (_events.isEmpty)
            const EmptyState(message: 'Aucun événement programmé.', icon: Icons.event_outlined)
          else
            ..._events.map((Map<String, dynamic> ev) => _ApiItemTile(
                  title: '${ev['title'] ?? ev['name'] ?? 'Événement'}',
                  subtitle:
                      '${'${ev['startDate'] ?? ev['date'] ?? ''}'.split('T').first}'
                      '${ev['location'] != null ? ' · ${ev['location']}' : ''}',
                  onEdit: () => _showEventForm(ev),
                  onDelete: () async {
                    final bool ok = await _repo!.deleteEvent('${ev['id'] ?? ''}');
                    _toast(ok ? 'Événement supprimé' : 'Erreur de suppression', ok);
                    await _load();
                  },
                )),
        ],
      ),
    );
  }

  Future<void> _showEventForm(Map<String, dynamic>? existing) async {
    final Map<String, dynamic>? result = await showModalForm(
      navigatorContext: context,
      title: existing == null ? 'Nouvel événement' : 'Modifier l\u2019événement',
      fields: const <ModalField>[
        ModalField(key: 'title', label: 'Titre *', hint: 'Ex : Journée portes ouvertes'),
        ModalField(key: 'startDate', label: 'Début (AAAA-MM-JJ)', hint: '2026-01-15'),
        ModalField(key: 'endDate', label: 'Fin (AAAA-MM-JJ)', hint: '2026-01-16'),
        ModalField(key: 'location', label: 'Lieu', hint: 'Ex : Campus principal'),
        ModalField(key: 'description', label: 'Description', hint: 'Détails de l\u2019événement', multiline: true),
      ],
      initial: existing,
    );
    if (result == null) return;
    final bool ok = existing == null
        ? await _repo!.createEvent(result)
        : await _repo!.updateEvent('${existing['id'] ?? ''}', result);
    _toast(ok ? 'Événement enregistré' : 'Erreur d\u2019enregistrement', ok);
    await _load();
  }

  // ── Galerie (CRUD API) ──
  Widget _galleryEditor() {
    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Expanded(child: SectionHeader(title: 'Galerie photos')),
              TextButton.icon(
                onPressed: () => _showGalleryForm(null),
                icon: const Icon(Icons.add, size: 15),
                label: const Text('Ajouter',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const Text(
            'Photos de l\u2019école et des activités.',
            style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 8),
          if (_gallery.isEmpty)
            const EmptyState(message: 'Aucune photo.', icon: Icons.photo_outlined)
          else
            ..._gallery.map((Map<String, dynamic> g) => _ApiItemTile(
                  title: '${g['title'] ?? g['caption'] ?? 'Photo'}',
                  subtitle: '${g['imageUrl'] ?? g['url'] ?? ''}',
                  onEdit: () => _showGalleryForm(g),
                  onDelete: () async {
                    final bool ok = await _repo!.deleteGalleryItem('${g['id'] ?? ''}');
                    _toast(ok ? 'Photo supprimée' : 'Erreur de suppression', ok);
                    await _load();
                  },
                )),
        ],
      ),
    );
  }

  Future<void> _showGalleryForm(Map<String, dynamic>? existing) async {
    final Map<String, dynamic>? result = await showModalForm(
      navigatorContext: context,
      title: existing == null ? 'Nouvelle photo' : 'Modifier la photo',
      fields: const <ModalField>[
        ModalField(key: 'title', label: 'Titre *', hint: 'Ex : Cérémonie de rentrée'),
        ModalField(key: 'imageUrl', label: 'Image (URL) *', hint: 'https://…'),
        ModalField(key: 'caption', label: 'Légende', hint: 'Texte affiché sous la photo', multiline: true),
      ],
      initial: existing,
    );
    if (result == null) return;
    final bool ok = existing == null
        ? await _repo!.createGalleryItem(result)
        : await _repo!.updateGalleryItem('${existing['id'] ?? ''}', result);
    _toast(ok ? 'Photo enregistrée' : 'Erreur d\u2019enregistrement', ok);
    await _load();
  }

  // ── Témoignages (CRUD API) ──
  Widget _testimonialsEditor() {
    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Expanded(child: SectionHeader(title: 'Témoignages')),
              TextButton.icon(
                onPressed: () => _showTestimonialForm(null),
                icon: const Icon(Icons.add, size: 15),
                label: const Text('Ajouter',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const Text(
            'Avis des parents et des élèves.',
            style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 8),
          if (_testimonials.isEmpty)
            const EmptyState(message: 'Aucun témoignage.', icon: Icons.star_outline)
          else
            ..._testimonials.map((Map<String, dynamic> t) => _ApiItemTile(
                  title: '${t['author'] ?? t['name'] ?? t['authorName'] ?? 'Témoin'}',
                  subtitle: '${t['quote'] ?? t['message'] ?? t['content'] ?? ''}',
                  onEdit: () => _showTestimonialForm(t),
                  onDelete: () async {
                    final bool ok =
                        await _repo!.deleteTestimonial('${t['id'] ?? ''}');
                    _toast(ok ? 'Témoignage supprimé' : 'Erreur de suppression', ok);
                    await _load();
                  },
                )),
        ],
      ),
    );
  }

  Future<void> _showTestimonialForm(Map<String, dynamic>? existing) async {
    final Map<String, dynamic>? result = await showModalForm(
      navigatorContext: context,
      title: existing == null ? 'Nouveau témoignage' : 'Modifier le témoignage',
      fields: const <ModalField>[
        ModalField(key: 'author', label: 'Auteur *', hint: 'Ex : Mme Diallo, parent d\u2019élève'),
        ModalField(key: 'quote', label: 'Témoignage *', hint: 'Témoignage affiché sur le site', multiline: true),
      ],
      initial: existing,
    );
    if (result == null) return;
    final bool ok = existing == null
        ? await _repo!.createTestimonial(result)
        : await _repo!.updateTestimonial('${existing['id'] ?? ''}', result);
    _toast(ok ? 'Témoignage enregistré' : 'Erreur d\u2019enregistrement', ok);
    await _load();
  }

  // ── FAQ (CRUD API) ──
  Widget _faqEditor() {
    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Expanded(child: SectionHeader(title: 'Foire aux questions')),
              TextButton.icon(
                onPressed: () => _showFaqForm(null),
                icon: const Icon(Icons.add, size: 15),
                label: const Text('Ajouter',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const Text(
            'Questions/réponses destinées aux familles.',
            style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 8),
          if (_faq.isEmpty)
            const EmptyState(message: 'Aucune question.', icon: Icons.help_outline)
          else
            ..._faq.map((Map<String, dynamic> f) => _ApiItemTile(
                  title: '${f['question'] ?? 'Question'}',
                  subtitle: '${f['answer'] ?? ''}',
                  onEdit: () => _showFaqForm(f),
                  onDelete: () async {
                    final bool ok = await _repo!.deleteFaqItem('${f['id'] ?? ''}');
                    _toast(ok ? 'Question supprimée' : 'Erreur de suppression', ok);
                    await _load();
                  },
                )),
        ],
      ),
    );
  }

  Future<void> _showFaqForm(Map<String, dynamic>? existing) async {
    final Map<String, dynamic>? result = await showModalForm(
      navigatorContext: context,
      title: existing == null ? 'Nouvelle question' : 'Modifier la question',
      fields: const <ModalField>[
        ModalField(key: 'question', label: 'Question *', hint: 'Ex : Quels sont les frais de scolarité ?'),
        ModalField(key: 'answer', label: 'Réponse *', hint: 'Réponse affichée aux familles', multiline: true),
      ],
      initial: existing,
    );
    if (result == null) return;
    final bool ok = existing == null
        ? await _repo!.createFaqItem(result)
        : await _repo!.updateFaqItem('${existing['id'] ?? ''}', result);
    _toast(ok ? 'Question enregistrée' : 'Erreur d\u2019enregistrement', ok);
    await _load();
  }

  // ── Messages de contact ──
  Widget _contactEditor() {
    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const SectionHeader(title: 'Messages reçus'),
          const Text(
            'Demandes envoyées via le formulaire de contact du site.',
            style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 8),
          if (_contacts.isEmpty)
            const EmptyState(message: 'Aucun message reçu.', icon: Icons.mail_outline)
          else
            ..._contacts.map((CmsContactMessage m) => _ContactTile(
                  message: m,
                  onStatus: (String status) async {
                    final bool ok =
                        await _repo!.updateContactStatus(m.id, status);
                    _toast(
                        ok ? 'Message marqué « $status »' : 'Erreur', ok);
                    await _load();
                  },
                  onDelete: () async {
                    final bool ok = await _repo!.deleteContactMessage(m.id);
                    _toast(ok ? 'Message supprimé' : 'Erreur', ok);
                    await _load();
                  },
                )),
        ],
      ),
    );
  }

  // ── Paramètres & visibilité du site ──
  Widget _siteSettingsEditor() {
    final bool siteActive = _config['isActive'] != false;
    final bool aiEnabled = _config['aiEnabled'] == true;
    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const SectionHeader(title: 'Paramètres & visibilité'),
          const Text(
            'Activation du site public et assistant IA.',
            style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  siteActive
                      ? 'Site public visible'
                      : 'Site public désactivé',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: siteActive
                        ? const Color(0xFF047857)
                        : HelmPalette.crimson600,
                  ),
                ),
              ),
              Switch(
                value: siteActive,
                activeColor: HelmPalette.navySite,
                onChanged: _saving
                    ? null
                    : (bool v) async {
                        setState(() => _saving = true);
                        final Map<String, dynamic>? updated =
                            await _repo!
                                .saveConfig(<String, dynamic>{'isActive': v});
                        setState(() => _saving = false);
                        if (updated != null) {
                          setState(() {
                            _config = Map<String, dynamic>.from(updated);
                          });
                        }
                        _toast(
                            v ? 'Site public activé' : 'Site public désactivé',
                            updated != null);
                      },
              ),
            ],
          ),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Assistant IA (SARA) sur le site',
                  style: const TextStyle(
                      fontSize: 12.5, color: HelmPalette.graphite700),
                ),
              ),
              Switch(
                value: aiEnabled,
                activeColor: HelmPalette.navySite,
                onChanged: _saving
                    ? null
                    : (bool v) async {
                        setState(() => _saving = true);
                        final Map<String, dynamic>? updated =
                            await _repo!.saveConfig(
                                <String, dynamic>{'aiEnabled': v});
                        setState(() => _saving = false);
                        if (updated != null) {
                          setState(() {
                            _config = Map<String, dynamic>.from(updated);
                          });
                        }
                        _toast(
                            v ? 'Assistant IA activé' : 'Assistant IA désactivé',
                            updated != null);
                      },
              ),
            ],
          ),
          if (aiEnabled) ...<Widget>[
            const SizedBox(height: 6),
            TextFormField(
              initialValue: '${_config['aiWelcomeMessage'] ?? ''}',
              maxLines: 2,
              style: const TextStyle(fontSize: 12.5),
              decoration: const InputDecoration(
                labelText: 'Message d\u2019accueil de l\u2019assistant',
                hintText: 'Ex : Bonjour ! Comment puis-je vous aider ?',
              ),
              onFieldSubmitted: (String v) async {
                final Map<String, dynamic>? updated = await _repo!
                    .saveConfig(<String, dynamic>{'aiWelcomeMessage': v});
                _toast(updated != null ? 'Message enregistré' : 'Erreur',
                    updated != null);
              },
            ),
          ],
          if (_themeSettings != null) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              'Thème actuel : ${_themeSettings?['themeId'] ?? 'Academia Helm (par défaut)'}'
              ' · Mode : ${_themeSettings?['mode'] ?? 'auto'}',
              style: const TextStyle(
                  fontSize: 10.5, color: HelmPalette.graphite500),
            ),
          ],
        ],
      ),
    );
  }

  void _toast(String message, bool ok) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Modale générique de formulaire (CRUD collections).
// ═══════════════════════════════════════════════════════════════════════════

class ModalField {
  const ModalField({
    required this.key,
    required this.label,
    this.hint,
    this.multiline = false,
  });

  final String key;
  final String label;
  final String? hint;
  final bool multiline;
}

Future<Map<String, dynamic>?> showModalForm({
  required BuildContext? navigatorContext,
  required String title,
  required List<ModalField> fields,
  Map<String, dynamic>? initial,
}) async {
  final Map<String, TextEditingController> ctrls = <String, TextEditingController>{};
  for (final ModalField f in fields) {
    ctrls[f.key] =
        TextEditingController(text: '${initial?[f.key] ?? ''}');
  }
  final Map<String, dynamic>? result = await showDialog<Map<String, dynamic>>(
    context: navigatorContext!,
    builder: (BuildContext ctx) => AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: Text(title,
          style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w900,
              color: HelmPalette.navy900)),
      content: ConstrainedBox(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.5),
        child: SingleChildScrollView(
            child: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (final ModalField f in fields)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TextFormField(
                    controller: ctrls[f.key],
                    maxLines: f.multiline ? 3 : 1,
                    style: const TextStyle(fontSize: 12.5),
                    decoration: InputDecoration(
                      labelText: f.label,
                      hintText: f.hint,
                    ),
                  ),
                ),
            ],
          ),
        ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(null),
          child: const Text('Annuler'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: HelmPalette.navySite),
          onPressed: () => Navigator.of(ctx).pop(<String, dynamic>{
            for (final ModalField f in fields)
              f.key: ctrls[f.key]!.text.trim(),
          }),
          child: const Text('Enregistrer'),
        ),
      ],
    ),
  );
  for (final TextEditingController c in ctrls.values) {
    c.dispose();
  }
  return result;
}

/// Contexte global pour les modales (remplacé par le `context` d'État).
/// Conservé pour compatibilité d'import avec cms_tabs_style.dart.
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

// ─────────────────────────────────────────────────────────────────────────────
// Widgets partagés du CMS — en-têtes de section, états vides, badges statut
// (alignés sur les widgets des autres modules).
// ─────────────────────────────────────────────────────────────────────────────

class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              title.toUpperCase(),
              style: const TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w900,
                color: HelmPalette.graphite500,
                letterSpacing: 1.4,
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.message, this.icon = Icons.inbox_outlined});

  final String message;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 14),
      decoration: BoxDecoration(
        color: HelmPalette.cloud,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        children: <Widget>[
          Icon(icon, size: 26, color: HelmPalette.graphite500),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 11.5,
              color: HelmPalette.graphite500,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

class StatusBadge extends StatelessWidget {
  const StatusBadge({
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
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          color: fg,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Widgets locaux du CMS.
// ═══════════════════════════════════════════════════════════════════════════

class _CmsScaffold extends StatelessWidget {
  const _CmsScaffold({required this.children, this.onRefresh});

  final List<Widget> children;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: onRefresh ?? () async {},
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final double maxW =
              constraints.maxWidth.isFinite ? constraints.maxWidth : 640;
          final double contentW = maxW > 656 ? 640 : maxW;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: <Widget>[
              Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: contentW),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: children,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SectionChip extends StatelessWidget {
  const _SectionChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? HelmPalette.navySite : Colors.white,
      borderRadius: BorderRadius.circular(17),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(17),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(17),
            border: Border.all(
              color: active
                  ? HelmPalette.navySite
                  : HelmPalette.navySite.withValues(alpha: 0.25),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: active ? FontWeight.w800 : FontWeight.w600,
              color: active ? Colors.white : HelmPalette.graphite700,
            ),
          ),
        ),
      ),
    );
  }
}

/// Éditeur d'un item de collection — champs + suppression.
/// La sauvegarde se fait à chaque modification (auto-save comme le web).
class _CollectionItemEditor extends StatefulWidget {
  const _CollectionItemEditor({
    required this.index,
    required this.item,
    required this.fields,
    required this.onChanged,
    required this.onDelete,
  });

  final int index;
  final Map<String, dynamic> item;
  final List<({String key, String label, bool multiline})> fields;
  final ValueChanged<Map<String, dynamic>> onChanged;
  final VoidCallback onDelete;

  @override
  State<_CollectionItemEditor> createState() => _CollectionItemEditorState();
}

class _CollectionItemEditorState extends State<_CollectionItemEditor> {
  late Map<String, TextEditingController> _ctrls;

  @override
  void initState() {
    super.initState();
    _ctrls = <String, TextEditingController>{
      for (final f in widget.fields)
        f.key: TextEditingController(text: '${widget.item[f.key] ?? ''}'),
    };
  }

  @override
  void didUpdateWidget(covariant _CollectionItemEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Le parent remplace l'objet après sauvegarde → resynchroniser.
    for (final f in widget.fields) {
      final String newVal = '${widget.item[f.key] ?? ''}';
      if (_ctrls[f.key] != null && _ctrls[f.key]!.text != newVal) {
        _ctrls[f.key]!.text = newVal;
      }
    }
  }

  @override
  void dispose() {
    for (final TextEditingController c in _ctrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: HelmPalette.cloud,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: Color(0xFFEFF6FF),
                  shape: BoxShape.circle,
                ),
                child: Text(
                  '${widget.index + 1}',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    color: HelmPalette.navy700,
                  ),
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Supprimer',
                icon: const Icon(Icons.delete_outline,
                    size: 17, color: HelmPalette.crimson500),
                onPressed: widget.onDelete,
              ),
            ],
          ),
          ...widget.fields.map(
            (({String key, String label, bool multiline}) f) => Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: TextFormField(
                controller: _ctrls[f.key],
                maxLines: f.multiline ? 2 : 1,
                style: const TextStyle(fontSize: 12),
                decoration: InputDecoration(
                  labelText: f.label,
                  isDense: true,
                ),
                onChanged: (_) {
                  final Map<String, dynamic> updated =
                      Map<String, dynamic>.from(widget.item);
                  updated[f.key] = _ctrls[f.key]!.text.trim();
                  widget.onChanged(updated);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Éditeur de liste de chaînes (documents d'admission).
class _StringListEditor extends StatefulWidget {
  const _StringListEditor({required this.items, required this.onSave, this.hint = 'Élément'});

  final List<String> items;
  final ValueChanged<List<String>> onSave;
  final String hint;

  @override
  State<_StringListEditor> createState() => _StringListEditorState();
}

class _StringListEditorState extends State<_StringListEditor> {
  late List<String> _items = List<String>.from(widget.items);

  @override
  void didUpdateWidget(covariant _StringListEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    _items = List<String>.from(widget.items);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            const Expanded(
              child: Text(
                'Pièces à fournir',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite900,
                ),
              ),
            ),
            TextButton.icon(
              onPressed: () => setState(() => _items.add('')),
              icon: const Icon(Icons.add, size: 15),
              label: const Text('Ajouter',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
        ..._items.asMap().entries.map((MapEntry<int, String> e) => Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: TextFormField(
                      initialValue: e.value,
                      style: const TextStyle(fontSize: 12),
                      decoration: InputDecoration(
                        hintText: widget.hint,
                        isDense: true,
                      ),
                      onChanged: (String v) => _items[e.key] = v,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline,
                        size: 16, color: HelmPalette.crimson500),
                    onPressed: () => setState(() => _items.removeAt(e.key)),
                  ),
                ],
              ),
            )),
        if (_items.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => widget.onSave(_items),
              icon: const Icon(Icons.save_outlined, size: 15),
              label: const Text('Enregistrer la liste',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
            ),
          ),
      ],
    );
  }
}

/// Tuile d'item API (news/events/gallery/testimonials/faq) — éditer/supprimer.
class _ApiItemTile extends StatelessWidget {
  const _ApiItemTile({
    required this.title,
    required this.subtitle,
    required this.onEdit,
    required this.onDelete,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: HelmPalette.cloud,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        title,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite900,
                        ),
                      ),
                    ),
                    if (trailing != null) trailing!,
                  ],
                ),
                if (subtitle.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 10.5, color: HelmPalette.graphite500),
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Modifier',
            icon: const Icon(Icons.edit_outlined,
                size: 16, color: HelmPalette.navy700),
            onPressed: onEdit,
          ),
          IconButton(
            tooltip: 'Supprimer',
            icon: const Icon(Icons.delete_outline,
                size: 16, color: HelmPalette.crimson500),
            onPressed: onDelete,
          ),
        ],
      ),
    );
  }
}

/// Tuile d'un message de contact — marquer (lu/traité/archivé) + supprimer.
class _ContactTile extends StatelessWidget {
  const _ContactTile({
    required this.message,
    required this.onStatus,
    required this.onDelete,
  });

  final CmsContactMessage message;
  final ValueChanged<String> onStatus;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final Color statusColor = message.status.toUpperCase() == 'NEW'
        ? HelmPalette.amber
        : message.status.toUpperCase() == 'HANDLED'
            ? HelmPalette.emeraldDeep
            : HelmPalette.graphite500;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: HelmPalette.cloud,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: message.isNew
              ? HelmPalette.amber.withValues(alpha: 0.4)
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
                  '${message.name}${message.email != null ? ' · ${message.email}' : ''}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              StatusBadge(
                label: message.status,
                bg: statusColor.withValues(alpha: 0.12),
                fg: statusColor,
              ),
            ],
          ),
          if (message.subject != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Objet : ${message.subject}',
                style: const TextStyle(
                    fontSize: 11, fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite700),
              ),
            ),
          if (message.message != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                message.message!,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 11, color: HelmPalette.graphite700, height: 1.4),
              ),
            ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: <Widget>[
              if (message.isNew)
                _MiniBtn(
                  label: 'Marquer lu',
                  icon: Icons.mark_email_read_outlined,
                  onTap: () => onStatus('READ'),
                ),
              _MiniBtn(
                label: 'Traité',
                icon: Icons.check_circle_outline,
                onTap: () => onStatus('HANDLED'),
              ),
              _MiniBtn(
                label: 'Archiver',
                icon: Icons.archive_outlined,
                onTap: () => onStatus('ARCHIVED'),
              ),
              _MiniBtn(
                label: 'Supprimer',
                icon: Icons.delete_outline,
                danger: true,
                onTap: onDelete,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniBtn extends StatelessWidget {
  const _MiniBtn({
    required this.label,
    required this.icon,
    required this.onTap,
    this.danger = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final Color color =
        danger ? HelmPalette.crimson500 : HelmPalette.navy700;
    return Material(
      color: color.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 12.5, color: color),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
