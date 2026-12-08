import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';

/// Vérification 2FA (TOTP 6 chiffres) — équivalent de la modale web
/// « Saisissez les 6 chiffres de votre application d'authentification ».
class TwoFactorScreen extends ConsumerStatefulWidget {
  const TwoFactorScreen({super.key});

  @override
  ConsumerState<TwoFactorScreen> createState() => _TwoFactorScreenState();
}

class _TwoFactorScreenState extends ConsumerState<TwoFactorScreen> {
  final TextEditingController _code = TextEditingController();
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    final String code = _code.text.trim();
    if (code.length != 6 || int.tryParse(code) == null) {
      setState(() =>
          _error = 'Saisissez les 6 chiffres de votre application d\'authentification.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final LoginOutcome outcome =
        await ref.read(authControllerProvider.notifier).verifyTwoFactor(code);
    if (!mounted) return;
    setState(() => _loading = false);
    if (outcome == LoginOutcome.failure) {
      setState(() => _error =
          ref.read(authControllerProvider).lastError ?? 'Code invalide ou expiré.');
    }
    // En cas de succès, le routeur redirige automatiquement.
  }

  @override
  Widget build(BuildContext context) {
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
                  const Text(
                    'Vérification en deux étapes',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navy900,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Saisissez les 6 chiffres de votre application d\'authentification.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: HelmPalette.graphite500.withValues(alpha: 0.95),
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 24),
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
                        children: <Widget>[
                          TextField(
                            controller: _code,
                            maxLength: 6,
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            autofocus: true,
                            style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 10,
                              color: HelmPalette.navy900,
                            ),
                            decoration: InputDecoration(
                              counterText: '',
                              hintText: '••••••',
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(color: HelmPalette.borderInput),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(color: HelmPalette.borderInput),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(
                                    color: HelmPalette.navySite, width: 1.7),
                              ),
                              contentPadding:
                                  const EdgeInsets.symmetric(vertical: 16),
                            ),
                            onChanged: (String v) {
                              if (v.length == 6) _submit();
                            },
                          ),
                          if (_error != null) ...<Widget>[
                            const SizedBox(height: 12),
                            Text(
                              _error!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 12,
                                color: HelmPalette.crimson600,
                                height: 1.35,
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
                          TextButton(
                            onPressed: () {
                              context.go('/login');
                            },
                            child: const Text(
                              'Retour à la connexion',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: HelmPalette.graphite500,
                              ),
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
        ),
      ),
    );
  }
}
