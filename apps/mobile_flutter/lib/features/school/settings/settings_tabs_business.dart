import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart' show DioException, DioExceptionType;
import 'package:flutter/gestures.dart'
    show ImmediateMultiDragGestureRecognizer;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'settings_repository.dart';
import 'settings_shared.dart';
import 'whatsapp_inbox_screen.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglets métier du module PARAMÈTRES :
//   • Écoles & Groupe   — écoles annexes (promoteur, onboarding/annex)
//   • Ma signature de directeur — pad de dessin → apposée sur les bulletins
//   • E-mail            — Gmail de l'école (test + journal + déconnexion)
//   • WhatsApp          — overview + préférences
//   • Facturation       — plan Helm, résumé, factures, changement de plan
// Réplique des onglets web équivalents (mêmes endpoints, mêmes labels).
// ═══════════════════════════════════════════════════════════════════════════

// ═══════════════════════════════════════════════════════════════════════════
// ONGLET 2 — ÉCOLES & GROUPE (promoteur)
// ═══════════════════════════════════════════════════════════════════════════

class SettingsGroupTab extends ConsumerStatefulWidget {
  const SettingsGroupTab({super.key});

  @override
  ConsumerState<SettingsGroupTab> createState() => _SettingsGroupTabState();
}

class _SettingsGroupTabState extends ConsumerState<SettingsGroupTab> {
  SettingsRepository? _repo;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  Map<String, dynamic>? _eligibility;

