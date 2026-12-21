import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/auth/biometric_auth_service.dart';
import '../../core/constants/api_constants.dart';
import '../../core/models/models.dart';
import '../../core/storage/session_store.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import '../../shared/widgets/otp_boxes.dart';
import '../portal/portal_screen.dart';
import 'test_credentials.dart';

/// Écran de connexion — transposé de `LoginPage.tsx` (web) :
///  • branding de l'école sélectionnée (logo, nom) ;
///  • 3 onglets : École / Enseignant / Parent / Élève ;
///  • identifiant = email OU matricule (résolu côté serveur) ;
///  • mémorisation de l'identifiant par établissement ;
///  • 2FA TOTP si `requires2fa`.
class LoginScreen extends ConsumerStatefulWidget {
  // ⭐ 2026-12-16 — FIX (retour direction) : depuis « Accéder à votre portail »,
  //    cliquer Enseignant ou Parent doit arriver DIRECTEMENT sur la page de
  //    login correspondante (plus l'onglet École présélectionné qu'il fallait
  //    re-cliquer). Le portail demandé est passé par la route (/login?portal=…).
  const LoginScreen({super.key, this.initialPortal});

  /// Onglet présélectionné (portail choisi à l'étape précédente).
  final PortalType? initialPortal;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

/// Désambiguïsation du paramètre de route ?portal=… → onglet (valeur
/// inconnue / absente → École, comme avant).
PortalType? portalTypeFromName(String? name) {
  for (final PortalType t in PortalType.values) {
    if (t.name == name) return t;
  }
  return null;
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  PortalType _tab = PortalType.school;
  bool _loading = false;

  bool _googleLoading = false;
  bool _obscure = true;
  bool _remember = true;
  String? _error;
  String? _googleInfo;

  PublicSchool? _school;
  final TextEditingController _identifier = TextEditingController();
  final TextEditingController _password = TextEditingController();

  // ── Tenant de test Academia Helm — panneau d'identifiants de test ──
  //    Port du comportement web LoginPage.tsx : dès que l'utilisateur touche
  //    un champ de saisie (identifiant OU mot de passe), le panneau « Comptes
  //    de test » apparaît — UNIQUEMENT sur le tenant de test ; aucune vraie
  //    école ne l'affiche jamais (isTestCredentialsTenant, correspondance
  //    stricte sur mots entiers).
  bool _showTestPanel = false;
  final FocusNode _identifierFocus = FocusNode();
  final FocusNode _passwordFocus = FocusNode();

  // ── ⭐ 2026-12-19 — CONNEXION BIOMÉTRIQUE ──
  //    _biomReady : identifiants mémorisés + biométrie disponible et
  //    enregistrée sur CE téléphone → bouton de déverrouillage visible et
  //    prompt automatique une fois à l'ouverture de l'écran.
  bool _biomReady = false;
  BiometricKind _biomKind = BiometricKind.unknown;
  bool _biomPrompting = false;
  bool _biomAutoPromptDone = false;

  bool get _testTenantDetected {
    final PublicSchool? s = _school;
    return isTestCredentialsTenant(s?.effectiveSlug) ||
        isTestCredentialsTenant(s?.id) ||
        isTestCredentialsTenant(s?.name);
  }

  void _onFieldFocus() {
    if (_testTenantDetected && !_showTestPanel) {
      setState(() => _showTestPanel = true);
    }
  }

  /// Remplit le formulaire depuis un compte de test (port de
  /// `handleUseTestAccount` web : identifiant + mot de passe pour École /
  /// Enseignant ; pour Parent, identifiant SEUL — le parent saisit son mot
  /// de passe reçu par SMS/email).
  void _useTestAccount(TestAccount account) {
    _identifier.text = account.identifier;
    if (account.portal != TestCredentialPortal.parent) {
      _password.text = account.password;
    }
    setState(() {});
  }

  TestCredentialPortal get _portalForTab {
    switch (_tab) {
      case PortalType.teacher:
        return TestCredentialPortal.teacher;
      case PortalType.parent:
        return TestCredentialPortal.parent;
      default:
        return TestCredentialPortal.school;
    }
  }

  @override
  void initState() {
    super.initState();
    // ⭐ 2026-12-16 — onglet présélectionné depuis le portail choisi
    //    (Enseignant → connexion enseignant, Parent → connexion parent).
    _tab = widget.initialPortal ?? PortalType.school;
    _identifierFocus.addListener(_onFieldFocus);
    _passwordFocus.addListener(_onFieldFocus);
    _loadSchool();
    // ⭐ 2026-12-19 — biométrie : bouton de déverrouillage + prompt
    //    automatique unique si des identifiants sont mémorisés.
    _initBiometric();
  }

  // ── ⭐ 2026-12-19 — CONNEXION BIOMÉTRIQUE ──────────────────────────────
  String get _biomActionLabel {
    switch (_biomKind) {
      case BiometricKind.face:
        return 'Se connecter avec la reconnaissance faciale';
      case BiometricKind.fingerprint:
        return "Se connecter avec l'empreinte digitale";
      case BiometricKind.iris:
        return "Se connecter avec la reconnaissance d'iris";
      case BiometricKind.unknown:
        return 'Se connecter avec la biométrie';
    }
  }

  IconData get _biomIcon {
    switch (_biomKind) {
      case BiometricKind.face:
        return Icons.face_outlined;
      case BiometricKind.iris:
        return Icons.visibility_outlined;
      case BiometricKind.fingerprint:
      case BiometricKind.unknown:
        return Icons.fingerprint;
    }
  }

  String get _biomReason =>
      'Confirmez votre ${biometricLabel(_biomKind)} pour vous connecter à Academia Helm.';

  /// Charge l'état biométrique de l'écran : identifiants mémorisés sur ce
  /// téléphone + biométrie réellement disponible/enregistrée dans l'OS
  /// (changement d'appareil, empreintes effacées → bouton masqué). Si tout
  /// est prêt, le prompt système est proposé AUTOMATIQUEMENT une seule fois
  /// — l'utilisateur annule et reste sur le formulaire classique.
  Future<void> _initBiometric() async {
    final SessionStore store = ref.read(sessionStoreProvider);
    final BiometricAuthService bio = ref.read(biometricServiceProvider);
    if (!await store.biometricEnabled()) return;
    if (!await bio.canUse() || !await bio.hasEnrolledBiometrics()) return;
    final BiometricKind kind = await bio.kind();
    if (!mounted) return;
    setState(() {
      _biomReady = true;
      _biomKind = kind;
    });
    if (_biomAutoPromptDone) return;
    _biomAutoPromptDone = true;
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (mounted && _biomReady && !_loading) {
      _biometricUnlock();
    }
  }

  /// Déverrouillage biométrique : vérification système puis rejeu des
  /// identifiants chiffrés sur le MÊME endpoint /auth/login qu'une saisie
  /// manuelle (le serveur reste l'autorité — la biométrie ne fait que
  /// remplacer la ressaisie).
  Future<void> _biometricUnlock() async {
    if (_biomPrompting || _loading) return;
    setState(() => _biomPrompting = true);
    try {
      final BiometricAuthService bio = ref.read(biometricServiceProvider);
      // ⭐ 2026-12-21 — message d'erreur TRADUIT par code local_auth (famille
      //    « erreur de PIN » : verrouillage biométrique, PIN absent, enrôlement
      //    disparu…). L'annulation reste silencieuse (error = null).
      final ({bool ok, String? error}) res =
          await bio.authenticateWithMessage(_biomReason);
      if (!res.ok || !mounted) {
        if (res.error != null && mounted) {
          setState(() => _error = res.error!);
        }
        return; // annulé / échec → formulaire classique
      }
      final SessionStore store = ref.read(sessionStoreProvider);
      final ({String identifier, String password, String tenantId, String portalType})? creds =
          await store.readBiometricCredentials();
      if (creds == null || !mounted) {
        setState(() => _biomReady = false);
        return;
      }
      setState(() => _loading = true);
      _identifier.text = creds.identifier;
      await store.setRememberEmail(true);
      if (creds.identifier.contains('@')) {
        await store.saveLastEmail(creds.identifier);
      }
      final LoginOutcome outcome = await ref
          .read(authControllerProvider.notifier)
          .login(
            identifier: creds.identifier,
            password: creds.password,
            tenantId: creds.tenantId.isNotEmpty ? creds.tenantId : (_school?.id ?? ''),
            portalType: creds.portalType,
          );
      if (!mounted) return;
      switch (outcome) {
        case LoginOutcome.success:
          // Le routeur redirige automatiquement vers le shell du rôle.
          break;
        case LoginOutcome.twoFactorRequired:
          context.push('/two-factor');
          break;
        case LoginOutcome.failure:
          // Identifiants mémorisés devenus INVALIDES (mot de passe changé,
          // compte supprimé/suspendu) → purge immédiate : pas de boucle
          // d'échec à chaque déverrouillage. Une panne RÉSEAU ne purge PAS.
          final String err =
              ref.read(authControllerProvider).lastError ?? '';
          final String low = err.toLowerCase();
          final bool invalidCredentials = low.contains('identifiant') ||
              low.contains('mot de passe') ||
              low.contains('incorrect') ||
              low.contains('invalide') ||
              low.contains('introuvable');
          if (invalidCredentials) {
            await store.clearBiometricCredentials();
            _biomReady = false;
          }
          setState(() => _error = err.isEmpty
              ? 'Déverrouillage biométrique impossible — connectez-vous avec vos identifiants.'
              : err);
          break;
      }
    } finally {
      if (mounted) {
        setState(() {
          _biomPrompting = false;
          _loading = false;
        });
      }
    }
  }

  /// Après UNE connexion manuelle réussie :
  ///   • biométrie déjà active → les identifiants de CE compte remplacent
  ///     les mémorisés (dernier compte connecté = compte déverrouillé) ;
  ///   • biométrie inactive, jamais refusée et matériel présent →
  ///     PROPOSITION D'ACTIVATION (consigne direction : à la première
  ///     connexion, l'app demande l'empreinte / le visage).
  Future<void> _afterSuccessfulLoginBiometric() async {
    final SessionStore store = ref.read(sessionStoreProvider);
    final BiometricAuthService bio = ref.read(biometricServiceProvider);
    if (!await bio.canUse()) return;
    final String identifier = _identifier.text.trim();
    final String password = _password.text;
    final String tenantId = _school?.id ?? '';
    final String portalType = _tab.apiValue;
    if (await store.biometricEnabled()) {
      await store.saveBiometricCredentials(
        identifier: identifier,
        password: password,
        tenantId: tenantId,
        portalType: portalType,
      );
      return;
    }
    if (await store.biometricDeclined()) return;
    if (!await bio.hasEnrolledBiometrics()) return;
    if (!mounted) return;
    final BiometricKind kind = await bio.kind();
    if (!mounted) return;
    setState(() => _biomKind = kind); // libellé précis du prompt d'activation
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
            20, 20, 20, 20 + MediaQuery.of(ctx).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: HelmPalette.navySite.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    switch (kind) {
                      BiometricKind.face => Icons.face_outlined,
                      BiometricKind.iris => Icons.visibility_outlined,
                      _ => Icons.fingerprint,
                    },
                    size: 26,
                    color: HelmPalette.navySite,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Connexion biométrique',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navy900,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'Activer la connexion avec votre ${biometricLabel(kind)} sur ce téléphone ? '
                  'Aux prochaines connexions, vous ouvrez votre session '
                  'd\'un simple geste — sans ressaisir vos identifiants ni '
                  'votre mot de passe.',
              style: const TextStyle(
                fontSize: 12.5,
                color: HelmPalette.graphite700,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Vos identifiants restent chiffrés dans le coffre sécurisé de '
                  'cet appareil et ne sont débloqués qu\'après une '
                  'vérification biométrique réussie.',
              style: TextStyle(
                fontSize: 10.5,
                color: HelmPalette.graphite500.withValues(alpha: 0.9),
                height: 1.4,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      // Plus jamais de proposition sur ce téléphone —
                      // réactivation possible depuis « Mon profil ».
                      store.setBiometricDeclined(true);
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: HelmPalette.graphite700,
                      side: const BorderSide(color: HelmPalette.borderInput),
                      minimumSize: const Size.fromHeight(46),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    child: const Text(
                      'Plus tard',
                      style: TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GradientButton(
                    label: 'Activer',
                    icon: Icons.enhanced_encryption_outlined,
                    height: 46,
                    onPressed: () async {
                      Navigator.of(ctx).pop();
                      await _activateBiometric(
                        identifier: identifier,
                        password: password,
                        tenantId: tenantId,
                        portalType: portalType,
                      );
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Activation : vérification biométrique RÉELLE du propriétaire de
  /// l'appareil, puis chiffrement des identifiants de la session qui vient
  /// de réussir. « Plus tard » ou annulation → aucune donnée stockée.
  Future<void> _activateBiometric({
    required String identifier,
    required String password,
    required String tenantId,
    required String portalType,
  }) async {
    final SessionStore store = ref.read(sessionStoreProvider);
    final BiometricAuthService bio = ref.read(biometricServiceProvider);
    // ⭐ 2026-12-21 — erreur local_auth traduite en français clair.
    final ({bool ok, String? error}) res = await bio.authenticateWithMessage(
        'Confirmez votre ${biometricLabel(_biomKind)} pour activer la connexion biométrique.');
    if (!res.ok) {
      if (!mounted) return;
      if (res.error != null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(res.error!),
          backgroundColor: const Color(0xFFB91C1C),
        ));
      }
      return; // annulé → rien n'est stocké, on ne représentera pas
    }
    await store.saveBiometricCredentials(
      identifier: identifier,
      password: password,
      tenantId: tenantId,
      portalType: portalType,
    );
    if (!mounted) return;
    final BiometricKind kind = await bio.kind();
    if (!mounted) return;
    setState(() {
      _biomReady = true;
      _biomKind = kind;
    });
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text(
          'Connexion biométrique activée — prochaine connexion sans mot de passe.'),
      backgroundColor: Color(0xFF0F766E),
    ));
  }

  Future<void> _loadSchool() async {
    final SessionStore store = ref.read(sessionStoreProvider);
    final PublicSchool? school = await store.readSelectedSchool();
    if (!mounted) return;
    setState(() => _school = school);
    final String? lastEmail = await store.readLastEmail();
    if (!mounted) return;
    if (lastEmail != null && lastEmail.isNotEmpty) {
      _identifier.text = lastEmail;
    }
    setState(() {});
    if (school != null && school.effectiveSlug.isNotEmpty) {
      _loadTenantColors(school.effectiveSlug);
    }
  }

  /// Couleurs officielles du tenant (même mécanique que
  /// `useSchoolBranding` web) — adapte le thème de toute l'app.
  ///
  /// ⭐ FIX 2026-12-11 : l'ancien endpoint `/public/schools/by-subdomain/:slug`
  ///    N'EXISTE PAS dans l'API NestJS (404 systématique → branding jamais
  ///    chargé, nom/couleurs jamais récupérés). L'endpoint public réel est
  ///    `/tenants/by-subdomain/:subdomain` — mêmes données que le web, avec
  ///    les couleurs dans `schools.primaryColor` / `schools.secondaryColor`.
  Future<void> _loadTenantColors(String slug) async {
    try {
      final dynamic res = await ref
          .read(apiClientProvider)
          .dio
          .get<dynamic>('${ApiConstants.tenantLogoPath}/by-subdomain/$slug');
      if (res.data is! Map<String, dynamic>) return;
      final Map<String, dynamic> data = res.data as Map<String, dynamic>;
      final Map<String, dynamic> school = data['schools'] is Map<String, dynamic>
          ? data['schools'] as Map<String, dynamic>
          : const <String, dynamic>{};
      ref.read(tenantBrandingProvider.notifier).state = TenantBranding(
        name: (data['name'] ?? data['schoolName'] ?? _school?.name ?? '').toString(),
        slug: (data['slug'] ?? slug).toString(),
        logoUrl: (data['logoUrl'] ?? school['logo'])?.toString(),
        primary: HelmPalette.parseHex(
            school['primaryColor']?.toString(), HelmPalette.navy800),
        secondary: HelmPalette.parseHex(
            school['secondaryColor']?.toString(), HelmPalette.gold500),
        city: school['city']?.toString() ?? data['city']?.toString(),
        schoolType: school['schoolType']?.toString(),
      );
    } catch (_) {
      // Branding indisponible : on garde la palette officielle.
    }
  }

  bool get _isEmailLike => _identifier.text.contains('@');

  String? _validate() {
    final String id = _identifier.text.trim();
    final String pwd = _password.text;
    if (id.isEmpty) {
      return _tab == PortalType.teacher
          ? 'Saisissez votre matricule enseignant.'
          : 'Saisissez votre identifiant.';
    }
    if (_isEmailLike && !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(id)) {
      return "Format d'email invalide.";
    }
    if (pwd.isEmpty) {
      if (_tab == PortalType.parent) {
        return 'Mot de passe requis — utilisez celui reçu par SMS ou email.';
      }
      return 'Saisissez votre mot de passe.';
    }
    return null;
  }

  Future<void> _submit() async {
    final String? validationError = _validate();
    if (validationError != null) {
      setState(() => _error = validationError);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _googleInfo = null;
    });

    final SessionStore store = ref.read(sessionStoreProvider);
    await store.setRememberEmail(_remember);
    if (_remember) {
      await store.saveLastEmail(_identifier.text.trim());
    }

    final LoginOutcome outcome = await ref.read(authControllerProvider.notifier).login(
          identifier: _identifier.text.trim(),
          password: _password.text,
          tenantId: _school?.id ?? '',
          portalType: _tab.apiValue,
        );

    if (!mounted) return;
    setState(() => _loading = false);

    switch (outcome) {
      case LoginOutcome.success:
        // ⭐ 2026-12-19 — biométrie : activation proposée à la PREMIÈRE
        //    connexion réussie / mise à jour silencieuse des identifiants
        //    mémorisés aux suivantes (aucun blocage — feu de fond).
        _afterSuccessfulLoginBiometric();
        // Le routeur redirige automatiquement vers le shell du rôle.
        break;
      case LoginOutcome.twoFactorRequired:
        context.push('/two-factor');
        break;
      case LoginOutcome.failure:
        setState(() => _error =
            ref.read(authControllerProvider).lastError ?? 'Une erreur est survenue.');
        break;
    }
  }

  /// Connexion Google (portail ÉCOLE — même workflow que le web) :
  /// 1. init (web BFF, state signé mobile) → 2. navigateur système
  /// (consentement Google) → 3. deep link academiahelm://google-callback
  /// (géré par AcademiaHelmApp) → 4. écran OTP Google → session SCHOOL.
  Future<void> _startGoogleFlow() async {
    final PublicSchool? school = _school;
    if (school == null ||
        (school.effectiveSlug.isEmpty && school.id.isEmpty)) {
      setState(() =>
          _error = 'Sélectionnez d\'abord votre établissement pour utiliser Google.');
      return;
    }
    setState(() {
      _googleLoading = true;
      _error = null;
      _googleInfo = null;
    });
    final String? authUrl = await ref
        .read(authControllerProvider.notifier)
        .startGoogleLogin(
          tenantSlug: school.effectiveSlug.isNotEmpty
              ? school.effectiveSlug
              : school.id,
          schoolName: school.name,
        );
    if (!mounted) return;
    if (authUrl == null) {
      setState(() {
        _googleLoading = false;
        _error = ref.read(authControllerProvider).lastError ??
            'Connexion Google indisponible. Réessayez.';
      });
      return;
    }
    try {
      final bool ok = await launchUrl(
        Uri.parse(authUrl),
        mode: LaunchMode.externalApplication,
      );
      if (!ok) throw Exception('launch refused');
      if (!mounted) return;
      setState(() {
        _googleLoading = false;
        _googleInfo =
            'Terminez la connexion Google dans le navigateur — un code vous '
            'sera envoyé par email et l\'application reviendra '
            'automatiquement à l\'étape de vérification.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _googleLoading = false;
        _error = 'Impossible d\'ouvrir le navigateur pour la connexion Google.';
      });
    }
  }

  @override
  void dispose() {
    _identifierFocus.removeListener(_onFieldFocus);
    _passwordFocus.removeListener(_onFieldFocus);
    _identifierFocus.dispose();
    _passwordFocus.dispose();
    _identifier.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(gradient: HelmPalette.loginBackdrop),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // ── Retour au portail ──
                Row(
                  children: <Widget>[
                    IconButton(
                      onPressed: () => context.go('/portal'),
                      icon: const Icon(Icons.arrow_back, size: 20),
                      color: HelmPalette.graphite700,
                    ),
                    const Spacer(),
                    const HelmLogo(size: 34),
                    const SizedBox(width: 10),
                    RichText(
                      textScaler: const TextScaler.linear(0.85),
                      text: TextSpan(
                        children: <InlineSpan>[
                          TextSpan(
                            text: 'Academia ',
                            style: TextStyle(
                              color: Colors.black.withValues(alpha: 0.75),
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                          ),
                          const TextSpan(
                            text: 'Helm',
                            style: TextStyle(
                              color: HelmPalette.gold600,
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // ── Carte héro école (dégradé 155° navy→blue) ──
                // ⭐ Illustration professionnelle intégrée (2026-12-10) :
                //    scène éducative flat vector en carte blanche arrondie
                //    posée sur le dégradé navy — contraste de marque +
                //    entrée animée fondu-glissé.
                FadeSlideIn(
                  delay: const Duration(milliseconds: 40),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      gradient: HelmPalette.heroCardGradient,
                      borderRadius: BorderRadius.circular(18),
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: HelmPalette.navySite.withValues(alpha: 0.30),
                          blurRadius: 22,
                          offset: const Offset(0, 10),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            // ⭐ 2026-12-11 — VRAI LOGO DE L'ÉCOLE (retour
                            //    direction : « à gauche du nom de l'école, il
                            //    faut que le logo soit récupéré ») :
                            //    SchoolLogoAvatar résout désormais l'endpoint
                            //    public /tenants/:id/logo quand la liste
                            //    publique ne fournit pas logoUrl.
                            SchoolLogoAvatar(
                              logoUrl: _school?.logoUrl,
                              tenantId: _school?.id,
                              size: 52,
                              radius: 14,
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    _school?.name ?? 'Academia Helm',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 16.5,
                                      fontWeight: FontWeight.w800,
                                      height: 1.2,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    (_school?.city != null && _school!.city!.isNotEmpty)
                                        ? '${_school!.city!}${_school!.typeLabel.isNotEmpty ? ' · ${_school!.typeLabel}' : ''}'
                                        : 'Plateforme de pilotage éducatif',
                                    style: TextStyle(
                                      color: Colors.white.withValues(alpha: 0.72),
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        // ⭐ 2026-12-11 — ILLUSTRATION DÉDIÉE AU PORTAIL ACTIF
                        //    (retour direction : « l'image illustrative doit
                        //    correspondre au portail école / enseignant /
                        //    parent, exactement comme les icônes de la page
                        //    accéder à votre portail »). Mêmes avatars flat
                        //    vector que les cartes portail, transition fondu +
                        //    glissement à chaque bascule d'onglet.
                        Center(
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 240),
                            switchInCurve: Curves.easeOut,
                            switchOutCurve: Curves.easeIn,
                            transitionBuilder:
                                (Widget child, Animation<double> animation) =>
                                    FadeTransition(
                              opacity: animation,
                              child: SlideTransition(
                                position: Tween<Offset>(
                                  begin: const Offset(0, 0.05),
                                  end: Offset.zero,
                                ).animate(animation),
                                child: child,
                              ),
                            ),
                            child: PortalAvatar(
                              key: ValueKey<PortalType>(_tab),
                              asset: _tab.avatarAsset,
                              size: 108,
                              radius: 20,
                              highlight: true,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Center(
                          child: Text(
                            'Portail ${_tab.title} — ${_tab.description}',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.78),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),

                // ── Onglets de portail ──
                _buildTabs(),
                const SizedBox(height: 14),

                // ── Formulaire ──
                FadeSlideIn(
                  child: Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.10)),
                      boxShadow: HelmPalette.cardShadow,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          _tab == PortalType.teacher
                              ? 'Connexion enseignant'
                              : _tab == PortalType.parent
                                  ? 'Connexion parent / élève'
                                  : 'Connexion école',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.navy900,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _tab == PortalType.parent
                              ? 'Identifiant et mot de passe communiqués par l\'établissement.'
                              : 'Utilisez vos identifiants fournis par l\'établissement.',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: HelmPalette.graphite500.withValues(alpha: 0.95),
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Identifiant
                        Text(
                          _tab == PortalType.teacher
                              ? 'Matricule enseignant'
                              : _tab == PortalType.parent
                                  ? 'Téléphone ou email'
                                  : 'Email ou matricule',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: HelmPalette.graphite700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _identifier,
                          focusNode: _identifierFocus,
                          keyboardType: _tab == PortalType.teacher
                              ? TextInputType.text
                              : TextInputType.emailAddress,
                          textInputAction: TextInputAction.next,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            hintText: _tab == PortalType.teacher
                                ? 'ECOLE-26-00001'
                                : _tab == PortalType.parent
                                    ? 'parent@exemple.com ou +229 90 00 00 00'
                                    : 'votre@email.com',
                            prefixIcon: Icon(
                              _tab == PortalType.teacher
                                  ? Icons.badge_outlined
                                  : Icons.alternate_email,
                              size: 19,
                              color: HelmPalette.navySite,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide:
                                  const BorderSide(color: HelmPalette.borderInput),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide:
                                  const BorderSide(color: HelmPalette.borderInput),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(
                                  color: HelmPalette.navySite, width: 1.7),
                            ),
                            contentPadding:
                                const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Mot de passe
                        const Text(
                          'Mot de passe',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: HelmPalette.graphite700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _password,
                          focusNode: _passwordFocus,
                          obscureText: _obscure,
                          onSubmitted: (_) => _submit(),
                          decoration: InputDecoration(
                            hintText: '••••••••',
                            prefixIcon: const Icon(Icons.lock_outline,
                                size: 19, color: HelmPalette.navySite),
                            suffixIcon: IconButton(
                              onPressed: () => setState(() => _obscure = !_obscure),
                              icon: Icon(
                                _obscure ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                                size: 19,
                                color: HelmPalette.graphite500,
                              ),
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide:
                                  const BorderSide(color: HelmPalette.borderInput),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide:
                                  const BorderSide(color: HelmPalette.borderInput),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(
                                  color: HelmPalette.navySite, width: 1.7),
                            ),
                            contentPadding:
                                const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                          ),
                        ),

                        // ── Panneau « Comptes de test » — tenant Academia
                        //    Helm UNIQUEMENT (même comportement que la modal
                        //    web TestCredentialsModal : apparaît dès qu'un
                        //    champ prend le focus). ──
                        if (_testTenantDetected && _showTestPanel) ...<Widget>[
                          const SizedBox(height: 12),
                          _TestAccountsPanel(
                            portal: _portalForTab,
                            onUse: _useTestAccount,
                            onClose: () => setState(() => _showTestPanel = false),
                          ),
                        ],
                        const SizedBox(height: 8),

                        // Mémoriser + mot de passe oublié
                        Row(
                          children: <Widget>[
                            SizedBox(
                              width: 22,
                              height: 22,
                              child: Checkbox(
                                value: _remember,
                                activeColor: HelmPalette.navySite,
                                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                onChanged: (bool? v) =>
                                    setState(() => _remember = v ?? false),
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Expanded(
                              child: Text(
                                'Mémoriser mon identifiant',
                                style: TextStyle(
                                    fontSize: 12, color: HelmPalette.graphite700),
                              ),
                            ),
                            TextButton(
                              onPressed: () => context.push('/forgot-password'),
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 6),
                                minimumSize: const Size(40, 36),
                              ),
                              child: const Text(
                                'Mot de passe oublié ?',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: HelmPalette.navy700,
                                ),
                              ),
                            ),
                          ],
                        ),

                        // Erreur
                        if (_error != null) ...<Widget>[
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(11),
                            decoration: BoxDecoration(
                              color: HelmPalette.crimson500.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                  color: HelmPalette.crimson500.withValues(alpha: 0.25)),
                            ),
                            child: Row(
                              children: <Widget>[
                                const Icon(Icons.error_outline,
                                    color: HelmPalette.crimson500, size: 17),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _error!,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: HelmPalette.crimson600,
                                      height: 1.3,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),

                        GradientButton(
                          label: 'Se connecter',
                          onPressed: _submit,
                          loading: _loading,
                          height: 50,
                        ),

                        // ── ⭐ 2026-12-19 — CONNEXION BIOMÉTRIQUE :
                        //    déverrouillage sans identifiants sur CE
                        //    téléphone (bouton visible uniquement si des
                        //    identifiants mémorisés existent ET que la
                        //    biométrie est disponible dans l'OS). ──
                        if (_biomReady) ...<Widget>[
                          const SizedBox(height: 14),
                          OutlinedButton.icon(
                            onPressed:
                                _biomPrompting ? null : _biometricUnlock,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: HelmPalette.navy700,
                              backgroundColor:
                                  HelmPalette.navySite.withValues(alpha: 0.04),
                              side: BorderSide(
                                color:
                                    HelmPalette.navySite.withValues(alpha: 0.45),
                                width: 1.4,
                              ),
                              minimumSize: const Size.fromHeight(48),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            icon: _biomPrompting
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  )
                                : Icon(_biomIcon, size: 21),
                            label: Text(
                              _biomActionLabel,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],

                        // ── Connexion Google — portail École uniquement
                        //    (même règle que le web : bouton visible sur
                        //    l'onglet École) ──
                        if (_tab == PortalType.school) ...<Widget>[
                          const SizedBox(height: 16),
                          Row(
                            children: <Widget>[
                              const Expanded(
                                child: Divider(
                                  color: HelmPalette.borderLight,
                                  thickness: 1,
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10),
                                child: Text(
                                  'ou',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: HelmPalette.graphite500
                                        .withValues(alpha: 0.8),
                                  ),
                                ),
                              ),
                              const Expanded(
                                child: Divider(
                                  color: HelmPalette.borderLight,
                                  thickness: 1,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          // Bouton « Continuer avec Google » — identique au
                          // web : fond blanc, bordure, glyphe G multicolore.
                          SizedBox(
                            width: double.infinity,
                            height: 50,
                            child: OutlinedButton.icon(
                              onPressed: _googleLoading ? null : _startGoogleFlow,
                              icon: _googleLoading
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2),
                                    )
                                  : const GoogleGlyph(size: 19),
                              label: const Text(
                                'Continuer avec Google',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: HelmPalette.graphite700,
                                ),
                              ),
                              style: OutlinedButton.styleFrom(
                                backgroundColor: Colors.white,
                                side: BorderSide(
                                  color: HelmPalette.borderInput,
                                  width: 1.2,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                            ),
                          ),
                          if (_googleInfo != null) ...<Widget>[
                            const SizedBox(height: 12),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(11),
                              decoration: BoxDecoration(
                                color: HelmPalette.emerald.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color:
                                      HelmPalette.emerald.withValues(alpha: 0.3),
                                ),
                              ),
                              child: Row(
                                children: <Widget>[
                                  const Icon(Icons.open_in_browser,
                                      color: HelmPalette.emeraldDeep, size: 17),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      _googleInfo!,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: HelmPalette.emeraldDeep,
                                        height: 1.35,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Center(
                  child: Text(
                    'Session sécurisée — vos identifiants restent sur votre appareil.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: HelmPalette.graphite500.withValues(alpha: 0.7),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      )
          ),
        ),
    );
  }

  Widget _buildTabs() {
    final List<PortalType> tabs = <PortalType>[
      PortalType.school,
      PortalType.teacher,
      PortalType.parent,
    ];
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.10)),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Row(
        children: tabs
            .map((PortalType t) => _TabChip(
                  label: t == PortalType.parent ? 'Parent' : t.title,
                  icon: t.icon,
                  active: _tab == t,
                  onTap: () => setState(() => _tab = t),
                ))
            .toList(),
      ),
    );
  }
}

class _TabChip extends StatelessWidget {
  const _TabChip({
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          height: 44,
          decoration: BoxDecoration(
            gradient: active ? HelmPalette.brandGradient : null,
            color: active ? null : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                icon,
                size: 15,
                color: active ? Colors.white : HelmPalette.graphite500,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active ? Colors.white : HelmPalette.graphite500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Panneau « Comptes de test » — reproduction mobile de
/// `TestCredentialsModal.tsx` : liste des comptes du portail courant avec
/// identifiant + mot de passe, bouton « Utiliser » qui pré-remplit le
/// formulaire. Apparaît UNIQUEMENT sur le tenant de test Academia Helm.
class _TestAccountsPanel extends StatelessWidget {
  const _TestAccountsPanel({
    required this.portal,
    required this.onUse,
    required this.onClose,
  });

  final TestCredentialPortal portal;
  final ValueChanged<TestAccount> onUse;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final List<TestAccount> accounts = getTestAccounts(portal);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: HelmPalette.gold500.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.gold500.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(Icons.science_outlined,
                  size: 15, color: HelmPalette.gold600),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Comptes de test — Academia Helm',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
              ),
              GestureDetector(
                onTap: onClose,
                child: const Icon(Icons.close, size: 15,
                    color: HelmPalette.graphite500),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            'École de test — touchez « Utiliser » pour remplir le formulaire.',
            style: TextStyle(
              fontSize: 10,
              color: HelmPalette.graphite500.withValues(alpha: 0.95),
            ),
          ),
          const SizedBox(height: 8),
          for (final TestAccount account in accounts)
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '${account.roleLabel} — ${account.name}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: HelmPalette.navy900,
                          ),
                        ),
                      ),
                      GestureDetector(
                        onTap: () => onUse(account),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            gradient: HelmPalette.brandGradient,
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: const Text(
                            'Utiliser',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${account.identifierLabel} : ${account.identifier}',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: HelmPalette.navy700,
                    ),
                  ),
                  Text(
                    'Mot de passe : ${account.password}',
                    style: TextStyle(
                      fontSize: 10.5,
                      color:
                          HelmPalette.graphite700.withValues(alpha: 0.85),
                    ),
                  ),
                  if (account.note != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        account.note!,
                        style: TextStyle(
                          fontSize: 9,
                          fontStyle: FontStyle.italic,
                          color: HelmPalette.graphite500
                              .withValues(alpha: 0.9),
                          height: 1.3,
                        ),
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
