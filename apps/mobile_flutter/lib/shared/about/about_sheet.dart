import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/helm_palette.dart';

/// ═══════════════════════════════════════════════════════════════════════════
/// Feuille « À propos » — éditeur YEHI OR Tech (mobile + Windows, même code)
/// ⭐ 2026-12-14 — demande : intégrer le logo officiel de YEHI OR Tech et les
///    informations de contact clés du footer du site public, rédigées comme
///    une page « grand éditeur » (ghostwriting pro, aucune info inventée).
///
/// Sources des informations (site public, réelles) :
///   • Éditeur / adresse   : Parakou, Bénin — Afrique de l'Ouest
///   • Email               : support@academiahelm.com  (footer + contact landing)
///   • Téléphone           : +229 01 41 36 08 03       (contact landing)
///   • Site                : academiahelm.com
///   • Conformité          : RGPD · standards internationaux (footer)
///   • Slogan YEHI OR Tech : « Des idées lumineuses, des solutions encore
///     plus brillantes ! » (logo officiel)
///
/// Ouverte depuis le tiroir des shells école / enseignant / parent et la
/// barre promoteur. Fonctionne à l'identique sur Android et Windows.
/// ═══════════════════════════════════════════════════════════════════════════

Future<void> showAboutSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(HelmRadius.sheet)),
    ),
    builder: (BuildContext ctx) => const _AboutSheet(),
  );
}

class _AboutSheet extends StatefulWidget {
  const _AboutSheet();

  @override
  State<_AboutSheet> createState() => _AboutSheetState();
}

class _AboutSheetState extends State<_AboutSheet> {
  String _version = '';
  String _build = '';

  @override
  void initState() {
    super.initState();
    _loadVersion();
  }

