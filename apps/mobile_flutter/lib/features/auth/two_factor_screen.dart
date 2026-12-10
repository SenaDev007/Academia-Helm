import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import '../../shared/widgets/otp_boxes.dart';

/// Vérification 2FA (TOTP 6 chiffres) — équivalent de la modale web
/// « Saisissez les 6 chiffres de votre application d'authentification ».
///
/// ⭐ Design 2026-12-10 : héro dégradé navy + avatar école + illustration
/// pleine longueur, saisie en 6 CASES séparées (navigation auto, collage,
/// validation automatique dès la 6e case) — même charte que le login et le
/// mot de passe oublié.
class TwoFactorScreen extends ConsumerStatefulWidget {
  const TwoFactorScreen({super.key});

  @override
  ConsumerState<TwoFactorScreen> createState() => _TwoFactorScreenState();
}

class _TwoFactorScreenState extends ConsumerState<TwoFactorScreen> {
  final TextEditingController _code = TextEditingController();
  bool _loading = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final String code = _code.text.trim();
    if (code.length != 6 || int.tryParse(code) == null) {
      ref.read(authControllerProvider.notifier).state =
          ref.read(authControllerProvider).copyWith(
                lastError:
                    'Saisissez les 6 chiffres de votre application d\'authentification.',
              );
      setState(() {});
      return;
    }
    setState(() => _loading = true);
    final LoginOutcome outcome =
        await ref.read(authControllerProvider.notifier).verifyTwoFactor(code);
    if (!mounted) return;
    setState(() => _loading = false);
    if (outcome == LoginOutcome.failure) {
      setState(() {});
    }
    // En cas de succès, le routeur redirige automatiquement.
  }

  @override
  Widget build(BuildContext context) {
    final AuthState auth = ref.watch(authControllerProvider);
    final String? error = auth.lastError;

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(gradient: HelmPalette.loginBackdrop),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // ── En-tête ──
                Row(
                  children: <Widget>[
                    IconButton(
                      onPressed: () => context.go('/login'),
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

                // ── Héro : avatar école + illustration ──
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
                            PortalAvatar(
                              asset:
                                  'assets/illustrations/avatar_portail_ecole.png',
                              size: 52,
                              radius: 14,
                            ),
                            const SizedBox(width: 14),
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    'Vérification en deux étapes',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 16.5,
                                      fontWeight: FontWeight.w800,
                                      height: 1.2,
                                    ),
                                  ),
                                  SizedBox(height: 4),
                                  Text(
                                    'Protection renforcée de votre compte',
                                    style: TextStyle(
                                      color: Color(0xB8FFFFFF),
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

                // ── Carte de saisie ──
                FadeSlideIn(
                  child: Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                          color: HelmPalette.navySite.withValues(alpha: 0.10)),
                      boxShadow: HelmPalette.cardShadow,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          'Code d\'authentification',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.navy900,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Ouvrez votre application d\'authentification '
                          '(Google Authenticator, Authy…) et saisissez les '
                          '6 chiffres du moment.',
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
                                  color: HelmPalette.crimson500
                                      .withValues(alpha: 0.25)),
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
                          label: 'Vérifier le code',
                          onPressed: _submit,
                          loading: _loading,
                          height: 50,
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: TextButton(
                            onPressed: () {
                              context.go('/login');
                            },
                            child: const Text(
                              'Retour à la connexion',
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
                    'Code à usage unique — votre compte reste protégé même si '
                    'votre mot de passe est compromis.',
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
