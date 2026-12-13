import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/auth/role_portal_map.dart';
import '../../core/models/models.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import '../portal/portal_screen.dart';
import '../portal/public_schools_repository.dart';
import 'widgets/benin_map_section.dart';

/// ⭐ 2026-12-11 — PAGE D'ACCUEIL PRINCIPALE (consigne direction) : après le
///    splash, l'application n'atterrit PLUS directement sur « Sélectionnez
///    votre école » mais sur une vitrine professionnelle à l'image du site
///    principal Academia Helm :
///      • identité de marque complète (logo, wordmark, palette navy/or) ;
///      • héro avec illustration flat vector et motion design (entrées
///        fondu-glissé en cascade, flottement de l'illustration, appuis
///        « spring ») ;
///      • compteur LIVE du nombre d'établissements inscrits (API réelle —
///        la même liste que la page de sélection) ;
///      • cartes des 4 portails (école, enseignant, parent, public) — mêmes
///        avatars que « Accéder à votre portail » — menant au flux ;
///      • section « Une plateforme complète » = grille de TOUS les modules
///        actifs de l'application (consigne promoteur 2026-12-12 : « le
///        module dont tu as parlé, c'est pas tout — il faut lister tous les
///        modules actifs : pédagogie, vie scolaire, finance, élève et
///        scolarité, examen et notes... et ajouter bien plus encore »).
///
/// ⭐ 2026-12-12 — DIRECTIVE ARTISTIQUE (retour promoteur) :
///    « le header de l'application, c'est en navy, c'est bon, mais juste
///     après le header il faut du gris, exactement comme la page de
///     sélection d'école — et tu vas ALTERNER LES COULEURS PAR SECTION. »
///    La vitrine est donc composée de BANDES pleine largeur :
///      • en-tête NAVY (logo + wordmark + badge « Officiel ») ;
///      • bande HÉRO sur le GRIS clair de la sélection d'école
///        (dégradé #F8FAFC → blanc → #EFF4FB) ;
///      • bande CARTE DU BÉNIN sur BLANC ;
///      • bande PORTAILS sur GRIS ;
///      • bande MODULES (une plateforme complète) sur BLANC ;
///      • pied de marque sur NAVY.
///    La structure reste PRÊTE pour l'adaptation par école connectée : les
///    sections consomment des données « marque » (nom, palette, compteur)
///    qu'il suffira de remplacer par le branding du tenant (TenantBranding)
///    pour transformer cette page en vitrine institutionnelle d'une école,
///    comme la page institutionnelle de chaque établissement sur le web.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  /// Nombre d'établissements inscrits — donnée RÉELLE de l'annuaire public
  /// (mis à jour à chaque ouverture : la page évolue avec l'inscription de
  /// nouvelles écoles). Null tant que l'API n'a pas répondu → squelette.
  int? _schoolCount;

  /// Liste complète des écoles (annuaire public) — alimente les épingles de
  /// la carte du Bénin (même liste que la page de sélection / le web).
  List<PublicSchool> _schools = const <PublicSchool>[];

  @override
  void initState() {
    super.initState();
    _loadCount();
  }

  /// Compteur LIVE : la liste publique est déjà préchauffée pendant le
  /// splash (PublicSchoolsRepository.warmUp) — la réponse est souvent
  /// instantanée (cache).
  Future<void> _loadCount() async {
    try {
      final List<PublicSchool> schools =
          await ref.read(publicSchoolsRepositoryProvider).fetch();
      if (!mounted) return;
      setState(() {
        _schoolCount = schools.length;
        _schools = schools;
      });
    } catch (_) {
      // Annuaire indisponible : le compteur reste masqué (aucune invention).
    }
  }

  @override
  Widget build(BuildContext context) {
    final double topInset = MediaQuery.of(context).padding.top;
    // ⭐ 2026-12-12 — SESSION ACTIVE : un utilisateur connecté qui revient à
    //    l'accueil voit un bandeau « Revenir dans mon espace » — l'aller-
    //    retour accueil ↔ application se fait SANS se déconnecter.
    final AuthState auth = ref.watch(authControllerProvider);
    final bool isAuthed = auth.status == AuthStatus.authenticated;
    final String roleHome = homeRouteForRole(
      auth.user?.role ?? '',
      tenantCount:
          auth.availableTenants.length > 1 ? auth.availableTenants.length : 1,
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Scaffold(
        // Fond de repli gris (aucun aplat navy « unie » derrière la vitrine).
        backgroundColor: HelmPalette.cloud,
        body: Column(
          children: <Widget>[
            // ── EN-TÊTE NAVY — logo + wordmark + badge officiel ──
            // (consigne promoteur : « le header navy, c'est bon »)
            Container(
              color: HelmPalette.navySite,
              padding: EdgeInsets.fromLTRB(16, topInset + 8, 16, 10),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1180),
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
            )
                ),
              ),,
            // ── VITRINE — BANDES ALTERNÉES pleine largeur ──
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    // ═══════════════════════════════════════════════════════
                    // BANDE 1 — HÉRO sur GRIS (exactement le fond de la page
                    // « Sélectionnez votre école » : #F8FAFC → blanc → #EFF4FB)
                    // ═══════════════════════════════════════════════════════
                    Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: <Color>[
                            Color(0xFFF8FAFC),
                            Colors.white,
                            Color(0xFFEFF4FB),
                          ],
                        ),
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1180),
                          child: Stack(
                        children: <Widget>[
                          // Blobs décoratifs discrets (marque) — sur le gris.
                          Positioned(
                            top: -60,
                            right: -50,
                            child: _Blob(220,
                                HelmPalette.navySite.withValues(alpha: 0.07)),
                          ),
                          Positioned(
                            bottom: -40,
                            left: -60,
                            child: _Blob(200,
                                HelmPalette.goldSite.withValues(alpha: 0.10)),
                          ),
                          Padding(
                            padding:
                                const EdgeInsets.fromLTRB(18, 14, 18, 24),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                // ⭐ Bandeau « Revenir dans mon espace »
                                //    (session active) — carte blanche solide.
                                if (isAuthed) ...<Widget>[
                                  FadeSlideIn(
                                    child: Container(
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius:
                                            BorderRadius.circular(16),
                                        border: Border.all(
                                            color: HelmPalette.navySite
                                                .withValues(alpha: 0.10)),
                                        boxShadow: <BoxShadow>[
                                          BoxShadow(
                                            color: HelmPalette.navyDeep
                                                .withValues(alpha: 0.10),
                                            blurRadius: 14,
                                            offset: const Offset(0, 6),
                                          ),
                                        ],
                                      ),
                                      child: Column(
                                        children: <Widget>[
                                          Row(
                                            children: <Widget>[
                                              Container(
                                                width: 40,
                                                height: 40,
                                                decoration: BoxDecoration(
                                                  gradient: HelmPalette
                                                      .brandGradient,
                                                  shape: BoxShape.circle,
                                                ),
                                                alignment: Alignment.center,
                                                child: Text(
                                                  auth.user?.initials ??
                                                      'AH',
                                                  style: const TextStyle(
                                                    color: Colors.white,
                                                    fontSize: 13,
                                                    fontWeight:
                                                        FontWeight.w800,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 12),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment
                                                          .start,
                                                  children: <Widget>[
                                                    const Text(
                                                      'Vous êtes connecté',
                                                      style: TextStyle(
                                                        color: HelmPalette
                                                            .navy900,
                                                        fontSize: 12.5,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                      ),
                                                    ),
                                                    const SizedBox(
                                                        height: 2),
                                                    Text(
                                                      '${auth.user?.fullName ?? 'Utilisateur'}'
                                                      '${auth.tenant?.name != null && auth.tenant!.name.isNotEmpty ? ' · ${auth.tenant!.name}' : ''}',
                                                      maxLines: 1,
                                                      overflow: TextOverflow
                                                          .ellipsis,
                                                      style: TextStyle(
                                                        color: HelmPalette
                                                            .graphite500
                                                            .withValues(
                                                                alpha: 0.95),
                                                        fontSize: 10.5,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 10),
                                          GradientButton(
                                            label:
                                                'Revenir dans mon espace',
                                            icon: Icons.arrow_forward,
                                            onPressed: () =>
                                                context.go(roleHome),
                                            height: 48,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 18),
                                ],
                                // ── HÉRO — textes navy sur fond clair ──
                                FadeSlideIn(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      const Text(
                                        'Bienvenue sur Academia Helm',
                                        style: TextStyle(
                                          color: HelmPalette.graphite500,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                          letterSpacing: 0.2,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      const Text(
                                        'La plateforme de pilotage éducatif',
                                        style: TextStyle(
                                          color: HelmPalette.navy900,
                                          fontSize: 27,
                                          height: 1.15,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: -0.5,
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      Text(
                                        'Gérez votre établissement, suivez la pédagogie, '
                                        'la vie scolaire et la finance — dans un espace '
                                        'unique, sécurisé et hors ligne.',
                                        style: TextStyle(
                                          color: HelmPalette.graphite500
                                              .withValues(alpha: 0.95),
                                          fontSize: 13,
                                          height: 1.5,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 18),
                                // ── Illustration héro ──
                                const FadeSlideIn(
                                  delay: Duration(milliseconds: 40),
                                  child: HelmIllustration(
                                    asset:
                                        'assets/illustrations/hero_login.png',
                                    height: 160,
                                    maxHeight: 200,
                                    radius: 20,
                                    borderColor: Color(0x4DF5B335),
                                    semanticLabel:
                                        'Illustration d\'élèves en formation sur '
                                        'Academia Helm',
                                  ),
                                ),
                                const SizedBox(height: 18),
                                // ── CTA principaux ──
                                FadeSlideIn(
                                  delay: const Duration(milliseconds: 80),
                                  child: Column(
                                    children: <Widget>[
                                      GradientButton(
                                        label: 'Sélectionner votre école',
                                        icon: Icons.arrow_forward,
                                        onPressed: () =>
                                            context.push('/schools'),
                                        height: 52,
                                        // CTA or officiel (accent rare de marque).
                                        gradient: HelmPalette.goldCta,
                                        foregroundColor:
                                            HelmPalette.navy900,
                                      ),
                                      const SizedBox(height: 10),
                                      // Bouton SOLIDE blanc bordé gris
                                      // (fond clair → bordure visible).
                                      SizedBox(
                                        width: double.infinity,
                                        height: 50,
                                        child: OutlinedButton.icon(
                                          onPressed: () => context
                                              .push('/pre-inscription'),
                                          icon: const Icon(
                                              Icons.app_registration,
                                              size: 19,
                                              color: HelmPalette.navy800),
                                          label: const Text(
                                            'Pré-inscription en ligne',
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w700,
                                              color: HelmPalette.navy800,
                                            ),
                                          ),
                                          style: OutlinedButton.styleFrom(
                                            backgroundColor: Colors.white,
                                            side: const BorderSide(
                                              color: Color(0xFFD7DEEA),
                                              width: 1.2,
                                            ),
                                            shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 16),
                                // ── Compteur LIVE d'établissements ──
                                FadeSlideIn(
                                  delay:
                                      const Duration(milliseconds: 120),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 14, vertical: 12),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius:
                                          BorderRadius.circular(14),
                                      border: Border.all(
                                          color: HelmPalette.navySite
                                              .withValues(alpha: 0.10)),
                                      boxShadow: <BoxShadow>[
                                        BoxShadow(
                                          color: HelmPalette.navyDeep
                                              .withValues(alpha: 0.10),
                                          blurRadius: 12,
                                          offset: const Offset(0, 5),
                                        ),
                                      ],
                                    ),
                                    child: Row(
                                      children: <Widget>[
                                        const Icon(Icons.school_outlined,
                                            color: HelmPalette.gold600,
                                            size: 22),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: _schoolCount == null
                                              ? const ShimmerBox(
                                                  width: 180,
                                                  height: 14,
                                                  radius: 7,
                                                )
                                              : Text(
                                                  '$_schoolCount établissement'
                                                  '${_schoolCount! > 1 ? 's' : ''} '
                                                  'déjà inscrit'
                                                  '${_schoolCount! > 1 ? 's' : ''} sur '
                                                  'la plateforme',
                                                  style: const TextStyle(
                                                    color:
                                                        HelmPalette.navy900,
                                                    fontSize: 12.5,
                                                    fontWeight:
                                                        FontWeight.w700,
                                                  ),
                                                ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets
                                              .symmetric(
                                              horizontal: 8,
                                              vertical: 4),
                                          decoration: BoxDecoration(
                                            color: HelmPalette.emerald
                                                .withValues(alpha: 0.14),
                                            borderRadius:
                                                BorderRadius.circular(20),
                                          ),
                                          child: const Row(
                                            mainAxisSize:
                                                MainAxisSize.min,
                                            children: <Widget>[
                                              Icon(Icons.circle,
                                                  color: HelmPalette
                                                      .emeraldDeep,
                                                  size: 7),
                                              SizedBox(width: 5),
                                              Text(
                                                'EN DIRECT',
                                                style: TextStyle(
                                                  color: HelmPalette
                                                      .emeraldDeep,
                                                  fontSize: 9,
                                                  fontWeight:
                                                      FontWeight.w800,
                                                  letterSpacing: 0.6,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    )
                        ),
                      ),,
                    // ═══════════════════════════════════════════════════════
                    // BANDE 2 — CARTE DU BÉNIN sur BLANC (alternance)
                    // ═══════════════════════════════════════════════════════
                    Container(
                      color: Colors.white,
                      padding: const EdgeInsets.fromLTRB(18, 24, 18, 26),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1180),
                          child: FadeSlideIn(
                        horizontalOffset: const Offset(-10, 0),
                        child: BeninMapSection(schools: _schools),
                      ),
                    )
                        ),
                      ),,
                    // ═══════════════════════════════════════════════════════
                    // BANDE 3 — PORTAILS sur GRIS (alternance)
                    // ═══════════════════════════════════════════════════════
                    Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: <Color>[
                            Color(0xFFF8FAFC),
                            Colors.white,
                            Color(0xFFEFF4FB),
                          ],
                        ),
                      ),
                      padding: const EdgeInsets.fromLTRB(18, 24, 18, 26),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1180),
                          child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          FadeSlideIn(
                            horizontalOffset: const Offset(-10, 0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                const Text(
                                  'Choisissez votre portail',
                                  style: TextStyle(
                                    color: HelmPalette.navy900,
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.2,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Un espace dédié pour chaque acteur de '
                                  "l'école",
                                  style: TextStyle(
                                    color: HelmPalette.graphite500
                                        .withValues(alpha: 0.95),
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          GridView.count(
                            crossAxisCount: 2,
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            mainAxisSpacing: 10,
                            crossAxisSpacing: 10,
                            childAspectRatio: 1.55,
                            children: <Widget>[
                              _PortalTile(
                                type: PortalType.school,
                                onTap: () => context.push('/schools'),
                              ),
                              _PortalTile(
                                type: PortalType.teacher,
                                onTap: () => context.push('/schools'),
                              ),
                              _PortalTile(
                                type: PortalType.parent,
                                onTap: () => context.push('/schools'),
                              ),
                              _PortalTile(
                                type: PortalType.publicPortal,
                                onTap: () => context.push('/pre-inscription'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    )
                        ),
                      ),,
                    // ═══════════════════════════════════════════════════════
                    // BANDE 4 — UNE PLATEFORME COMPLÈTE sur BLANC :
                    // TOUS les modules actifs de l'application (consigne
                    // promoteur : « c'est capital, et ajoute bien plus
                    // encore ») — grille 2 colonnes, tuiles solides.
                    // ═══════════════════════════════════════════════════════
                    Container(
                      color: Colors.white,
                      padding: const EdgeInsets.fromLTRB(18, 24, 18, 26),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1180),
                          child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          FadeSlideIn(
                            horizontalOffset: const Offset(-10, 0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                const Text(
                                  'Une plateforme complète',
                                  style: TextStyle(
                                    color: HelmPalette.navy900,
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.2,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Tous les modules actifs de l\'application '
                                  '— réellement prêts à l\'emploi.',
                                  style: TextStyle(
                                    color: HelmPalette.graphite500
                                        .withValues(alpha: 0.95),
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                          GridView.count(
                            crossAxisCount: 2,
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            mainAxisSpacing: 10,
                            crossAxisSpacing: 10,
                            childAspectRatio: 1.62,
                            children: const <Widget>[
                              _ModuleTile(
                                icon: Icons.groups_outlined,
                                title: 'Élèves & Scolarité',
                                description:
                                    'Inscriptions, réinscriptions, dossiers, '
                                    'familles et mouvements.',
                              ),
                              _ModuleTile(
                                icon: Icons.assignment_outlined,
                                title: 'Examens, Notes & Bulletins',
                                description:
                                    'Évaluations, saisie des notes, conseils '
                                    'et bulletins.',
                              ),
                              _ModuleTile(
                                icon: Icons.school_outlined,
                                title: 'Organisation Pédagogique',
                                description:
                                    'Classes, matières, emplois du temps et '
                                    'enseignants.',
                              ),
                              _ModuleTile(
                                icon: Icons.shield_outlined,
                                title: 'Vie Scolaire',
                                description:
                                    'Sanctions, compteur de conduite, barème '
                                    'et présences.',
                              ),
                              _ModuleTile(
                                icon: Icons.account_balance_wallet_outlined,
                                title: 'Finances & Économat',
                                description:
                                    'Encaissements, arriérés, frais et '
                                    'recouvrement.',
                              ),
                              _ModuleTile(
                                icon: Icons.manage_accounts_outlined,
                                title: 'Personnel, RH & Paie',
                                description:
                                    'Staff, contrats, congés et paie du '
                                    'personnel.',
                              ),
                              _ModuleTile(
                                icon: Icons.chat_bubble_outline,
                                title: 'Helm Connect',
                                description:
                                    'Communication école-familles : messages, '
                                    'groupes, avis.',
                              ),
                              _ModuleTile(
                                icon: Icons.hub_outlined,
                                title: 'Patronats & Examens fédérés',
                                description:
                                    'Fédérations, examens fédérés et '
                                    'classements.',
                              ),
                              _ModuleTile(
                                icon: Icons.public_outlined,
                                title: 'Site Institutionnel',
                                description:
                                    'Vitrine publique de l\'école : pages, '
                                    'actualités, annonces.',
                              ),
                              _ModuleTile(
                                icon: Icons.restaurant_outlined,
                                title: 'Cantine',
                                description:
                                    'Menus, souscriptions et suivi de la '
                                    'restauration.',
                              ),
                              _ModuleTile(
                                icon: Icons.shopping_bag_outlined,
                                title: 'Academia Shop',
                                description:
                                    'Uniformes, fournitures et ventes — caisse '
                                    'intégrée.',
                              ),
                              _ModuleTile(
                                icon: Icons.dashboard_outlined,
                                title: 'Tableau de pilotage',
                                description:
                                    'Indicateurs consolidés de l\'école en '
                                    'temps réel.',
                              ),
                            ],
                          ),
                        ],
                      ),
                    )
                        ),
                      ),,
                    // ═══════════════════════════════════════════════════════
                    // BANDE 5 — PIED DE MARQUE sur NAVY (clôture de la
                    // page, miroir de l'en-tête).
                    // ═══════════════════════════════════════════════════════
                    Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: <Color>[
                            HelmPalette.navyLegacy,
                            HelmPalette.navySite,
                          ],
                        ),
                      ),
                      padding:
                          const EdgeInsets.fromLTRB(18, 22, 18, 26),
                      child: Column(
                        children: <Widget>[
                          Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 8),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.10),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                    color: Colors.white
                                        .withValues(alpha: 0.18)),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Icon(Icons.verified_user_outlined,
                                      color: HelmPalette.goldSite, size: 15),
                                  SizedBox(width: 7),
                                  Text(
                                    'Portail officiel sécurisé Academia Helm',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.white,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Center(
                            child: Text(
                              'Academia Helm — Plateforme de pilotage éducatif',
                              style: TextStyle(
                                fontSize: 10.5,
                                color: Colors.white.withValues(alpha: 0.65),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Carte portail de la vitrine — avatar illustré (personnage éducatif,
/// mêmes assets que « Accéder à votre portail ») + titre + description.
/// ⭐ 2026-12-12 — CARTE SOLIDE (retour direction : « les boutons ne
/// doivent pas être transparents ») : fond blanc plein, texte navy, ombre
/// de marque — identique au rendu professionnel de la page portails.
class _PortalTile extends StatelessWidget {
  const _PortalTile({required this.type, required this.onTap});

  final PortalType type;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return PressableSpring(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
              color: HelmPalette.navySite.withValues(alpha: 0.12)),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: HelmPalette.navyDeep.withValues(alpha: 0.14),
              blurRadius: 14,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          children: <Widget>[
            PortalAvatar(asset: type.avatarAsset, size: 46, radius: 13),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Text(
                    type.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: HelmPalette.navy900,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    type.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: HelmPalette.graphite500.withValues(alpha: 0.95),
                      fontSize: 9.5,
                      height: 1.25,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// ⭐ 2026-12-12 — TUILE MODULE de la grille « Une plateforme complète » :
/// pastille dégradée + icône, titre navy, description graphite. Liste
/// EXHAUSTIVE des modules actifs (élève & scolarité, examens & notes,
/// pédagogie, vie scolaire, finance + RH, communication, patronats, site,
/// cantine, shop, pilotage) — « c'est capital. Et tu vas ajouter bien plus
/// encore » (consigne promoteur).
class _ModuleTile extends StatelessWidget {
  const _ModuleTile({
    required this.icon,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: HelmPalette.navySite.withValues(alpha: 0.12)),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: HelmPalette.navyDeep.withValues(alpha: 0.10),
            blurRadius: 12,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              gradient: HelmPalette.brandGradient,
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                color: HelmPalette.goldSite.withValues(alpha: 0.35),
              ),
            ),
            child: Icon(icon, color: Colors.white, size: 18),
          ),
          const Spacer(),
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: HelmPalette.navy900,
              fontSize: 12,
              fontWeight: FontWeight.w800,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            description,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: HelmPalette.graphite500.withValues(alpha: 0.95),
              fontSize: 9.5,
              height: 1.25,
            ),
          ),
        ],
      ),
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