  final TextEditingController _schoolName = TextEditingController();
  final TextEditingController _subdomain = TextEditingController();
  String? _subdomainStatus; // null | 'free' | 'taken'
  String _levelCategory = 'GLOBAL';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _schoolName.dispose();
    _subdomain.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    _repo ??= SettingsRepository(ref.read(apiClientProvider).dio);
    try {
      final Map<String, dynamic>? eligibility = await _repo!.annexEligibility();
      if (!mounted) return;
      setState(() {
        _eligibility = eligibility;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur de chargement : $e';
        });
      }
    }
  }

  Future<void> _checkSubdomain() async {
    final String sub = _subdomain.text.trim();
    if (sub.isEmpty) return;
    final Map<String, dynamic>? res = await _repo!.checkSubdomain(sub);
    if (!mounted) return;
    final bool available = res?['available'] == true || res?['taken'] == false;
    setState(() => _subdomainStatus = available ? 'free' : 'taken');
  }

  Future<void> _createAnnex() async {
    if (_schoolName.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Le nom de l\u2019école annexe est requis'),
        backgroundColor: HelmPalette.amber,
      ));
      return;
    }
    setState(() => _saving = true);
    final Map<String, dynamic>? created = await _repo!.createAnnex(
        <String, dynamic>{
      'schoolName': _schoolName.text.trim(),
      'subdomain': _subdomain.text.trim(),
      'levelCategory': _levelCategory,
    });
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(created != null
          ? 'Draft de l\u2019école annexe créé — finalisez l\u2019onboarding depuis le portail web'
          : 'Erreur lors de la création du draft'),
      backgroundColor:
          created != null ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[const ShimmerBox(width: double.infinity, height: 220, radius: 16)],
      );
    }
    final bool eligible = _eligibility?['eligible'] == true ||
        _eligibility?['canCreateAnnex'] == true;
    final List<Map<String, dynamic>> existing = _eligibility?['existing'] is List
        ? (_eligibility!['existing'] as List)
            .whereType<Map<String, dynamic>>()
            .toList()
        : (_eligibility?['annexes'] is List
            ? (_eligibility!['annexes'] as List)
                .whereType<Map<String, dynamic>>()
                .toList()
            : const <Map<String, dynamic>>[]);

    return _TabScaffold(
      onRefresh: _load,
      children: <Widget>[
        const SettingsNotice(
          text:
              'Multi-écoles : activez une école annexe (payante, contrat '
              'conforme). Le complexe scolaire partage le même promoteur ; '
              'chaque école garde ses données isolées.',
        ),
        const SizedBox(height: 12),

        // ── Écoles du groupe ──
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Écoles du groupe'),
              if (existing.isEmpty)
                const EmptyState(
                    message:
                        'Aucune école annexe — créez-en une ci-dessous.',
                    icon: Icons.domain_outlined)
              else
                ...existing.map((Map<String, dynamic> s) {
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: HelmPalette.cloud,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: HelmPalette.borderLight),
                    ),
                    child: Row(
                      children: <Widget>[
                        const Icon(Icons.domain_outlined,
                            size: 16, color: HelmPalette.navy700),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                '${s['schoolName'] ?? s['name'] ?? 'École'}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: HelmPalette.graphite900,
                                ),
                              ),
                              if (s['subdomain'] != null)
                                Text(
                                  '${s['subdomain']}.${s['domain'] ?? 'academia-helm.com'}',
                                  style: const TextStyle(
                                      fontSize: 10,
                                      color: HelmPalette.graphite500),
                                ),
                            ],
                          ),
                        ),
                        StatusBadge(
                          label: '${s['status'] ?? 'Active'}',
                          bg: const Color(0xFFDCFCE7),
                          fg: const Color(0xFF166534),
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Création d'une école annexe ──
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Créer une école annexe'),
              if (!eligible && existing.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Vérifiez votre éligibilité via le portail web '
                    '(Paramètres → Écoles & Groupe).',
                    style: TextStyle(
                        fontSize: 11, color: HelmPalette.graphite500),
                  ),
                ),
              _FieldCompact(
                  label: 'Nom de l\u2019école annexe *',
                  controller: _schoolName,
                  hint: 'Ex : Complexe Scolaire Les Palmiers — Annexe'),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Sous-domaine',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.graphite700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: TextFormField(
                          controller: _subdomain,
                          style: const TextStyle(fontSize: 12.5),
                          decoration: const InputDecoration(
                              hintText: 'les-palmiers', isDense: true),
                          onChanged: (_) =>
                              setState(() => _subdomainStatus = null),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _MiniBtn(
                        label: 'Vérifier',
                        icon: Icons.search_outlined,
                        onTap: _checkSubdomain,
                      ),
                    ],
                  ),
                  if (_subdomainStatus == 'free')
                    const Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: Text('Sous-domaine disponible',
                          style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF047857))),
                    )
                  else if (_subdomainStatus == 'taken')
                    const Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: Text('Sous-domaine déjà pris',
                          style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.crimson500)),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Périmètre',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.graphite700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  DropdownButtonFormField<String>(
                    value: _levelCategory,
                    items: const <DropdownMenuItem<String>>[
                      DropdownMenuItem<String>(
                          value: 'GLOBAL',
                          child: Text('Tout le complexe',
                              style: TextStyle(fontSize: 12.5))),
                      DropdownMenuItem<String>(
                          value: 'MATERNAL_PRIMARY',
                          child: Text('Maternelle & Primaire',
                              style: TextStyle(fontSize: 12.5))),
                      DropdownMenuItem<String>(
                          value: 'SECONDARY',
                          child: Text('Secondaire',
                              style: TextStyle(fontSize: 12.5))),
                    ],
                    onChanged: (String? v) =>
                        setState(() => _levelCategory = v ?? 'GLOBAL'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                style:
                    FilledButton.styleFrom(backgroundColor: HelmPalette.navySite),
                onPressed: _saving ? null : _createAnnex,
                icon: _saving
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.add_business_outlined, size: 16),
                label: const Text('Créer le draft de l\u2019école annexe',
                    style:
                        TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ONGLET 6 — MA SIGNATURE DE DIRECTEUR (pad de dessin → base64)
// ⭐ RÈGLE 2026-12-09 (retour promoteur) : la signature est liée à
// l'AFFECTATION du poste de directeur faite dans le module RH → onglet
// Administration. La section n'apparaît QUE si un poste de direction a été
// assigné, et elle est STRICTEMENT limitée au(x) niveau(x) de cette
// affectation (maternelle / primaire / secondaire) — jamais « tous les
// niveaux » par défaut (cas : autre directeur en maternelle+primaire,
// promoteur directeur uniquement au secondaire).
// ═══════════════════════════════════════════════════════════════════════════

class SettingsDirectorSignatureTab extends StatelessWidget {
  const SettingsDirectorSignatureTab({super.key});

  @override
  Widget build(BuildContext context) {
    return _TabScaffold(
      children: <Widget>[
        const SettingsNotice(
          text:
              'Ma signature de direction : dessinez votre signature UNE FOIS. '
              'Elle est apposée automatiquement sur les bulletins des élèves des '
              'niveaux qui vous sont AFFECTÉS dans le module RH → onglet '
              'Administration — sans déborder sur les niveaux dirigés par '
              'd\u2019autres directeurs.',
        ),
        const SizedBox(height: 12),
        DirectorSignatureSection(hideWhenNotAllowed: false),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// SECTION RÉUTILISABLE — MA SIGNATURE DE DIRECTION
// Autonome : charge le périmètre depuis GET /hr/director-signature
// (levels[] — MÊME ENDPOINT QUE LE WEB, correctif « zone absente »),
// affiche les niveaux dirigés, le pad, et enregistre (POST) / supprime (DELETE).
//   • hideWhenNotAllowed: true  → invisible si aucun poste de direction
//     assigné (utilisé dans l'onglet Identité, comme la carte web).
//   • hideWhenNotAllowed: false → bandeau explicatif (onglet dédié).
// ═══════════════════════════════════════════════════════════════════════════

class DirectorSignatureSection extends ConsumerStatefulWidget {
  const DirectorSignatureSection({super.key, this.hideWhenNotAllowed = true});

  final bool hideWhenNotAllowed;

  @override
  ConsumerState<DirectorSignatureSection> createState() =>
      _DirectorSignatureSectionState();
}

class _DirectorSignatureSectionState
    extends ConsumerState<DirectorSignatureSection> {
  SettingsRepository? _repo;
  bool _loading = true;
  bool _saving = false;
  // ⭐ FIX 2026-12-19 — true quand les tentatives réseau ont échoué :
  //    le bandeau affiche alors « réseau + Réessayer », pas la consigne
  //    d'affectation RH (qui est réservée à une réponse SANS poste).
  bool _loadFailed = false;
  // ⭐ FIX 2026-12-20 — détail de l'échec réel (type Dio + statut HTTP +
  //    message serveur) affiché dans le bandeau : plus jamais un simple
  //    « réseau » générique qui masque la cause (403/500/timeout/offline…).
  String? _loadErrorDetail;
  Map<String, dynamic>? _scope;

  final GlobalKey<SignaturePadState> _padKey =
      GlobalKey<SignaturePadState>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Traduit une exception de chargement en détail court et actionnable.
  String _describeLoadError(Object e) {
    if (e is DioException) {
      final int? status = e.response?.statusCode;
      final dynamic body = e.response?.data;
      String serverMsg = '';
      if (body is Map<String, dynamic>) {
        serverMsg = (body['message'] ?? body['error'] ?? '')?.toString() ?? '';
      } else if (body is String && body.isNotEmpty) {
        serverMsg = body;
      }
      if (serverMsg.length > 160) serverMsg = '${serverMsg.substring(0, 160)}…';
      switch (e.type) {
        case DioExceptionType.connectionError:
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
          return 'connexion interrompue ou trop lente (timeout 30 s)';
        case DioExceptionType.badResponse:
          return 'HTTP $status${serverMsg.isEmpty ? '' : ' — $serverMsg'}';
        default:
          return '${e.type.name}${serverMsg.isEmpty ? '' : ' — $serverMsg'}';
      }
    }
    return e.toString();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
      _loadErrorDetail = null;
    });
    _repo ??= SettingsRepository(ref.read(apiClientProvider).dio);
    Map<String, dynamic>? scope;
    String? detail;
    try {
      scope = await _repo!.directorSignature();
    } catch (e) {
      // ⭐ FIX 2026-12-19 — l'ANCIEN code laissait la DioException repartir
      //    hors de _load → écran bloqué en shimmer pour toujours (aucun
      //    setState après l'erreur). L'erreur est capturée ET décrite.
      scope = null;
      detail = _describeLoadError(e);
    }
    // ⭐ 2026-12-09 — retry réseau : un échec ponctuel (timeout, bascule
    //    offline→online) ne doit PAS masquer la zone de signature.
    //    ⭐ FIX 2026-12-20 — 3 tentatives (600 ms / 1,5 s) au lieu de 2 :
    //    les réseaux mobiles instables (ping offline while radio on) ont
    //    besoin d'un cycle supplémentaire pour retomber sur leurs pattes.
    if (scope == null) {
      const List<int> delaysMs = <int>[600, 1500];
      for (final int delayMs in delaysMs) {
        await Future<void>.delayed(Duration(milliseconds: delayMs));
        if (!mounted) return;
        try {
          scope = await _repo!.directorSignature();
        } catch (e) {
          scope = null;
          detail = _describeLoadError(e);
        }
        if (scope != null) {
          detail = null;
          break;
        }
      }
    }
    if (!mounted) return;
    setState(() {
      // scope null + échecs → état ERREUR avec le DÉTAIL réel (réseau,
      // statut HTTP, message serveur) au lieu d'un message générique.
      _scope = scope;
      _loadFailed = scope == null;
      _loadErrorDetail = detail;
      _loading = false;
    });
  }

  List<String> get _levelNames {
    // ⭐ 2026-12-09 — payload /hr/director-signature (endpoint web) :
    //    levels[] = { schoolLevelName, schoolLevelCode, signatureDataUrl… }.
    final List<dynamic> levels =
        (_scope?['levels'] as List<dynamic>?) ?? const <dynamic>[];
    return levels
        .map<String>((dynamic l) =>
            '${(l as Map<String, dynamic>)['schoolLevelName'] ?? l['name'] ?? l['code'] ?? ''}')
        .where((String s) => s.isNotEmpty)
        .toList();
  }

  // ⭐ 2026-12-09 (double casquette promoteur) — le périmètre est considéré
  //    comme autorisé dès que le backend résout un poste de direction :
  //    levels[] non vide (cas nominal), OU hasFiches/hasDirectorProfile à true
  //    (filets fiches directeurs), OU signature déjà enregistrée sur un niveau
  //    dirigé. Évite tout masquage d'une zone pourtant résolue côté serveur.
  bool get _allowed {
    if (_levelNames.isNotEmpty) return true;
    if (_scope?['hasDirectorProfile'] == true) return true;
    if (_scope?['hasFiches'] == true) return true;
    final List<dynamic> levels =
        (_scope?['levels'] as List<dynamic>?) ?? const <dynamic>[];
    return levels.any((dynamic l) =>
        (l as Map<String, dynamic>)['hasSignature'] == true ||
        (l['signatureDataUrl'] as String?)?.isNotEmpty == true);
  }

  Future<void> _saveSignature() async {
    final String? dataUrl = await _padKey.currentState?.exportDataUrl();
    if (dataUrl == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Dessinez votre signature avant d\u2019enregistrer'),
        backgroundColor: HelmPalette.amber,
      ));
      return;
    }
    setState(() => _saving = true);
    final bool ok = await _repo!.saveDirectorSignature(
        <String, dynamic>{'signatureDataUrl': dataUrl});
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Signature enregistrée — apposée sur les bulletins de vos niveaux '
              'dirigés (${_levelNames.join(', ')})'
          : 'Erreur lors de l\u2019enregistrement de la signature'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  Future<void> _deleteSignature() async {
    setState(() => _saving = true);
    final bool ok = await _repo!.deleteDirectorSignature();
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok ? 'Signature supprimée' : 'Erreur lors de la suppression'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const ShimmerBox(width: double.infinity, height: 220, radius: 16);
    }
    // ⭐ PATTERN ENSEIGNANTS (directive promoteur 21/12) — la zone se rend
    //    TOUJOURS dès que le serveur a répondu : le pad est affiché même sans
    //    poste de direction résolu, avec un bandeau ambre informatif au-dessus
    //    (plus JAMAIS de SizedBox.shrink() ni de remplacement du pad par le
    //    bandeau — c'est le comportement enseignants : « la zone se charge
    //    toujours, seul le libellé change »).
    final String? existing =
        _scope?['signatureDataUrl'] ?? _scope?['signatureUrl'];
    final List<String> levelNames = _levelNames;
    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const SectionHeader(title: 'Ma signature de direction'),
          // ⭐ Bandeau informatif quand aucun poste n'est résolu (le pad reste
          //    utilisable : dès qu'un directeur est affecté dans RH →
          //    Administration, la signature s'applique à ses niveaux).
          if (!_allowed) ...<Widget>[
            if (_loadFailed) ...<Widget>[
              // Échec réseau après 3 tentatives — bandeau ERREUR + Réessayer,
              // mais le pad reste rendu en dessous (jamais de zone masquée).
              SettingsNotice(
                error: true,
                text: 'Périmètre de signature indisponible (réseau) — le '
                    'serveur n\u2019a pas répondu.'
                '${_loadErrorDetail == null ? '' : '\nDétail : $_loadErrorDetail'}',
              ),
              const SizedBox(height: 8),
              GradientButton(
                label: 'Réessayer',
                icon: Icons.refresh,
                height: 40,
                onPressed: _load,
              ),
            ] else
              SettingsNotice(
                error: false,
                text: 'Aucun poste de direction n\u2019est encore résolu pour ce '
                    'compte (affectation RH → onglet Administration). Vous '
                    'pouvez déjà tracer votre signature : elle sera apposée sur '
                    'les documents de vos niveaux dès qu\u2019un poste vous est '
                    'assigné.',
              ),
            const SizedBox(height: 10),
          ],
          // ── Niveaux dirigés (périmètre STRICT de l'affectation RH) ──
          if (levelNames.isNotEmpty)
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final String name in levelNames)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: HelmPalette.navySite.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                          color: HelmPalette.navySite.withValues(alpha: 0.25)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          levelNames.length > 1
                              ? Icons.merge_type_outlined
                              : Icons.school_outlined,
                          size: 13,
                          color: HelmPalette.navySite,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          name,
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: HelmPalette.navy900,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          const SizedBox(height: 4),
          Text(
            existing != null && existing.isNotEmpty
                ? 'Signature active — apposée sur les bulletins de ces niveaux'
                : 'Aucune signature enregistrée pour ces niveaux',
            style:
                const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 10),
          SignaturePad(key: _padKey, initialDataUrl: existing),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                      backgroundColor: HelmPalette.navySite),
                  onPressed: _saving ? null : _saveSignature,
                  icon: _saving
                      ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.save_outlined, size: 16),
                  label: const Text('Enregistrer la signature',
                      style: TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w700)),
                ),
              ),
              const SizedBox(width: 8),
              if (existing != null && existing.isNotEmpty)
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _saving ? null : _deleteSignature,
                    icon: const Icon(Icons.delete_outline, size: 16),
                    label: const Text('Supprimer',
                        style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w700)),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Pad de dessin de signature → PNG base64 (data URL) — même mécanique que
