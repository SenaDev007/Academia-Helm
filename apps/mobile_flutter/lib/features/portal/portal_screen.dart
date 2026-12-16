import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/storage/session_store.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'school_search_sheet.dart';

/// Types de portails — mêmes définitions que `PORTAL_DEFINITIONS` web
/// (la carte PLATFORM est volontairement absente, comme sur le site).
enum PortalType { school, teacher, parent, publicPortal }

extension PortalTypeX on PortalType {
  String get title {
    switch (this) {
      case PortalType.school:
        return 'École';
      case PortalType.teacher:
        return 'Enseignant';
      case PortalType.parent:
        return 'Parent / Élève';
      case PortalType.publicPortal:
        return 'Public';
    }
  }

  String get description {
    switch (this) {
      case PortalType.school:
        return 'Gestion de l\'établissement';
      case PortalType.teacher:
        return 'Pédagogie & suivi';
      case PortalType.parent:
        return 'Suivi & communication';
      case PortalType.publicPortal:
        return 'Pré-inscription & acquisition';
    }
  }

  String get subtitle {
    switch (this) {
      case PortalType.publicPortal:
        return 'Pré-inscription — aucune authentification requise';
      default:
        return 'Recherchez votre établissement pour continuer';
    }
  }

  /// Valeur `portal_type` attendue par l'API.
  String get apiValue {
    switch (this) {
      case PortalType.school:
        return 'SCHOOL';
      case PortalType.teacher:
        return 'TEACHER';
      case PortalType.parent:
        return 'PARENT';
      case PortalType.publicPortal:
        return 'SCHOOL';
    }
  }

  IconData get icon {
    switch (this) {
      case PortalType.school:
        return Icons.location_city;
      case PortalType.teacher:
        return Icons.school;
      case PortalType.parent:
        return Icons.groups;
      case PortalType.publicPortal:
        return Icons.public;
    }
  }

  /// ⭐ Illustration professionnelle dédiée (2026-12-10) — avatar flat
  /// vector du domaine éducatif (direction, enseignant, parent & élève,
  /// admissions publiques), palette officielle navy/or. Affichée dans les
  /// cartes du portail à la place des icônes plates.
  String get avatarAsset {
    switch (this) {
      case PortalType.school:
        return 'assets/illustrations/avatar_portail_ecole.png';
      case PortalType.teacher:
        return 'assets/illustrations/avatar_portail_enseignant.png';
      case PortalType.parent:
        return 'assets/illustrations/avatar_portail_parent.png';
      case PortalType.publicPortal:
        return 'assets/illustrations/avatar_portail_public.png';
    }
  }
}

/// Page « Accéder à votre portail » — DEUXIÈME étape du flux public (après
/// la sélection de l'école, comme sur le web) : l'utilisateur choisit le
/// portail (école, enseignant, parent, public) puis rejoint la connexion.
/// Palette Helm exclusive : Navy #0B2F73, Blue #1D4FA5, Gold #F5B335.
class PortalEntry extends ConsumerStatefulWidget {
  const PortalEntry({super.key});

  @override
  ConsumerState<PortalEntry> createState() => _PortalEntryState();
}

class _PortalEntryState extends ConsumerState<PortalEntry> {
  PublicSchool? _school;
  bool _loadingSchool = true;

  @override
  void initState() {
    super.initState();
    _loadSchool();
  }

