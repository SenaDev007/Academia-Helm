import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import '../../shared/widgets/otp_boxes.dart';

/// Écran de saisie du code OTP du flow « Continuer avec Google » (portail
/// École) — même workflow que la modale OTP web (`otp_pending=1`) : après le
/// consentement Google dans le navigateur système, le callback web envoie un
/// code à 6 chiffres par email et rend la main à l'app via le deep link
/// `academiahelm://google-callback`. La saisie du code ici déclenche
/// `/api/school-auth/verify-otp` → `/auth/google-login` → session SCHOOL.
class GoogleOtpScreen extends ConsumerStatefulWidget {
  const GoogleOtpScreen({super.key});

  @override
  ConsumerState<GoogleOtpScreen> createState() => _GoogleOtpScreenState();
}

class _GoogleOtpScreenState extends ConsumerState<GoogleOtpScreen> {
  final TextEditingController _code = TextEditingController();
  bool _loading = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  String _maskEmail(String email) {
    final int at = email.indexOf('@');
    if (at <= 0) return email;
    final String local = email.substring(0, at);
    final String domain = email.substring(at);
    final String visible = local.length <= 2
        ? local
        : local.substring(0, 2);
    return '$visible${'*' * (local.length - visible.length.clamp(0, local.length))}$domain';
  }

  Future<void> _submit() async {
    final AuthState auth = ref.read(authControllerProvider);
    final String code = _code.text.trim();
    if (code.length != 6 || int.tryParse(code) == null) {
      ref.read(authControllerProvider.notifier).state = auth.copyWith(
        lastError: 'Saisissez les 6 chiffres du code reçu par email.',
      );
      return;
    }
    setState(() => _loading = true);
    final LoginOutcome outcome =
        await ref.read(authControllerProvider.notifier).verifyGoogleOtp(code);
    if (!mounted) return;
    setState(() => _loading = false);
    if (outcome == LoginOutcome.failure) {
      // Le message du serveur est déjà posé dans lastError.
      setState(() {});
      _code.clear();
    }
    // Succès : le routeur redirige automatiquement vers le shell du rôle.
  }

  @override
  Widget build(BuildContext context) {
    final AuthState auth = ref.watch(authControllerProvider);
    final String? email = auth.googlePendingEmail;
    final String? error = auth.lastError;
    final String? linkError = auth.googlePendingError;

    // Erreur du callback Google (compte absent du tenant, OTP non envoyé…)
    if (linkError != null && linkError.isNotEmpty) {
      return Scaffold(
        body: Container(
          decoration: const BoxDecoration(gradient: HelmPalette.loginBackdrop),
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: <Widget>[
                    const HelmLogo(size: 56),
                    const SizedBox(height: 18),
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: HelmPalette.crimson500.withValues(alpha: 0.25),
                        ),
                        boxShadow: HelmPalette.cardShadow,
                      ),
                      child: Column(
                        children: <Widget>[
                          Container(
                            width: 58,
                            height: 58,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color:
                                  HelmPalette.crimson500.withValues(alpha: 0.08),
                            ),
                            child: const Icon(
                              Icons.gpp_bad_outlined,
                              color: HelmPalette.crimson600,
                              size: 30,
                            ),
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Connexion Google interrompue',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.navy900,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            linkError,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: HelmPalette.graphite700,
                              height: 1.45,
                            ),
                          ),
                          const SizedBox(height: 16),
                          GradientButton(
                            label: 'Revenir à la connexion',
                            icon: Icons.arrow_back,
                            onPressed: () {
                              ref
                                  .read(authControllerProvider.notifier)
                                  .cancelGoogleFlow();
                              context.go('/login');
                            },
                            height: 48,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(gradient: HelmPalette.loginBackdrop),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: <Widget>[
                // ── En-tête : retour + logo ──
                Row(
                  children: <Widget>[
                    IconButton(
                      onPressed: () {
                        ref
                            .read(authControllerProvider.notifier)
                            .cancelGoogleFlow();
                        context.go('/login');
                      },
                      icon: const Icon(Icons.arrow_back, size: 20),
                      color: HelmPalette.graphite700,
                    ),
                    const Spacer(),
                    const HelmLogo(size: 34),
                    const SizedBox(width: 10),
                    RichText(
                      textScaler: const TextScaler.linear(0.85),
                      text: const TextSpan(
                        children: <InlineSpan>[
                          TextSpan(
                            text: 'Academia ',
                            style: TextStyle(
                              color: Color(0xBF0F172A),
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                          ),
                          TextSpan(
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

                // ── Carte héro avec illustration (avatar école) ──
                FadeSlideIn(
                  delay: const Duration(milliseconds: 40),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      gradient: HelmPalette.heroCardGradient,
                      borderRadius: BorderRadius.circular(18),
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color:
                              HelmPalette.navySite.withValues(alpha: 0.30),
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
                            PortalAvatar(
                              asset:
                                  'assets/illustrations/avatar_portail_ecole.png',
                              size: 52,
                              radius: 14,
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  const Text(
                                    'Vérification Google',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 16.5,
                                      fontWeight: FontWeight.w800,
                                      height: 1.2,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    email != null && email.isNotEmpty
                                        ? 'Code envoyé à ${_maskEmail(email)}'
                                        : 'Code envoyé par email',
                                    style: TextStyle(
                                      color: Colors.white.withValues(alpha: 0.75),
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Container(
                          height: 110,
                          width: double.infinity,
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: HelmPalette.goldSite.withValues(alpha: 0.45),
                              width: 1.2,
                            ),
                          ),
                          child: Image.asset(
                            'assets/illustrations/hero_login.png',
                            width: double.infinity,
                            fit: BoxFit.cover,
                            filterQuality: FilterQuality.medium,
                            semanticLabel:
                                'Illustration de vérification sécurisée Academia Helm',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),

                // ── Carte de saisie du code ──
                FadeSlideIn(
                  child: Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: HelmPalette.navySite.withValues(alpha: 0.10),
                      ),
                      boxShadow: HelmPalette.cardShadow,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          'Code de vérification',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.navy900,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Saisissez le code à 6 chiffres envoyé par email pour '
                          'finaliser votre connexion Google.',
                          style: TextStyle(
                            fontSize: 11.5,
                            color:
                                HelmPalette.graphite500.withValues(alpha: 0.95),
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 16),
                        OtpCodeBoxes(
                          controller: _code,
                          enabled: !_loading,
                          error: error != null,
                          onCompleted: (_) => _submit(),
                        ),
                        if (error != null) ...<Widget>[
                          const SizedBox(height: 14),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(11),
                            decoration: BoxDecoration(
                              color:
                                  HelmPalette.crimson500.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color:
                                    HelmPalette.crimson500.withValues(alpha: 0.25),
                              ),
                            ),
                            child: Row(
                              children: <Widget>[
                                const Icon(Icons.error_outline,
                                    color: HelmPalette.crimson500, size: 17),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    error,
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
                        const SizedBox(height: 16),
                        GradientButton(
                          label: 'Vérifier et me connecter',
                          onPressed: _submit,
                          loading: _loading,
                          height: 50,
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: TextButton(
                            onPressed: _loading
                                ? null
                                : () {
                                    ref
                                        .read(authControllerProvider.notifier)
                                        .cancelGoogleFlow();
                                    context.go('/login');
                                  },
                            child: const Text(
                              'Utiliser mon mot de passe plutôt',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: HelmPalette.graphite500,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Center(
                  child: Text(
                    'Identité vérifiée par Google + code de confirmation email.',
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
      ),
    );
  }
}