/// le canvas web (DirectorSignatureSettings / StaffSignatureSettings).
/// PUBLIC : réutilisé par la section directeur ET par l'écran « Ma signature
/// de métier » (secrétaire, comptable, surveillant, censeur…).
class SignaturePad extends StatefulWidget {
  const SignaturePad({super.key, this.initialDataUrl});

  final String? initialDataUrl;

  @override
  State<SignaturePad> createState() => SignaturePadState();
}

class SignaturePadState extends State<SignaturePad> {
  /// Points de chaque trait (coordonnées logiques du pad) — source d'export.
  final List<List<Offset>> _strokes = <List<Offset>>[];
  final List<List<Offset>> _undoStack = <List<Offset>>[];

  /// Chemins tracés, construits incrémentalement (lissage quadratique par
  /// points milieux) — le peintre ne reconstruit jamais un trait existant.
  final List<ui.Path> _paths = <ui.Path>[];

  /// Traits actifs par identifiant de pointeur (support multi-doigts).
  final Map<int, int> _activeStroke = <int, int>{};

  /// Horloge de repaint : incrémentée à chaque point ajouté. Le CustomPaint
  /// l'écoute via CustomPainter(repaint:) → SEULE la couche du pad est
  /// re-rastérisée, sans setState ni rebuild de widget pendant le tracé.
  final ValueNotifier<int> _repaint = ValueNotifier<int>(0);

  bool get _isEmpty => _strokes.isEmpty;

  @override
  void dispose() {
    _repaint.dispose();
    super.dispose();
  }

  /// Efface le pad (public) — utilisé après l'enregistrement d'une signature
  /// pour repartir d'une zone de dessin vierge.
  void clear() {
    if (!mounted) return;
    setState(() {
      _strokes.clear();
      _undoStack.clear();
      _paths.clear();
      _activeStroke.clear();
    });
    _repaint.value++;
  }

  // ── Capture du tracé : Listener brut (événements pointer immédiats) ──
  // Contrairement à onPanStart/onPanUpdate d'un GestureDetector, les events
  // arrivent DÈS LE PREMIER PIXEL : pas de zone morte de slop (~18-36 px),
  // pas d'attente de résolution de l'arène de gestes face au ListView de la
  // page ni au zoom écran global. C'est ce qui rendait le tracé « séquencé ».

  void _onPointerDown(PointerDownEvent e) {
    final bool firstStroke = _strokes.isEmpty;
    final Offset p = e.localPosition;
    _strokes.add(<Offset>[p]);
    _activeStroke[e.pointer] = _strokes.length - 1;
    _paths.add(ui.Path()..moveTo(p.dx, p.dy));
    _repaint.value++; // point visible immédiatement (feedback au toucher)
    // Un SEUL rebuild par signature (activation du bouton « Effacer »),
    // JAMAIS un rebuild par point : c'est lui qui saturait le raster thread.
    if (firstStroke) setState(() {});
  }

  void _onPointerMove(PointerMoveEvent e) {
    final int? idx = _activeStroke[e.pointer];
    if (idx == null || idx >= _strokes.length) return;
    final List<Offset> pts = _strokes[idx];
    final Offset p = e.localPosition;
    final Offset prev = pts.last;
    // Anti-bruit : ignorer les micro-déplacements (< 0.7 px) qui alourdissent
    // le tracé sans l'améliorer.
    if ((p - prev).distance < 0.7) return;
    pts.add(p);
    _extendPathSmoothed(idx, p);
    _repaint.value++;
  }

  void _onPointerEnd(PointerEvent e) {
    final int? idx = _activeStroke.remove(e.pointer);
    if (idx != null && idx < _strokes.length && _strokes[idx].length > 1) {
      // Fermer la courbe sur la position réelle du point final.
      final Offset last = _strokes[idx].last;
      _paths[idx].lineTo(last.dx, last.dy);
      _repaint.value++;
    }
  }

  /// Ajoute le segment du nouveau point `p` (déjà présent en fin de `pts`)
  /// avec lissage quadratique par points milieux — courbe continue sans
  /// angles, même rendu que le canvas web.
  void _extendPathSmoothed(int idx, Offset p) {
    final List<Offset> pts = _strokes[idx];
    final ui.Path path = _paths[idx];
    final int k = pts.length - 1; // indice du nouveau point
    if (k < 2) {
      // Premier segment : amorcer la courbe au milieu des deux points.
      final Offset a = pts[0];
      path
        ..reset()
        ..moveTo((a.dx + p.dx) / 2, (a.dy + p.dy) / 2);
    } else {
      final Offset control = pts[k - 1];
      path.quadraticBezierTo(control.dx, control.dy,
          (control.dx + p.dx) / 2, (control.dy + p.dy) / 2);
    }
  }

  /// Reconstruit un trait lissé à l'échelle demandée (export PNG 640×240,
  /// facteur ×2) — mêmes segments quadratiques que le tracé à l'écran.
  static ui.Path buildSmoothedStroke(List<Offset> pts, double scale) {
    final ui.Path path = ui.Path();
    if (pts.length < 2) return path;
    path.moveTo((pts[0].dx + pts[1].dx) / 2 * scale,
        (pts[0].dy + pts[1].dy) / 2 * scale);
    for (int i = 1; i < pts.length - 1; i++) {
      final Offset c = pts[i];
      final Offset n = pts[i + 1];
      path.quadraticBezierTo(c.dx * scale, c.dy * scale,
          (c.dx + n.dx) / 2 * scale, (c.dy + n.dy) / 2 * scale);
    }
    path.lineTo(pts.last.dx * scale, pts.last.dy * scale);
    return path;
  }

  Future<String?> exportDataUrl() async {
    if (_isEmpty) return null;
    try {
      final ui.PictureRecorder recorder = ui.PictureRecorder();
      final Canvas canvas = Canvas(recorder,
          const Rect.fromLTWH(0, 0, 640, 240));
      canvas.drawRect(
          const Rect.fromLTWH(0, 0, 640, 240),
          Paint()..color = Colors.white);
      final Paint paint = Paint()
        ..color = const Color(0xFF0F172A)
        ..strokeWidth = 3.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final Paint dot = Paint()
        ..color = const Color(0xFF0F172A)
        ..style = PaintingStyle.fill;
      for (final List<Offset> stroke in _strokes) {
        // Échelle : pad logique (~320×120) → export 640×240.
        if (stroke.length == 1) {
          canvas.drawCircle(
              Offset(stroke.first.dx * 2, stroke.first.dy * 2), 1.75, dot);
          continue;
        }
        canvas.drawPath(buildSmoothedStroke(stroke, 2), paint);
      }
      final ui.Image image = await recorder
          .endRecording()
          .toImage(640, 240);
      final ByteData? bytes =
          await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) return null;
      final String b64 = base64Encode(bytes.buffer.asUint8List());
      return 'data:image/png;base64,$b64';
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        Container(
          height: 130,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HelmPalette.borderInput),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: RawGestureDetector(
              // ⭐ Victoire immédiate de l'arène de gestes dès le premier
              //    mouvement : le ListView de la page et l'InteractiveViewer
              //    global (zoom écran) ne défilent PLUS pendant le tracé.
              gestures: <Type, GestureRecognizerFactory>{
                ImmediateMultiDragGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<
                        ImmediateMultiDragGestureRecognizer>(
                  () => ImmediateMultiDragGestureRecognizer(),
                  (ImmediateMultiDragGestureRecognizer instance) {},
                ),
              },
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: _onPointerDown,
                onPointerMove: _onPointerMove,
                onPointerUp: _onPointerEnd,
                onPointerCancel: _onPointerEnd,
                child: RepaintBoundary(
                  // ⭐ Repaint confiné à la couche du pad : la page entière
                  //    (et le Transform du zoom écran global) n'est PAS
                  //    re-rastérisée à chaque point — fin du délai de
                  //    plusieurs secondes et du tracé « séquencé ».
                  child: CustomPaint(
                    painter: _SignaturePainter(
                        strokes: _strokes, paths: _paths, repaint: _repaint),
                    size: Size.infinite,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _isEmpty
                ? null
                : () {
                    setState(() {
                      if (_strokes.isNotEmpty) {
                        _undoStack.add(_strokes.removeLast());
                        _paths.removeLast();
                      }
                    });
                    _repaint.value++;
                  },
            icon: const Icon(Icons.undo, size: 15),
            label: const Text('Effacer le dernier trait',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
          ),
        ),
      ],
    );
  }
}