  Future<void> _loadVersion() async {
    try {
      final PackageInfo info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() {
        _version = info.version;
        _build = info.buildNumber;
      });
    } catch (_) {
      // Version indisponible (cas extrême) : la feuille reste utile sans elle.
    }
  }

  Future<void> _openLink(String url) async {
    try {
      final Uri uri = Uri.parse(url);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (_) {
      // Pas de gestionnaire (ex. tel: sur desktop sans application) : on
      // ignore silencieusement — l'information reste visible à l'écran.
    }
  }

  @override
  Widget build(BuildContext context) {
    final int year = DateTime.now().year;
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.88,
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
            child: Row(
              children: <Widget>[
                const Icon(Icons.info_outline,
                    size: 20, color: HelmPalette.navy700),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'À propos',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navy900,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close, size: 18),
                  color: HelmPalette.graphite500,
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(18),
              children: <Widget>[
                _buildHeader(),
                const SizedBox(height: 16),
                _buildVersionCard(),
                const SizedBox(height: 16),
                const Text(
                  'L\u2019éditeur',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'YEHI OR Tech est une entreprise technologique basée à '
                  'Parakou, au Bénin, qui conçoit des solutions numériques '
                  'fiables au service des institutions africaines. Elle édite '
                  'et maintient Academia Helm, la plateforme de pilotage '
                  'éducatif nouvelle génération.',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.55,
                    color: HelmPalette.graphite700,
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Notre mission',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Notre conviction : une école bien informée est une école '
                  'bien gouvernée. Academia Helm réunit dans un espace unique '
                  'la finance, la scolarité, les examens, les ressources '
                  'humaines et la communication, afin que chaque décision '
                  'repose sur des données justes, fraîches et sûres — du '
                  'tableau de bord du directeur au bulletin du parent.',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.55,
                    color: HelmPalette.graphite700,
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Nos engagements',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'La confidentialité et la sécurité de vos données '
                  'd\u2019abord : architecture multi-établissements stricte et '
                  'conformité RGPD. La simplicité ensuite : une interface '
                  'pensée pour tous les métiers de l\u2019école, du secrétariat '
                  'à la comptabilité. Enfin, la proximité : une amélioration '
                  'continue nourrie par le quotidien des établissements '
                  'd\u2019Afrique de l\u2019Ouest.',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.55,
                    color: HelmPalette.graphite700,
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  'Nous contacter',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
                const SizedBox(height: 10),
                _ContactTile(
                  icon: Icons.mail_outline,
                  label: 'E-mail',
                  value: 'support@academiahelm.com',
                  onTap: () => _openLink('mailto:support@academiahelm.com'),
                ),
                _ContactTile(
                  icon: Icons.phone_outlined,
                  label: 'Téléphone',
                  value: '+229 01 41 36 08 03',
                  onTap: () => _openLink('tel:+2290141360803'),
                ),
                _ContactTile(
                  icon: Icons.language,
                  label: 'Site web',
                  value: 'academiahelm.com',
                  onTap: () => _openLink('https://academiahelm.com'),
                ),
                const _ContactTile(
                  icon: Icons.place_outlined,
                  label: 'Adresse',
                  value: 'Parakou, Bénin — Afrique de l\u2019Ouest',
                ),
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: HelmPalette.mist,
                    borderRadius: BorderRadius.circular(HelmRadius.card),
                    border: Border.all(color: HelmPalette.borderLight),
                  ),
                  child: Column(
                    children: <Widget>[
                      Text(
                        '© 2021\u2013$year YEHI OR Tech — Tous droits réservés.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: HelmPalette.graphite700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Academia Helm — Plateforme de pilotage éducatif.\n'
                        'Conforme RGPD · Standards internationaux.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 10.5,
                          height: 1.45,
                          color: HelmPalette.graphite500,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── En-tête : logo officiel sur carte blanche, fond navy de marque ────────
  Widget _buildHeader() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Color(0xFF071D4B), // navy profond (même famille que le site)
            HelmPalette.navySite,
            Color(0xFF123B86),
          ],
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: <Widget>[
          Container(
            width: 148,
            height: 148,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: HelmPalette.goldSite.withValues(alpha: 0.85),
                width: 2,
              ),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.25),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.asset(
                'assets/brand/logo_yehi_or_tech.png',
                fit: BoxFit.contain,
              ),
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'YEHI OR Tech',
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              color: Colors.white,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Des idées lumineuses, des solutions encore plus brillantes !',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11,
              fontStyle: FontStyle.italic,
              height: 1.4,
              color: Color(0xFFF7C359), // goldSiteHover — lisible sur navy
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: HelmPalette.goldSite.withValues(alpha: 0.6),
              ),
            ),
            child: const Text(
              'Éditeur officiel d\u2019Academia Helm',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Carte version de l'application ────────────────────────────────────────
  Widget _buildVersionCard() {
    String label = 'Application Academia Helm';
    if (_version.isNotEmpty) {
      label = 'Academia Helm $_version';
      if (_build.isNotEmpty) label += ' (build $_build)';
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: HelmPalette.cloud,
        borderRadius: BorderRadius.circular(HelmRadius.card),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: const Icon(Icons.shield_outlined,
                size: 20, color: HelmPalette.navy700),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
                const SizedBox(height: 2),
                const Text(
                  'Édition YEHI OR Tech · Parakou, Bénin',
                  style: TextStyle(
                    fontSize: 11,
                    color: HelmPalette.graphite500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Tuile de contact — cliquable quand [onTap] est fourni (mailto:, tel:, web).
// ═══════════════════════════════════════════════════════════════════════════
class _ContactTile extends StatelessWidget {
  const _ContactTile({
    required this.icon,
    required this.label,
    required this.value,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: HelmPalette.cloud,
        borderRadius: BorderRadius.circular(HelmRadius.card),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(HelmRadius.card),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(HelmRadius.card),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Row(
              children: <Widget>[
                Icon(icon, size: 19, color: HelmPalette.navy700),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        label,
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: HelmPalette.graphite500,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        value,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: onTap != null
                              ? HelmPalette.navy900
                              : HelmPalette.graphite700,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onTap != null)
                  const Icon(Icons.chevron_right,
                      size: 16, color: HelmPalette.graphite500),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