  Future<void> _loadSchool() async {
    final PublicSchool? school =
        await ref.read(sessionStoreProvider).readSelectedSchool();
    if (!mounted) return;
    setState(() {
      _school = school;
      _loadingSchool = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    const List<PortalType> portals = PortalType.values;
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
            // Blobs décoratifs d'arrière-plan (comme le web, opacité 0.3).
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
                // ── Header navy fixe (prolongé sous la barre d'état) ──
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
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.15)),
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
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          FadeSlideIn(
                            horizontalOffset: const Offset(-10, 0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                const Text(
                                  'Accéder à votre portail',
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
                                  'Academia Helm — Plateforme de pilotage éducatif',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: HelmPalette.graphite500.withValues(alpha: 0.9),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 18),

                          // ⭐ 2026-12-11 — IMAGE ENTIÈRE (retour direction) :
                          //    HelmIllustration adapte la zone au ratio
                          //    naturel de l'asset (4:3) — avant : hauteur
                          //    fixe 150 dp + BoxFit.cover → haut et bas de
                          //    l'illustration coupés.
                          const FadeSlideIn(
                            delay: Duration(milliseconds: 30),
                            child: HelmIllustration(
                              asset: 'assets/illustrations/hero_login.png',
                              height: 150,
                              radius: 20,
                              semanticLabel:
                                  'Illustration de la plateforme Academia Helm',
                            ),
                          ),
                          const SizedBox(height: 12),

                          // ── École sélectionnée (étape 1) — bandeau ──
                          if (_loadingSchool)
                            const Padding(
                              padding: EdgeInsets.only(bottom: 10),
                              child: ShimmerBox(
                                  width: double.infinity,
                                  height: 56,
                                  radius: 12),
                            )
                          else ...<Widget>[
                            if (_school != null)
                              _SelectedSchoolBanner(
                                school: _school!,
                                onChange: () => context.push('/schools'),
                              )
                            else
                              _NoSchoolHint(
                                onSelect: () => context.push('/schools'),
                              ),
                          ],
                          const SizedBox(height: 4),
                          ...List<Widget>.generate(portals.length, (int i) {
                            return FadeSlideIn(
                              delay: Duration(milliseconds: 80 + i * 60),
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: _PortalCard(
                                  type: portals[i],
                                  onTap: () => _openPortal(context, portals[i]),
                                ),
                              ),
                            );
                          }),
                          const SizedBox(height: 6),
                          Center(
                            child: Container(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: HelmPalette.navySite.withValues(alpha: 0.08),
                                ),
                                boxShadow: HelmPalette.cardShadow,
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Icon(Icons.verified_user_outlined,
                                      color: HelmPalette.navySite, size: 15),
                                  SizedBox(width: 7),
                                  Text(
                                    'Portail officiel sécurisé Academia Helm',
                                    // ⭐ 2026-12-12 — TEXTE BIEN VISIBLE (retour
                                    //    direction) : graphite700 plein + w700,
                                    //    fond blanc SOLIDE (plus d'alpha).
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
                        ],
                      ),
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

  /// Portail choisi : si une école est déjà sélectionnée (étape 1 du flux),
  /// navigation directe vers la connexion (ou la pré-inscription pour le
  /// portail public). Sinon, filet de sécurité : feuille de recherche pour
  /// que l'utilisateur choisisse son établissement d'abord.
  void _openPortal(BuildContext context, PortalType type) {
    if (_school == null) {
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (_) => SchoolSearchSheet(type: type),
      );
      return;
    }
    if (type == PortalType.publicPortal) {
      context.go('/pre-inscription');
    } else {
      // ⭐ 2026-12-16 — FIX (retour direction) : « lorsqu'on clique par
      //    exemple Enseignant et qu'on vient sur la page de login, ça
      //    dirige toujours sur la page de login de l'école » — le portail
      //    choisi est désormais transmis à la route login (?portal=…),
      //    qui présélectionne l'onglet correspondant (miroir flux web).
      context.go('/login?portal=${type.name}');
    }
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

/// Bandeau « école sélectionnée » (étape 1 du flux) — logo + nom + bouton
/// « Changer d'école » qui ramène à la sélection des établissements.
class _SelectedSchoolBanner extends StatelessWidget {
  const _SelectedSchoolBanner({required this.school, required this.onChange});

  final PublicSchool school;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: HelmPalette.navySite.withValues(alpha: 0.35),
          width: 1.4,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: HelmPalette.navySite.withValues(alpha: 0.05),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: <Widget>[
          // ⭐ 2026-12-11 — LOGO RÉEL de l'école sélectionnée (endpoint
          //    public /tenants/:id/logo quand la liste ne fournit pas
          //    logoUrl) — même mécanique que l'écran de login.
          SchoolLogoAvatar(
            logoUrl: school.logoUrl,
            tenantId: school.id,
            size: 42,
            radius: 11,
          ),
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
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navySite,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 2),
                const Row(
                  children: <Widget>[
                    Icon(Icons.check_circle, size: 12, color: Color(0xFF059669)),
                    SizedBox(width: 4),
                    Text(
                      'Établissement sélectionné',
                      style: TextStyle(
                          fontSize: 10.5, color: Color(0xFF047857)),
                    ),
                  ],
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: onChange,
            // ⭐ 2026-12-12 — BOUTON SOLIDE (retour direction : aucun bouton
            //    transparent) : pastille navy pleine, texte blanc.
            style: TextButton.styleFrom(
              backgroundColor: HelmPalette.navySite,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
              ),
            ),
            child: const Text(
              'Changer',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Aucune école sélectionnée : rappel de l'étape 1 + bouton de sélection.
class _NoSchoolHint extends StatelessWidget {
  const _NoSchoolHint({required this.onSelect});

  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFDE68A)),
      ),
      child: Row(
        children: <Widget>[
          const Icon(Icons.school_outlined,
              size: 18, color: Color(0xFFB45309)),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Aucune école sélectionnée — choisissez d\'abord votre '
              'établissement.',
              style: TextStyle(
                  fontSize: 11, color: Color(0xFF92400E), height: 1.35),
            ),
          ),
          TextButton(
            onPressed: onSelect,
            // ⭐ 2026-12-12 — BOUTON SOLIDE : pastille ambre foncée pleine,
            //    texte blanc — aucun bouton fantôme.
            style: TextButton.styleFrom(
              backgroundColor: const Color(0xFF92400E),
              foregroundColor: Colors.white,
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
              ),
            ),
            child: const Text(
              'Sélectionner',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Carte portail — avatar illustré professionnel (flat vector du domaine
/// éducatif) + titre navy + flèche, enfoncement « spring » au tap
/// (motion design — équivalent des micro-interactions framer-motion web).
class _PortalCard extends StatelessWidget {
  const _PortalCard({required this.type, required this.onTap});

  final PortalType type;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return PressableSpring(
      onTap: onTap,
      child: Ink(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.12)),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: HelmPalette.navySite.withValues(alpha: 0.05),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Container(
          constraints: const BoxConstraints(minHeight: 72),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: <Widget>[
              // Avatar illustré professionnel (personnage éducatif).
              PortalAvatar(asset: type.avatarAsset, size: 52, radius: 14),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      type.title,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: HelmPalette.navySite,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      type.description,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: HelmPalette.graphite500.withValues(alpha: 0.95),
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.arrow_forward_ios,
                  size: 15, color: HelmPalette.borderInput),
            ],
          ),
        ),
      ),
    );
  }
}