class _SignaturePainter extends CustomPainter {
  const _SignaturePainter({
    required this.strokes,
    required this.paths,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final List<List<Offset>> strokes;
  final List<ui.Path> paths;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = const Color(0xFF0F172A)
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    // Traits lissés — chemins déjà construits (incrémentaux), aucun travail
    // de reconstruction ici : O(nb traits) par frame quel que soit le nombre
    // de points.
    for (final ui.Path path in paths) {
      canvas.drawPath(path, paint);
    }
    // Point isolé (simple tap) — cercle plein.
    final Paint dot = Paint()
      ..color = const Color(0xFF0F172A)
      ..style = PaintingStyle.fill;
    for (final List<Offset> stroke in strokes) {
      if (stroke.length == 1) {
        canvas.drawCircle(stroke.first, 1.75, dot);
      }
    }
  }

  // Les repaints sont pilotés par le listenable `repaint` (incrémenté à
  // chaque point ajouté) et par les changements de structure (undo/clear).
  @override
  bool shouldRepaint(covariant _SignaturePainter oldDelegate) =>
      oldDelegate.strokes.length != strokes.length ||
      oldDelegate.paths.length != paths.length;
}

// ═══════════════════════════════════════════════════════════════════════════
// ONGLET 9 — E-MAIL (Gmail de l'école)
// ═══════════════════════════════════════════════════════════════════════════

class SettingsEmailTab extends ConsumerStatefulWidget {
  const SettingsEmailTab({super.key});

  @override
  ConsumerState<SettingsEmailTab> createState() => _SettingsEmailTabState();
}

class _SettingsEmailTabState extends ConsumerState<SettingsEmailTab> {
  SettingsRepository? _repo;
  bool _loading = true;
  bool _sending = false;
  String? _error;
  Map<String, dynamic>? _emailSettings;
  List<Map<String, dynamic>> _log = const <Map<String, dynamic>>[];

