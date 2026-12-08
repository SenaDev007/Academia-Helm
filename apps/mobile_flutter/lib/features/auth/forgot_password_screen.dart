import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_exception.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/constants/api_constants.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';

/// Réinitialisation de mot de passe — 3 étapes identiques au web :
///  1) email → envoi d'un code OTP (expire 10 min) ;
///  2) saisie du code à 6 chiffres ;
///  3) nouveau mot de passe (min 8, majuscule, chiffre, caractère spécial).
class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  ConsumerState<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  int _step = 1;
  bool _loading = false;
  String? _error;
  String? _info;

  final TextEditingController _email = TextEditingController();
  final TextEditingController _code = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _confirm = TextEditingController();

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _loading = true;
      _error = null;
      _info = null;
    });
    try {
      await action();
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } catch (_) {
      setState(() => _error = 'Erreur de connexion au serveur. Veuillez réessayer.');
    }
    if (mounted) setState(() => _loading = false);
  }

  void _sendEmail() {
    final String email = _email.text.trim();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      setState(() => _error = "Format d'email invalide.");
      return;
    }
    _run(() async {
      await ref.read(apiClientProvider).dio.post<dynamic>(
            ApiConstants.forgotPassword,
            data: <String, dynamic>{'email': email},
          );
      setState(() {
        _step = 2;
        _info = 'Un code à 6 chiffres a été envoyé à $email. Il expire dans 10 minutes.';
      });
    });
  }

  void _verifyOtp() {
    final String code = _code.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(() => _error = 'Saisissez le code à 6 chiffres reçu par email.');
      return;
    }
    _run(() async {
      await ref.read(apiClientProvider).dio.post<dynamic>(
            ApiConstants.verifyResetOtp,
            data: <String, dynamic>{'email': _email.text.trim(), 'code': code},
          );
      setState(() => _step = 3);
    });
  }

  void _resetPassword() {
    final String pwd = _password.text;
    if (!RegExp(r'^(?=.*[A-Z])(?=.*\d)(?=.*[^A-Za-z0-9]).{8,}$').hasMatch(pwd)) {
      setState(() => _error =
          'Minimum 8 caractères, avec une majuscule, un chiffre et un caractère spécial.');
      return;
    }
    if (pwd != _confirm.text) {
      setState(() => _error = 'Les deux mots de passe ne correspondent pas.');
      return;
    }
    _run(() async {
      await ref.read(apiClientProvider).dio.post<dynamic>(
            ApiConstants.resetPassword,
            data: <String, dynamic>{
              'email': _email.text.trim(),
              'code': _code.text.trim(),
              'newPassword': pwd,
            },
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Votre mot de passe a été réinitialisé avec succès.'),
      ));
      context.go('/login');
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(gradient: HelmPalette.loginBackdrop),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                IconButton(
                  onPressed: () => context.go('/login'),
                  icon: const Icon(Icons.arrow_back, size: 20),
                  color: HelmPalette.graphite700,
                ),
                const SizedBox(height: 4),
                const Text(
                  'Mot de passe oublié',
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Suivez les trois étapes pour retrouver l\'accès à votre compte.',
                  style: TextStyle(
                    fontSize: 12,
                    color: HelmPalette.graphite500.withValues(alpha: 0.95),
                  ),
                ),
                const SizedBox(height: 16),

                // Indicateur d'étapes
                Row(
                  children: <Widget>[
                    _stepDot(1, 'Email', _step >= 1),
                    _stepBar(_step > 1),
                    _stepDot(2, 'Code', _step >= 2),
                    _stepBar(_step > 2),
                    _stepDot(3, 'Mot de passe', _step >= 3),
                  ],
                ),
                const SizedBox(height: 16),

                FadeSlideIn(
                  key: ValueKey<int>(_step),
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
                        if (_info != null) ...<Widget>[
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(11),
                            decoration: BoxDecoration(
                              color: HelmPalette.emerald.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                  color: HelmPalette.emerald.withValues(alpha: 0.3)),
                            ),
                            child: Row(
                              children: <Widget>[
                                const Icon(Icons.mark_email_read_outlined,
                                    color: HelmPalette.emeraldDeep, size: 17),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _info!,
                                    style: const TextStyle(
                                        fontSize: 12,
                                        color: HelmPalette.emeraldDeep,
                                        height: 1.35),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (_step == 1) ...<Widget>[
                          const Text(
                            'Votre adresse email',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: HelmPalette.graphite700),
                          ),
                          const SizedBox(height: 6),
                          _field(
                            controller: _email,
                            hint: 'votre.email@etablissement.com',
                            icon: Icons.alternate_email,
                            textInputType: TextInputType.emailAddress,
                          ),
                        ] else if (_step == 2) ...<Widget>[
                          const Text(
                            'Code de vérification',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: HelmPalette.graphite700),
                          ),
                          const SizedBox(height: 6),
                          _field(
                            controller: _code,
                            hint: '••••••',
                            icon: Icons.pin_outlined,
                            maxLength: 6,
                            digitsOnly: true,
                          ),
                        ] else ...<Widget>[
                          const Text(
                            'Nouveau mot de passe',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: HelmPalette.graphite700),
                          ),
                          const SizedBox(height: 6),
                          _field(
                            controller: _password,
                            hint: 'Minimum 8 caractères, sécurisé',
                            icon: Icons.lock_outline,
                            obscure: true,
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Confirmation',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: HelmPalette.graphite700),
                          ),
                          const SizedBox(height: 6),
                          _field(
                            controller: _confirm,
                            hint: 'Répétez le mot de passe',
                            icon: Icons.lock_reset_outlined,
                            obscure: true,
                          ),
                        ],
                        if (_error != null) ...<Widget>[
                          const SizedBox(height: 12),
                          Text(
                            _error!,
                            style: const TextStyle(
                                fontSize: 12,
                                color: HelmPalette.crimson600,
                                height: 1.35),
                          ),
                        ],
                        const SizedBox(height: 16),
                        GradientButton(
                          label: _step == 1
                              ? 'Envoyer le code'
                              : _step == 2
                                  ? 'Vérifier le code'
                                  : 'Réinitialiser le mot de passe',
                          onPressed: _step == 1
                              ? _sendEmail
                              : _step == 2
                                  ? _verifyOtp
                                  : _resetPassword,
                          loading: _loading,
                          height: 50,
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
    );
  }

  Widget _stepDot(int n, String label, bool done) {
    return Column(
      children: <Widget>[
        Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: done ? HelmPalette.brandGradient : null,
            color: done ? null : HelmPalette.mist,
          ),
          alignment: Alignment.center,
          child: done
              ? const Icon(Icons.check, size: 14, color: Colors.white)
              : Text(
                  '$n',
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.graphite500),
                ),
        ),
        const SizedBox(height: 3),
        Text(
          label,
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: done ? FontWeight.w700 : FontWeight.w500,
            color: done ? HelmPalette.navySite : HelmPalette.graphite500,
          ),
        ),
      ],
    );
  }

  Widget _stepBar(bool active) {
    return Expanded(
      child: Container(
        height: 2,
        margin: const EdgeInsets.only(bottom: 16),
        color: active ? HelmPalette.goldSite : HelmPalette.mist,
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String hint,
    required IconData icon,
    TextInputType? textInputType,
    bool obscure = false,
    int? maxLength,
    bool digitsOnly = false,
  }) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      maxLength: maxLength,
      keyboardType: textInputType ??
          (digitsOnly ? TextInputType.number : TextInputType.text),
      decoration: InputDecoration(
        hintText: hint,
        counterText: '',
        prefixIcon: Icon(icon, size: 19, color: HelmPalette.navySite),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: HelmPalette.borderInput),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: HelmPalette.borderInput),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: HelmPalette.navySite, width: 1.7),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      ),
    );
  }
}
