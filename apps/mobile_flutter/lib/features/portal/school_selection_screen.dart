import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_exception.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/models/models.dart';
import '../../core/storage/session_store.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'public_schools_repository.dart';

/// Écran « Sélectionnez votre école » — PREMIÈRE étape du flux public
/// (miroir du web : chargement → sélection de l'école → choix du portail →
/// connexion). Plein écran, même design que la page de chargement
/// « Portail officiel sécurisé » : en-tête navy + logo officiel, blobs,
/// pied « portail officiel sécurisé ».
///
/// La recherche est identique à la feuille web : filtre local (debounce
/// 300 ms) sur nom / ville / slug / pays. La sélection enregistre l'école
/// (SessionStore + branding tenant) puis ouvre le choix du portail.
class SchoolSelectionScreen extends ConsumerStatefulWidget {
  const SchoolSelectionScreen({super.key});

  @override
  ConsumerState<SchoolSelectionScreen> createState() =>
      _SchoolSelectionScreenState();
}

class _SchoolSelectionScreenState extends ConsumerState<SchoolSelectionScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();

  List<PublicSchool> _schools = const <PublicSchool>[];
  bool _loading = true;
  bool _failed = false;
  String? _errorMessage;

  /// ⭐ Relances AUTOMATIQUES (anti « boucle sans cesse ») : un démarrage à
  ///    froid Railway/Neon peut dépasser la date limite d'un cycle complet.
  ///    Avant d'afficher le panneau d'erreur manuel, on relance jusqu'à
  ///    [_maxAutoRetries] fois (2 s / 4 s de pause) — le compteur repart à
  ///    zéro dès qu'un essai réussit. Jamais de spinner infini : au bout du
  ///    compte, l'utilisateur voit TOUJOURS un message + un bouton.
  int _autoRetries = 0;
  static const int _maxAutoRetries = 2;
  String? _statusMessage;

  PublicSchool? _selected;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _restorePrevious();
    _fetch();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// École choisie lors d'une session précédente : présélectionnée.
  Future<void> _restorePrevious() async {
    final PublicSchool? school =
        await ref.read(sessionStoreProvider).readSelectedSchool();
    if (!mounted || school == null) return;
    setState(() => _selected = school);
  }

  Future<void> _fetch({bool auto = false}) async {
    if (!auto) {
      // Relance manuelle (bouton Réessayer) → le compteur d'auto-retry
      // repart de zéro.
      _autoRetries = 0;
    }
    setState(() {
      _loading = true;
      _failed = false;
      _statusMessage = auto
          ? 'Nouvelle tentative $_autoRetries/$_maxAutoRetries — le serveur démarre peut-être…'
          : null;
    });
    try {
      final List<PublicSchool> all =
          await ref.read(publicSchoolsRepositoryProvider).fetch();
      if (!mounted) return;
      setState(() {
        _schools = all;
        // ⭐ FIX RACINE « les écoles ne chargent jamais » (2026-12-11) :
        //    _loading était passé à true au démarrage du fetch mais JAMAIS
        //    remis à false (ni en succès, ni en échec) depuis la création de
        //    l'écran (git log -S "_loading = false" = vide). Résultat : même
        //    quand l'API répondait parfaitement, _buildBody rendait les 5
        //    ShimmerBox à l'infini — les panneaux d'erreur et d'effectif
        //    vide étaient inatteignables. C'est LA cause du « chargement en
        //    boucle sans cesse » observé sur appareil réel et Play Store.
        _loading = false;
        _statusMessage = null;
      });
    } on ApiException catch (e) {
      await _handleFailure(e.message);
    } catch (_) {
      await _handleFailure(
          'Erreur de connexion au serveur. Cliquez sur Réessayer.');
    }
  }

  /// Échec : relance automatique tant que le budget le permet, sinon panneau
  /// d'erreur avec bouton Réessayer (l'utilisateur garde toujours la main).
  Future<void> _handleFailure(String message) async {
    if (!mounted) return;
    if (_autoRetries < _maxAutoRetries) {
      _autoRetries++;
      await Future<void>.delayed(Duration(seconds: 2 * _autoRetries));
      if (!mounted) return;
      return _fetch(auto: true);
    }
    setState(() {
      _failed = true;
      // ⭐ FIX RACINE (même lot) : sans _loading=false, le panneau d'erreur
      //    n'était JAMAIS affiché — l'écran restait sur les skeletons.
      _loading = false;
      _errorMessage = message;
      _statusMessage = null;
    });
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() {});
    });
  }

  bool get hasQuery => _controller.text.trim().isNotEmpty;

  List<PublicSchool> get _filtered {
    final String q = _controller.text.trim().toLowerCase();
    if (q.isEmpty) return _schools;
    return _schools.where((PublicSchool s) {
      final String hay = <String>[
        s.name,
        s.city ?? '',
        s.slug,
        s.subdomain ?? '',
        s.country ?? '',
      ].join(' ').toLowerCase();
      return hay.contains(q);
    }).toList();
  }

  /// École confirmée → enregistrement + branding → choix du portail.
  Future<void> _continue() async {
    final PublicSchool? school = _selected;
    if (school == null) return;
    if (school.effectiveSlug.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            "Erreur : cette école n'a pas de slug configuré. Veuillez contacter le support."),
      ));
      return;
    }
    await ref.read(sessionStoreProvider).saveSelectedSchool(school);
    ref.read(tenantBrandingProvider.notifier).state =
        TenantBranding.fromSchool(school);
    if (!mounted) return;
    // push (et non go) : le retour depuis le portail ramène à la sélection.
    context.push('/portal');
  }

  /// ⭐ 2026-12-11 — NAVIGATION DIRECTE AU CLIC (retour direction : « lorsqu'on
  ///    clique sur une école, il faut que ça dirige directement vers la page
  ///    du portail — ce sera mieux »). Le tap sélectionne l'école, la
  ///    persiste (SessionStore + branding) et enchaîne vers le choix du
  ///    portail SANS passer par le bouton « Continuer ». L'école reste
  ///    présélectionnée au retour (restore SessionStore).
  Future<void> _openSchoolDirectly(PublicSchool school) async {
    if (school.effectiveSlug.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            "Erreur : cette école n'a pas de slug configuré. Veuillez contacter le support."),
      ));
      return;
    }
    setState(() => _selected = school);
    await ref.read(sessionStoreProvider).saveSelectedSchool(school);
    ref.read(tenantBrandingProvider.notifier).state =
        TenantBranding.fromSchool(school);
    if (!mounted) return;
    // push (et non go) : le retour depuis le portail ramène à la sélection,
    // où l'école apparaîtra présélectionnée (restore SessionStore).
    context.push('/portal');
  }

  @override
  Widget build(BuildContext context) {
    final List<PublicSchool> results = _filtered;
    final double topInset = MediaQuery.of(context).padding.top;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Scaffold(
        body: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[Color(0xFFF8FAFC), Colors.white, Color(0xFFEFF4FB)],
            ),
          ),
          child: Stack(
            children: <Widget>[
              // Blobs décoratifs (identiques au portail / à la page de chargement).
              Positioned(
                top: topInset + 40,
                left: -60,
                child: _Blob(220, HelmPalette.navySite.withValues(alpha: 0.12)),
              ),
              Positioned(
                bottom: 140,
                right: -50,
                child: _Blob(240, HelmPalette.goldSite.withValues(alpha: 0.10)),
              ),
              Positioned(
                top: MediaQuery.of(context).size.height * 0.45,
                left: MediaQuery.of(context).size.width * 0.3,
                child: _Blob(180, HelmPalette.blueSite.withValues(alpha: 0.10)),
              ),
              Column(
                children: <Widget>[
                  // ── Header navy (identique au portail) ──
                  Container(
                    height: 56 + topInset,
                    color: HelmPalette.navySite,
                    padding: EdgeInsets.fromLTRB(14, topInset, 14, 0),
                    child: Row(
                      children: <Widget>[
                        const HelmLogo(size: 38),
                        const SizedBox(width: 10),
                        const HelmWordmark(),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                                color: Colors.white.withValues(alpha: 0.15)),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(Icons.shield_outlined,
                                  color: HelmPalette.goldSite, size: 15),
                              SizedBox(width: 6),
                              Text(
                                'Officiel',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  // ── Contenu ──
                  // ⭐ 2026-12-11 — MISE EN PAGE « SCROLL INTERNE » (retour
                  //    direction) : AVANT, toute la page défilait dans une
                  //    SingleChildScrollView et le bouton « Continuer »
                  //    descendait SOUS la liste (invisible sans défiler).
                  //    DÉSORMAIS : zone FIXE en haut (titre, illustration,
                  //    recherche, compteur — toujours visibles), SEULE la
                  //    liste des écoles défile (ListView.builder dans un
                  //    Expanded — ~7 écoles visibles d'un coup), et le CTA
                  //    « Continuer » + badge de sécurité sont FIXES en bas,
                  //    accessibles quelle que soit la longueur de l'annuaire.
                  Expanded(
                    child: Column(
                      children: <Widget>[
                        // ── Zone FIXE : titre, illustration, recherche ──
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              FadeSlideIn(
                                horizontalOffset: const Offset(-10, 0),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    const Text(
                                      'Sélectionnez votre école',
                                      style: TextStyle(
                                        fontSize: 22,
                                        height: 1.15,
                                        fontWeight: FontWeight.w800,
                                        color: HelmPalette.navySite,
                                        letterSpacing: -0.3,
                                      ),
                                    ),
                                    const SizedBox(height: 5),
                                    Text(
                                      'Étape 1 sur 2 — puis choisissez votre portail '
                                      '(école, enseignant, parent ou public)',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color:
                                            HelmPalette.graphite500.withValues(alpha: 0.9),
                                        height: 1.35,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 10),
                              // ── Illustration héro compacte (image entière,
                              //    ratio naturel borné à 110 dp pour laisser
                              //    la place à la liste) ──
                              const FadeSlideIn(
                                delay: Duration(milliseconds: 30),
                                child: HelmIllustration(
                                  asset: 'assets/illustrations/hero_schools.png',
                                  height: 110,
                                  maxHeight: 110,
                                  radius: 16,
                                  semanticLabel:
                                      'Illustration d\'un campus scolaire Academia Helm',
                                ),
                              ),
                              const SizedBox(height: 12),
                              // ── Champ de recherche ──
                              FadeSlideIn(
                                delay: const Duration(milliseconds: 60),
                                child: TextField(
                                  controller: _controller,
                                  focusNode: _focus,
                                  onChanged: _onSearchChanged,
                                  decoration: InputDecoration(
                                    hintText: 'Rechercher un établissement...',
                                    hintStyle: const TextStyle(
                                        fontSize: 13.5,
                                        color: HelmPalette.graphite500),
                                    prefixIcon: const Icon(Icons.search,
                                        color: HelmPalette.navySite, size: 20),
                                    suffixIcon: _loading
                                        ? const Padding(
                                            padding: EdgeInsets.all(12),
                                            child: SizedBox(
                                              width: 16,
                                              height: 16,
                                              child: CircularProgressIndicator(
                                                  strokeWidth: 2),
                                            ),
                                          )
                                        : (_controller.text.isNotEmpty
                                            ? IconButton(
                                                icon: const Icon(Icons.clear,
                                                    size: 17),
                                                color: HelmPalette.graphite500,
                                                onPressed: () {
                                                  _controller.clear();
                                                  setState(() {});
                                                },
                                              )
                                            : null),
                                    filled: true,
                                    fillColor: Colors.white.withValues(alpha: 0.85),
                                    contentPadding:
                                        const EdgeInsets.symmetric(vertical: 12),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: BorderSide(
                                        color: HelmPalette.navySite
                                            .withValues(alpha: 0.16),
                                        width: 1.6,
                                      ),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: const BorderSide(
                                        color: HelmPalette.navySite,
                                        width: 1.8,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              // ── Compteur ──
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 4),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    _loading
                                        ? (_statusMessage ?? 'Chargement…')
                                        : (hasQuery
                                            ? '${results.length} résultat${results.length > 1 ? 's' : ''}'
                                            : '${results.length} établissement${results.length > 1 ? 's' : ''}'),
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: HelmPalette.navySite,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        // ── LISTE SCROLLABLE EN INTERNE (seule zone qui
                        //    défile — ~7 écoles visibles d'un coup) ──
                        Expanded(
                          child: _buildBody(results),
                        ),
                        // ── Pied FIXE : école sélectionnée + CTA + badge ──
                        if (_selected != null)
                          Container(
                            margin: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color:
                                    HelmPalette.navySite.withValues(alpha: 0.14),
                              ),
                              boxShadow: <BoxShadow>[
                                BoxShadow(
                                  color:
                                      HelmPalette.navySite.withValues(alpha: 0.07),
                                  blurRadius: 12,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Row(
                                  children: <Widget>[
                                    const Icon(Icons.check_circle,
                                        color: Color(0xFF059669), size: 16),
                                    const SizedBox(width: 7),
                                    Expanded(
                                      child: Text(
                                        'École sélectionnée : ${_selected!.name}',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF047857),
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                GradientButton(
                                  label: 'Continuer — choisir le portail',
                                  icon: Icons.arrow_forward,
                                  onPressed: _continue,
                                  height: 46,
                                ),
                              ],
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 8),
                              decoration: BoxDecoration(
                                // ⭐ 2026-12-12 — fond blanc SOLIDE (retour
                                //    direction : plus d'alpha 0.8).
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: HelmPalette.navySite
                                      .withValues(alpha: 0.08),
                                ),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Icon(Icons.verified_user_outlined,
                                      color: HelmPalette.navySite, size: 15),
                                  SizedBox(width: 7),
                                  Text(
                                    'Portail officiel sécurisé Academia Helm',
                                    // ⭐ 2026-12-12 — TEXTE BIEN VISIBLE : plein
                                    //    graphite700 + w700 (retour direction).
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: HelmPalette.graphite700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(List<PublicSchool> results) {
    if (_loading) {
      return Column(
        children: <Widget>[
          for (int i = 0; i < 5; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: ShimmerBox(
                  width: double.infinity, height: 64, radius: 12),
            ),
        ],
      );
    }
    if (_failed) {
      return ErrorPanel(message: _errorMessage ?? '', onRetry: () => _fetch());
    }
    if (results.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 8),
        child: Column(
          children: <Widget>[
            Icon(Icons.location_city,
                size: 40, color: HelmPalette.graphite500.withValues(alpha: 0.4)),
            const SizedBox(height: 12),
            Text(
              hasQuery
                  ? 'Aucun établissement trouvé pour "${_controller.text.trim()}"'
                  : 'Aucun établissement disponible',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: HelmPalette.graphite500.withValues(alpha: 0.9),
                height: 1.4,
              ),
            ),
          ],
        ),
      );
    }
    // ⭐ 2026-12-11 — LISTE INTERNEMENT SCROLLABLE (retour direction) :
    //    ListView.builder dans l'Expanded — la page ne défile PAS, seule
    //    la liste défile quand l'annuaire dépasse ~7 écoles visibles.
    //    ⭐ NAVIGATION DIRECTE : le tap sur une école ouvre immédiatement
    //    le choix du portail (_openSchoolDirectly).
    //    ⭐ LOGO RÉEL : SchoolLogoAvatar résout /tenants/:id/logo.
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
      itemCount: results.length,
      itemBuilder: (BuildContext context, int index) {
        final PublicSchool school = results[index];
        final bool isSelected =
            _selected?.id == school.id && school.id.isNotEmpty;
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: FadeSlideIn(
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => _openSchoolDirectly(school),
                child: Ink(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? const Color(0xFFF0F6FF)
                        : Colors.white.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isSelected
                          ? HelmPalette.navySite
                          : HelmPalette.borderLight,
                      width: isSelected ? 1.6 : 1,
                    ),
                  ),
                  child: Row(
                    children: <Widget>[
                      SchoolLogoAvatar(
                          logoUrl: school.logoUrl,
                          tenantId: school.id,
                          size: 40,
                          radius: 10),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              school.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: HelmPalette.navySite,
                                height: 1.2,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              <String>[
                                if (school.city != null &&
                                    school.city!.isNotEmpty) school.city!,
                                if (school.typeLabel.isNotEmpty)
                                  school.typeLabel,
                                if (school.country != null &&
                                    school.country!.isNotEmpty &&
                                    school.country!.toLowerCase() != 'benin')
                                  school.country!,
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                color: HelmPalette.graphite500,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(
                        isSelected
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                        size: 20,
                        color: isSelected
                            ? const Color(0xFF059669)
                            : HelmPalette.borderInput,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Blob extends StatelessWidget {
  const _Blob(this.size, this.color);

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
    );
  }
}