  final TextEditingController _testRecipient = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _testRecipient.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    _repo ??= SettingsRepository(ref.read(apiClientProvider).dio);
    try {
      final Map<String, dynamic>? s = await _repo!.schoolEmail();
      final List<Map<String, dynamic>> log = await _repo!.schoolEmailLog();
      if (!mounted) return;
      setState(() {
        _emailSettings = s;
        _log = log;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur de chargement : $e';
        });
      }
    }
  }

  Future<void> _sendTest() async {
    if (_testRecipient.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Indiquez l\u2019e-mail de test'),
        backgroundColor: HelmPalette.amber,
      ));
      return;
    }
    setState(() => _sending = true);
    final bool ok = await _repo!.sendTestEmail(_testRecipient.text.trim());
    if (!mounted) return;
    setState(() => _sending = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'E-mail de test envoyé — vérifiez la boîte de réception'
          : 'Erreur lors de l\u2019envoi du test'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  Future<void> _disconnect() async {
    setState(() => _sending = true);
    final bool ok = await _repo!.disconnectSchoolEmail();
    if (!mounted) return;
    setState(() => _sending = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Connexion Gmail supprimée (secrets effacés)'
          : 'Erreur lors de la déconnexion'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[const ShimmerBox(width: double.infinity, height: 220, radius: 16)],
      );
    }
    final Map<String, dynamic> settings =
        _emailSettings?['settings'] is Map<String, dynamic>
            ? _emailSettings!['settings'] as Map<String, dynamic>
            : (_emailSettings ?? const <String, dynamic>{});
    final bool connected = settings['connected'] == true ||
        settings['isConnected'] == true ||
        (settings['email'] ?? '').toString().isNotEmpty;
    return _TabScaffold(
      onRefresh: _load,
      children: <Widget>[
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Connexion Gmail de l\u2019école'),
              Row(
                children: <Widget>[
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: connected
                          ? const Color(0xFFECFDF5)
                          : const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      connected ? Icons.mark_email_read_outlined : Icons.mark_email_unread_outlined,
                      size: 18,
                      color: connected
                          ? const Color(0xFF047857)
                          : HelmPalette.crimson500,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          connected ? 'Gmail connecté' : 'Non connecté',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: connected
                                ? const Color(0xFF047857)
                                : HelmPalette.crimson600,
                          ),
                        ),
                        if (settings['email'] != null)
                          Text(
                            '${settings['email']}',
                            style: const TextStyle(
                                fontSize: 10.5,
                                color: HelmPalette.graphite500),
                          ),
                      ],
                    ),
                  ),
                  if (connected)
                    _MiniBtn(
                      label: 'Déconnecter',
                      icon: Icons.link_off_outlined,
                      danger: true,
                      onTap: _disconnect,
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (!connected)
                const SettingsNotice(
                  text:
                      'La connexion Google (consentement OAuth) se fait depuis '
                      'le portail web — Paramètres → E-mail. Le mobile envoie '
                      'les tests et consulte le journal.',
                ),
              const SizedBox(height: 8),
              _FieldCompact(
                  label: 'E-mail de test *',
                  controller: _testRecipient,
                  hint: 'destinataire@exemple.com'),
              FilledButton.icon(
                style:
                    FilledButton.styleFrom(backgroundColor: HelmPalette.navySite),
                onPressed: _sending ? null : _sendTest,
                icon: _sending
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.send_outlined, size: 16),
                label: const Text('Envoyer un e-mail de test',
                    style:
                        TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Journal d\u2019envoi'),
              if (_log.isEmpty)
                const EmptyState(
                    message: 'Aucun envoi enregistré.',
                    icon: Icons.receipt_long_outlined)
              else
                ..._log.map((Map<String, dynamic> e) {
                  final bool success = e['success'] != false &&
                      e['status'] != 'FAILED';
                  return Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: HelmPalette.cloud,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: HelmPalette.borderLight),
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          success
                              ? Icons.check_circle_outline
                              : Icons.error_outline,
                          size: 15,
                          color: success
                              ? HelmPalette.emeraldDeep
                              : HelmPalette.crimson500,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                '${e['recipient'] ?? e['to'] ?? '—'}'
                                ' · ${e['subject'] ?? 'Sans objet'}',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: HelmPalette.graphite900,
                                ),
                              ),
                              Text(
                                '${'${e['createdAt'] ?? e['sentAt'] ?? ''}'.replaceAll('T', ' ').split('.').first}',
                                style: const TextStyle(
                                    fontSize: 10,
                                    color: HelmPalette.graphite500),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ONGLET 10 — WHATSAPP (overview + préférences)
// ═══════════════════════════════════════════════════════════════════════════

class SettingsWhatsappTab extends ConsumerStatefulWidget {
  const SettingsWhatsappTab({super.key});

  @override
  ConsumerState<SettingsWhatsappTab> createState() =>
      _SettingsWhatsappTabState();
}

class _SettingsWhatsappTabState extends ConsumerState<SettingsWhatsappTab> {
  SettingsRepository? _repo;
  bool _loading = true;
  bool _saving = false;
  bool _resending = false;
  String? _error;
  Map<String, dynamic>? _overview;
  Map<String, dynamic> _prefs = <String, dynamic>{};
  // ⭐ 2026-12-18 — parité web onglet WhatsApp : catalogue de plans + recharge
  //    (abonnement en ligne FedaPay), historique de consommation, paiements/
  //    reçus, sync statuts Meta, repli email, renvoi UNITAIRE des bloqués.
  List<Map<String, dynamic>> _plans = const <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _history = const <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _payments = const <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _blockedItems = const <Map<String, dynamic>>[];
  // ⭐ 2026-12-21 — parité web §6-bis « Numéros non WhatsApp » (registre 131026).
  List<Map<String, dynamic>> _invalidNumbers = const <Map<String, dynamic>>[];
  int _invalidTotal = 0;
  int _invalidLast30d = 0;
  String? _unlockingId;
  // ⭐ 2026-12-21 — BOÎTE DE RÉCEPTION WHATSAPP (réponses des parents) :
  //    compteur d'en-tête + ouverture de l'écran dédié (liste + fil + réponse).
  int _inboxUnread = 0;
  int _inboxConversations = 0;
  // ⭐ 2026-12-21 — parité web « Modèles Meta » : catalogue des modèles
  //    WhatsApp Cloud (templateKey, metaName, category, creditCost,
  //    metaStatus) — tout NOUVEAU modèle créé côté Meta/web apparaît ici
  //    après « Sync Meta » (le mobile hérite automatiquement des envois).
  List<Map<String, dynamic>> _templates = const <Map<String, dynamic>>[];
  String _planCycle = 'MONTHLY';
  bool _busySync = false;
  bool _busyPay = false;
  bool _busyEmailFallback = false;
  bool _emailFallback = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    _repo ??= SettingsRepository(ref.read(apiClientProvider).dio);
    try {
      final Map<String, dynamic>? o = await _repo!.whatsappOverview();
      final Map<String, dynamic>? plans = await _repo!.whatsappPlans();
      final List<Map<String, dynamic>> history = await _repo!.whatsappHistory();
      final List<Map<String, dynamic>> payments = await _repo!.whatsappPayments();
      final List<Map<String, dynamic>> blocked = await _repo!.whatsappBlocked();
      // ⭐ 2026-12-21 — registre « Numéros non WhatsApp » (miroir web §6-bis).
      final Map<String, dynamic>? invalid = await _repo!.whatsappInvalidNumbers();
      final Map<String, dynamic>? prefsRemote = await _repo!.whatsappPreferences();
      // ⭐ Boîte de réception WhatsApp : compteur d'en-tête (échec silencieux).
      final Map<String, dynamic>? inboxStats = await _repo!.whatsappInboxStats();
      if (!mounted) return;
      setState(() {
        _overview = o;
        _prefs = (o?['preferences'] is Map<String, dynamic>
                ? o!['preferences'] as Map<String, dynamic>
                : (prefsRemote ?? <String, dynamic>{}));
        _plans = ((plans?['plans'] ?? const <dynamic>[]) as List<dynamic>)
            .whereType<Map<String, dynamic>>()
            .toList();
        _planCycle = '${plans?['billingCycle'] ?? 'MONTHLY'}';
        _history = history;
        _payments = payments;
        _blockedItems = blocked;
        _invalidNumbers = ((invalid?['items'] ?? const <dynamic>[]) as List<dynamic>)
            .whereType<Map<String, dynamic>>()
            .toList();
        _invalidTotal = _asInt(invalid?['total']);
        _invalidLast30d = _asInt(invalid?['last30d']);
        _inboxUnread = _asInt(inboxStats?['unreadTotal']);
        _inboxConversations = _asInt(inboxStats?['totalConversations']);
        _emailFallback = _prefs['emailFallback'] == true ||
            (o?['emailFallback'] == true);
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur de chargement : $e';
        });
      }
    }
  }

  /// ⭐ Synchronise les statuts Meta des templates (miroir web) — le résultat
  ///    { templates[] } alimente la section « Modèles Meta » de l'onglet.
  Future<void> _syncTemplates() async {
    if (_busySync) return;
    setState(() => _busySync = true);
    final Map<String, dynamic>? res = await _repo!.syncWhatsappTemplates();
    if (!mounted) return;
    setState(() {
      _busySync = false;
      _templates = ((res?['templates'] ?? const <dynamic>[]) as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .toList();
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(res != null
          ? 'Synchronisation Meta terminée — ${_templates.length} modèle(s)'
          : 'Erreur lors de la synchronisation des statuts Meta'),
      backgroundColor: res != null ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  /// ⭐ Abonnement / recharge EN LIGNE (FedaPay) — ouvre le lien de paiement.
  Future<void> _payOnline(Map<String, dynamic> plan) async {
    if (_busyPay) return;
    setState(() => _busyPay = true);
    try {
      final Map<String, dynamic>? res = await _repo!.createWhatsappOnlinePayment(
        <String, dynamic>{
          'type': plan['id'] == null || '${plan['type'] ?? 'PLAN'}' == 'PLAN'
              ? 'PLAN'
              : 'TOPUP',
          if (plan['id'] != null) 'planId': plan['id'],
          'billingCycle': _planCycle,
        },
      );
      if (!mounted) return;
      final String? url =
          res?['paymentUrl'] as String? ?? res?['checkoutUrl'] as String?;
      final String reference = '${res?['reference'] ?? ''}';
      if (url != null && url.isNotEmpty) {
        // Ouvre la page de paiement dans le navigateur (comme le web).
        await _openExternalUrl(url);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Paiement en ligne ouvert (réf. $reference) — '
              'l\'abonnement est activé automatiquement après paiement.'),
          backgroundColor: HelmPalette.emeraldDeep,
        ));
      } else {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Lien de paiement indisponible — réessayez plus tard'),
          backgroundColor: HelmPalette.crimson500,
        ));
      }
    } finally {
      if (mounted) setState(() => _busyPay = false);
    }
  }

  Future<void> _openExternalUrl(String url) async {
    // url_launcher — même pattern que lib/core/notifications/whatsapp_link.dart.
    try {
      final Uri uri = Uri.parse(url);
      final bool ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Ouvrez ce lien dans un navigateur : $url'),
          backgroundColor: HelmPalette.crimson500,
        ));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Ouvrez ce lien dans un navigateur : $url'),
          backgroundColor: HelmPalette.crimson500,
        ));
      }
    }
  }

  /// ⭐ Repli email (miroir web — POST /settings/whatsapp/email-fallback).
  Future<void> _toggleEmailFallback(bool enabled) async {
    if (_busyEmailFallback) return;
    setState(() => _busyEmailFallback = true);
    final bool ok = await _repo!.setWhatsappEmailFallback(enabled);
    if (!mounted) return;
    setState(() {
      _busyEmailFallback = false;
      _emailFallback = ok ? enabled : _emailFallback;
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? (enabled
              ? 'Repli par email activé — les messages non livrés partent en email'
              : 'Repli par email désactivé')
          : 'Erreur lors de la mise à jour du repli email'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  /// ⭐ Renvoi UNITAIRE d'un message bloqué (miroir web — un message à la fois).
  Future<void> _resendOne(String id) async {
    final bool ok = await _repo!.resendWhatsappBlocked(id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Message renvoyé'
          : 'Erreur lors du renvoi du message'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  Future<void> _savePrefs() async {
    setState(() => _saving = true);
    final bool ok = await _repo!.saveWhatsappPreferences(_prefs);
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Préférences WhatsApp enregistrées'
          : 'Erreur lors de la sauvegarde des préférences'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  // ⭐ Renvoi MANUEL des messages WhatsApp bloqués (web resendWhatsappBlocked
  //    settings.service.ts :903 — POST /settings/whatsapp/blocked/:id/resend).
  Future<void> _resendBlocked() async {
    setState(() => _resending = true);
    try {
      final List<Map<String, dynamic>> items = await _repo!.whatsappBlocked();
      int ok = 0;
      for (final Map<String, dynamic> it in items) {
        final String id = '${it['id'] ?? ''}';
        if (id.isEmpty) continue;
        if (await _repo!.resendWhatsappBlocked(id)) ok++;
      }
      if (!mounted) return;
      setState(() => _resending = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(items.isEmpty
            ? 'Aucun message bloqué à renvoyer'
            : 'Messages bloqués renvoyés : $ok/${items.length}'),
        backgroundColor: items.isEmpty
            ? HelmPalette.navySite
            : (ok == items.length
                ? HelmPalette.emeraldDeep
                : HelmPalette.crimson500),
      ));
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _resending = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Erreur lors du renvoi des messages bloqués : $e'),
        backgroundColor: HelmPalette.crimson500,
      ));
    }
  }

  static int _asInt(dynamic v) =>
      v is int ? v : int.tryParse('${v ?? ''}') ?? 0;

  /// Date ISO → JJ/MM/AAAA HH:MM (miroir fmtDateTime web).
  static String _fmtDateTime(dynamic v) {
    final DateTime? d = DateTime.tryParse('${v ?? ''}');
    if (d == null) return '${v ?? '—'}';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
  }

  /// ⭐ Déblocage MANUEL d'un numéro consigné (miroir web handleUnlockNumber) :
  ///    le parent a installé WhatsApp / numéro corrigé dans la fiche → retiré du
  ///    registre, le prochain envoi repasse par la vérification. JAMAIS de
  ///    retry automatique.
  Future<void> _unlockNumber(String id) async {
    if (_unlockingId != null) return;
    setState(() => _unlockingId = id);
    final bool ok = await _repo!.unlockWhatsappInvalidNumber(id);
    if (!mounted) return;
    setState(() => _unlockingId = null);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Numéro débloqué — le prochain envoi repassera par la vérification WhatsApp'
          : 'Erreur lors du déblocage du numéro'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  /// Ligne d'un numéro hors WhatsApp (miroir des lignes du tableau web) :
  /// numéro + tentatives bloquées, destinataire · classe · modèle, dates,
  /// bouton « Débloquer ».
  Widget _buildInvalidRow(Map<String, dynamic> n) {
    final String id = '${n['id'] ?? ''}';
    final bool busy = _unlockingId == id;
    final String phone = '${n['phone'] ?? ''}';
    final String who = '${n['studentName'] ?? ''}';
    final String cls = '${n['className'] ?? ''}';
    final String tpl = '${n['templateKey'] ?? n['metaName'] ?? ''}';
    final int attempts = _asInt(n['attempts']);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF1F2),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFFECDD3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(Icons.phone_disabled_outlined,
                  size: 14, color: Color(0xFFBE123C)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  phone.startsWith('+') ? phone : '+$phone',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF9F1239)),
                ),
              ),
              Text(
                '$attempts tentative${attempts > 1 ? 's' : ''} bloquée${attempts > 1 ? 's' : ''}',
                style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFFBE123C)),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            '${who.isEmpty ? '—' : who}'
            '${cls.isEmpty ? '' : ' · $cls'}'
            '${tpl.isEmpty ? '' : ' · $tpl'}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 10.5, color: HelmPalette.graphite700),
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Expanded(
                child: Text(
                  'Détecté le ${_fmtDateTime(n['detectedAt'])} · '
                  'dernière tentative ${_fmtDateTime(n['lastAttemptAt'])}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: busy ? null : () => _unlockNumber(id),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0FDF4),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFBBF7D0)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (busy)
                        const SizedBox(
                            width: 11,
                            height: 11,
                            child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Color(0xFF047857)))
                      else
                        const Icon(Icons.undo_outlined,
                            size: 12, color: Color(0xFF047857)),
                      const SizedBox(width: 4),
                      const Text('Débloquer',
                          style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF047857))),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Ligne « Modèles Meta » (miroir web `templateKey (metaStatus)`) :
  /// clé du modèle + statut d'approbation en badge coloré, nom Meta réel,
  /// catégorie et coût en crédits.
  Widget _buildTemplateRow(Map<String, dynamic> t) {
    final String key = '${t['templateKey'] ?? '—'}';
    final String metaName = '${t['metaName'] ?? ''}';
    final String category = '${t['category'] ?? ''}';
    final String status = '${t['metaStatus'] ?? ''}'.toUpperCase();
    final int cost = _asInt(t['creditCost']);
    final bool metaNameDiffers =
        metaName.isNotEmpty && metaName != key;
    final Color fg;
    final Color bg;
    switch (status) {
      case 'APPROVED':
        fg = const Color(0xFF047857);
        bg = const Color(0xFFECFDF5);
        break;
      case 'PENDING':
        fg = const Color(0xFFB45309);
        bg = const Color(0xFFFFFBEB);
        break;
      case 'REJECTED':
      case 'FAILED':
        fg = const Color(0xFFB91C1C);
        bg = const Color(0xFFFFF1F2);
        break;
      default:
        fg = HelmPalette.graphite500;
        bg = HelmPalette.cloud;
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: HelmPalette.cloud,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  key,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.graphite900),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  status.isEmpty ? 'INCONNU' : status,
                  style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
                      color: fg),
                ),
              ),
            ],
          ),
          if (metaNameDiffers)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Meta : $metaName',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 10, color: HelmPalette.graphite700),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              'Catégorie : ${category.isEmpty ? '—' : category}'
              ' · coût : $cost crédit${cost > 1 ? 's' : ''}',
              style: const TextStyle(
                  fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[const ShimmerBox(width: double.infinity, height: 220, radius: 16)],
      );
    }
    final bool connected = _overview?['connected'] == true ||
        _overview?['isConnected'] == true;
    final Map<String, dynamic>? usage = _overview?['usage'] is Map<String, dynamic>
        ? _overview!['usage'] as Map<String, dynamic>
        : null;
    return _TabScaffold(
      onRefresh: _load,
      children: <Widget>[
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Statut WhatsApp'),
              Row(
                children: <Widget>[
                  Container(
                    width: 40,
                    height: 40,
                    decoration: const BoxDecoration(
                      color: Color(0xFF25D366),
                      borderRadius: BorderRadius.all(Radius.circular(12)),
                    ),
                    child: const Icon(Icons.chat, size: 20, color: Colors.white),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          connected
                              ? 'WhatsApp Cloud API connecté'
                              : 'Non connecté',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w900,
                            color: connected
                                ? const Color(0xFF128C7E)
                                : HelmPalette.graphite700,
                          ),
                        ),
                        if (_overview?['phone'] != null ||
                            _overview?['phoneNumber'] != null)
                          Text(
                            '${_overview?['phone'] ?? _overview?['phoneNumber']}',
                            style: const TextStyle(
                                fontSize: 10.5,
                                color: HelmPalette.graphite500),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (usage != null) ...<Widget>[
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: StatCard(
                        label: 'Messages (mois)',
                        value: '${usage['messagesSent'] ?? usage['sent'] ?? 0}',
                        icon: Icons.send_outlined,
                        bg: const Color(0xFFECFDF5),
                        fg: const Color(0xFF047857),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: StatCard(
                        label: 'Crédits',
                        value: '${usage['credits'] ?? usage['creditsRemaining'] ?? '—'}',
                        icon: Icons.account_balance_wallet_outlined,
                        bg: const Color(0xFFEFF6FF),
                        fg: HelmPalette.navy700,
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _resending ? null : _resendBlocked,
                icon: _resending
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.replay_outlined, size: 16),
                label: const Text('Renvoyer les messages bloqués',
                    style: TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Préférences d\u2019envoi'),
              _PrefToggle(
                label: 'Bulletins aux parents via WhatsApp',
                value: _prefs['sendBulletins'] != false,
                onChanged: (bool v) => setState(() => _prefs['sendBulletins'] = v),
              ),
              _PrefToggle(
                label: 'Absences aux parents',
                value: _prefs['sendAbsences'] != false,
                onChanged: (bool v) => setState(() => _prefs['sendAbsences'] = v),
              ),
              _PrefToggle(
                label: 'Rappels de paiement',
                value: _prefs['sendPaymentReminders'] != false,
                onChanged: (bool v) =>
                    setState(() => _prefs['sendPaymentReminders'] = v),
              ),
              _PrefToggle(
                label: 'Communications / annonces',
                value: _prefs['sendCommunications'] != false,
                onChanged: (bool v) =>
                    setState(() => _prefs['sendCommunications'] = v),
              ),
              const SizedBox(height: 6),
              FilledButton.icon(
                style:
                    FilledButton.styleFrom(backgroundColor: HelmPalette.navySite),
                onPressed: _saving ? null : _savePrefs,
                icon: _saving
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.save_outlined, size: 16),
                label: const Text('Enregistrer les préférences',
                    style:
                        TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(height: 4),
              // ⭐ REPLI EMAIL (miroir web — messages non livrés → email).
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('Repli par email si WhatsApp indisponible',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                value: _emailFallback,
                activeColor: HelmPalette.navySite,
                onChanged: _busyEmailFallback ? null : _toggleEmailFallback,
              ),
            ],
          ),
        ),
        // ⭐ CATALOGUE DE PLANS + RECHARGE (abonnement FedaPay en ligne).
        if (_plans.isNotEmpty)
          HelmCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const SectionHeader(title: 'Plans WhatsApp & recharge'),
                Wrap(
                  spacing: 6,
                  children: <Widget>[
                    for (final String c in const <String>['MONTHLY', 'ANNUAL'])
                      ChoiceChip(
                        label: Text(c == 'MONTHLY' ? 'Mensuel' : 'Annuel',
                            style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800)),
                        selected: _planCycle == c,
                        onSelected: (bool v) => setState(() => _planCycle = c),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                ..._plans.map((Map<String, dynamic> p) {
                  final String name = '${p['name'] ?? p['label'] ?? p['code'] ?? 'Plan'}';
                  final dynamic price =
                      p['monthlyPrice'] ?? p['price'] ?? p['amount'] ?? '—';
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: HelmPalette.cloud,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: HelmPalette.borderLight),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(name,
                                  style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w900,
                                      color: HelmPalette.graphite900)),
                              Text('$price F CFA / ${_planCycle == 'ANNUAL' ? 'an' : 'mois'}',
                                  style: const TextStyle(
                                      fontSize: 10.5, color: HelmPalette.graphite500)),
                            ],
                          ),
                        ),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                              backgroundColor: HelmPalette.navySite,
                              padding: const EdgeInsets.symmetric(horizontal: 12)),
                          onPressed: _busyPay ? null : () => _payOnline(p),
                          icon: _busyPay
                              ? const SizedBox(
                                  width: 12,
                                  height: 12,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Colors.white))
                              : const Icon(Icons.payment_outlined, size: 14),
                          label: const Text('Souscrire',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                        ),
                      ],
                    ),
                  );
                }),
                const Text(
                  'Le paiement en ligne (FedaPay) active le plan immédiatement. '
                  'Recharge de crédits : type TOPUP — disponible sur demande.',
                  style: TextStyle(fontSize: 10, color: HelmPalette.graphite500, height: 1.4),
                ),
              ],
            ),
          ),
        // ⭐ MESSAGES BLOQUÉS — renvoi UNITAIRE (miroir web, un message à la
        //    fois ; l'ancien renvoi « en boucle » massif est remplacé).
        if (_blockedItems.isNotEmpty)
          HelmCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SectionHeader(
                    title: 'Messages bloqués (${_blockedItems.length})'),
                ..._blockedItems.take(10).map((Map<String, dynamic> m) {
                  final String id = '${m['id'] ?? ''}';
                  final String label =
                      '${m['recipient'] ?? m['phone'] ?? m['title'] ?? 'Message'}';
                  return Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: HelmPalette.cloud,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: HelmPalette.borderLight),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 11.5, color: HelmPalette.graphite900)),
                        ),
                        InkWell(
                          onTap: () => _resendOne(id),
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFF7ED),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFFFED7AA)),
                            ),
                            child: const Text('Renvoyer',
                                style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF9A3412))),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
        // ⭐ RÉPONSES WHATSAPP — BOÎTE DE RÉCEPTION (2026-12-21, miroir web
        //    Helm Connect) : les parents répondent aux messages de l'école ;
        //    chaque réponse est reçue dans l'application. Compteur de non-lus
        //    + ouverture de l'écran dédié (liste + fil + réponse 24 h).
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Expanded(child: SectionHeader(title: 'Réponses WhatsApp')),
                  if (_inboxUnread > 0)
                    Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: HelmPalette.emeraldDeep,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '$_inboxUnread non lu${_inboxUnread > 1 ? 's' : ''}',
                        style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                _inboxConversations > 0
                    ? '$_inboxConversations conversation${_inboxConversations > 1 ? 's' : ''} '
                        '— les réponses des parents aux messages de l\u2019école '
                        '(reçus, bulletins, notifications) arrivent ici.'
                    : 'Les réponses des parents aux messages envoyés par '
                        'l\u2019école (reçus, bulletins, notifications) '
                        'arriveront ici.',
                style: const TextStyle(
                    fontSize: 10, height: 1.45, color: HelmPalette.graphite700),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: TextButton.icon(
                  onPressed: () async {
                    // L'écran dédié recharge son propre état ; au retour on
                    // rafraîchit le compteur de l'onglet (miroir web).
                    await Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => const WhatsappInboxScreen(),
                    ));
                    _load();
                  },
                  icon: const Icon(Icons.forum_outlined, size: 15),
                  label: const Text(
                    'Ouvrir la boîte de réception',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    backgroundColor: HelmPalette.emeraldDeep,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
            ],
          ),
        ),
        // ⭐ NUMÉROS NON WHATSAPP (2026-12-21, miroir web §6-bis — avis Meta
        //    AI, registre 131026) : liste + déblocage MANUEL. Chaque envoi vers
        //    un numéro consigné est bloqué AVANT Meta → aucun crédit dépensé.
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SectionHeader(
                  title: _invalidTotal > 0
                      ? 'Numéros non WhatsApp ($_invalidTotal)'
                      : 'Numéros non WhatsApp'),
              Text(
                _invalidTotal > 0
                    ? '$_invalidTotal numéro${_invalidTotal > 1 ? 's' : ''} · '
                        '$_invalidLast30d actif${_invalidLast30d > 1 ? 's' : ''} sur 30 jours'
                    : 'Registre vide',
                style: const TextStyle(
                    fontSize: 10, color: HelmPalette.graphite500),
              ),
              const SizedBox(height: 6),
              const Text(
                'Numéros détectés hors WhatsApp : chaque envoi vers eux est '
                'bloqué avant Meta et aucun crédit n\u2019est dépensé (erreur '
                'Meta 131026 sinon facturée). Aucune nouvelle tentative '
                'automatique — corrigez le numéro dans la fiche du parent/élève '
                'ou demandez-lui d\u2019installer WhatsApp, puis débloquez-le ici.',
                style: TextStyle(
                    fontSize: 10, height: 1.45,
                    color: HelmPalette.graphite700),
              ),
              const SizedBox(height: 8),
              if (_invalidNumbers.isEmpty)
                const Text(
                  'Aucun numéro hors WhatsApp détecté — tous les numéros visés '
                  'par l\u2019école sont joignables.',
                  style: TextStyle(
                      fontSize: 10.5, color: HelmPalette.graphite500),
                )
              else
                ..._invalidNumbers.take(20).map(_buildInvalidRow),
            ],
          ),
        ),
        // ⭐ MODÈLES META (2026-12-21, miroir web) — catalogue des modèles
        //    WhatsApp Cloud de l'école : tout NOUVEAU modèle créé apparaît
        //    ici après « Synchroniser » (statut d'approbation Meta, catégorie,
        //    coût en crédits). Les envois mobiles l'utilisent automatiquement
        //    (le template est résolu côté API).
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Expanded(child: SectionHeader(title: 'Modèles Meta')),
                  InkWell(
                    onTap: _busySync ? null : _syncTemplates,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: HelmPalette.borderLight),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          if (_busySync)
                            const SizedBox(
                                width: 12,
                                height: 12,
                                child: CircularProgressIndicator(strokeWidth: 2))
                          else
                            const Icon(Icons.refresh, size: 13, color: HelmPalette.navy700),
                          const SizedBox(width: 5),
                          const Text('Synchroniser',
                              style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: HelmPalette.navy700)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              if (_templates.isEmpty)
                const Text(
                  'Cliquez sur Synchroniser pour charger les statuts '
                  'd\u2019approbation des modèles WhatsApp.',
                  style: TextStyle(
                      fontSize: 10.5, color: HelmPalette.graphite500),
                )
              else
                ..._templates.map(_buildTemplateRow),
            ],
          ),
        ),
        // ⭐ HISTORIQUE DE CONSOMMATION + PAIEMENTS/REÇUS (miroir web).
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // ⭐ 2026-12-21 — le bouton Sync quitte l'entête du journal :
              //    il vit désormais dans la carte « Modèles Meta » (miroir web).
              const SectionHeader(title: 'Journal d\'envoi WhatsApp'),
              if (_history.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('Aucun envoi récent.',
                      style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500)),
                )
              else
                ..._history.take(8).map((Map<String, dynamic> h) {
                  final String label =
                      '${h['recipient'] ?? h['phone'] ?? '—'} — ${h['template'] ?? h['title'] ?? 'Message'}';
                  final String status = '${h['status'] ?? ''}';
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 5),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 11, color: HelmPalette.graphite700)),
                        ),
                        Text(status.toUpperCase(),
                            style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                color: status.toUpperCase() == 'DELIVERED' ||
                                        status.toUpperCase() == 'SENT'
                                    ? const Color(0xFF047857)
                                    : status.toUpperCase() == 'FAILED'
                                        ? const Color(0xFFB91C1C)
                                        : HelmPalette.graphite500)),
                      ],
                    ),
                  );
                }),
              if (_payments.isNotEmpty) ...<Widget>[
                const Divider(height: 16),
                const Text('Paiements & reçus',
                    style: TextStyle(
                        fontSize: 11.5, fontWeight: FontWeight.w900, color: HelmPalette.graphite900)),
                const SizedBox(height: 4),
                ..._payments.take(5).map((Map<String, dynamic> pay) {
                  final String label =
                      '${pay['reference'] ?? pay['id'] ?? 'Paiement'} — ${pay['amount'] ?? '—'} F CFA (${pay['status'] ?? pay['paymentStatus'] ?? '—'})';
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(label,
                        style: TextStyle(
                            fontSize: 10.5, color: HelmPalette.graphite500)),
                  );
                }),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ONGLET 11 — FACTURATION (plan Helm, résumé, factures, changement de plan)
// ═══════════════════════════════════════════════════════════════════════════

/// Noms d'affichage du catalogue officiel — jamais le code interne
/// SEED/GROW/LEAD/NETWORK à l'école (comme le web, batch 208).
const Map<String, String> _kPlanDisplayNames = <String, String>{
  'SEED': 'Helm Essentiel',
  'GROW': 'Helm Croissance',
  'LEAD': 'Helm Performance',
  'NETWORK': 'Helm Institution',
};

String _planDisplayName(String? plan) {
  if (plan == null || plan.isEmpty) return 'N/A';
  final String upper = plan.toUpperCase();
  return _kPlanDisplayNames[upper] ?? plan;
}

class SettingsBillingTab extends ConsumerStatefulWidget {
  const SettingsBillingTab({super.key});

  @override
  ConsumerState<SettingsBillingTab> createState() =>
      _SettingsBillingTabState();
}

class _SettingsBillingTabState extends ConsumerState<SettingsBillingTab> {
  SettingsRepository? _repo;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  Map<String, dynamic>? _billing;
  Map<String, dynamic>? _summary;
  List<Map<String, dynamic>> _plans = const <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _invoices = const <Map<String, dynamic>>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    _repo ??= SettingsRepository(ref.read(apiClientProvider).dio);
    try {
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo!.billing(),
        _repo!.billingSummary(),
        _repo!.billingPlans(),
        _repo!.billingInvoices(limit: 10),
      ]);
      if (!mounted) return;
      setState(() {
        _billing = res[0] as Map<String, dynamic>?;
        _summary = res[1] as Map<String, dynamic>?;
        _plans = res[2] as List<Map<String, dynamic>>;
        _invoices = res[3] as List<Map<String, dynamic>>;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur de chargement : $e';
        });
      }
    }
  }

  Future<void> _changePlan(String planCode) async {
    setState(() => _saving = true);
    final bool ok = await _repo!.changePlan(planCode);
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Changement de plan demandé — ${_planDisplayName(planCode)}'
          : 'Erreur lors du changement de plan'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  Future<void> _toggleAutoRenew(bool v) async {
    setState(() => _saving = true);
    final bool ok =
        await _repo!.updateBilling(<String, dynamic>{'autoRenew': v});
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? (v ? 'Renouvellement automatique activé' : 'Renouvellement automatique désactivé')
          : 'Erreur lors de la mise à jour'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  /// ⭐ 2026-12-18 — parité web : cycle de facturation ÉDITABLE
  ///    (MONTHLY / ANNUAL — PUT /settings/billing).
  Future<void> _setBillingCycle(String cycle) async {
    if (_saving) return;
    setState(() => _saving = true);
    final bool ok = await _repo!.updateBilling(<String, dynamic>{'billingCycle': cycle});
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Cycle de facturation : ${cycle == 'ANNUAL' ? 'annuel' : 'mensuel'}'
          : 'Erreur lors de la mise à jour du cycle'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[const ShimmerBox(width: double.infinity, height: 260, radius: 16)],
      );
    }
    final String currentPlan =
        '${_billing?['plan'] ?? _billing?['planCode'] ?? _summary?['plan'] ?? ''}';
    return _TabScaffold(
      onRefresh: _load,
      children: <Widget>[
        // ── Plan actuel ──
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: HelmPalette.brandGradient,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Plan ${_planDisplayName(currentPlan.isEmpty ? null : currentPlan)}',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Cycle : ${_billing?['billingCycle'] ?? _summary?['billingCycle'] ?? '—'}'
                ' · Renouvellement auto : ${(_billing?['autoRenew'] == true) ? 'Oui' : 'Non'}',
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.white.withValues(alpha: 0.85),
                ),
              ),
              const SizedBox(height: 6),
              // ⭐ CYCLE ÉDITABLE (miroir web) — MONTHLY / ANNUAL.
              Row(
                children: <Widget>[
                  for (final MapEntry<String, String> c in const <String, String>{
                    'MONTHLY': 'Mensuel',
                    'ANNUAL': 'Annuel',
                  }.entries)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(c.value,
                            style: const TextStyle(
                                fontSize: 10.5, fontWeight: FontWeight.w800)),
                        selected:
                            ((_billing?['billingCycle'] ?? _summary?['billingCycle'] ?? 'MONTHLY')
                                    .toString()
                                    .toUpperCase() ==
                                c.key),
                        onSelected: _saving
                            ? null
                            : (_) => _setBillingCycle(c.key),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text(
                        'Renouvellement automatique',
                        style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white),
                      ),
                      value: _billing?['autoRenew'] == true,
                      activeColor: HelmPalette.goldSite,
                      onChanged: _saving ? null : _toggleAutoRenew,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Plans disponibles ──
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Changer de plan'),
              if (_plans.isEmpty)
                const EmptyState(
                    message: 'Catalogue indisponible.',
                    icon: Icons.credit_card_outlined)
              else
                ..._plans.map((Map<String, dynamic> p) {
                  final String code =
                      '${p['code'] ?? p['planCode'] ?? ''}';
                  final bool isCurrent = code.toUpperCase() == currentPlan.toUpperCase();
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: isCurrent
                          ? const Color(0xFFEFF6FF)
                          : HelmPalette.cloud,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isCurrent
                            ? const Color(0xFFBFDBFE)
                            : HelmPalette.borderLight,
                      ),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                _planDisplayName(code),
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w900,
                                  color: HelmPalette.graphite900,
                                ),
                              ),
                              if (p['price'] != null || p['monthlyPrice'] != null)
                                Text(
                                  '${p['price'] ?? p['monthlyPrice']} ${p['currency'] ?? 'FCFA'} / mois',
                                  style: const TextStyle(
                                      fontSize: 10.5,
                                      color: HelmPalette.graphite500),
                                ),
                              if (p['studentMin'] != null)
                                Text(
                                  '${p['studentMin']} à ${p['studentMax'] ?? '∞'} élèves',
                                  style: const TextStyle(
                                      fontSize: 10,
                                      color: HelmPalette.graphite500),
                                ),
                            ],
                          ),
                        ),
                        if (isCurrent)
                          const StatusBadge(
                              label: 'Plan actuel',
                              bg: HelmPalette.navy700,
                              fg: Colors.white)
                        else
                          _MiniBtn(
                            label: 'Choisir',
                            icon: Icons.swap_horiz_outlined,
                            onTap: () => _changePlan(code),
                          ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Factures ──
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Factures récentes'),
              if (_invoices.isEmpty)
                const EmptyState(
                    message: 'Aucune facture enregistrée.',
                    icon: Icons.receipt_long_outlined)
              else
                ..._invoices.map((Map<String, dynamic> inv) {
                  final String status =
                      '${inv['status'] ?? '—'}';
                  final Color statusColor = status.toUpperCase() == 'PAID'
                      ? const Color(0xFF047857)
                      : status.toUpperCase() == 'PENDING'
                          ? const Color(0xFFB45309)
                          : HelmPalette.graphite500;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: HelmPalette.cloud,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: HelmPalette.borderLight),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                '${inv['number'] ?? inv['invoiceNumber'] ?? inv['id'] ?? 'Facture'}',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: HelmPalette.graphite900,
                                ),
                              ),
                              Text(
                                '${'${inv['createdAt'] ?? inv['issuedAt'] ?? inv['date'] ?? ''}'.split('T').first}'
                                ' · ${inv['amount'] ?? inv['total'] ?? '—'} ${inv['currency'] ?? 'FCFA'}',
                                style: const TextStyle(
                                    fontSize: 10,
                                    color: HelmPalette.graphite500),
                              ),
                            ],
                          ),
                        ),
                        StatusBadge(
                          label: status,
                          bg: statusColor.withValues(alpha: 0.12),
                          fg: statusColor,
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Widgets locaux partagés (métier).
// ═══════════════════════════════════════════════════════════════════════════

class _TabScaffold extends StatelessWidget {
  const _TabScaffold({required this.children, this.onRefresh});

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

class _PrefToggle extends StatelessWidget {
  const _PrefToggle({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                color: HelmPalette.graphite700,
                height: 1.35,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Switch(value: value, activeColor: const Color(0xFF128C7E), onChanged: onChanged),
        ],
      ),
    );
  }
}

class _FieldCompact extends StatelessWidget {
  const _FieldCompact({
    required this.label,
    required this.controller,
    this.hint,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: HelmPalette.graphite700,
            ),
          ),
          const SizedBox(height: 4),
          TextFormField(
            controller: controller,
            style: const TextStyle(fontSize: 12.5),
            decoration: InputDecoration(hintText: hint, isDense: true),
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
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 13, color: color),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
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
